"""NetworkManager backend. Interface and profile names are always data."""
import ipaddress
import json
import os
import re
import subprocess
from pathlib import Path

GATEWAY = "192.168.137.1"
PREFIX = GATEWAY + "/24"
NETWORK = ipaddress.ip_network(PREFIX, strict=False)
PROBES = ("https://www.google.com/generate_204", "https://www.microsoft.com/",
          "https://1.1.1.1/cdn-cgi/trace")


class Problem(RuntimeError):
    pass


def run(*args, optional=False, timeout=10):
    try:
        result = subprocess.run(args, capture_output=True, text=True, errors="replace",
                                timeout=timeout, env=dict(os.environ, LC_ALL="C"))
    except subprocess.TimeoutExpired:
        if optional:
            return ""
        raise Problem(f"{args[0]} agotó el tiempo de espera") from None
    if result.returncode and not optional:
        raise Problem(result.stderr.strip() or f"{args[0]} terminó con {result.returncode}")
    return result.stdout.strip() if not result.returncode else ""


def nm(*args, **kwargs):
    return run("nmcli", "--escape", "no", *args, **kwargs)


def prop(profile, field):
    return nm("-g", field, "connection", "show", "uuid", profile)


def active(dev):
    return nm("-g", "GENERAL.CON-UUID", "device", "show", dev)


def identity(dev, kind):
    if not re.fullmatch(r"[a-zA-Z0-9][a-zA-Z0-9_.-]{0,14}", dev):
        raise Problem("Nombre de interfaz inválido")
    base = Path("/sys/class/net") / dev
    if not (base / "device").exists() or (base / "master").exists():
        raise Problem(f"{dev} debe ser una interfaz física independiente")
    if nm("-g", "GENERAL.TYPE", "device", "show", dev) != kind:
        raise Problem(f"Se esperaba {kind} en {dev}")
    state = nm("-g", "GENERAL.STATE", "device", "show", dev).split()[0]
    if state == "10":
        raise Problem(f"{dev} sin gestionar. Revisa Netplan en ubuntu/README.md")
    return str((base / "device").resolve())


def route(address):
    rows = json.loads(run("ip", "-j", "-4", "route", "get", address, optional=True) or "[]")
    return rows[0].get("dev") if rows else None


def collision(lan):
    for item in json.loads(run("ip", "-j", "-4", "route", "show", "table", "all")):
        dst = item.get("dst", "default")
        if dst == "default" or item.get("dev") == lan:
            continue
        if ipaddress.ip_network(dst, strict=False).overlaps(NETWORK):
            return True
    return False


def radio(text):
    info = {}
    for key, pattern in (("bssid", r"Connected to ([0-9a-f:]{17})"),
                         ("signal_dbm", r"signal:\s*(-?\d+)"),
                         ("frequency_mhz", r"freq:\s*(\d+)")):
        match = re.search(pattern, text, re.I)
        if match:
            info[key] = match[1] if key == "bssid" else int(match[1])
    return info


def services(text):
    # A resolver listening on loopback or another interface does not count.
    dhcp, dns = set(), set()
    occupied = False
    for line in text.splitlines():
        fields = line.split()
        if len(fields) < 5:
            continue
        owners = set(re.findall(r'"dnsmasq",pid=(\d+)', line))
        address, _, port = fields[3].rpartition(":")
        if address.split("%")[0] == GATEWAY and port == "53":
            occupied = True
            dns.update(owners)
        if port == "67":
            occupied = True
            dhcp.update(owners)
    if dhcp & dns:
        return "Online"
    return "PartialServices" if occupied else "SharedServicesDown"


def probe(wifi, url):
    args = ["curl", "-q", "-4", "-Is", "--noproxy", "*", "--interface", wifi,
            "--connect-timeout", "3", "--max-time", "5", "-o", "/dev/null",
            "-w", "%{http_code}", url]
    result = subprocess.run(args, capture_output=True, text=True, timeout=8)
    return {"host": url.split("/")[2], "http": result.stdout.strip(), "exit": result.returncode}


def activate(profile, dev):
    nm("-w", "20", "connection", "up", "uuid", profile, "ifname", dev, timeout=25)


