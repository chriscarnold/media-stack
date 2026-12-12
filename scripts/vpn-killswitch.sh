#!/bin/sh
# vpn-killswitch.sh — firewall kill switch for the Deluge container.
#
# Blocks the deluge container's egress via the WAN interface (eno1), so
# torrent traffic can ONLY leave through the VPN tunnel (tun0). If the VPN
# drops, Deluge loses connectivity entirely instead of leaking over the
# home connection.
#
# Relies on the deluge container having a fixed IP (172.20.0.10, set in
# compose/compose.yaml). Idempotent: safe to run on every boot/restart.
#
# Install (system-level, needs sudo):
#   sudo cp scripts/vpn-killswitch.sh /usr/local/sbin/
#   sudo cp systemd/vpn-killswitch.service /etc/systemd/system/
#   sudo systemctl daemon-reload && sudo systemctl enable --now vpn-killswitch

DELUGE_IP="${DELUGE_IP:-172.20.0.10}"
WAN_IF="${WAN_IF:-eno1}"

if ! iptables -C DOCKER-USER -s "$DELUGE_IP" -o "$WAN_IF" -j DROP 2>/dev/null; then
    iptables -I DOCKER-USER 1 -s "$DELUGE_IP" -o "$WAN_IF" -j DROP
    echo "vpn-killswitch: added DROP rule for $DELUGE_IP -> $WAN_IF"
else
    echo "vpn-killswitch: rule already present"
fi
