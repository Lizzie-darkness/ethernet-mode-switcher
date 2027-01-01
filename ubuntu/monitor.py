"""Policy and bounded local incident history for the headless monitor."""
import json
import sqlite3
import time
from datetime import datetime, timezone

WIFI = {"Disconnected", "NoLeaseOrRoute", "GatewayDown", "Offline"}
LAN = {"ShareInactive", "SharedServicesDown"}


def decision(health, state, now):
    if health in LAN:
        if now - state.get("lan_at", 0) < 300 or state.get("lan_tried"):
            return "Wait"
        return "RepairShare"
    if health not in WIFI:
        return "Observe"
    stage = state.get("stage", 0)
    if now - state.get("wifi_at", 0) < (120, 120, 120, 300, 600)[stage]:
        return "Wait"
    if health == "Disconnected":
        return "Connect"
    if stage == 1 or (stage == 0 and health == "GatewayDown"):
        return "Restart"
    return "Reconnect"


class History:
    def __init__(self, path):
        self.db = sqlite3.connect(path, timeout=5)
        self.db.execute("CREATE TABLE IF NOT EXISTS events (id INTEGER PRIMARY KEY, data TEXT)")
        self.db.execute("CREATE TABLE IF NOT EXISTS current (id INTEGER PRIMARY KEY, data TEXT)")
        row = self.db.execute("SELECT data FROM current WHERE id=1").fetchone()
        self.state = json.loads(row[0]) if row else {}

    def add(self, kind, **fields):
        now = time.time()
        event = dict(utc=datetime.fromtimestamp(now, timezone.utc).isoformat(),
                     local=datetime.fromtimestamp(now).astimezone().isoformat(),
                     kind=kind, **fields)
        state = self.state
        status = fields.get("status")
        if status == "Online":
            if "start" in state:
                event["recovery_sec"] = round(now - state.pop("start"), 2)
                event["attempts"] = state.pop("attempts", 0)
            state.update(stage=0, lan_tried=False)
        elif status in WIFI | LAN | {"DNSOrPortal", "PartialServices"}:
            state.setdefault("start", now)
        if "start" in state:
            event["elapsed_sec"] = round(now - state["start"], 2)
            event["incident"] = state["start"]
        if kind == "attempt":
            state["attempts"] = state.get("attempts", 0) + 1
            if fields["action"] == "RepairShare":
                state.update(lan_at=now, lan_tried=True)
            else:
                state.update(wifi_at=now, stage=min(4, state.get("stage", 0) + 1))
        if status:
            state["status"] = status
        event["stage"] = state.get("stage", 0)
        with self.db:
            self.db.execute("INSERT OR REPLACE INTO current VALUES (1, ?)", (json.dumps(state),))
            seq = self.db.execute("INSERT INTO events(data) VALUES (?)", (json.dumps(event),)).lastrowid
            if seq % 64 == 0:
                self.db.execute("DELETE FROM events WHERE id <= ?", (seq - 32768,))

    def recent(self, count):
        rows = self.db.execute("SELECT id,data FROM events ORDER BY id DESC LIMIT ?", (count,))
        for seq, raw in reversed(rows.fetchall()):
            yield dict(sequence=seq, **json.loads(raw))


def check(network, history, repair=True):
    def sample(phase):
        data = network.inspect()
        history.add("sample", phase=phase, **data)
        return data["status"]

    health = sample("initial")
    action = decision(health, history.state, time.time())
    history.add("decision", status=health, action=action if repair else "Inspect")
    if not repair or action in ("Observe", "Wait"):
        return health
    for step in (2, 3):
        time.sleep(5)
        current = sample(f"confirm-{step}")
        if current != health:
            history.add("cancelled", expected=health, observed=current)
            return current
    # Persist the cooldown before the first command, even if the service is interrupted.
    history.add("attempt", action=action, fault=health)
    network.repair(action, history)
    for delay in (3, 12):
        time.sleep(delay)
        current = sample("after-" + action)
        if current == "Online" or current not in WIFI | LAN:
            break
    history.add("result", action=action, status=current)
    return current