class Network:
    def __init__(self, config):
        self.c = config
        self.wifi = config["wifi"]
        self.lan = config["lan"]

    def guard(self):
        if (identity(self.wifi, "wifi") != self.c["radio"] or
                identity(self.lan, "ethernet") != self.c["port"]):
            raise Problem("Cambió el hardware. Revisa la pareja con ems devices")
        if active(self.wifi) not in ("", "--", self.c["profile"]):
            return "OtherProfile"
        if active(self.lan) not in ("", "--", self.c["profile_lan"]):
            return "OtherLAN"
        if prop(self.c["profile"], "connection.interface-name") not in ("", "--", self.wifi):
            return "OtherProfile"
        if prop(self.c["profile_lan"], "connection.interface-name") != self.lan:
            return "OtherLAN"
        if prop(self.c["profile_lan"], "ipv4.method") != self.c["mode"]:
            return "ProfileChanged"
        if self.c["mode"] == "shared":
            if prop(self.c["profile_lan"], "ipv4.addresses") != PREFIX:
                return "ProfileChanged"
            if collision(self.lan):
                return "SubnetConflict"
        return None

    def inspect(self):
        data = {}
        status = self.health(data)
        return dict(data, status=status)

    def health(self, data):
        blocked = self.guard()
        if blocked:
            return blocked
        lan, wifi = self.lan, self.wifi
        data["carrier"] = (Path("/sys/class/net") / lan / "carrier").read_text().strip() == "1"
        data["mode"] = self.c["mode"]
        if not data["carrier"]:
            return "CableDown"
        if self.c["mode"] != "shared":
            return "Receive"
        if active(wifi) != self.c["profile"]:
            if nm("radio", "wifi") != "enabled":
                return "RadioOff"
            return "Disconnected"
        data.update(radio(run("iw", "dev", wifi, "link", optional=True)))
        dhcp = nm("-t", "-f", "DHCP4.OPTION", "device", "show", wifi, optional=True)
        server = re.search(r"dhcp_server_identifier\s*=\s*([\d.]+)", dhcp)
        data["dhcp"] = server[1] if server else None
        for dev, key in ((wifi, "ip"), (lan, "lan_ip")):
            data[key] = nm("-g", "IP4.ADDRESS", "device", "show", dev).splitlines()
        data["gateway"] = nm("-g", "IP4.GATEWAY", "device", "show", wifi)
        routes = [route(dst) for dst in ("1.1.1.1", "8.8.8.8")]
        data["routes"] = routes
        if any(dev and dev != wifi for dev in routes):
            return "OtherRoute"
        if not data["ip"] or not all(routes) or data["gateway"] in ("", "--"):
            return "NoLeaseOrRoute"
        data["neighbor"] = run("ip", "-4", "neigh", "show", "to", data["gateway"],
                               "dev", wifi, optional=True).split()[-1:] or []
        data["probes"] = []
        for url in PROBES:
            result = probe(wifi, url)
            data["probes"].append(result)
            if not result["exit"] and result["http"].startswith("2"):
                if url == PROBES[-1]:
                    return "DNSOrPortal"
                break
            if result["http"].startswith("3"):
                return "DNSOrPortal"
        else:
            if data["neighbor"] == ["FAILED"]:
                return "GatewayDown"
            return "Offline"
        if active(lan) != self.c["profile_lan"]:
            return "ShareInactive"
        if data["lan_ip"] != [PREFIX] or nm("-g", "IP4.GATEWAY", "device", "show", lan) not in ("", "--"):
            return "LANChanged"
        return services(run("ss", "-H", "-4", "-lunp"))

    def repair(self, action, history):
        if self.guard():
            raise Problem("La pareja o el perfil cambió durante la confirmación")
        if action == "RepairShare":
            if self.c["mode"] != "shared" or active(self.wifi) != self.c["profile"]:
                raise Problem("El origen cambió")
            activate(self.c["profile_lan"], self.lan)
            return
        if action == "Restart" and active(self.wifi) == self.c["profile"]:
            # Target only this interface. Never toggle the global Wi-Fi radio.
            nm("-w", "8", "device", "disconnect", self.wifi, timeout=12)
            history.add("disconnected", interface=self.wifi)
        if self.guard():
            raise Problem("El perfil cambió antes de reconectar")
        activate(self.c["profile"], self.wifi)
