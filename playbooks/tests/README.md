# playbooks/tests/ — TEST & VERIFICATION playbooks (NOT deployed)

Everything in this directory is a **test / verification** playbook. These are the
opposite of a deploy:

- They are **never** included or run by the productive playbook (`playbooks/server-all.yml`).
- They are **non-destructive**: they only read state (and restore into throwaway
  scratch resources that they clean up again). Live databases and files are never
  touched.
- Run them **on demand** to gain confidence, or wire them into cron/CI — they exit
  non-zero on failure.

This is the marker that keeps them from being confused with the productive roles in
`roles/` (which ARE rolled out). Nothing here belongs in `roles/`, and no role in
`roles/` is a test.

| Playbook | What it proves | Destructive? |
|----------|----------------|--------------|
| `test-backup-restore.yml` | The local pull backups (`./backups/<host>/<app>/`) actually restore: each app's DB dump is restored into a throwaway `verify_restore_<app>` DB, checked, then dropped; the file/photo backup is checked for content. | No |
| `dr-canary.yml` | The DR drill end to end: `-e canary=seed` plants a small known data set in every app the host runs (Immich album with labelled test images + video (shared with every other user present), Nextcloud user with files / share link / event / contact, Authentik user + group, Headscale user + pre-auth key, the SSH host key fingerprints) and records it on the controller (`~/.ansible/dr-canary/<host>.json`, mode 0600). After backup → reinstall → `server-all.yml` with `restore_apps`, `-e canary=verify` looks every item up again through the apps' APIs and compares (bytes, checksums, flags, logins with password and app password). Exit non-zero on any difference. `-e canary=cleanup` removes the set again (by naming convention, also after a seed that stopped halfway). | seed adds ordinary data; verify reads only; cleanup deletes only the canary items |
| `test-snapshot-rollback.yml` | The btrfs snapshot→rollback cycle works: on a throwaway `/var/tmp` scratch subvolume it snapshots, writes a file, rolls back (delete + re-create from the ro snapshot), and asserts the pre-snapshot file survived while the post-snapshot file is gone. No reboot, root `@`/snapper history untouched. Does NOT test the production root-rollback path (`btrfs-rollback_LEGACY.sh`, which needs a reboot). | No |

## vs. the operational playbooks (in `playbooks/`, NOT here)

Those DO act on live data and are run deliberately when you actually need them:

- `backup-pull.yml` — pull a real local backup to the controller.
- `nextcloud-restore-local.yml` / `nextcloud-restore.yml` — a real (destructive) restore.
- `backup-setup.yml` — one-time cloud (rclone) setup.

Run a test:

```bash
# DR drill on a host (e.g. DEV in the prod_setup profile): plant, rebuild, check
ansible-playbook playbooks/tests/dr-canary.yml --limit <host> -e canary=seed
#   ... storagebox-backup dumps --force; reinstall the OS;
#   ssh-keygen -R <host/IP> (the fresh install has a new SSH host key; plain ssh and the
#   bootstrap script honour known_hosts, ansible.cfg does not); ./ansible-bootstrap.sh;
#   server-all.yml -e restore_apps=all:RESTORE -e restore_confirm=YES   (every app the host has)
#   ssh-keygen -R <host/IP> again: the old host key is back, the next ssh shows the known fingerprint
ansible-playbook playbooks/tests/dr-canary.yml --limit <host> -e canary=verify
ansible-playbook playbooks/tests/dr-canary.yml --limit <host> -e canary=cleanup   # afterwards
ansible-playbook playbooks/tests/test-backup-restore.yml --limit <host>
ansible-playbook playbooks/tests/test-backup-restore.yml --limit <host> -e verify_only=immich
```
