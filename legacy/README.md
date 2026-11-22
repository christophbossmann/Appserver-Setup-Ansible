# legacy/ — retired modules, kept for their ideas

Nothing in here is deployed. Ansible does not see it: `roles_path` is `./roles`, the
caddy route discovery only scans `roles/` and `stacks/`, and no playbook references it.
The code is kept as it was when it was retired, not maintained.

| Module | What it was | Retired |
|---|---|---|
| `roles/claude_playground/` | Sandboxed Claude Code runtime (`claude-ctl`, Remote Control) that deployed apps into N environments (pg1–pg5, public routes behind Authentik) | 2026-11, replaced by Coder workspaces (stacks/coder, roles/coder) |
| `playbooks/server-playground.yml` | Subset playbook for the playground | 2026-11 |
| `group_vars/all/*.yml.example`, `examples/` | Their configuration examples | 2026-11 |

Removed outright (not kept here): the self-hosted **Supabase** stack (`stacks/supabase`,
`roles/supabase_bootstrap`). The playground's Supabase scaffold still refers to it;
`git log --diff-filter=D -- stacks/supabase` finds the commit to restore it from.

## Ideas worth picking up again

- **Rootless Docker behind a root broker** (`claude_playground/files/playground-ctl/`):
  the AI runtime never gets `/var/run/docker.sock`. A dedicated `playground` user runs
  its own rootless Docker daemon; a small root-owned broker (`playgroundctl`) listens on
  a unix socket (`root:playgroundctl 0660`) and only forwards allowed actions — full
  control over the rootless daemon, read-only views of the host daemon. Policy lives in
  `playground_ctl/policy.py`; `preflight.py` refuses to start on a misconfigured host.
  Useful wherever an agent should run containers without being root-equivalent.
- **Per-environment deploy targets** with their own loopback port, workspace subdir and
  Caddy route, all derived from one list (`playground_environments`).
- **WebDAV over the workspace** (rclone + Authentik LDAP) to inspect what the agent wrote.
- **Browser testing by the agent** (stacks/playwright_mcp — still an optional stack — plus
  noVNC to watch it), with an Authentik service account (`playwright-bot`, removed) to get
  through forward-auth.

## Bringing one back

1. Move it back: `git mv legacy/roles/claude_playground roles/`. Its browser comes from
   `stacks/playwright_mcp` (re-add the `playground-mcp` network the AI runtime joined).
2. Re-add its line to `playbooks/server-all.yml` (see the playbook in `legacy/playbooks/`
   for the roles it needs) and its routes to `caddy_services` in host_vars.
3. Configuration: the private repo keeps the old values under `legacy/group_vars/all/`;
   move them back to `group_vars/all/`. Authentik objects were removed via the
   `authentik_*_absent` lists — take the names out of those lists again.
4. Secrets: the vault entries (`vault_playground_*`, `vault_basicauth_playground`,
   `vault_basicauth_playwright`, `vault_authentik_playwright_password`) may still be in the
   vault; otherwise generate new ones.
5. Expect drift: roles it depends on (caddy, authentik, compose_stack) kept evolving.
