# Coder template "docker-compose-dev": like docker-dev, but with Docker INSIDE the workspace, for
# projects that run frontend, backend and database with `docker compose` (and later move as a
# compose stack to a real host).
#   - the workspace runs under Sysbox (runtime sysbox-runc, roles/sysbox): root inside is an
#     unprivileged user on the host, its Docker sees only the workspace — no host socket, not
#     privileged
#   - its Docker data (/var/lib/docker + /var/lib/containerd: images, containers, volumes) = a
#     host folder on its own subvolume WITHOUT snapshots, kept across stop/start; renamed aside
#     on workspace delete
#   - home (/home/coder) = a host folder on @dev (snapshots), as in docker-dev; Claude runs in
#     ~/work (per-folder state survives a repository change), the project is ~/work/<repo>
#   - no database sidecar: the database comes from the project's compose file (parameter
#     Database: postgres = $PGUSER/$PGPASSWORD + pgAdmin entry, or none)
#   - starter project (parameters): backend FastAPI/Node, frontend JS/React+Vite, written once
#     into an empty project folder (files in starter/); free environment variables (parameter)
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
# Central logs + metrics (service workspace; roles/coder: coder_observability_*): the collector
# here sends to the intake filter at pgadmin_ip:observability_port.
variable "observability" { default = "false" }
variable "observability_port" { default = "3500" }
variable "alloy_image" { default = "" }
# Unused here (template service-workspace); roles/coder passes the same variables to every template.
variable "observability_dir" { default = "" }
variable "observability_retention" { default = "" }
variable "grafana_dir" { default = "" }
variable "loki_image" { default = "" }
variable "gateway_image" { default = "" }
variable "prometheus_image" { default = "" }
variable "grafana_image" { default = "" }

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

# Starter project: written ONCE into an empty project folder (an empty repository or none) —
# compose.yaml, backend/, frontend/, .coder/autostart.sh, README.md. Never overwrites a file;
# a folder with files in it is left alone, so changing these later does nothing.
data "coder_parameter" "starter_backend" {
  name         = "starter_backend"
  display_name = "Starter: backend"
  description  = "Hello-world backend with GET /api/hello and /api/db, written once into an EMPTY project folder (never over existing files)."
  type         = "string"
  default      = "none"
  mutable      = true
  order        = 3
  option {
    name  = "None"
    value = "none"
  }
  option {
    name  = "Python (FastAPI)"
    value = "fastapi"
  }
  option {
    name  = "Node (plain http)"
    value = "node"
  }
  option {
    name  = "Java (Spring Boot, Maven)"
    value = "spring"
  }
}

data "coder_parameter" "starter_frontend" {
  name         = "starter_frontend"
  display_name = "Starter: frontend"
  description  = "Hello-world page calling the backend, served by nginx on port 3000 — written once into an EMPTY project folder."
  type         = "string"
  default      = "none"
  mutable      = true
  order        = 4
  option {
    name  = "None"
    value = "none"
  }
  option {
    name  = "JavaScript (plain)"
    value = "js"
  }
  option {
    name  = "React + Vite"
    value = "react"
  }
}

