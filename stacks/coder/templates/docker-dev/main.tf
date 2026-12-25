# Coder template "docker-dev": one Docker container per workspace on this host.
#   - home (/home/coder) = a host folder on @dev (snapshots), kept across stop/start; on
#     workspace delete it is renamed to *.deleted-<stamp> (roles/coder removes it later)
#   - optional postgres per workspace: persistent (host folder) or fresh (tmpfs, rebuilt from
#     the repo's .coder/db-init.sh on every start); reachable as host "db" (DATABASE_URL)
#   - VS Code in the browser (code-server) + VS Code Desktop / SSH via `coder ssh`
#   - Claude Code (native installer, in the home) in a tmux session with Remote Control, run in
#     ~/work (per-folder state survives a repository change); the project is ~/work/<repo>
#   - apps: the dev server (owner) + one button per entry of "App shares" (port=level):
#     public (pub-, no login), public-sso (pubsso-, Authentik in front), private-sso (prisso-,
#     every Coder user via the tailnet), private (pri-, only the owner via the tailnet).
#     An app that logs in against Authentik itself is "public" + declared in coder_oidc_apps.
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
variable "wsdb_dir" {}
variable "workspace_image" {}
variable "network" {}
variable "oidc_issuer_base" {
  description = "Authentik OIDC base URL; an app declared in coder_oidc_apps uses <base>coder-<name>/"
  default     = ""
}
variable "data_dir" {
  description = "Host folder for the workspaces' /data (app data, parameter Data)"
}
variable "docker_dir" {
  description = "Unused here (docker-compose-dev: the inner docker's folders); roles/coder passes the same variables to every template"
  default     = ""
}
variable "playwright_mcp_image" {
  description = "Unused here (docker-compose-dev: Playwright MCP for Claude); roles/coder passes the same variables to every template"
  default     = ""
}
variable "apps_domain" {
  description = "Domain of the workspace apps (<app>--main--<workspace>--<user>.<apps_domain>)"
  default     = ""
}
# Unused here (central pgAdmin: templates docker-compose-dev + service-workspace — the database sidecar
# of this template is not on the workspace network); roles/coder passes the same variables
# to every template.
variable "pgadmin_dir" { default = "" }
variable "pgadmin_ip" { default = "" }
variable "services_owner" { default = "" }
variable "pgadmin_image" { default = "" }
# central logs + metrics: the template docker-compose-dev runs the collector (Docker inside); here unused
variable "observability" { default = "" }
variable "observability_dir" { default = "" }
variable "observability_port" { default = "" }
variable "observability_retention" { default = "" }
variable "grafana_dir" { default = "" }
variable "loki_image" { default = "" }
variable "alloy_image" { default = "" }
variable "gateway_image" { default = "" }
variable "prometheus_image" { default = "" }
variable "grafana_image" { default = "" }

# Agents reach the server over the shared Docker network, not over the (tailnet-only)
# access URL.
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
  description  = "Cloned into ~/work/<name> on the first start (empty = none); Claude runs in ~/work."
  type         = "string"
  default      = ""
  mutable      = true
  order        = 1
}

data "coder_parameter" "database" {
  name         = "database"
  display_name = "Database"
  description  = "Postgres for the app (host \"db\", $DATABASE_URL); schema + seed from the repo's .coder/db-init.sh."
  type         = "string"
  default      = "none"
  mutable      = true
  order        = 2
  option {
    name  = "None"
    value = "none"
  }
  option {
    name  = "Postgres"
    value = "postgres"
  }
}

data "coder_parameter" "data_mode" {
  name         = "data_mode"
  display_name = "Data"
  description  = "The app's data: the database and $DATA_DIR (= /data, uploads etc.). Persistent = kept (server snapshots). Fresh = empty on every start; the database is rebuilt from .coder/db-init.sh. Code and the workspace itself always persist."
  type         = "string"
  default      = "persistent"
  mutable      = true
  order        = 2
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
  description  = "Port of the dev server -> the \"App\" button (owner only)."
  type         = "number"
  default      = "3000"
  mutable      = true
  order        = 3
}

