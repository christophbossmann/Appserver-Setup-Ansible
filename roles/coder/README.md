# roles/coder

Deploys [Coder](https://coder.com) (OSS edition) from `stacks/coder/` and manages what a plain
compose stack can't. Settings: `group_vars/all/coder.yml` (example in the public repo).

| Step | What |
|---|---|
| prep | host docker gid for the server container (socket access), workspace folders owned by uid 1000 |
| stack | `compose_stack` with `stack: coder` — server + its own postgres (`coder-postgres`) |
| bootstrap | first run: admin user (`admin`, password `vault_coder_admin_password`) + a 10-year token for the coder CLI **inside the container** (`coder tokens create --name ansible-<timestamp>`, the session file *is* the token); then `CODER_DISABLE_PASSWORD_AUTH=true` (OIDC only, switch: `coder_enable_password_auth`, default false). A CLI that lost its login is recovered by the role itself: password login on for one API login of `admin` (the server restarts twice, workspaces keep running), fresh token minted, password login off again |
| owners | `coder_owners` created as OIDC accounts + role owner (Authentik group/role sync is Premium) |
| templates | `stacks/coder/templates/<name>/` pushed when its files or variables changed: `docker-dev` (workspace container + optional postgres sidecar), `docker-compose-dev` (Docker inside via Sysbox, for projects run with `docker compose`; needs `sysbox_enabled`) |
| cleanup | daily timer removes folders of deleted workspaces after `coder_deleted_keep_days` |

## Access

- `coder.<internal_host>` — dashboard, IDE, `coder ssh` tunnel. Tailnet only, login with Authentik
  (app `coder`; who may log in = its `access_groups`, e.g. `coder-users`).
- `*.coder-envs.<global_host>` — apps in workspaces, public behind Authentik forward-auth
  (domain-level provider `coder-envs`). Set per port in ONE place, the template parameter
  "App shares" (`3000=public, 8080=public-sso, 5000=private-sso, 5173=private`):

  | Level | Host prefix | In front | Coder share | Who |
  |---|---|---|---|---|
  | public | `pub-` | nothing | `public` | anyone, no login |
  | public-sso | `pubsso-` | Authentik forward-auth | `public` | Authentik users with access to `coder-envs`, from anywhere |
  | private-sso | `prisso-` | Authentik + Coder login | `authenticated` | every Coder user (Coder's login runs over the tailnet-only dashboard) |
  | private | `pri-` | Authentik + Coder login | `owner` | only the workspace owner (same) |

  Quick demos: Authentik/Coder do the login (public-sso, private-sso, private). Longer-lived
  projects whose app logs in against Authentik ITSELF: share the port `public` and declare the
  project in `coder_oidc_apps` (name, owner, workspace, port, access_groups) → Authentik app
  `coder-<name>`, public client (PKCE) or `confidential: true` (secret
  `vault_authentik_oauth_coder_<name>_secret`), redirect URIs on its `pub-` host; issuer
  `$OIDC_ISSUER_BASE` + `coder-<name>/` in the workspace.

  Coder's own "Open ports" sharing still exists next to it (instant, no restart; its hosts have no
  prefix, so Authentik is always in front).

- Laptop: VS Code Desktop via `coder config-ssh` (or the Coder extension), or VS Code in the
  browser (code-server app) — also on an iPad. Phone: the Claude app (Remote Control).

## Workspace network

Workspaces share one Docker network (`coder_workspace_network`) but must not reach each other —
one workspace runs untrusted code, another an AI agent. The role creates the network with
inter-container traffic off (`com.docker.network.bridge.enable_icc=false`), a fixed bridge name
and a fixed subnet; `roles/hardening` (`hardening_docker_bridge_allow`, set in
`group_vars/all/coder.yml`) lets through only:

- every workspace <-> the coder server (fixed address `coder_server_ip`: agents, DERP, apps)
- the service workspace (`coder_pgadmin_ip`, its pgAdmin) -> port 5432 of the workspaces

Workspaces get their addresses from `coder_workspace_ip_range`; fixed ones lie outside it.
Docker applies these settings only when the network is created. An existing network without
them makes the role stop with a hint; `-e coder_ws_recreate=true` replaces it: running
workspaces are stopped (homes and data stay), coder and the network are recreated, the
workspaces started again. Run `hardening` before (or with) `coder`, otherwise the agents can't
reach the server on the new network.

## Git access (external auth, selected repositories only)

`coder_external_auth` lists the git providers of the server. For GitHub use a **GitHub App** (not
an OAuth App, not the Coder SSH key in the GitHub account — both reach ALL repositories): its
tokens reach only the repositories the app is installed on, and only as far as the user may.
Coder's own default GitHub provider is always off.

Create the app once on GitHub (*Settings → Developer settings → GitHub Apps → New*; it lives
on GitHub, a rebuilt server needs nothing but the values below):

- **Homepage URL:** the Coder URL. **Callback URL:** `<coder URL>/external-auth/<id>/callback`
  (`<id>` = the entry's `id`, e.g. `github`). "Expire user authorization tokens" on (Coder
  refreshes them); "Request user authorization during installation" and device flow off.
- **Webhook:** off (uncheck *Active*).
- **Repository permissions:** *Contents: Read and write* (*Metadata: Read* comes with it).
  Optional: *Workflows: Read and write* — only to push changes to `.github/workflows/`.
- **Where can it be installed:** *Only on this account*; *Any account* lets other users
  install it on their own repositories (one app serves every Coder user).
- Generate a **client secret** → vault (`vault_coder_github_app_client_secret`); the client ID
  goes into `coder_external_auth` as is.
- **Install App** → *Only select repositories*. Adding or removing repositories later happens
  there (*Installed GitHub Apps → Configure*), nothing changes in Coder.

Every user then logs in once (*Account → External Authentication*). Git in the workspaces gets
the token through `GIT_ASKPASS`, which the agent sets in every workspace (repositories over
`https://`) — the templates need nothing for it, and nothing lands in the home. Without the
login, git on a private repository prints the login link. The tokens are stored in coder's
database — `coder_external_token_keys` encrypts them, but that is a Coder Premium feature (off).

## Service workspace (shared applications)

Template `service-workspace`, workspace `coder_services_workspace` of `coder_services_owner` —
the role creates it when missing (and removes renamed templates listed in
`coder_templates_absent`). An agent container plus one container per application on a network
of their own; the app buttons are shared `authenticated` (every Coder user). It runs all the
time (`coder_services_idle_minutes: 0`): a stopped workspace can only be started by its owner
or an admin, the other users would find a dead app.

- **pgAdmin** (first application): desktop mode (no login of its own), saving passwords off. The
  docker-compose-dev workspaces list themselves: while one runs, its template writes
  `<coder_services_dir>/pgadmin/servers.d/<owner>--<workspace>.json` (host, database, user — no
  password), a loader in the pgAdmin container loads the folder on every change. Connecting
  needs the workspace's database password (its parameter). Only the service workspace
  (`coder_pgadmin_ip`; its apps share the agent's network namespace) may reach port 5432.
- **Logs & metrics** (`coder_observability_enabled`): Loki + Prometheus + Grafana, kept
  `coder_observability_retention` (7 days) on the cache volume (no snapshots). Grafana is the
  shared "Logs & metrics" button (anonymous editor — Coder decides who gets there). In every
  docker-compose-dev workspace a collector (Grafana Alloy, parameter "Central logs & metrics",
  on by default) sends only LABELLED compose services: `logs.central: "true"` (stdout/stderr),
  `metrics.central: "<port>"` (+ `metrics.path`) for a Prometheus endpoint; labels `owner`,
  `workspace`, `project`, `service`, `container`. The workspaces reach the service workspace
  only on `coder_observability_port`, where a filter (nginx) accepts nothing but Loki push and
  Prometheus remote write — reading the data is only possible through Grafana. The firewall
  rule for that port comes from `hardening_docker_bridge_allow` (run `hardening` with `coder`).

## DNS + certificate (once per host)

- `_acme-challenge.coder-envs.<global_host>  CNAME  <subdomain>.<acme_dns_domain>.` — the account is
  declared in `acme_dns_accounts` (registration is off on the self-hosted acme-dns).
- `*.coder-envs.<global_host>  CNAME  <same target as *.<global_host>>` — needed because the record
  above turns `coder-envs.<global_host>` into an existing name, below which the `*.<global_host>`
  wildcard no longer answers.
- App URLs: `<app>--<agent>--<workspace>--<user>.coder-envs.<global_host>` (agent = `main`).

## Claude Code in a workspace

The template installs Claude Code into the home. First time per workspace: open the **Claude**
app (or run `claude` in a terminal), log in with the claude.ai subscription, answer the trust and
"Enable Remote Control?" questions. From then on every start opens it in tmux with Remote Control
(`claude --continue --rc <workspace>`); the Claude app on the phone shows the same conversation.

## What the templates set up in every workspace

- **Folders by workspace ID** (`<homes>/<user>/<workspace-id>`, likewise the database and Docker
  folders) — renaming a workspace keeps its data. Name-based folders of older template versions
  are moved over once on the next update.
- **`~/.claude/coder-workspace.md`**, rewritten on every start and imported by
  `~/.claude/CLAUDE.md` (own notes there stay): what Claude needs to know about the workspace —
  project folder, autostart, URLs and share levels, database, Docker/Compose and where data must
  live (compose: bind mounts below `./.data/` — in the home, with snapshots; named volumes only
  for caches, they live in the workspace's Docker without snapshots).
- **Form (docker-compose-dev)**: *Database* `postgres` (default — user and password fields,
  `$PGUSER`/`$PGPASSWORD`, pgAdmin entry, `pg-sync-user`) or `none` (all of that left out);
  *Environment variables* — one `KEY=value` per line, set in every shell and for
  `docker compose`; the template's own variables win; visible to Coder admins, so no real
  secrets.
- **Starter project (docker-compose-dev)**: *Starter: backend* (FastAPI / Node / Spring Boot
  with Maven) and *Starter: frontend* (plain JS / React + Vite) write a hello-world project —
  `compose.yaml` (with the chosen database, `logs.central` labels), `backend/`
  (`GET /api/hello`, `/api/db`), `frontend/` (nginx on port 3000, forwards `/api/`), with a
  database `db/` (Liquibase — the standard migration tool: formatted-SQL changesets, a
  `migrate` service runs before the backend), `.coder/autostart.sh`, `README.md`; multi-stage
  Dockerfiles where there is a build step (React, Spring) —
  on a start into a project folder that is EMPTY (only `.git`, README, LICENSE, `.gitignore`
  allowed). Never over an existing file, never committed. Files: `starter/` next to the
  template's `main.tf`.
- **Autostart**: `<project>/.coder/autostart.sh` (fallback `~/.autostart.sh`) runs on every start,
  in the compose template after Docker is up — e.g. `docker compose up -d --build`. Log:
  `~/.local/state/autostart.log`. Claude may edit it like any project file.

## Break-glass

- CLI in the container lost its login (server home gone, DB kept): nothing to do, the role logs
  it in again with the bootstrap admin's password — Coder refuses password login for everyone
  (owners too) while it is off, so the role redeploys the stack with it on, logs in over
  `/api/v2/users/login`, mints a fresh 10-year token and redeploys with it off (two server
  restarts of ~30 s, workspaces keep running). Only if that fails too (password changed): create
  a token as an owner in the UI (Account → Tokens, a
  short lifetime is enough), `docker exec -it coder coder login http://localhost:7080 --token <t>
  --use-token-as-session` (without the flag the CLI only mints a short-lived session from the
  token), then `docker exec coder rm -f /home/coder/.config/coderv2/ansible-token` so the next run
  mints a fresh 10-year token and logs in with it.
- No owner can log in (Authentik down, OIDC broken): run the role with
  `-e coder_enable_password_auth=true`, log in as `admin` with `vault_coder_admin_password`, fix,
  run the role again without it (password login off again).
