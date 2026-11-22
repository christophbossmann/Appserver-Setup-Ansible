# Coder template "docker-compose-dev": like docker-dev, but with Docker INSIDE the workspace, for
# projects that run frontend, backend and database with `docker compose` (and later move as a
# compose stack to a real host).
#   - the workspace runs under Sysbox (runtime sysbox-runc, roles/sysbox): root inside is an
#     unprivileged user on the host, its Docker sees only the workspace — no host socket, not
#     privileged
#   - its Docker data (/var/lib/docker + /var/lib/containerd: images, containers, volumes) = a
#     host folder on its own subvolume WITHOUT snapshots, kept across stop/start; renamed aside
#     on workspace delete
#   - home (/home/coder) = a host folder on @dev (snapshots), as in docker-dev
#   - no database sidecar: the database comes from the project's compose file
#   - code-server, Claude Code in tmux with Remote Control, "App shares" — as in docker-dev
# Pushed by roles/coder; the variables below come from group_vars (coder.yml).
terraform {
  required_providers {
    coder = {
      source  = "coder/coder"
      version = ">= 2.5"
    }
    docker = {
      source  = "kreuzwerker/docker"
      version = "~> 3.0"
    }
  }
}

variable "agent_url" {
  description = "URL the workspace agents use to reach the coder server (inside Docker)"
  default     = "http://coder:7080"
}
variable "homes_dir" {}
variable "wsdb_dir" {
  description = "Unused here (docker-dev: database sidecar); roles/coder passes the same variables to every template"
  default     = ""
}
variable "docker_dir" {}
variable "data_dir" {
  description = "Host folder for the workspaces' /data (app data of the compose services)"
}
variable "workspace_image" {}
variable "network" {}
variable "oidc_issuer_base" {
  description = "Authentik OIDC base URL; an app declared in coder_oidc_apps uses <base>coder-<name>/"
  default     = ""
}
variable "playwright_mcp_image" {
  description = "Playwright MCP server image (pinned) — registered as an MCP server for Claude"
  default     = "mcr.microsoft.com/playwright/mcp:v0.0.83"
}
variable "apps_domain" {
  description = "Domain of the workspace apps (<app>--main--<workspace>--<user>.<apps_domain>)"
  default     = ""
}
variable "pgadmin_dir" {
  description = "Host folder of the central pgAdmin (template service-workspace); each running workspace puts its database entry into <dir>/servers.d (empty = no pgAdmin)"
  default     = ""
}
variable "pgadmin_ip" {
  description = "Unused here (template service-workspace); roles/coder passes the same variables to every template"
  default     = ""
}
variable "services_owner" {
  description = "Unused here (template service-workspace); roles/coder passes the same variables to every template"
  default     = ""
}
variable "pgadmin_image" {
  description = "Unused here (template service-workspace); roles/coder passes the same variables to every template"
  default     = ""
}

provider "coder" {
  url = var.agent_url
}
provider "docker" {}

data "coder_provisioner" "me" {}
data "coder_workspace" "me" {}
data "coder_workspace_owner" "me" {}

# ---- parameters ------------------------------------------------------------------------------
data "coder_parameter" "repo_url" {
  name         = "repo_url"
  display_name = "Git repository"
  description  = "Cloned into ~/<name> on the first start (empty = none)."
  type         = "string"
  default      = ""
  mutable      = true
  order        = 1
}

# A test environment of a release: set a tag (or branch) — every start checks it out before the
# autostart builds; changing it restarts the workspace. Never over uncommitted changes.
data "coder_parameter" "git_ref" {
  name         = "git_ref"
  display_name = "Git ref"
  description  = "For test environments: branch or tag checked out on every start, e.g. v1.2.0 or main. Empty = leave the checkout alone (development). Skipped while there are uncommitted changes or unpushed commits."
  type         = "string"
  default      = ""
  mutable      = true
  order        = 2
  validation {
    regex = "^$|^[A-Za-z0-9._][A-Za-z0-9._/-]{0,199}$"
    error = "A branch, tag or commit: letters, digits and . _ / - (not starting with - or /)."
  }
}

data "coder_parameter" "data_mode" {
  name         = "data_mode"
  display_name = "Data"
  description  = "The compose services' data ($DATA_DIR = /data, named volumes). Persistent = kept (server snapshots). Fresh = empty on every start (docker compose down -v, /data emptied) — the project's autostart builds it up again. Code and the workspace itself always persist."
  type         = "string"
  default      = "persistent"
  mutable      = true
  order        = 3
  option {
    name  = "Persistent"
    value = "persistent"
  }
  option {
    name  = "Fresh on every start"
    value = "fresh"
  }
}

