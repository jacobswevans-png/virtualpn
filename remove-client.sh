#!/usr/bin/env bash
set -euo pipefail

WG_DIR=/etc/wireguard
CONFIG_FILE="$WG_DIR/wg0.conf"
CLIENT_DIR="$WG_DIR/clients"
LOCK_FILE=/run/lock/virtualpn.lock

die() {
    printf 'Error: %s\n' "$*" >&2
    exit 1
}

[[ $EUID -eq 0 ]] || die "Run this script as root."
[[ $# -eq 1 ]] || die "Usage: sudo ./remove-client.sh CLIENT_NAME"
name=$1
[[ $name =~ ^[A-Za-z0-9][A-Za-z0-9_-]{0,31}$ ]] || die "Invalid client name."
[[ -f $CONFIG_FILE ]] || die "virtualPN is not installed."
command -v wg >/dev/null && command -v flock >/dev/null || die "wireguard-tools and flock are required."

exec 9>"$LOCK_FILE"
flock -x 9
[[ -f $CLIENT_DIR/$name.pub ]] || die "Client '$name' was not found."
public_key=$(<"$CLIENT_DIR/$name.pub")
grep -qF "PublicKey = $public_key" "$CONFIG_FILE" || die "Client key is missing from the saved server configuration."
config_tmp=$(mktemp "$WG_DIR/.wg0.XXXXXX")
trap 'rm -f -- "$config_tmp"' EXIT

awk -v key="$public_key" '
    function flush() {
        if (!skip) printf "%s", block
        block = ""
        skip = 0
        peer = 0
    }
    /^\[/ {
        flush()
        peer = ($0 == "[Peer]")
    }
    {
        block = block $0 "\n"
        if (peer && $0 == "PublicKey = " key) skip = 1
    }
    END { flush() }
' "$CONFIG_FILE" > "$config_tmp"

wg set wg0 peer "$public_key" remove
chmod 600 "$config_tmp"
if ! mv -f -- "$config_tmp" "$CONFIG_FILE"; then
    client_ip=$(grep -A2 -F "PublicKey = $public_key" "$CONFIG_FILE" | sed -n 's/^AllowedIPs = //p' | head -n 1)
    if [[ -n $client_ip ]]; then
        wg set wg0 peer "$public_key" allowed-ips "$client_ip"
    fi
    die "Could not update the saved server configuration; restart wg-quick@wg0 to restore the saved peers."
fi
rm -f -- "$CLIENT_DIR/$name.conf" "$CLIENT_DIR/$name.key" "$CLIENT_DIR/$name.pub"
printf 'Removed client %s. Its local configuration and key files were deleted.\n' "$name"
