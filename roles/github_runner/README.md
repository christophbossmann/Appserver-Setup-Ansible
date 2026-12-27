# roles/github_runner

Self-hosted GitHub Actions runner(s) for deployments started from GitHub (also from a phone),
without an Ansible run per deployment. Off unless `github_runners` is set — in the host_vars
of the ONE host that deploys (a second host with the same labels would get the same jobs).

```
GitHub: build job (GitHub's machines) → artifact
        deploy job (this runner, no repository code) → archive into the inbox, waits
Host:   container gh-runner-<name>  ── writes /deploy/inbox/<kind>/<name>__<unique>.tar.gz
        github-deploy-<name>.path   ── starts /usr/local/sbin/github-deploy <name> (root)
                                        checks, installs, writes /deploy/outbox/<kind>/….json
```

## The runner container

- Official image (`github_runner_image`, pinned, self-update off — GitHub stops sending jobs
  to runners ~30 days behind the latest release: keep it current).
- No Docker socket, user 1001, all capabilities dropped, `no-new-privileges`, read-only
  filesystem; work, logs and temp are tmpfs (nothing of a job stays).
- Own network `gh-runner` (`br-gh-runner`, `github_runner_subnet`). `roles/hardening`
  (`hardening_docker_bridge_isolate`, set in `group_vars/all/github_runner.yml`) drops its
  traffic to private ranges, the tailnet and link-local (DOCKER-USER) and denies everything it
  sends to the host itself (UFW) — it reaches the internet only. Run `hardening` before or
  with this role.
- Mounts, nothing else: its registration files (`<dir>/<name>/config`, read-only), per kind
  `inbox/<kind>` (write) and `outbox/<kind>` (read). Jobs see `$DEPLOY_INBOX`,
  `$DEPLOY_OUTBOX`.

## Registration (first setup only)

Create a token in GitHub — organisation (or repository) → Settings → Actions → Runners → New
runner; valid one hour — and run the role with `-e github_runner_token=<token>`. `config.sh`
runs in a one-off container; its files go to `<dir>/<name>/config` (uid 1001, 0700). Later
runs see `.runner` there and skip it; without it and without a token the role stops with
this hint. To register again: delete the runner in GitHub, remove the config folder, run
with a new token. Organisation runners join the runner group `group` (default `Default`):
limit it to the repositories that may deploy, "Allow public repositories" off.

The config folder is saved with every restore set on the Storage Box (`roles/storagebox_backup`,
`github-runner.tar`, encrypted target only) and put back on a rebuild by
`restore_apps=github_runner:RESTORE` (`roles/box_restore`): the rebuilt server is the same
runner and needs no token. Exception: GitHub removes a runner that was offline for more than
14 days — then the container's log shows the refusal; remove the config folder and register
with a new token.

## Hand-over contract

1. The job writes `$DEPLOY_INBOX/<kind>/<name>__<unique>.tar.gz.part`, then renames it to
   `….tar.gz` (the path unit reacts to `*.tar.gz` only). `<unique>`: e.g.
   `${GITHUB_RUN_ID}-${GITHUB_RUN_ATTEMPT}`.
2. The script moves it into `spool/<kind>` (root only — the job cannot change it any more),
   checks and installs it, one at a time (`flock`).
3. It writes `$DEPLOY_OUTBOX/<kind>/<name>__<unique>.json`:
   `{"status": "ok" | "failed" | "rolled_back", "kind", "app", "version", "message"}`.
   The job waits for it and fails unless `ok`. Log: `journalctl -u 'github-deploy-*'`.

`<name>` must be in `github_deploy_allow.<kind>` — one shared allowlist for all runners.

## Kind `nextcloud_app`

`<name>` = the app id. Refused (nothing changes): app not in the allowlist; archive over
`github_deploy_max_archive_mb` / unpacked over `github_deploy_max_unpacked_mb`; anything but
plain files and folders (links, devices); absolute paths, `..`, anything outside `<app>/`;
`<app>/appinfo/info.xml` missing or its `<id>` ≠ app id.

Then: unpack next to the live app in `custom_apps`, owner `33:33`, swap (live → `.<app>.old`,
exactly one previous version), `occ upgrade`, `occ app:enable`, check `app:list` (enabled, in
the version of `info.xml`). If that fails: the failed version → `.<app>.failed`, the previous
one back and enabled → `rolled_back` (database steps the failed version already ran are not
undone); without a previous version → `failed`, app disabled. `custom_apps` is in the
Nextcloud backup (`backup.yml`).

## Rules for workflows using the runner

- Started only by a person (`workflow_dispatch`) or from protected tags — never
  `pull_request`.
- The deploy job runs no repository code: no checkout, only `actions/download-artifact`
  (pinned by commit) and the hand-over. Build and test on GitHub's machines.

## Tests

`roles/github_runner/files/github-deploy <runner> <config.json>` runs against any config
(the second argument is for tests only). Negative tests to repeat after changing the script:
not-allowed app, symlink / hardlink / `..` / absolute path in the archive, wrong `<id>`, an
inbox entry that is a symlink, garbage, broken update (→ `rolled_back`), broken first install
(→ `failed`, nothing left).