data "coder_parameter" "app_port" {
  name         = "app_port"
  display_name = "App port"
  description  = "Port of the dev server (or the compose service published on the workspace) -> the \"App\" button (owner only)."
  type         = "number"
  default      = "3000"
  mutable      = true
  order        = 4
}

data "coder_parameter" "app_shares" {
  name         = "app_shares"
  display_name = "App shares"
  description  = <<-EOT
    port=level, comma-separated, e.g. "3000=public, 8080=public-sso, 5000=private-sso, 5173=private".
    Compose services count with the port they publish on the workspace (ports: "3000:3000").
    Levels, from open to closed:
    public = anyone, nothing in front (pub-<port>...) — also for an app that logs in against
    Authentik ITSELF (declare it in coder_oidc_apps, Ansible) · public-sso = Authentik login in
    front, from anywhere (pubsso-<port>...) · private-sso = every Coder user, login via the tailnet
    (prisso-<port>...) · private = only you, via the tailnet (pri-<port>...).
    Changing it restarts the workspace.
  EOT
  type         = "string"
  default      = ""
  mutable      = true
  order        = 5
  validation {
    regex = "^(\\s*[0-9]{2,5}\\s*=\\s*(public|public-sso|private-sso|private)\\s*)?(,\\s*[0-9]{2,5}\\s*=\\s*(public|public-sso|private-sso|private)\\s*)*$"
    error = "Use port=level pairs, e.g. 3000=public, 8080=public-sso (levels: public, public-sso, private-sso, private)."
  }
}

data "coder_parameter" "memory_gb" {
  name         = "memory_gb"
  display_name = "Memory (GB)"
  description  = "For the workspace AND everything its Docker runs (compose services count here)."
  type         = "number"
  default      = "6"
  mutable      = true
  order        = 6
  validation {
    min = 2
    max = 24
  }
}

# The project's postgres: the compose file creates its (super)user with these values ($PGUSER,
# $PGPASSWORD) and publishes it on port 5432 of the workspace; the central pgAdmin lists it
# (without the password — whoever connects needs it) and shows every database in it. Which
# databases exist is the project's business (POSTGRES_DB, init scripts). Postgres takes them
# only when it creates its data folder — so every workspace start syncs them into the running
# database (pg-sync-user below): a changed password is set, a new user is created as superuser.
# Changeable (mutable): an immutable required parameter could never be added to an existing
# workspace.
data "coder_parameter" "db_user" {
  name         = "db_user"
  display_name = "Database user"
  description  = "$PGUSER — the postgres superuser of the compose file. A change creates the new user in the database on the next start (the old one stays)."
  type         = "string"
  default      = "admin"
  mutable      = true
  order        = 7
  validation {
    regex = "^[a-z_][a-z0-9_]{0,62}$"
    error = "Lowercase letters, digits and _ (not starting with a digit)."
  }
}

data "coder_parameter" "db_password" {
  name         = "db_password"
  display_name = "Database password"
  description  = "$PGPASSWORD — own password of this workspace's database; needed to open it in pgAdmin. A change is set in the database on the next start."
  type         = "string"
  mutable      = true
  order        = 8
  # no default = required in the form; the empty alternative only lets the template import
  # (a dry run with empty values) pass
  validation {
    regex = "^$|^[A-Za-z0-9._~!@#%^*+=-]{8,64}$"
    error = "8-64 characters: letters, digits and . _ ~ ! @ # % ^ * + = - (no quotes, spaces or $)."
  }
}

