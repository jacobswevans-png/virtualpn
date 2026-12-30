# virtualPN

virtualPN provisions a self-hosted WireGuard VPN on a Debian or Ubuntu server and provides scripts to add, revoke, and inspect clients.

## Requirements

- A Debian or Ubuntu Linux VPS with a public IPv4 address or DNS name.
- Root access, `systemd`, and an outbound IPv4 route.
- Permission to open a UDP port in the VPS provider's firewall/security group.
- An administrator workstation with SSH access to the server.

The setup script installs WireGuard and iptables, enables IPv4 forwarding, configures NAT, and starts the `wg-quick@wg0` service. If UFW is active, it adds the required UDP and forwarding rules. It does not configure other firewall products.

## Install the server

Copy this repository to the server, then run:

```sh
sudo ./setup.sh vpn.example.com
```

You can optionally pass the listen port and DNS resolver:

```sh
sudo ./setup.sh vpn.example.com 51820 1.1.1.1
```

The script defaults to UDP port `51820` and resolver `1.1.1.1`. Allow the selected UDP port in your provider's firewall. The server uses the fixed tunnel subnet `10.66.0.0/24`. If that conflicts with networks your clients need to reach, change the subnet constants in `setup.sh` and `add-client.sh` to the same unused private range before installing the server.

## Manage clients

Run these commands on the server:

```sh
sudo ./add-client.sh laptop
sudo ./status.sh
sudo ./remove-client.sh laptop
```

Each client receives a unique address and its own WireGuard key pair. The generated client profile is stored at `/etc/wireguard/clients/NAME.conf` and includes its private key. Transfer it only over a trusted, encrypted channel, store it securely on the device, and never commit or share it publicly. Revoking a client removes its peer from the running interface and saved configuration.

Import the profile into the WireGuard app for the device. Client profiles route all IPv4 traffic through the VPN. This project currently does not tunnel IPv6; IPv6 traffic may bypass the VPN, so disable IPv6 on a client or use an IPv6-capable VPN before relying on it for IPv6 privacy.

## Server files and troubleshooting

- `/etc/wireguard/wg0.conf` — server configuration (root-only).
- `/etc/wireguard/server.key` — server private key (root-only).
- `/etc/wireguard/clients/` — client profiles and public keys (root-only).
- `/etc/virtualpn.conf` — endpoint and client DNS settings (root-only).

Check `sudo ./status.sh` and `sudo journalctl -u wg-quick@wg0` if the tunnel does not start. Verify the provider firewall permits the configured UDP port and that the server has outbound IPv4 connectivity.

This project configures a VPN endpoint you control; it does not provide VPN hosting, accounts, a client GUI, or anonymity guarantees.