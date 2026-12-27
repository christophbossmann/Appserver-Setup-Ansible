# Headscale (self-hosted Tailscale control server)

`compose_stack` with one container. TLS is terminated by the host Caddy (`headscale.<host>`),
headscale itself listens on the loopback port `headscale_port`. State: `/opt/headscale/data`
(sqlite: nodes, users, keys, policy; `noise_private.key`: the server's identity towards the
clients) — saved with every restore set on the Storage Box together with this node's
`tailscaled.state` (`roles/storagebox_backup`), put back on a rebuild by
`restore_apps=headscale:RESTORE` (`roles/box_restore`) so that no device has to log in again.
The `.int` names of the tailnet come from a records FILE
(`roles/headscale_int_dns`, `dns.extra_records_path`), users / pre-auth keys / the policy from
`roles/headscale_bootstrap`, the host's own client from `roles/tailscale_enrol`.

## Upgrades: the control server first, the clients after

The clients update on their own (Play Store, Windows auto-update); headscale only when we do
it. A new Tailscale release may need a newer headscale — the other way round is never a
problem. So headscale must not lag behind its releases:

- The alert **"Service lagging behind its releases"** (roles/monitoring,
  `monitoring_alert_lag_images`) fires when a newer same-major version has been available for
  `monitoring_alert_lag_days` (7) days.
- Upgrade on the **upgrade page** (`upgrade.<internal host>`, roles/local_upgrade) or from the
  laptop with `playbooks/stack-upgrade.yml -e upgrade_service=headscale -e upgrade_version=vX.Y.Z`
  (sqlite copied aside, automatic rollback). Headscale is gone for a few seconds; existing
  tunnels keep working, only logins and Headplane stall briefly.
- The image tag carries a `v` (`ghcr.io/juanfont/headscale:v0.29.8`).

## Troubleshooting: "Connected", but nothing goes through

Seen on 2026-12-07 with Tailscale **1.106** (Android) and headscale **0.29.4**: the app shows
"Connected", the node is online in Headplane, `tailscale ping <node>` answers (that is only the
disco layer, it says nothing about the tunnel) — but ICMP / TCP / `tailscale ping --tsmp` time
out, the peer shows `rx 0`, `LastHandshake 0001-01-01`, and tcpdump on the outer interface shows
the client sending 1376-byte handshakes every few seconds that the server never answers.

Cause: headscale < 0.29.8 sent every peer with the RECEIVER's capability version; Tailscale
1.106 uses it to pick per-peer features (hybrid post-quantum WireGuard handshake) and ends up
speaking a handshake the older peer does not understand. Fixed in headscale 0.29.8.

How to tell it apart from DNS / firewall / key problems:

1. `tailscale status --json` on the server: the peer has `InEngine: true`, `Online: true` but
   `RxBytes: 0` and a zero `LastHandshake` → the tunnel was never built. A firewall would at
   least show a handshake attempt arriving on `udp/41641` (`tcpdump -ni ens3 udp port 41641`).
2. `sudo tailscale debug netmap` on the server: `Hostinfo.IPNVersion` of the peer = its client
   version. Compare with the headscale version and its release notes.
3. Re-enrolling the client, deleting the node, reinstalling the app change nothing (verified).
4. If the admin's own devices are already on the too-new client, the VPN-only upgrade page is
   out of reach: upgrade from the laptop over SSH (the command above) — SSH does not depend on
   the tailnet.
