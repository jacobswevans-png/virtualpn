#!/usr/bin/env bash
set -euo pipefail

WG_DIR=/etc/wireguard
CONFIG_FILE="$WG_DIR/wg0.conf"
SETTINGS_FILE=/etc/virtualpn.conf
NETWORK=10.66.0.0/24
SERVER_ADDRESS=10.66.0.1/24
DEFAULT_PORT=51820
DEFAULT_DNS=1.1.1.1

die() {
    printf 'Error: %s\n' "$*" >&2
    exit 1
}

valid_ipv4() {
    local address=$1 part
    local -a octets
    [[ $address =~ ^[0-9]{1,3}(\.[0-9]{1,3}){3}$ ]] || return 1
    IFS=. read -r -a octets <<< "$address"
    for part in "${octets[@]}"; do
        ((10#$part <= 255)) || return 1
    done
}

valid_port() {
    [[ $1 =~ ^[0-9]{1,5}$ ]] && ((10#$1 >= 1 && 10#$1 <= 65535))
}

valid_endpoint() {
    local label
    local -a labels
    [[ $1 =~ ^[A-Za-z0-9.-]+$ && $1 != .* && $1 != *. && $1 != *..* ]] || return 1
    ((${#1} <= 253)) || return 1
    if [[ $1 =~ ^[0-9.]+$ ]]; then
        valid_ipv4 "$1"
        return
    fi
    valid_ipv4 "$1" && return 0
    IFS=. read -r -a labels <<< "$1"
    for label in "${labels[@]}"; do
        [[ $label =~ ^[A-Za-z0-9]([A-Za-z0-9-]*[A-Za-z0-9])?$ ]] || return 1
        ((${#label} <= 63)) || return 1
    done
}

[[ $EUID -eq 0 ]] || die "Run this script as root (for example: sudo ./setup.sh)."
[[ $# -le 3 ]] || die "Usage: sudo ./setup.sh [PUBLIC_ENDPOINT [PORT [DNS_IPV4]]]"
[[ $(uname -s) == Linux ]] || die "This setup supports Linux servers only."
[[ -r /etc/os-release ]] || die "Cannot identify the Linux distribution."
# shellcheck source=/etc/os-release
source /etc/os-release
[[ ${ID:-} == ubuntu || ${ID:-} == debian ]] || die "Use a Debian or Ubuntu server."
command -v apt-get >/dev/null || die "apt-get is required."
[[ ! -e $CONFIG_FILE && ! -e $SETTINGS_FILE ]] || die "virtualPN is already configured; refusing to overwrite it."

endpoint=${1:-}
port=${2:-$DEFAULT_PORT}
dns=${3:-$DEFAULT_DNS}
if [[ -z $endpoint ]]; then
    read -r -p "Public IPv4 address or DNS name for this server: " endpoint
fi
valid_endpoint "$endpoint" ||
    die "Endpoint must be a public IPv4 address or DNS name without a scheme or port."
valid_port "$port" || die "Port must be a number from 1 to 65535."
valid_ipv4 "$dns" || die "DNS must be an IPv4 address."

wan_interface=$(ip -4 route get 1.1.1.1 2>/dev/null | awk '{for (i=1; i<=NF; i++) if ($i=="dev") {print $(i+1); exit}}')
[[ $wan_interface =~ ^[[:alnum:]_.:-]+$ ]] || die "Could not determine the server's outbound network interface."

export DEBIAN_FRONTEND=noninteractive
apt-get update
apt-get install -y wireguard iptables

install -d -m 700 "$WG_DIR" "$WG_DIR/clients"
umask 077
server_private_key=$(wg genkey)
server_public_key=$(printf '%s' "$server_private_key" | wg pubkey)
cat > "$WG_DIR/server.key" <<< "$server_private_key"
chmod 600 "$WG_DIR/server.key"

cat > "$SETTINGS_FILE" <<EOF
VIRTUALPN_ENDPOINT='$endpoint'
VIRTUALPN_PORT=$port
VIRTUALPN_DNS='$dns'
EOF
chmod 600 "$SETTINGS_FILE"

cat > "$CONFIG_FILE" <<EOF
[Interface]
Address = $SERVER_ADDRESS
ListenPort = $port
PrivateKey = $server_private_key
SaveConfig = false
PostUp = iptables -A FORWARD -i wg0 -j ACCEPT; iptables -A FORWARD -o wg0 -j ACCEPT; iptables -t nat -A POSTROUTING -o $wan_interface -j MASQUERADE
PostDown = iptables -D FORWARD -i wg0 -j ACCEPT; iptables -D FORWARD -o wg0 -j ACCEPT; iptables -t nat -D POSTROUTING -o $wan_interface -j MASQUERADE
EOF
chmod 600 "$CONFIG_FILE"

cat > /etc/sysctl.d/99-virtualpn.conf <<'EOF'
net.ipv4.ip_forward=1
EOF
sysctl --system >/dev/null

if command -v ufw >/dev/null && ufw status 2>/dev/null | grep -q '^Status: active'; then
    ufw allow "$port/udp" comment "virtualPN WireGuard"
    ufw route allow in on wg0 out on "$wan_interface" from "$NETWORK" to any
fi

systemctl enable --now wg-quick@wg0

printf 'virtualPN is running.\n'
printf 'Server public key: %s\n' "$server_public_key"
printf 'Listen port: %s/udp\n' "$port"
printf 'Tunnel network: %s (IPv4 only)\n' "$NETWORK"
printf 'Allow UDP port %s in your VPS/cloud firewall if it is managed separately.\n' "$port"
printf 'Add a client with: sudo ./add-client.sh NAME\n'