data "coder_parameter" "app_shares" {
  name         = "app_shares"
  display_name = "App shares"
  description  = <<-EOT
    port=level, comma-separated, e.g. "3000=public, 8080=public-sso, 5000=private-sso, 5173=private".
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
  order        = 4
  validation {
    regex = "^(\\s*[0-9]{2,5}\\s*=\\s*(public|public-sso|private-sso|private)\\s*)?(,\\s*[0-9]{2,5}\\s*=\\s*(public|public-sso|private-sso|private)\\s*)*$"
    error = "Use port=level pairs, e.g. 3000=public, 8080=public-sso (levels: public, public-sso, private-sso, private)."
  }
}

data "coder_parameter" "memory_gb" {
  name         = "memory_gb"
  display_name = "Memory (GB)"
  type         = "number"
  default      = "4"
  mutable      = true
  order        = 5
  validation {
    min = 1
    max = 16
  }
}

locals {
  owner        = lower(data.coder_workspace_owner.me.name)
  ws           = lower(data.coder_workspace.me.name)
  # folders by workspace ID (never changes, unlike the name); name-based folders of older
  # versions of this template are taken over once (terraform_data.folders)
  home_dir     = "${var.homes_dir}/${local.owner}/${data.coder_workspace.me.id}"
  db_dir       = "${var.wsdb_dir}/${local.owner}/${data.coder_workspace.me.id}"
  old_home_dir = "${var.homes_dir}/${local.owner}/${local.ws}"
  old_db_dir   = "${var.wsdb_dir}/${local.owner}/${local.ws}"
  data_dir     = "${var.data_dir}/${local.owner}/${data.coder_workspace.me.id}"
  data_mode    = data.coder_parameter.data_mode.value
  db_enabled   = data.coder_parameter.database.value != "none"
  database_url = "postgresql://dev:dev@db:5432/app"
  repo_url     = trimspace(data.coder_parameter.repo_url.value)
  repo_name    = local.repo_url == "" ? "" : trimsuffix(basename(local.repo_url), ".git")
  # a project folder, not the home itself: Claude Code does not remember "trust" for $HOME
  # Claude runs in ~/work, always: its conversations, trust and memory are per folder and must
  # survive a repository change (the workspace starts without a repository, gets one later, ...).
  # The project (clone, git ref, starter, autostart, code-server) is ~/work/<repo>, ~/work without.
  claude_dir = "/home/coder/work"
  workdir    = local.repo_name == "" ? local.claude_dir : "${local.claude_dir}/${local.repo_name}"
  # "3000=public, 8080=public-sso" -> { "3000" = "public", "8080" = "public-sso" }
  app_shares = { for pair in split(",", replace(data.coder_parameter.app_shares.value, " ", "")) :
    split("=", pair)[0] => split("=", pair)[1] if pair != "" }
  share_kinds = {
    public      = { prefix = "pub", share = "public", label = "Public", icon = "/emojis/1f310.png" }
    public-sso  = { prefix = "pubsso", share = "public", label = "Public SSO", icon = "/emojis/1f512.png" }
    private-sso = { prefix = "prisso", share = "authenticated", label = "Private SSO", icon = "/emojis/1f465.png" }
    private     = { prefix = "pri", share = "owner", label = "Private", icon = "/emojis/1f464.png" }
  }
}

# ---- host folders (created/renamed from inside the coder container, same paths as the host) --
# prepare: runs whenever a path changes (triggers_replace) and has NO destroy step, so a
# replacement can never set data aside. It removes EMPTY folders Docker created as root (when a
# bind source was missing — rmdir only ever removes empty folders), takes over name-based
# folders of older template versions, and creates what is missing as the coder user (uid 1000
# = the workspace user).
resource "terraform_data" "prepare" {
  triggers_replace = [local.home_dir, local.db_dir, local.data_dir, local.old_home_dir, local.old_db_dir]
  provisioner "local-exec" {
    command = "for p in '${local.old_home_dir}|${local.home_dir}' '${local.old_db_dir}|${local.db_dir}'; do o=$${p%%|*}; n=$${p#*|}; [ -d \"$n\" ] && rmdir \"$n\" 2>/dev/null; if [ ! -e \"$n\" ] && [ -d \"$o\" ]; then mv \"$o\" \"$n\"; fi; done; for d in '${local.home_dir}' '${local.db_dir}' '${local.data_dir}'; do [ -d \"$d\" ] && rmdir \"$d\" 2>/dev/null; mkdir -p \"$d\"; done"
  }
}

