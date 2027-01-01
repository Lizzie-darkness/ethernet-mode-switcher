#!/usr/bin/python3
"""Ethernet Mode Switcher for Ubuntu Server."""
import argparse
import json
import os
import sys
import subprocess
import tempfile
import uuid
from contextlib import contextmanager
from pathlib import Path

from monitor import History, check
from network import (Network, PREFIX, Problem, activate, active, collision,
                     identity, nm, prop, route, run)

BASE = Path("/var/lib/ems")
CONFIG = BASE / "config.json"
TIMER = "ems.timer"
VERSION = "1.0.0"


def save(config):
    temp = CONFIG.with_suffix(".new")
    temp.write_text(json.dumps(config, indent=2) + "\n")
    temp.replace(CONFIG)


def config():
    if not CONFIG.exists():
        raise Problem("Primero ejecuta sudo ems setup --wifi INTERFAZ --lan INTERFAZ")
    return json.loads(CONFIG.read_text())


@contextmanager
def lock():
    import fcntl
    with (BASE / "lock").open("a") as handle:
        try:
            fcntl.flock(handle, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            raise Problem("Revisión en curso. Espera a que termine.") from None
        yield


def overlay(tree, wifi, lan):
    net = tree.get("network", tree)
    result = {"version": 2}
    for section, dev in (("wifis", wifi), ("ethernets", lan)):
        if not dev or not dev.isascii() or not dev.isalnum() or len(dev) > 15:
            raise Problem("Para nombres especiales ajusta Netplan manualmente")
        devices = net.get(section, {})
        if any("match" in item or "set-name" in item for item in devices.values()):
            raise Problem("Hay reglas de selección de hardware. Revisa Netplan manualmente")
        item = devices.get(dev, {})
        if item.get("addresses") or item.get("routes") or item.get("gateway4") or item.get("gateway6"):
            raise Problem("Hay rutas o direcciones fijas. Revisa Netplan manualmente")
        if item and not item.get("dhcp4"):
            raise Problem("La migración asistida requiere DHCP")
        if any(dev in group.get("interfaces", []) for key in ("bridges", "bonds", "vrfs")
               for group in net.get(key, {}).values()):
            raise Problem("Interfaz asignada a otra red")
        result[section] = {dev: {"renderer": "NetworkManager", "dhcp4": True}}
    return {"network": result}


def prepare(wifi, lan, apply):
    import yaml
    if wifi == lan or CONFIG.exists():
        raise Problem("Usa prepare antes del primer setup con dos interfaces distintas")
    spec = overlay(yaml.safe_load(run("netplan", "get")) or {}, wifi, lan)
    for dev in (wifi, lan):
        if not (Path("/sys/class/net") / dev / "device").exists():
            raise Problem(f"Interfaz física ausente: {dev}")
    text = yaml.safe_dump(spec, sort_keys=False)
    print(text, flush=True)
    if not apply:
        print("Revisa la propuesta. Desde la consola local agrega --apply para usar netplan try.")
        return
    if not sys.stdin.isatty() or os.environ.get("SSH_CONNECTION"):
        raise Problem("Usa una terminal local interactiva")
    with tempfile.TemporaryDirectory(dir="/run") as tmp:
        path = Path(tmp) / "99-ems.yaml"
        path.write_text(text)
        subprocess.run(["netplan", "try", "--timeout", "120", "--config-file", str(path)], check=True)
    print("Comprueba ems devices y el Wi-Fi antes de continuar con setup.")


def setup(wifi, lan):
    if wifi == lan:
        raise Problem("Selecciona dos interfaces distintas")
    radio = identity(wifi, "wifi")
    port = identity(lan, "ethernet")
    profile = active(wifi)
    if profile in ("", "--") or prop(profile, "ipv4.method") != "auto":
        raise Problem("Conecta el Wi-Fi con DHCP y un perfil guardado en NetworkManager")
    if prop(profile, "connection.permissions") not in ("", "--"):
        raise Problem("El perfil debe estar disponible para todo el sistema")
    if CONFIG.exists():
        old = config()
        if old["mode"] != "original":
            raise Problem("Usa ems restore --apply antes de cambiar de pareja")
    previous = active(lan)
    if previous not in ("", "--") and prop(previous, "ipv4.method") != "auto":
        raise Problem("Ethernet tiene configuración manual o compartida. Revisa el perfil antes de continuar.")
    save(dict(wifi=wifi, lan=lan, radio=radio, port=port, profile=profile,
              original=previous, mode="original", profile_lan=previous))
    print(f"Pareja guardada: {wifi} -> {lan}. Conecta el AP en puente y usa sudo ems share --apply.")


def protect_session(lan):
    session = os.environ.get("SSH_CONNECTION", "").split()
    if session and (":" in session[0] or route(session[0]) in (None, lan)):
        raise Problem("La sesión SSH podría depender del cable. Usa la consola de la laptop.")


def switch(c, mode, history):
    lan, wifi = c["lan"], c["wifi"]
    protect_session(lan)
    if identity(lan, "ethernet") != c["port"] or identity(wifi, "wifi") != c["radio"]:
        raise Problem("Cambió la pareja física")
    old = active(lan)
    if old not in ("", "--", c["profile_lan"]):
        raise Problem("Ethernet cambió de perfil. Revisa ems devices")
    if c["mode"] != "original" and prop(c["profile_lan"], "connection.interface-name") != lan:
        raise Problem("Perfil de Ethernet modificado")
    if mode == "shared":
        if active(wifi) != c["profile"] or route("1.1.1.1") != wifi or collision(lan):
            raise Problem("Revisa el perfil Wi-Fi, la ruta y la subred 192.168.137.0/24")
    if c["mode"] == mode and old == c["profile_lan"]:
        print("Modo ya activo")
        return
    previous = c["profile_lan"]
    target = c["original"]
    created = False
    history.add("switch", before=c["mode"], target=mode)
    try:
        if mode != "original":
            target = str(uuid.uuid4())
            settings = ["ipv4.addresses", PREFIX, "ipv4.never-default", "yes",
                        "ipv6.method", "disabled"] if mode == "shared" else ["ipv6.method", "auto"]
            nm("connection", "add", "type", "ethernet", "ifname", lan, "con-name", "ems-" + mode,
               "connection.uuid", target, "connection.autoconnect", "no",
               "connection.autoconnect-priority", "999", "ipv4.method", mode, *settings)
            created = True
        if target in ("", "--"):
            if old not in ("", "--"):
                nm("device", "disconnect", lan, timeout=20)
        else:
            activate(target, lan)
            if active(lan) != target:
                raise Problem("El perfil activo de Ethernet cambió")
            if created:
                if prop(target, "ipv4.method") != mode:
                    raise Problem("Método IPv4 inesperado")
                if mode == "shared" and PREFIX not in nm("-g", "IP4.ADDRESS", "device", "show", lan).splitlines():
                    raise Problem("Dirección privada incorrecta")
                nm("connection", "modify", "uuid", target, "connection.autoconnect", "yes")
        save(dict(c, mode=mode, profile_lan=target))
    except (OSError, Problem):
        history.add("rollback", mode=c["mode"])
        if created:
            nm("connection", "delete", "uuid", target)
        if old not in ("", "--") and active(lan) in ("", "--", target):
            activate(old, lan)
        raise
    if c["mode"] != "original":
        nm("connection", "delete", "uuid", previous)
    history.state.clear()
    history.add("configured", mode=mode)
    print(f"{lan}: {mode}")


def main():
    parser = argparse.ArgumentParser(description="Wi-Fi -> Ethernet para Ubuntu Server")
    parser.add_argument("--version", action="version", version=VERSION)
    commands = parser.add_subparsers(dest="command", required=True)
    for name in ("devices", "status", "verify", "start", "pause", "tick"):
        commands.add_parser(name)
    for name in ("setup", "prepare"):
        sub = commands.add_parser(name)
        sub.add_argument("--wifi", required=True)
        sub.add_argument("--lan", required=True)
        if name == "prepare":
            sub.add_argument("--apply", action="store_true")
    for name in ("share", "receive", "restore"):
        commands.add_parser(name).add_argument("--apply", action="store_true")
    for name in ("events", "report"):
        sub = commands.add_parser(name)
        sub.add_argument("--last", type=int, default=120 if name == "events" else 32768)
    args = parser.parse_args()
    cmd = args.command
    if cmd == "devices":
        print(nm("-f", "DEVICE,TYPE,STATE,CONNECTION", "device", "status"))
        return 0
    if os.geteuid():
        raise Problem("Ejecuta con sudo")
    os.umask(0o077)
    BASE.mkdir(mode=0o700, exist_ok=True)
    history = History(BASE / "history.db")
    if cmd in ("events", "report"):
        if not 1 <= args.last <= 32768:
            raise Problem("Elige entre 1 y 32768 eventos")
        rows = list(history.recent(args.last))
        if cmd == "events":
            for row in rows:
                print(json.dumps(row, ensure_ascii=False))
        else:
            print("Desde:", rows[0]["local"] if rows else "sin muestras")
            for row in rows:
                if row["kind"] in ("attempt", "error", "cancelled", "switch") or "recovery_sec" in row:
                    print(row["local"], row["kind"], row.get("fault", row.get("status", "")),
                          row.get("action", row.get("error", row.get("target", ""))),
                          f"{row['recovery_sec']} s, {row['attempts']} intentos" if "recovery_sec" in row else "")
            print("Estado:", history.state.get("status", "pendiente"))
        return 0
    if cmd == "pause":
        run("systemctl", "disable", "--now", TIMER)
        print("Temporizador pausado. Una revisión en curso puede terminar.")
        return 0
    with lock():
        try:
            if cmd == "prepare":
                prepare(args.wifi, args.lan, args.apply)
                return 0
            if cmd == "setup":
                setup(args.wifi, args.lan)
                history.state.clear()
                history.add("setup", wifi=args.wifi, lan=args.lan)
                return 0
            c = config()
            network = Network(c)
            if cmd in ("share", "receive", "restore"):
                if not args.apply:
                    print(f"{c['lan']} -> {cmd}. Para cambiar el cable agrega --apply.")
                    return 0
                switch(c, {"share": "shared", "receive": "auto", "restore": "original"}[cmd], history)
            elif cmd == "start":
                if c["mode"] != "shared" or network.guard():
                    raise Problem("Comprueba el modo compartido y los perfiles con ems verify")
                run("systemctl", "enable", "--now", TIMER)
                print("Supervisión activa. Consulta sudo ems status")
            elif cmd == "tick":
                if c["mode"] == "shared":
                    check(network, history)
            else:
                data = network.inspect() if c["mode"] != "original" else {"status": "Original"}
                data.update(version=VERSION, wifi=c["wifi"], lan=c["lan"], mode=c["mode"],
                            timer=run("systemctl", "is-active", TIMER, optional=True) or "paused",
                            last=next(history.recent(1), None))
                print(json.dumps(data, indent=2, ensure_ascii=False))
                if cmd == "verify" and data["status"] != "Online":
                    return 1
        except (Problem, OSError, ValueError, subprocess.SubprocessError) as error:
            history.add("error", error=str(error))
            raise
    return 0


if __name__ == "__main__":
    try:
        sys.exit(main())
    except (Problem, OSError, ValueError, subprocess.SubprocessError) as exc:
        sys.exit(f"ems: {exc}")