locals {
  owner      = lower(data.coder_workspace_owner.me.name)
  ws         = lower(data.coder_workspace.me.name)
  # folders by workspace ID (never changes, unlike the name); name-based folders of older
  # versions of this template are taken over once (terraform_data.folders)
  home_dir       = "${var.homes_dir}/${local.owner}/${data.coder_workspace.me.id}"
  docker_dir     = "${var.docker_dir}/${local.owner}/${data.coder_workspace.me.id}"
  data_dir       = "${var.data_dir}/${local.owner}/${data.coder_workspace.me.id}"
  data_mode      = data.coder_parameter.data_mode.value
  old_home_dir   = "${var.homes_dir}/${local.owner}/${local.ws}"
  old_docker_dir = "${var.docker_dir}/${local.owner}/${local.ws}"
  repo_url   = trimspace(data.coder_parameter.repo_url.value)
  git_ref    = trimspace(data.coder_parameter.git_ref.value)
  repo_name  = local.repo_url == "" ? "" : trimsuffix(basename(local.repo_url), ".git")
  # a project folder, not the home itself: Claude Code does not remember "trust" for $HOME
  workdir = local.repo_name == "" ? "/home/coder/work" : "/home/coder/${local.repo_name}"
  # workspace-internal port of the "Recordings" file listing (unlikely to clash with an app)
  recordings_port = 19333
  # "3000=public, 8080=public-sso" -> { "3000" = "public", "8080" = "public-sso" }
  app_shares = { for pair in split(",", replace(data.coder_parameter.app_shares.value, " ", "")) :
  split("=", pair)[0] => split("=", pair)[1] if pair != "" }
  share_kinds = {
    public      = { prefix = "pub", share = "public", label = "Public", icon = "/emojis/1f310.png" }
    public-sso  = { prefix = "pubsso", share = "public", label = "Public SSO", icon = "/emojis/1f512.png" }
    private-sso = { prefix = "prisso", share = "authenticated", label = "Private SSO", icon = "/emojis/1f465.png" }
    private     = { prefix = "pri", share = "owner", label = "Private", icon = "/emojis/1f464.png" }
  }
  # entry of this workspace in the central pgAdmin (servers.json format, no password)
  pgadmin_file = "${var.pgadmin_dir}/servers.d/${local.owner}--${local.ws}.json"
  pgadmin_entry = jsonencode({
    Name                 = local.ws
    Group                = local.owner
    Host                 = "coder-${local.owner}-${local.ws}"
    Port                 = 5432
    MaintenanceDB        = "postgres" # always there; pgAdmin lists every database of the server
    Username             = data.coder_parameter.db_user.value
    ConnectionParameters = { sslmode = "prefer", connect_timeout = 10 }
  })
}

# ---- host folders (created/renamed from inside the coder container, same paths as the host) --
# prepare: runs whenever a path changes (triggers_replace) and has NO destroy step, so a
# replacement can never set data aside. It removes EMPTY folders Docker created as root (when a
# bind source was missing — rmdir only ever removes empty folders), takes over name-based
# folders of older template versions, and creates what is missing as the coder user (uid 1000
# = the workspace user).
resource "terraform_data" "prepare" {
  triggers_replace = [local.home_dir, local.docker_dir, local.data_dir, local.old_home_dir, local.old_docker_dir]
  provisioner "local-exec" {
    command = "for p in '${local.old_home_dir}|${local.home_dir}' '${local.old_docker_dir}|${local.docker_dir}'; do o=$${p%%|*}; n=$${p#*|}; [ -d \"$n\" ] && rmdir \"$n\" 2>/dev/null; if [ ! -e \"$n\" ] && [ -d \"$o\" ]; then mv \"$o\" \"$n\"; fi; done; for d in '${local.home_dir}' '${local.docker_dir}' '${local.data_dir}'; do [ -d \"$d\" ] && rmdir \"$d\" 2>/dev/null; mkdir -p \"$d\"; done; mkdir -p '${local.docker_dir}/docker' '${local.docker_dir}/containerd'"
  }
}

# folders: only the destroy step — on workspace DELETE the folders are set aside for a few days
# (roles/coder: coder_deleted_keep_days). Its input follows the paths in place (no replacement).
resource "terraform_data" "folders" {
  input = {
    home   = local.home_dir
    docker = local.docker_dir
    data   = local.data_dir
  }
  provisioner "local-exec" {
    when    = destroy
    command = "s=$(date +%Y%m%d-%H%M%S); for d in '${self.input.home}' '${self.input.docker}' '${self.input.data}'; do if [ -e \"$d\" ]; then mv \"$d\" \"$d.deleted-$s\"; fi; done"
  }
  depends_on = [terraform_data.prepare]
}

# pgAdmin entry: exists while the workspace runs (count = start_count) — written on start,
# removed on stop/delete; the service workspace (pgAdmin) picks changes up within seconds.
resource "terraform_data" "pgadmin_entry" {
  count            = var.pgadmin_dir != "" ? data.coder_workspace.me.start_count : 0
  triggers_replace = [local.pgadmin_file, local.pgadmin_entry]
  input            = { file = local.pgadmin_file }
  provisioner "local-exec" {
    command = "mkdir -p '${var.pgadmin_dir}/servers.d' && echo '${base64encode(local.pgadmin_entry)}' | base64 -d > '${local.pgadmin_file}'"
  }
  provisioner "local-exec" {
    when    = destroy
    command = "rm -f '${self.input.file}'"
  }
}

