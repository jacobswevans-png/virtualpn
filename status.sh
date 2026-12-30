#!/usr/bin/env bash
set -euo pipefail

[[ $EUID -eq 0 ]] || { printf 'Run this script as root.\n' >&2; exit 1; }
systemctl --no-pager --full status wg-quick@wg0
printf '\n'
wg show wg0
