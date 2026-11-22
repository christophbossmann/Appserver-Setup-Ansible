# roles/sysbox

[Sysbox CE](https://github.com/nestybox/sysbox) — a container runtime (`sysbox-runc`) that lets a
container run its own Docker **without** being privileged and without the host's Docker socket:
the container gets a user namespace, root inside is an unprivileged user on the host. Coder
recommends it for Docker in workspaces; used by the template `docker-compose-dev`.

Host-gated: `sysbox_enabled: true` in host_vars. Not officially supported on Ubuntu 26.04 /
Docker 29 yet (status 2026-11) — tried on DEV first.

| Step | What |
|---|---|
| daemon.json | written by this role (no other role manages it): Docker's default `bip` + `default-address-pools` set explicitly, so the Sysbox installer does not restart Docker or move `docker0`; then the `sysbox-runc` runtime. The first time Docker restarts once (all containers restart). |
| package | `sysbox-ce` in a fixed version, download checksum-verified, `jq` for its installer |
| storage | `/var/lib/sysbox` and the workspaces' inner Docker folders (`<data_root_dev>/coder-docker`) are subvolumes **without snapshots** (`data_domains`: `sysbox`, `coder_docker`) |
| AppArmor | Ubuntu 26.04 confines `fusermount3` to mounts below `$HOME`, `/mnt`, `/tmp`, …; sysbox-fs needs `/var/lib/sysboxfs` → `/etc/apparmor.d/local/fusermount3` allows exactly that (without it: `failed to pre-register with sysbox-fs`) |
| check | `docker info` must list the runtime |

If Sysbox containers fail to start on a newer Docker, `sysbox_docker_extra_config` takes extra
daemon.json keys (e.g. `{ "features": { "cdi": false } }`, reported for Docker 29.2+).

Isolation: strong towards the host; in the CE edition all Sysbox containers share one ID
range, so the separation *between* workspaces is weaker (irrelevant with a single user).