# ---- agent -----------------------------------------------------------------------------------
resource "coder_agent" "main" {
  arch = data.coder_provisioner.me.arch
  os   = "linux"
  env = {
    GIT_AUTHOR_NAME     = coalesce(data.coder_workspace_owner.me.full_name, data.coder_workspace_owner.me.name)
    GIT_AUTHOR_EMAIL    = data.coder_workspace_owner.me.email
    GIT_COMMITTER_NAME  = coalesce(data.coder_workspace_owner.me.full_name, data.coder_workspace_owner.me.name)
    GIT_COMMITTER_EMAIL = data.coder_workspace_owner.me.email
    # an app declared in coder_oidc_apps logs in against Authentik itself, as its own
    # Authentik app: issuer = $OIDC_ISSUER_BASE + coder-<name>/
    OIDC_ISSUER_BASE = var.oidc_issuer_base
    # app data of the compose services: bind mounts below $DATA_DIR (parameter Data)
    DATA_DIR  = "/data"
    DATA_MODE = local.data_mode
    # the project's postgres (parameters): the compose file creates its user with these, published
    # on port 5432 of the workspace. No $PGDATABASE: psql then opens the database named like the
    # user — the one postgres creates when POSTGRES_DB is not set; `psql -d <db>` for the others.
    PGHOST     = "localhost"
    PGPORT     = "5432"
    PGUSER     = data.coder_parameter.db_user.value
    PGPASSWORD = data.coder_parameter.db_password.value
  }
  startup_script = <<-EOT
    set -e
    # Docker inside the workspace (Sysbox): its data lives in the bind-mounted /var/lib/docker.
    sudo service docker start >/dev/null
    for i in $(seq 30); do docker info >/dev/null 2>&1 && break; sleep 1; done
    docker info >/dev/null 2>&1 || echo "WARNING: docker did not come up — see sudo cat /var/log/docker.log"
    # Data "fresh": the compose services start empty — their containers + named volumes go, /data
    # is emptied (images and build cache stay). Code and the home are not touched.
    if [ "${local.data_mode}" = "fresh" ]; then
      for f in compose.yaml compose.yml docker-compose.yaml docker-compose.yml; do
        if [ -f "${local.workdir}/$f" ]; then
          (cd "${local.workdir}" && docker compose down -v --remove-orphans) || true
          break
        fi
      done
      sudo find /data -mindepth 1 -delete
    fi
    # Tools the base image lacks (the root filesystem is rebuilt on every start, the home stays).
    if ! command -v tmux >/dev/null; then
      sudo apt-get update -qq
      sudo DEBIAN_FRONTEND=noninteractive apt-get install -y -qq tmux >/dev/null
    fi
    # Claude Code: native installer, lands in ~/.local/bin (persistent home), updates itself.
    if [ ! -x "$HOME/.local/bin/claude" ]; then
      curl -fsSL https://claude.ai/install.sh | bash
    fi
    mkdir -p "$HOME/.local/bin"
    # Playwright MCP for Claude: headless Chromium in this workspace's Docker (--network host =
    # it sees localhost:<port> like the workspace). Re-registered on every start, so a new image
    # version takes effect; the image is pulled on first use and stays in the Docker cache.
    # --caps=devtools adds the video/trace tools; --save-session keeps a log of every session.
    mkdir -p "$HOME/.cache/playwright-mcp"
    "$HOME/.local/bin/claude" mcp remove --scope user playwright >/dev/null 2>&1 || true
    "$HOME/.local/bin/claude" mcp add --scope user playwright -- docker run -i --rm --init --network host \
      -v "$HOME/.cache/playwright-mcp:/out" --entrypoint node ${var.playwright_mcp_image} \
      /app/cli.js --headless --browser chromium --no-sandbox --caps=devtools --save-session \
      --output-dir /out >/dev/null \
      || echo "WARNING: could not register the Playwright MCP server for Claude"
    # Recordings older than 7 days go; the "Recordings" button lists the folder (localhost only,
    # Coder puts its owner-only login in front).
    find "$HOME/.cache/playwright-mcp" -mindepth 1 -mmin +10080 -delete 2>/dev/null || true
    if ! tmux has-session -t recordings 2>/dev/null; then
      tmux new-session -d -s recordings \
        "python3 -m http.server ${local.recordings_port} --bind 127.0.0.1 --directory $HOME/.cache/playwright-mcp"
    fi
    # without a repo the workspace works in ~/work (Claude remembers trust per folder, not for $HOME)
    if [ -z "${local.repo_url}" ]; then mkdir -p "${local.workdir}"; fi
    # ~/.local/bin (claude) on the PATH of every shell — once, in the persistent home
    grep -q 'HOME/.local/bin' "$HOME/.bashrc" 2>/dev/null || \
      echo 'export PATH="$HOME/.local/bin:$PATH"' >> "$HOME/.bashrc"
    # Repository (first start only).
    if [ -n "${local.repo_url}" ] && [ ! -d "${local.workdir}/.git" ]; then
      git clone "${local.repo_url}" "${local.workdir}"
    fi
    # Git ref (parameter): check out that tag/branch/commit before the autostart builds — only
    # with a clean working tree and never away from commits that are not pushed, so no work is
    # ever lost or hidden. A branch is updated (fast-forward only).
    if [ -n "${local.git_ref}" ] && [ -d "${local.workdir}/.git" ]; then
      ( cd "${local.workdir}" || exit 0
        git fetch --tags --quiet origin || echo "WARNING: git fetch failed — using what is there"
        cur=$(git rev-parse --abbrev-ref HEAD)
        if [ -n "$(git status --porcelain)" ]; then
          echo "WARNING: uncommitted changes in ${local.workdir} — NOT switching to ${local.git_ref} (stays on $cur)"
        elif [ "$cur" != "${local.git_ref}" ] && [ "$(git rev-list --count HEAD --not --remotes)" != "0" ]; then
          echo "WARNING: $cur has commits that are on no remote (not pushed) — NOT switching to ${local.git_ref}"
        elif git show-ref --verify --quiet "refs/remotes/origin/${local.git_ref}"; then
          if git switch --quiet "${local.git_ref}" 2>/dev/null || git switch --quiet -c "${local.git_ref}" --track "origin/${local.git_ref}"; then
            git merge --ff-only --quiet "origin/${local.git_ref}" || echo "WARNING: branch ${local.git_ref} has diverged from origin — not updated"
            echo "git ref: branch ${local.git_ref} at $(git rev-parse --short HEAD)"
          else
            echo "WARNING: could not switch to branch ${local.git_ref}"
          fi
        elif git switch --quiet --detach "${local.git_ref}"; then
          echo "git ref: ${local.git_ref} at $(git rev-parse --short HEAD) (detached)"
        else
          echo "WARNING: ${local.git_ref} is no tag/branch/commit of the repository — stays on $(git rev-parse --abbrev-ref HEAD)"
        fi
      ) || true
    fi
    # What every Claude session should know about this workspace: a managed file, imported by
    # ~/.claude/CLAUDE.md (your own notes there stay untouched).
    mkdir -p "$HOME/.claude" "$HOME/.local/state"
    cat > "$HOME/.claude/coder-workspace.md" <<'MD'
    # This Coder workspace (managed by the template docker-compose-dev — rewritten on every start)

    - Workspace `${local.ws}` of `${local.owner}`, a container on the DEV server. Project folder:
      `${local.workdir}`. The home (/home/coder) persists (server snapshots); everything outside it
      (apt packages, /tmp) is rebuilt on every start — persistent tools go into ~/.local/bin.
    - Docker + Docker Compose run INSIDE this workspace (Sysbox: no privileges, it sees only the
      workspace). Projects are a `compose.yaml` (frontend, backend, database, ...) in the project
      folder — written so that it can later run as a compose stack on a real host.
    - Code and data are separate (follow this when writing compose files):
      - code = the project folder (git). Never let a service write data into it.
      - data = bind mounts below `$DATA_DIR` (= /data, its own folder outside the project), via
        the variable so the same compose file runs on a real host with another data folder:
        `$${DATA_DIR:-./.data}/postgres:/var/lib/postgresql/data`, `$${DATA_DIR:-./.data}/uploads:/app/uploads`.
      - this workspace's Data mode is `${local.data_mode}` (`$DATA_MODE`): persistent = /data and
        named volumes are kept (server snapshots of /data); fresh = on every workspace start the
        services' containers + named volumes are removed and /data is emptied — schema, seed
        and test data must therefore come from the project (migrations, seed scripts, run by
        the services or by the autostart). Images and build cache are always kept.
      - named volumes only for caches; they live in this workspace's Docker (no snapshots).
    - Settings: compose.yaml with sensible defaults + `.env.example` in git; the real `.env`
      (gitignored, may hold local dev secrets) is created from it on the first start (autostart).
      Real secrets of a production deployment never go into the repo.
    - No access to the host or production; production services go through the Ansible repo.
    - Test environments are built from git, not from images passed between workspaces: a
      second workspace with the parameter "Git ref" (tag/branch, checked out on every start
      before the autostart; skipped while there are uncommitted changes) runs a given release.
      This workspace's Git ref: `${local.git_ref == "" ? "(none — the checkout is left alone)" : local.git_ref}`.
      Released images (CI) go to ghcr.io; a compose file may use `image: ...:$${TAG:-latest}`.
    - Autostart: `${local.workdir}/.coder/autostart.sh` (executable; fallback ~/.autostart.sh) runs
      on every workspace start, from the project folder, after Docker is up, with a 10 min limit.
      For a compose project typically:
      `#!/bin/bash` / `set -e` / `[ -f .env ] || cp .env.example .env` /
      `docker compose up -d --build`. Its output is in Coder's startup log and in
      ~/.local/state/autostart.log. Service logs: `docker compose logs -f` in the project
      folder (the "Logs" button does that). Other long-running processes: tmux windows, never in the
      foreground of a script.
    - URLs: publish a service on a workspace port (`ports: ["3000:3000"]`); it is reached through
      buttons the template creates — "App" (the port in the parameter App port, owner only) and
      one per entry of the parameter "App shares" (P=public|public-sso|private-sso|private).
      Host pattern: `<slug>--main--${local.ws}--${local.owner}.${var.apps_domain}`, slug = app
      (App button), pub-P, pubsso-P, prisso-P, pri-P. public = anyone, no login; public-sso =
      Authentik login; private-sso / private = Coder login over the tailnet. The owner changes
      the parameters in Coder (workspace settings); it restarts the workspace.
    - Apps that log in against Authentik themselves: the issuer is `$OIDC_ISSUER_BASE` + the
      client id `coder-<name>` (declared by the owner in Ansible: coder_oidc_apps); share the
      port as public.
    - Database: ONE postgres from the compose file, with the workspace's user `$PGUSER` and
      password `$PGPASSWORD` (parameters — the owner may change them; every workspace start
      syncs them into the running database, by hand: `pg-sync-user`), published on port 5432:
      `environment: { POSTGRES_USER: $${PGUSER}, POSTGRES_PASSWORD: $${PGPASSWORD}, POSTGRES_DB: <name> }`,
      `ports: ["5432:5432"]` (no 127.0.0.1 — the central pgAdmin connects to it over the server's
      workspace network and shows every database in it; other workspaces cannot reach it).
      The database name(s) are the project's choice: POSTGRES_DB creates the first one, more go
      into init scripts (`./db/init:/docker-entrypoint-initdb.d:ro`, `CREATE DATABASE ...;` —
      they run only while the data folder is empty) or migrations. Several databases = one
      postgres with several databases, not several postgres containers (only port 5432 is
      listed in pgAdmin). Never hard-code other credentials; the app gets them from the same
      variables. `psql` connects without arguments (`-d <db>` for another database).
      Never share port 5432 as an app (App shares).
    - Memory (parameter) covers the workspace AND all its containers.
    - Browser tests: the MCP server `playwright` (headless Chromium in this workspace's Docker,
      it reaches the app at http://localhost:<port>) — navigate, click, fill in, and
      `browser_take_screenshot` to look at the result. Use it to check what you built. Saved
      files land in ~/.cache/playwright-mcp (kept 7 days). Record test runs so the owner can
      watch them afterwards: `browser_start_video`, then `browser_video_show_actions` (labels
      every click/input in the video) and `browser_video_chapter` per test step, at the end
      `browser_stop_video`; for step-by-step debugging `browser_start_tracing` /
      `browser_stop_tracing` (a trace .zip — open it on https://trace.playwright.dev, it stays in
      the browser). Give recordings telling file names and tell the owner they are under the
      "Recordings" button (http://localhost:${local.recordings_port}, owner only). No GPU: software rendering — fine for function and
      layout, but frame rates / WebGL performance measured there say nothing about real
      hardware (the owner checks that on their own machine).
    - Claude runs in the tmux session `claude` with Remote Control (the same conversation in the
      Claude app). Detach with Ctrl+b d — never /exit it.
    MD
    grep -qxF '@~/.claude/coder-workspace.md' "$HOME/.claude/CLAUDE.md" 2>/dev/null || \
      printf '\n@~/.claude/coder-workspace.md\n' >> "$HOME/.claude/CLAUDE.md"
    # Autostart: the project's .coder/autostart.sh, else ~/.autostart.sh — a failure only warns.
    for a in "${local.workdir}/.coder/autostart.sh" "$HOME/.autostart.sh"; do
      if [ -x "$a" ]; then
        echo "== $(date -Is) $a" >> "$HOME/.local/state/autostart.log"
        # shown in Coder's startup log AND kept in the file
        ( set -o pipefail 2>/dev/null; (cd "${local.workdir}" && timeout 600 "$a") 2>&1 | tee -a "$HOME/.local/state/autostart.log" ) \
          || echo "WARNING: $a failed — see ~/.local/state/autostart.log"
        break
      fi
    done
    # Database user + password (parameters) into the running postgres: it takes POSTGRES_USER /
    # POSTGRES_PASSWORD only when it creates its data folder. Inside its container the local
    # socket needs no password, so this works whatever password the database has now. Also a
    # command of its own (pg-sync-user) for after a `docker compose up` by hand.
    cat > "$HOME/.local/bin/pg-sync-user" <<'SCRIPT'
    #!/bin/bash
    # Sets $PGUSER / $PGPASSWORD in the postgres published on port 5432 of this workspace.
    # Optional argument: an existing superuser to connect as (if none of the known ones works).
    state="$HOME/.local/state/pg-user"
    cid=$(docker ps --format '{{.ID}} {{.Ports}}' | grep -E ':5432->5432/tcp' | head -1 | cut -d' ' -f1)
    [ -n "$cid" ] || { echo "pg-sync-user: no container publishes port 5432 — nothing to do"; exit 0; }
    for i in $(seq 60); do docker exec "$cid" pg_isready -q 2>/dev/null && break; sleep 1; done
    # a superuser to connect as: given as argument, the wanted one, the one set last time, the
    # container's POSTGRES_USER (the project's own user), the image's default
    su=""
    for u in "$1" "$PGUSER" "$(cat "$state" 2>/dev/null)" \
             "$(docker exec "$cid" printenv POSTGRES_USER 2>/dev/null)" postgres; do
      [ -n "$u" ] || continue
      if docker exec "$cid" psql -U "$u" -d postgres -qAt -c 'SELECT 1' >/dev/null 2>&1; then su="$u"; break; fi
    done
    [ -n "$su" ] || { echo "pg-sync-user: WARNING — could not connect to postgres in $cid as any known user; run: pg-sync-user <an existing superuser>"; exit 1; }
    q() { docker exec "$cid" psql -U "$su" -d postgres -v ON_ERROR_STOP=1 -qAt -c "$1"; }
    if [ -n "$(q "SELECT 1 FROM pg_roles WHERE rolname = '$PGUSER'")" ]; then
      q "ALTER ROLE \"$PGUSER\" WITH LOGIN PASSWORD '$PGPASSWORD'" >/dev/null && echo "pg-sync-user: password of $PGUSER set"
    else
      q "CREATE ROLE \"$PGUSER\" WITH SUPERUSER LOGIN PASSWORD '$PGPASSWORD'" >/dev/null && echo "pg-sync-user: user $PGUSER created (superuser)"
    fi || { echo "pg-sync-user: WARNING — failed"; exit 1; }
    mkdir -p "$(dirname "$state")"; echo "$PGUSER" > "$state"
    SCRIPT
    chmod +x "$HOME/.local/bin/pg-sync-user"
    "$HOME/.local/bin/pg-sync-user" || true
    # Claude in tmux with Remote Control — once logged in (the first login is interactive:
    # open the "Claude" app or run `claude` in a terminal).
    if [ -f "$HOME/.claude/.credentials.json" ] && ! tmux has-session -t claude 2>/dev/null; then
      tmux new-session -d -s claude -c "${local.workdir}" \
        "$HOME/.local/bin/claude --continue --rc '${local.ws}' || $HOME/.local/bin/claude --rc '${local.ws}'; exec bash"
    fi
  EOT

  metadata {
    display_name = "CPU"
    key          = "cpu"
    script       = "coder stat cpu"
    interval     = 10
    timeout      = 1
  }
  metadata {
    display_name = "RAM"
    key          = "mem"
    script       = "coder stat mem"
    interval     = 10
    timeout      = 1
  }
  metadata {
    display_name = "Home"
    key          = "home"
    script       = "coder stat disk --path /home/coder"
    interval     = 60
    timeout      = 1
  }
  metadata {
    display_name = "Containers"
    key          = "containers"
    script       = "docker ps -q 2>/dev/null | wc -l"
    interval     = 30
    timeout      = 2
  }
}

# ---- apps ------------------------------------------------------------------------------------
module "code-server" {
  count    = data.coder_workspace.me.start_count
  source   = "registry.coder.com/coder/code-server/coder"
  version  = "1.6.0"
  agent_id = coder_agent.main.id
  folder   = local.workdir
  order    = 1
}

resource "coder_app" "claude" {
  agent_id     = coder_agent.main.id
  slug         = "claude"
  display_name = "Claude"
  icon         = "/icon/claude.svg"
  # attach to the session (Remote Control: the same conversation in the Claude app)
  command = "tmux new-session -A -s claude -c ${local.workdir} \"$HOME/.local/bin/claude --continue --rc '${local.ws}' || $HOME/.local/bin/claude --rc '${local.ws}'; exec bash\""
  order   = 2
}

# Logs of the compose services (`up -d` runs them in the background): finds the compose file
# in the project folder or one level below and follows its logs.
resource "coder_app" "logs" {
  agent_id     = coder_agent.main.id
  slug         = "logs"
  display_name = "Logs"
  icon         = "/icon/docker.svg"
  command      = "bash -c 'f=$(find ${local.workdir} -maxdepth 2 \\( -name compose.yaml -o -name compose.yml -o -name docker-compose.yaml -o -name docker-compose.yml \\) 2>/dev/null | sort | head -1); if [ -n \"$f\" ]; then cd \"$(dirname \"$f\")\" && echo \"== $f\" && docker compose logs -f --tail 500; else echo \"no compose file in ${local.workdir} (or one level below)\"; fi; read -p \"Enter to close\"'"
  order        = 3
}

# Playwright recordings (videos play in the browser, traces download as .zip)
resource "coder_app" "recordings" {
  agent_id     = coder_agent.main.id
  slug         = "recordings"
  display_name = "Recordings"
  icon         = "/emojis/1f3ac.png"
  url          = "http://localhost:${local.recordings_port}"
  subdomain    = true
  share        = "owner"
  order        = 3
}

resource "coder_app" "app" {
  agent_id     = coder_agent.main.id
  slug         = "app"
  display_name = "App (:${data.coder_parameter.app_port.value})"
  icon         = "/icon/widgets.svg"
  url          = "http://localhost:${data.coder_parameter.app_port.value}"
  subdomain    = true
  share        = "owner"
  order        = 3
}

# One button per shared port. The slug prefix tells Caddy what to do in front (roles/caddy:
# pub- skips the Authentik gate, pubsso-/prisso-/pri- go through it — "pubsso-" has no "-"
# right after "pub"); share tells Coder.
resource "coder_app" "shared" {
  for_each     = local.app_shares
  agent_id     = coder_agent.main.id
  slug         = "${local.share_kinds[each.value].prefix}-${each.key}"
  display_name = "${local.share_kinds[each.value].label} :${each.key}"
  icon         = local.share_kinds[each.value].icon
  url          = "http://localhost:${each.key}"
  subdomain    = true
  share        = local.share_kinds[each.value].share
  order        = 4
}

# ---- container -------------------------------------------------------------------------------
resource "docker_container" "workspace" {
  count      = data.coder_workspace.me.start_count
  image      = var.workspace_image
  # back after a Docker/server restart (the agent reconnects with its token)
  restart = "unless-stopped"
  name       = "coder-${local.owner}-${local.ws}"
  hostname   = local.ws
  # Sysbox: Docker inside without privileges (user namespace)
  runtime    = "sysbox-runc"
  entrypoint = ["sh", "-c", coder_agent.main.init_script]
  env        = ["CODER_AGENT_TOKEN=${coder_agent.main.token}"]
  memory     = data.coder_parameter.memory_gb.value * 1024
  networks_advanced {
    name = var.network
  }
  volumes {
    container_path = "/home/coder"
    host_path      = local.home_dir
  }
  # the inner Docker's data: one folder per workspace, never shared (Sysbox requirement).
  # Both: Docker 29 keeps images in the containerd image store (/var/lib/containerd), the
  # rest (volumes, container state) in /var/lib/docker.
  volumes {
    container_path = "/var/lib/docker"
    host_path      = "${local.docker_dir}/docker"
  }
  # app data of the compose services ($DATA_DIR) — separate from the code in the home
  volumes {
    container_path = "/data"
    host_path      = local.data_dir
  }
  volumes {
    container_path = "/var/lib/containerd"
    host_path      = "${local.docker_dir}/containerd"
  }
  labels {
    label = "coder.owner"
    value = local.owner
  }
  labels {
    label = "coder.workspace_id"
    value = data.coder_workspace.me.id
  }
  depends_on = [terraform_data.prepare, terraform_data.folders]
}