# folders: only the destroy step — on workspace DELETE the folders are set aside for a few days
# (roles/coder: coder_deleted_keep_days). Its input follows the paths in place (no replacement).
resource "terraform_data" "folders" {
  input = {
    home = local.home_dir
    db   = local.db_dir
    data = local.data_dir
  }
  provisioner "local-exec" {
    when    = destroy
    command = "s=$(date +%Y%m%d-%H%M%S); for d in '${self.input.home}' '${self.input.db}' '${self.input.data}'; do if [ -e \"$d\" ]; then mv \"$d\" \"$d.deleted-$s\"; fi; done"
  }
  depends_on = [terraform_data.prepare]
}

# The workspace and its database share a network of their own (the database has no
# internet and is invisible to other workspaces); the workspace is also on the coder network.
resource "docker_network" "ws" {
  name     = "coder-${data.coder_workspace.me.id}"
  internal = true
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
    DATABASE_URL        = local.db_enabled ? local.database_url : ""
    # app data (uploads etc.) below $DATA_DIR, separate from the code (parameter Data)
    DATA_DIR  = "/data"
    DATA_MODE = local.data_mode
    # an app declared in coder_oidc_apps logs in against Authentik itself, as its own
    # Authentik app: issuer = $OIDC_ISSUER_BASE + coder-<name>/
    OIDC_ISSUER_BASE = var.oidc_issuer_base
  }
  startup_script = <<-EOT
    set -e
    # Tools the base image lacks (the root filesystem is rebuilt on every start, the home stays).
    if ! command -v tmux >/dev/null || ! command -v psql >/dev/null; then
      sudo apt-get update -qq
      sudo DEBIAN_FRONTEND=noninteractive apt-get install -y -qq tmux postgresql-client >/dev/null
    fi
    # Claude Code: native installer, lands in ~/.local/bin (persistent home), updates itself.
    if [ ! -x "$HOME/.local/bin/claude" ]; then
      curl -fsSL https://claude.ai/install.sh | bash
    fi
    mkdir -p "$HOME/.local/bin"
    # Claude's folder is always ~/work (its conversations, trust and memory are per folder and
    # must survive a repository change); the project lives in ~/work/<repo>.
    mkdir -p "${local.claude_dir}"
    # Trust ~/work in advance: on the first start in a folder it has not seen, Claude Code asks
    # "Trust this folder?" with "No, exit" preselected — a fresh workspace would need a terminal
    # with arrow keys (the phone's keyboard has none). Set the flag Claude Code itself writes on
    # "Yes", once, while no claude runs (it rewrites ~/.claude.json on exit).
    if ! pgrep -x claude >/dev/null 2>&1; then
      python3 - "${local.claude_dir}" <<'PY'
    import json, os, sys
    p = os.path.expanduser("~/.claude.json")
    try:
        d = json.load(open(p))
    except FileNotFoundError:
        d = {}
    except ValueError:
        sys.exit(0)   # unreadable: not ours to repair
    pr = d.setdefault("projects", {}).setdefault(sys.argv[1], {})
    if not pr.get("hasTrustDialogAccepted"):
        pr["hasTrustDialogAccepted"] = True
        tmp = p + ".tmp"
        with open(tmp, "w") as f:
            json.dump(d, f, indent=2)
        os.chmod(tmp, 0o600)
        os.replace(tmp, p)
        print("Claude Code: " + sys.argv[1] + " trusted in advance (no dialog on the first start)")
    PY
    fi
    # One-time move from the layout of older template versions (project in ~/<repo>): the folder
    # goes to ~/work/<repo>, Claude's per-folder state of ~/<repo> merges into ~/work's (sessions
    # are independent files; --continue picks the newest). Only when the new place is still free.
    if [ -n "${local.repo_name}" ] && [ "${local.repo_name}" != "work" ] \
       && [ -d "$HOME/${local.repo_name}" ] && [ ! -e "${local.workdir}" ]; then
      mv "$HOME/${local.repo_name}" "${local.workdir}"
      echo "project moved: ~/${local.repo_name} -> ${local.workdir} (layout of this template version)"
      old="$HOME/.claude/projects/-home-coder-${local.repo_name}"; new="$HOME/.claude/projects/-home-coder-work"
      if [ -d "$old" ]; then
        mkdir -p "$new" && cp -an "$old"/. "$new"/ && rm -rf "$old"
        echo "Claude's conversations of ~/${local.repo_name} now continue in ~/work"
      fi
    fi
    # ~/.local/bin (claude, db-reset) on the PATH of every shell — once, in the persistent home
    grep -q 'HOME/.local/bin' "$HOME/.bashrc" 2>/dev/null || \
      echo 'export PATH="$HOME/.local/bin:$PATH"' >> "$HOME/.bashrc"
    # Repository (first start only).
    if [ -n "${local.repo_url}" ] && [ ! -d "${local.workdir}/.git" ]; then
      git clone "${local.repo_url}" "${local.workdir}"
    fi
    # db-reset: empty the database, then migrations + seed from the repo.
    cat > "$HOME/.local/bin/db-reset" <<'SCRIPT'
    #!/bin/bash
    set -e
    [ -n "$DATABASE_URL" ] || { echo "this workspace has no database (parameter Database)"; exit 1; }
    psql "$DATABASE_URL" -q -v ON_ERROR_STOP=1 -c 'DROP SCHEMA public CASCADE; CREATE SCHEMA public;'
    init="${local.workdir}/.coder/db-init.sh"
    if [ -x "$init" ]; then (cd "${local.workdir}" && "$init"); else echo "no executable .coder/db-init.sh in the repo - the database stays empty"; fi
    SCRIPT
    chmod +x "$HOME/.local/bin/db-reset"
    # Data "fresh": /data starts empty on every start (the database is a tmpfs then anyway).
    if [ "${local.data_mode}" = "fresh" ]; then sudo find /data -mindepth 1 -delete; fi
    # Database: wait for it; a fresh one gets migrations + seed now.
    if [ -n "$DATABASE_URL" ]; then
      for i in $(seq 60); do pg_isready -q -h db -U dev && break; sleep 1; done
      if [ "${local.data_mode}" = "fresh" ] && [ -x "${local.workdir}/.coder/db-init.sh" ]; then
        (cd "${local.workdir}" && ./.coder/db-init.sh)
      fi
    fi
    # What every Claude session should know about this workspace: a managed file, imported by
    # ~/.claude/CLAUDE.md (your own notes there stay untouched).
    mkdir -p "$HOME/.claude" "$HOME/.local/state"
    cat > "$HOME/.claude/coder-workspace.md" <<'MD'
    # This Coder workspace (managed by the template docker-dev — rewritten on every start)

    - Workspace `${local.ws}` of `${local.owner}`, a container on the DEV server. Claude runs in
      `${local.claude_dir}` (its conversations, trust and memory live there and survive a repository
      change); the project folder is `${local.workdir}`${local.workdir == local.claude_dir ? "" : " — the git root: work in there (cd), its CLAUDE.md applies there"}.
      The home (/home/coder) persists (server snapshots); everything outside it
      (apt packages, /tmp) is rebuilt on every start — persistent tools go into ~/.local/bin.
    - No Docker here (template docker-compose-dev has it), no access to the host or production.
      Production services go through the Ansible repo, never from a workspace.
    - Services: a dev server listens on localhost:<port>. Start long-running processes in tmux
      windows (`tmux new-session -d -s <name> '<cmd>'`), never in the foreground of a script.
    - Autostart: `${local.workdir}/.coder/autostart.sh` (executable; fallback ~/.autostart.sh) runs
      on every workspace start, from the project folder, with a 10 min limit. Put the start of
      dev servers there (in tmux). Log: ~/.local/state/autostart.log.
    - URLs: an app on port P is reached through buttons the template creates — "App" (the port in
      the parameter App port, owner only) and one per entry of the parameter "App shares"
      (P=public|public-sso|private-sso|private). Host pattern:
      `<slug>--main--${local.ws}--${local.owner}.${var.apps_domain}`, slug = app (App button),
      pub-P, pubsso-P, prisso-P, pri-P. public = anyone, no login; public-sso = Authentik login;
      private-sso / private = Coder login over the tailnet. The owner changes the parameters
      in Coder (workspace settings); it restarts the workspace.
    - Code and data are separate: code = the project folder (git); app data (uploads, files the
      app writes) = below `$DATA_DIR` (= /data, outside the project) — never into the project.
    - Database (parameter Database): postgres at host `db`, `$DATABASE_URL`. Schema + seed belong
      in `.coder/db-init.sh` (migrations + seed, idempotent); `db-reset` re-runs it on demand.
    - Data mode `${local.data_mode}` (`$DATA_MODE`, parameter Data): persistent = database and
      /data are kept (server snapshots); fresh = both start empty on every workspace start and
      the database is rebuilt from `.coder/db-init.sh` — so everything an app needs must come
      from the project.
    - Settings: defaults in the code + `.env.example` in git; the real `.env` (gitignored, may
      hold local dev secrets) is created from it on the first start (autostart).
    - Apps that log in against Authentik themselves: the issuer is `$OIDC_ISSUER_BASE` + the
      client id `coder-<name>` (declared by the owner in Ansible: coder_oidc_apps); share the
      port as public.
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
    # Claude in tmux with Remote Control — once logged in (the first login is interactive:
    # open the "Claude" app or run `claude` in a terminal).
    if [ -f "$HOME/.claude/.credentials.json" ] && ! tmux has-session -t claude 2>/dev/null; then
      tmux new-session -d -s claude -c "${local.claude_dir}" \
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
  # wait for the startup script (installs Claude Code, clones the project) on the first start
  command = "for i in $(seq 150); do [ -x \"$HOME/.local/bin/claude\" ] && [ -d ${local.workdir} ] && break; [ $i = 1 ] && echo 'Waiting for the workspace start (installing Claude Code, cloning the project) ...'; sleep 2; done; tmux new-session -A -s claude -c ${local.claude_dir} \"$HOME/.local/bin/claude --continue --rc '${local.ws}' || $HOME/.local/bin/claude --rc '${local.ws}'; exec bash\""
  order   = 2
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
# pub- skips the Authentik gate, pubsso-/prisso-/pri- go through it — "pubsso-" has no "-" right after "pub"); share tells Coder.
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

