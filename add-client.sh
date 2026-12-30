#!/usr/bin/env bash
set -euo pipefail

WG_DIR=/etc/wireguard
CONFIG_FILE="$WG_DIR/wg0.conf"
SETTINGS_FILE=/etc/virtualpn.conf
CLIENT_DIR="$WG_DIR/clients"
NETWORK_PREFIX=10.66.0
LOCK_FILE=/run/lock/virtualpn.lock

die() {
    printf 'Error: %s\n' "$*" >&2
    exit 1
}

[[ $EUID -eq 0 ]] || die "Run this script as root."
[[ $# -eq 1 ]] || die "Usage: sudo ./add-client.sh CLIENT_NAME"
name=$1
[[ $name =~ ^[A-Za-z0-9][A-Za-z0-9_-]{0,31}$ ]] || die "Client name must be 1-32 letters, numbers, underscores, or hyphens."
[[ -f $CONFIG_FILE && -f $SETTINGS_FILE ]] || die "virtualPN is not installed; run setup.sh first."
command -v wg >/dev/null && command -v flock >/dev/null || die "wireguard-tools and flock are required."
source "$SETTINGS_FILE"

exec 9>"$LOCK_FILE"
flock -x 9
[[ ! -e $CLIENT_DIR/$name.conf && ! -e $CLIENT_DIR/$name.key && ! -e $CLIENT_DIR/$name.pub ]] ||
    die "A client named '$name' already exists."

used_ips=$(grep -Eo 'AllowedIPs = 10\.66\.0\.[0-9]+/32' "$CONFIG_FILE" | grep -Eo '[0-9]+/32' | cut -d/ -f1 || true)
client_octet=
for candidate in $(seq 2 254); do
    if ! grep -qx "$candidate" <<< "$used_ips"; then
        client_octet=$candidate
        break
    fi
done
[[ -n $client_octet ]] || die "No client addresses remain in $NETWORK_PREFIX.0/24."
client_ip="$NETWORK_PREFIX.$client_octet"

umask 077
private_key=$(wg genkey)
public_key=$(printf '%s' "$private_key" | wg pubkey)
client_tmp=$(mktemp "$CLIENT_DIR/.client.XXXXXX")
config_tmp=$(mktemp "$WG_DIR/.wg0.XXXXXX")
public_tmp=$(mktemp "$CLIENT_DIR/.public.XXXXXX")
cleanup() {
    rm -f -- "$client_tmp" "$config_tmp" "$public_tmp"
}
trap cleanup EXIT

cat > "$client_tmp" <<EOF
[Interface]
PrivateKey = $private_key
Address = $client_ip/32
DNS = $VIRTUALPN_DNS

[Peer]
PublicKey = $(cat "$WG_DIR/server.key" | wg pubkey)
Endpoint = $VIRTUALPN_ENDPOINT:$VIRTUALPN_PORT
AllowedIPs = 0.0.0.0/0
PersistentKeepalive = 25
EOF

cat "$CONFIG_FILE" > "$config_tmp"
cat >> "$config_tmp" <<EOF

[Peer]
PublicKey = $public_key
AllowedIPs = $client_ip/32
EOF
printf '%s\n' "$public_key" > "$public_tmp"
if ! install -m 600 "$client_tmp" "$CLIENT_DIR/$name.conf"; then
    die "Could not save the client configuration."
fi
if ! install -m 600 "$public_tmp" "$CLIENT_DIR/$name.pub"; then
    rm -f -- "$CLIENT_DIR/$name.conf"
    die "Could not save the client's public key."
fi

if ! wg set wg0 peer "$public_key" allowed-ips "$client_ip/32"; then
    rm -f -- "$CLIENT_DIR/$name.conf" "$CLIENT_DIR/$name.pub"
    die "Could not add the client to the running WireGuard interface."
fi
chmod 600 "$config_tmp"
if ! mv -f -- "$config_tmp" "$CONFIG_FILE"; then
    wg set wg0 peer "$public_key" remove
    rm -f -- "$CLIENT_DIR/$name.conf" "$CLIENT_DIR/$name.pub"
    die "Could not update the server configuration; the live peer was rolled back."
fi
printf 'Added client %s (%s).\n' "$name" "$client_ip"
printf 'Client configuration: %s\n' "$CLIENT_DIR/$name.conf"
printf 'Retrieve it securely over SSH; it contains the client private key.\n'
