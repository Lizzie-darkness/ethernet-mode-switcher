#!/bin/bash
# Run only in the disposable, network-isolated CI container.
set -euo pipefail
[[ -f /.dockerenv && $PWD == /lab && $(ls /sys/class/net) == lo ]] || exit 2
mkdir -p /run/dbus /etc/NetworkManager/conf.d /var/lib/ems
dbus-daemon --system --fork
cat > /etc/NetworkManager/conf.d/90-lab.conf <<'EOF'
[main]
plugins=keyfile
no-auto-default=*
dns=none
[keyfile]
unmanaged-devices=interface-name:peer;interface-name:upstream
[device]
match-device=interface-name:ems0;interface-name:wan0
managed=1
[device-peer]
match-device=interface-name:peer;interface-name:upstream
managed=0
EOF
ip link set lo up
ip link add ems0 type veth peer name peer
ip link add wan0 type veth peer name upstream
ip link set peer up
ip link set upstream up
# The container has no udev daemon. Mark just these two test links initialized.
mkdir -p /run/udev/data
for nic in ems0 wan0; do
    index=$(cat "/sys/class/net/$nic/ifindex")
    printf 'I:1\nE:ID_NET_DRIVER=veth\nE:ID_NET_MANAGED_BY=org.freedesktop.NetworkManager\n' > "/run/udev/data/n$index"
done
NetworkManager --print-config
NetworkManager --no-daemon > /tmp/nm.log 2>&1 &
trap 'tail -80 /tmp/nm.log; nmcli device status; ss -4 -lunp' ERR
for i in {1..30}; do
    if nmcli device show ems0 >/dev/null 2>&1; then break; fi
    sleep 1
done
nmcli device set ems0 managed yes
nmcli device set wan0 managed yes
nmcli connection add type ethernet con-name upstream-test ifname wan0 \
  ipv4.method manual ipv4.addresses 192.0.2.2/24 ipv4.gateway 192.0.2.1 ipv6.method disabled
nmcli -w 15 connection up upstream-test ifname wan0
python3 -B - <<'PY'
from unittest.mock import patch
from monitor import History
import ems
import network

# Only the physical identity check is stubbed. The test adapters are veth pairs.
log = History(":memory:")
previous = ems.active("ems0")
c = dict(wifi="wan0", lan="ems0", radio="a", port="b", profile=ems.active("wan0"),
         original=previous, mode="original", profile_lan=previous)
assert c["profile"] not in ("", "--")
with patch("ems.identity", side_effect=lambda dev, kind: c["radio" if dev == "wan0" else "port"]):
    ems.switch(c, "shared", log)
    shared = ems.config()
    assert network.prop(shared["profile_lan"], "ipv4.addresses") == network.PREFIX
    sockets = network.run("ss", "-H", "-4", "-lunp")
    print(sockets)
    assert network.services(sockets) == "Online"
    ems.switch(shared, "original", log)
    assert ems.config()["mode"] == "original"
    assert ems.active("ems0") in ("", "--", previous)
PY
# A DHCP server on the peer end gives the receive profile a real lease.
ip address add 198.51.100.1/24 dev peer
dnsmasq --bind-interfaces --interface=peer --port=0 --dhcp-range=198.51.100.20,198.51.100.40,1h
python3 -B - <<'PY'
from unittest.mock import patch
from monitor import History
import ems

log = History(":memory:")
with patch("ems.identity", side_effect=["b", "a", "b", "a"]):
    ems.switch(ems.config(), "auto", log)
    ip = ems.nm("-g", "IP4.ADDRESS", "device", "show", "ems0")
    print(ip)
    assert ip.startswith("198.51.100.")
    ems.switch(ems.config(), "original", log)
PY