data "coder_parameter" "data_mode" {
  name         = "data_mode"
  display_name = "Data"
  description  = "The compose services' data ($DATA_DIR = /data, named volumes). Persistent = kept (server snapshots). Fresh = empty on every start (docker compose down -v, /data emptied) — the project's autostart builds it up again. Code and the workspace itself always persist."
  type         = "string"
  default      = "persistent"
  mutable      = true
  order        = 5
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
  description  = "Port of the dev server (or the compose service published on the workspace) -> the \"App\" button (owner only). More ports: App shares, e.g. 3001=private."
  type         = "number"
  default      = "3000"
  mutable      = true
  order        = 6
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
  order        = 7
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
  order        = 8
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
# workspace. "None" hides user + password and leaves out $PG*, the pgAdmin entry and the sync.
data "coder_parameter" "database" {
  name         = "database"
  display_name = "Database"
  description  = "PostgreSQL from the project's compose file, with the user and password below ($PGUSER / $PGPASSWORD, listed in the central pgAdmin) — or none."
  type         = "string"
  default      = "postgres"
  mutable      = true
  order        = 9
  option {
    name  = "PostgreSQL"
    value = "postgres"
  }
  option {
    name  = "None"
    value = "none"
  }
}

data "coder_parameter" "db_user" {
  count        = data.coder_parameter.database.value == "postgres" ? 1 : 0
  name         = "db_user"
  display_name = "Database user"
  description  = "$PGUSER — the postgres superuser of the compose file. A change creates the new user in the database on the next start (the old one stays)."
  type         = "string"
  default      = "admin"
  mutable      = true
  order        = 10
  validation {
    regex = "^[a-z_][a-z0-9_]{0,62}$"
    error = "Lowercase letters, digits and _ (not starting with a digit)."
  }
}

data "coder_parameter" "db_password" {
  count        = data.coder_parameter.database.value == "postgres" ? 1 : 0
  name         = "db_password"
  display_name = "Database password"
  description  = "$PGPASSWORD — own password of this workspace's database; needed to open it in pgAdmin. A change is set in the database on the next start."
  type         = "string"
  mutable      = true
  order        = 11
  # no default = required in the form; the empty alternative only lets the template import
  # (a dry run with empty values) pass
  validation {
    regex = "^$|^[A-Za-z0-9._~!@#%^*+=-]{8,64}$"
    error = "8-64 characters: letters, digits and . _ ~ ! @ # % ^ * + = - (no quotes, spaces or $)."
  }
}

# Free environment variables: one KEY=value per line, # starts a comment. They are set in every
# shell, the startup script and so for `docker compose` (${KEY} in compose.yaml). Visible to the
# owner and Coder admins like every parameter — dev settings, not real secrets.
data "coder_parameter" "env_vars" {
  name         = "env_vars"
  display_name = "Environment variables"
  description  = "One KEY=value per line (# = comment), taken literally (no quotes needed). Set in every terminal and for docker compose ($${KEY} in compose.yaml). The template's own variables (PG*, DATA_DIR, GIT_*, ...) win. Visible to Coder admins — no real secrets. A change restarts the workspace."
  type         = "string"
  form_type    = "textarea"
  default      = ""
  mutable      = true
  order        = 12
  validation {
    regex = "^(?:[ \\t]*(?:#[^\\n]*|[A-Za-z_][A-Za-z0-9_]*=[^\\n]*)?[ \\t\\r]*(?:\\n|$))*$"
    error = "One KEY=value per line (KEY: letters, digits, _; not starting with a digit), or a # comment."
  }
}

# Collector for the central logs + metrics: only offered where the service workspace runs them.
data "coder_parameter" "observability" {
  count        = var.observability == "true" ? 1 : 0
  name         = "observability"
  display_name = "Central logs & metrics"
  description  = "Sends the logs (label logs.central=true) and metrics (label metrics.central=<port>) of labelled compose services to \"Logs & metrics\" (Grafana in the service workspace). Unlabelled containers are never collected."
  type         = "bool"
  default      = "true"
  mutable      = true
  order        = 13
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
  # Claude runs in ~/work, always: its conversations, trust and memory are per folder and must
  # survive a repository change (the workspace starts without a repository, gets one later, ...).
  # The project (clone, git ref, starter, autostart, code-server) is ~/work/<repo>, ~/work without.
  claude_dir = "/home/coder/work"
  workdir    = local.repo_name == "" ? local.claude_dir : "${local.claude_dir}/${local.repo_name}"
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
  # Database (parameter): user + password only exist with postgres
  db          = data.coder_parameter.database.value == "postgres"
  db_user     = try(data.coder_parameter.db_user[0].value, "")
  db_password = try(data.coder_parameter.db_password[0].value, "")
  db_env = local.db ? {
    # the project's postgres (parameters): the compose file creates its user with these, published
    # on port 5432 of the workspace. No $PGDATABASE: psql then opens the database named like the
    # user — the one postgres creates when POSTGRES_DB is not set; `psql -d <db>` for the others.
    PGHOST     = "localhost"
    PGPORT     = "5432"
    PGUSER     = local.db_user
    PGPASSWORD = local.db_password
  } : {}
  # its paragraph in ~/.claude/coder-workspace.md (a local: template directives inside the
  # startup script's <<-EOT would stop Terraform from removing the indentation)
  md_database = local.db ? trimspace(<<-EOT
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
    - Schema changes: Liquibase is the standard tool here. Changesets as formatted SQL in
      `db/changelog/NNN-<what>.sql` (master `db/changelog.yaml`, includeAll in name order); a
      compose service `migrate` (image built from `db/Dockerfile`, Liquibase 5 + the
      PostgreSQL driver via lpm) runs `update` before the backend starts
      (`depends_on: migrate: condition: service_completed_successfully`). A schema change is
      always a NEW changeset — never edit one that has run (checksum error), never change the
      schema by hand (psql, pgAdmin), the app never creates tables itself (no ORM auto-DDL).
      Status: `docker compose run --rm migrate status --verbose`. A project without `db/` yet:
      set it up this way (the starter project shows the pattern).
    EOT
    ) : trimspace(<<-EOT
    - Database: none (parameter "Database" — the owner can switch it to PostgreSQL; then
      `$PGUSER` / `$PGPASSWORD` exist and the central pgAdmin lists port 5432). Do not add a
      database to the project without asking the owner.
    EOT
  )
  # Free environment variables (parameter): KEY=value lines, # comments; the last one of a key wins
  env_lines = [for l in split("\n", replace(data.coder_parameter.env_vars.value, "\r", "")) : trimspace(l)]
  env_pairs = { for l in local.env_lines : trimspace(split("=", l)[0]) => join("=", slice(split("=", l), 1, length(split("=", l))))... if l != "" && !startswith(l, "#") && strcontains(l, "=") }
  user_env  = { for k, v in local.env_pairs : k => v[length(v) - 1] }
  # Starter project (parameters): files by path, written on a start into an EMPTY project folder
  starter_backend  = data.coder_parameter.starter_backend.value
  starter_frontend = data.coder_parameter.starter_frontend.value
  starter_on       = local.starter_backend != "none" || local.starter_frontend != "none"
  starter_vars = {
    db            = local.db
    backend       = local.starter_backend != "none"
    frontend      = local.starter_frontend != "none"
    backend_name  = { none = "", fastapi = "Python (FastAPI)", node = "Node (plain http)", spring = "Java (Spring Boot, Maven)" }[local.starter_backend]
    frontend_name = { none = "", js = "JavaScript (plain)", react = "React + Vite" }[local.starter_frontend]
  }
  # static files: one folder per choice (+ the database variant of Spring, + Liquibase with a database)
  starter_dirs = compact([
    local.starter_backend == "none" ? "" : "backend-${local.starter_backend}",
    local.starter_backend == "spring" ? (local.db ? "backend-spring-db" : "backend-spring-nodb") : "",
    local.starter_frontend == "none" ? "" : "frontend-${local.starter_frontend}",
    local.db ? "database-postgres" : "",
  ])
  starter_static = merge({}, [for d in local.starter_dirs :
    { for f in fileset("${path.module}/starter/${d}", "**") : f => file("${path.module}/starter/${d}/${f}") }
  ]...)
  starter_files = !local.starter_on ? {} : merge(local.starter_static, {
    "compose.yaml"        = templatefile("${path.module}/starter/compose.yaml.tftpl", local.starter_vars)
    "README.md"           = templatefile("${path.module}/starter/README.md.tftpl", local.starter_vars)
    ".gitignore"          = ".env\n.data/\nnode_modules/\ndist/\n__pycache__/\ntarget/\n"
    ".env.example"        = local.db ? "# Settings for docker compose on another host: copy to .env (gitignored).\n# In the workspace these come from its parameters.\nPGUSER=app\nPGPASSWORD=change-me\n" : "# Settings for docker compose: copy to .env (gitignored).\n"
    ".coder/autostart.sh" = "#!/bin/bash\n# Runs on every workspace start (Coder template docker-compose-dev), from the project folder.\nset -e\n[ -f .env ] || [ ! -f .env.example ] || cp .env.example .env\ndocker compose up -d --build\n"
    }, local.starter_backend == "none" ? {} : {
    "backend/.dockerignore" = "node_modules/\n__pycache__/\n.venv/\ntarget/\n"
    }, local.starter_backend != "spring" ? {} : {
    "backend/pom.xml" = templatefile("${path.module}/starter/pom.xml.tftpl", local.starter_vars)
    }, local.starter_frontend == "none" ? {} : {
    "frontend/.dockerignore" = "node_modules/\ndist/\n"
    "frontend/nginx.conf"    = templatefile("${path.module}/starter/nginx.conf.tftpl", local.starter_vars)
  })
  # one line per file for the startup script: written only where nothing is (never overwrites)
  starter_writes = join("\n", [for p, c in local.starter_files : "write_new '${p}' '${base64encode(c)}'"])
  # Collector (Grafana Alloy) in this workspace's Docker: containers labelled logs.central=true
  # (logs) / metrics.central=<port> (+ optional metrics.path, default /metrics) go to the service
  # workspace's intake filter, with owner, workspace, project, service, container as labels.
  collect     = var.observability == "true" && try(data.coder_parameter.observability[0].value, "false") == "true"
  intake      = "http://${var.pgadmin_ip}:${var.observability_port}"
  alloy_conf  = <<-EOT
    discovery.docker "containers" {
      host = "unix:///var/run/docker.sock"
    }

    // labels every target gets: compose project + service, container name
    discovery.relabel "logs" {
      targets = discovery.docker.containers.targets
      rule {
        source_labels = ["__meta_docker_container_label_logs_central"]
        regex         = "true"
        action        = "keep"
      }
      rule {
        source_labels = ["__meta_docker_container_label_com_docker_compose_project"]
        target_label  = "project"
      }
      rule {
        source_labels = ["__meta_docker_container_label_com_docker_compose_service"]
        target_label  = "service"
      }
      rule {
        source_labels = ["__meta_docker_container_name"]
        regex         = "/(.*)"
        target_label  = "container"
      }
    }

    loki.source.docker "containers" {
      host       = "unix:///var/run/docker.sock"
      targets    = discovery.relabel.logs.output
      forward_to = [loki.write.central.receiver]
    }

    loki.write "central" {
      endpoint {
        url = "${local.intake}/loki/api/v1/push"
      }
      external_labels = { owner = "${local.owner}", workspace = "${local.ws}" }
    }

    discovery.relabel "metrics" {
      targets = discovery.docker.containers.targets
      rule {
        source_labels = ["__meta_docker_container_label_metrics_central"]
        regex         = "[0-9]+"
        action        = "keep"
      }
      rule {
        source_labels = ["__meta_docker_network_ip", "__meta_docker_container_label_metrics_central"]
        separator     = ":"
        target_label  = "__address__"
      }
      rule {
        source_labels = ["__meta_docker_container_label_metrics_path"]
        regex         = "(.+)"
        target_label  = "__metrics_path__"
      }
      rule {
        source_labels = ["__meta_docker_container_label_com_docker_compose_project"]
        target_label  = "project"
      }
      rule {
        source_labels = ["__meta_docker_container_label_com_docker_compose_service"]
        target_label  = "service"
      }
      rule {
        source_labels = ["__meta_docker_container_name"]
        regex         = "/(.*)"
        target_label  = "container"
      }
    }

    prometheus.scrape "containers" {
      targets         = discovery.relabel.metrics.output
      scrape_interval = "30s"
      forward_to      = [prometheus.remote_write.central.receiver]
    }

    prometheus.remote_write "central" {
      endpoint {
        url = "${local.intake}/api/v1/write"
      }
      external_labels = { owner = "${local.owner}", workspace = "${local.ws}" }
    }
  EOT
  # entry of this workspace in the central pgAdmin (servers.json format, no password)
  pgadmin_file = "${var.pgadmin_dir}/servers.d/${local.owner}--${local.ws}.json"
  pgadmin_entry = jsonencode({
    Name                 = local.ws
    Group                = local.owner
    Host                 = "coder-${local.owner}-${local.ws}"
    Port                 = 5432
    MaintenanceDB        = "postgres" # always there; pgAdmin lists every database of the server
    Username             = local.db_user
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
  count            = var.pgadmin_dir != "" && local.db ? data.coder_workspace.me.start_count : 0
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
  # free variables (parameter) first: the template's own ones win
  env = merge(local.user_env, {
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
  }, local.db_env)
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
    # Collector for the central logs + metrics (parameter): recreated on every start, so a new
    # image or setting takes effect; removed when switched off.
    docker rm -f coder-collector >/dev/null 2>&1 || true
    if [ "${local.collect}" = "true" ]; then
      mkdir -p "$HOME/.config/coder-collector"
      echo '${base64encode(local.alloy_conf)}' | base64 -d > "$HOME/.config/coder-collector/config.alloy"
      docker run -d --name coder-collector --restart unless-stopped --network host \
        -v /var/run/docker.sock:/var/run/docker.sock:ro \
        -v "$HOME/.config/coder-collector:/etc/alloy:ro" \
        ${var.alloy_image} run --server.http.listen-addr=127.0.0.1:12345 \
        --storage.path=/var/lib/alloy/data /etc/alloy/config.alloy >/dev/null \
        || echo "WARNING: the log/metrics collector did not start — docker logs coder-collector"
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
    # Starter project (parameters): only into a project folder that holds nothing but what a new
    # GitHub repository brings (.git, README, LICENSE, .gitignore) — and even then a file that is
    # there is never overwritten. Not committed: that is the owner's (or Claude's) call.
    if [ "${local.starter_on}" = "true" ] && [ -d "${local.workdir}" ]; then
      others=$(ls -A "${local.workdir}" | grep -vxE '\.git|README(\.md)?|LICENSE(\.md|\.txt)?|\.gitignore' || true)
      if [ -z "$others" ]; then
        write_new() { [ -e "$1" ] && return 0; mkdir -p "$(dirname "$1")"; echo "$2" | base64 -d > "$1"; }
        ( cd "${local.workdir}"
          ${indent(10, local.starter_writes)}
          chmod +x .coder/autostart.sh
        )
        echo "starter project written to ${local.workdir} (backend: ${local.starter_backend}, frontend: ${local.starter_frontend}, database: ${data.coder_parameter.database.value})"
      fi
    fi
    # What every Claude session should know about this workspace: a managed file, imported by
    # ~/.claude/CLAUDE.md (your own notes there stay untouched).
    mkdir -p "$HOME/.claude" "$HOME/.local/state"
    cat > "$HOME/.claude/coder-workspace.md" <<'MD'
    # This Coder workspace (managed by the template docker-compose-dev — rewritten on every start)

    - Workspace `${local.ws}` of `${local.owner}`, a container on the DEV server. Claude runs in
      `${local.claude_dir}` (its conversations, trust and memory live there and survive a repository
      change); the project folder is `${local.workdir}`${local.workdir == local.claude_dir ? "" : " — the git root: work in there (cd), its CLAUDE.md applies there"}.
      The home (/home/coder) persists (server snapshots); everything outside it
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
      the parameters in Coder (workspace settings); it restarts the workspace. Prefer ONE port
      for the browser (the frontend forwards /api/ to the backend: no CORS, one origin); a
      service that must be opened on its own (admin UI, API docs, Vite dev server) gets its
      own published port — ask the owner to add it to App shares (`3001=private` = only the
      owner, like the App button) instead of assuming a URL exists.
    - Apps that log in against Authentik themselves: the issuer is `$OIDC_ISSUER_BASE` + the
      client id `coder-<name>` (declared by the owner in Ansible: coder_oidc_apps); share the
      port as public.
    ${local.md_database}
    - Environment variables of the owner (parameter, KEY=value lines): ${length(local.user_env) == 0 ? "none set" : join(", ", sort(keys(local.user_env)))}.
      They are set in every shell and for `docker compose` (`$${KEY}` in compose.yaml); pass
      them on to a service under `environment:`. Changing them is the owner's job (workspace
      settings, restarts the workspace) — do not write them into files in git.
    - Starter project (parameters "Starter: backend/frontend", now `${local.starter_backend}` /
      `${local.starter_frontend}`): written once into an EMPTY project folder on a start —
      compose.yaml, backend/ (GET /api/hello, /api/db), frontend/ (nginx on port 3000, forwards
      /api/), db/ (Liquibase, with a database), .coder/autostart.sh, README.md. Dockerfiles are
      multi-stage where there is a build step (React, Spring/Maven): build stage + slim runtime. After that it is ordinary project code; the
      parameters do nothing more.
    - Memory (parameter) covers the workspace AND all its containers.
    - Central logs & metrics (${local.collect ? "ON in this workspace" : "OFF in this workspace (parameter)"}): a collector in this
      workspace's Docker sends LABELLED compose services to "Logs & metrics" (Grafana in the
      service workspace, every Coder user can look). Opt-in per service in the compose file:
      `labels: { logs.central: "true" }` (its stdout/stderr), `metrics.central: "<port>"` (+
      optional `metrics.path: "/metrics"`) for a Prometheus endpoint inside the container. Label
      app services (backend, frontend), not databases or helpers. Never log secrets. In Grafana:
      Loki `{workspace="${local.ws}", service="backend"}`, Prometheus `{workspace="${local.ws}"}`.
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
    if [ "${local.db}" = "true" ]; then
      "$HOME/.local/bin/pg-sync-user" || true
    else
      rm -f "$HOME/.local/bin/pg-sync-user"
    fi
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
  # attach to the session (Remote Control: the same conversation in the Claude app). On the
  # first start the button can be opened while the startup script still installs Claude Code /
  # clones the project — wait for both (max. 5 min) instead of failing into a bare shell.
  command = "for i in $(seq 150); do [ -x \"$HOME/.local/bin/claude\" ] && [ -d ${local.workdir} ] && break; [ $i = 1 ] && echo 'Waiting for the workspace start (installing Claude Code, cloning the project) ...'; sleep 2; done; tmux new-session -A -s claude -c ${local.claude_dir} \"$HOME/.local/bin/claude --continue --rc '${local.ws}' || $HOME/.local/bin/claude --rc '${local.ws}'; exec bash\""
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
  # NOT restarted by Docker itself (host reboot, daemon restart): a Sysbox container that Docker
  # brings back on its own comes up with its root filesystem unmapped (everything owned by
  # nobody, sudo broken, the startup script fails — seen on every DEV reboot). Started again
  # through Coder (Stop/Start, a fresh container) it is fine. After a reboot the workspace
  # therefore waits, stopped, for its owner's Start.
  restart = "no"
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