resource "coder_app" "db_reset" {
  count        = local.db_enabled ? 1 : 0
  agent_id     = coder_agent.main.id
  slug         = "db-reset"
  display_name = "Reset DB"
  icon         = "/icon/database.svg"
  command      = "db-reset; echo; read -p 'Enter to close'"
  order        = 5
}

# ---- containers ------------------------------------------------------------------------------
resource "docker_container" "workspace" {
  count      = data.coder_workspace.me.start_count
  image      = var.workspace_image
  # back after a Docker/server restart (the agent reconnects with its token)
  restart = "unless-stopped"
  name       = "coder-${local.owner}-${local.ws}"
  hostname   = local.ws
  entrypoint = ["sh", "-c", coder_agent.main.init_script]
  env        = ["CODER_AGENT_TOKEN=${coder_agent.main.token}"]
  memory     = data.coder_parameter.memory_gb.value * 1024
  networks_advanced {
    name = var.network
  }
  networks_advanced {
    name = docker_network.ws.name
  }
  volumes {
    container_path = "/home/coder"
    host_path      = local.home_dir
  }
  # app data ($DATA_DIR) — separate from the code in the home
  volumes {
    container_path = "/data"
    host_path      = local.data_dir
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

resource "docker_container" "db" {
  count  = local.db_enabled ? data.coder_workspace.me.start_count : 0
  image  = "postgres:17-alpine"
  restart = "unless-stopped"
  name   = "coder-${local.owner}-${local.ws}-db"
  env    = ["POSTGRES_USER=dev", "POSTGRES_PASSWORD=dev", "POSTGRES_DB=app"]
  memory = 1024
  networks_advanced {
    name    = docker_network.ws.name
    aliases = ["db"]
  }
  dynamic "volumes" {
    for_each = local.data_mode == "persistent" ? [1] : []
    content {
      container_path = "/var/lib/postgresql/data"
      host_path      = local.db_dir
    }
  }
  tmpfs = local.data_mode == "fresh" ? { "/var/lib/postgresql/data" = "rw,size=1g" } : {}
  labels {
    label = "coder.workspace_id"
    value = data.coder_workspace.me.id
  }
  depends_on = [terraform_data.prepare, terraform_data.folders]
}
