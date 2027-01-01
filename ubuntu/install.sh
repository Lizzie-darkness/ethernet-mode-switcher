#!/bin/bash
set -euo pipefail
cd -- "$(dirname -- "$0")"
if [[ $EUID != 0 || ! -d /run/systemd/system ]]; then
    echo "Usa sudo bash ubuntu/install.sh en Ubuntu Server con systemd." >&2
    exit 1
fi
source /etc/os-release
if [[ $ID != ubuntu || $VERSION_ID < 22.04 ]]; then
    echo "Se requiere Ubuntu Server 22.04 LTS o posterior." >&2
    exit 1
fi
if [[ ${1:-} != --offline ]]; then
    apt-get update
    apt-get install -y --no-install-recommends network-manager dnsmasq-base iw curl \
        iproute2 nftables wpasupplicant ca-certificates python3 python3-yaml netplan.io
fi
for cmd in nmcli nm-online iw curl ip ss nft netplan python3; do
    command -v "$cmd" >/dev/null
done
/usr/bin/python3 -I -B -c 'import sqlite3, yaml'
systemctl enable --now NetworkManager.service
dest=/usr/local/lib/ems
install -d -m 755 "$dest"
install -d -m 700 /var/lib/ems
install -m 644 ems.py network.py monitor.py "$dest/"
install -m 755 ems /usr/local/bin/ems
install -m 644 ems.service ems.timer /etc/systemd/system/
systemctl daemon-reload
if systemctl is-active --quiet ems.timer; then
    systemctl restart ems.timer
fi
ems --version
ems devices
echo 'Guía: ubuntu/README.md. Siguiente paso: sudo ems setup --wifi INTERFAZ --lan INTERFAZ'
