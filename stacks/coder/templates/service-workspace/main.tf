# Coder template "service-workspace": ONE workspace with applications shared by every Coder user
# (first: pgAdmin for the databases of the docker-compose-dev workspaces). roles/coder creates
# it for services_owner (coder_services_*) when it is missing.
#   - an agent container (Coder's way in: the app buttons, VS Code + terminal for the owner) +
#     one container per application that shares the agent's network namespace (sidecar): each
#     app listens on its own port of the agent's localhost — the applications need no agent
#   - access = Coder: the apps are shared "authenticated" (every Coder user)
#   - one instance only: containers only for services_owner (the agent has a fixed address);
#     a workspace of anyone else stays empty
#   - runs all the time (roles/coder: coder_services_idle_minutes 0 — only its owner could start
#     a stopped one)
#   - central logs + metrics of the workspace apps (observability): Loki + Prometheus + Grafana
#     ("Logs & metrics" button) + an intake filter on the workspace address that only lets the
#     collectors in the docker-compose-dev workspaces DELIVER data (see the end of this file)
#
# pgAdmin: desktop mode (no login of its own), saving passwords off — whoever connects to a
# workspace database needs its password (parameter of that workspace). The workspace sits on
# the workspace network with a fixed address: roles/hardening lets exactly that address reach
# port 5432 of the workspaces (they cannot reach each other). The entries come from the running
# workspaces (their template writes <pgadmin_dir>/servers.d/<owner>--<workspace>.json on start,
# removes it on stop); a loader in the pgAdmin container loads them whenever the folder changes.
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
variable "network" {}
variable "workspace_image" {
  description = "Image of the agent container"
}
variable "services_owner" {
  description = "The only Coder user who may build this workspace"
}
variable "pgadmin_dir" {
  description = "Host folder: data/ (pgAdmin's own data) + servers.d/ (entries of the workspaces)"
}
variable "pgadmin_ip" {
  description = "Fixed address of the service workspace (agent container; its apps share its network namespace) on the workspace network — the firewall allows it -> :5432"
}
variable "pgadmin_image" {}
# Central logs + metrics of the workspace apps (roles/coder: coder_observability_*)
variable "observability" {
  description = "\"true\": Loki + Prometheus + Grafana + the intake filter run here"
  default     = "false"
}
variable "observability_dir" {
  description = "Host folder (cache volume, no snapshots): loki/ + prometheus/"
  default     = ""
}
variable "observability_port" {
  description = "Port of the intake filter on the workspace address (the firewall lets the workspaces reach it)"
  default     = "3500"
}
variable "observability_retention" { default = "7d" }
variable "grafana_dir" {
  description = "Host folder of Grafana's own data"
  default     = ""
}
variable "loki_image" { default = "" }
variable "gateway_image" { default = "" }
variable "prometheus_image" { default = "" }
variable "grafana_image" { default = "" }
# Unused here; roles/coder passes the same variables to every template.
variable "alloy_image" { default = "" }
variable "homes_dir" { default = "" }
variable "wsdb_dir" { default = "" }
variable "docker_dir" { default = "" }
variable "data_dir" { default = "" }
variable "oidc_issuer_base" { default = "" }
variable "playwright_mcp_image" { default = "" }
variable "apps_domain" { default = "" }

provider "coder" {
  url = var.agent_url
}
provider "docker" {}

data "coder_provisioner" "me" {}
data "coder_workspace" "me" {}
data "coder_workspace_owner" "me" {}

locals {
  owner = lower(data.coder_workspace_owner.me.name)
  ws    = lower(data.coder_workspace.me.name)
  # only services_owner gets containers — anyone else's workspace of this template stays empty
  # (no second pgAdmin, no clash over its fixed address). Not a precondition: Coder's dry runs
  # run as other owners ("default" on push, the creating admin on `coder create`) and must pass.
  allowed = local.owner == lower(var.services_owner)
  run     = local.allowed ? data.coder_workspace.me.start_count : 0
  pgadmin_port = 5050

  # ---- central logs + metrics (Loki, Prometheus, Grafana, intake filter) ----
  # all on the agent's localhost (sidecars) — only the filter listens on the workspace address
  obs          = var.observability == "true" ? local.run : 0
  loki_port    = 3100
  prom_port    = 9090
  grafana_port = 3000
  # Grafana's own URL (Coder subdomain app): its CSRF check compares the browser's origin with it
  grafana_url = var.apps_domain == "" ? "" : "https://grafana--main--${local.ws}--${local.owner}.${var.apps_domain}/"

  # the filter: the workspaces may only DELIVER (Loki push, Prometheus remote write) — reading
  # the data (queries, the APIs) is only possible from here, i.e. through Grafana
  gateway_conf = <<-EOT
    server {
      listen ${var.observability_port};
      client_max_body_size 16m;
      location = /loki/api/v1/push {
        limit_except POST { deny all; }
        proxy_pass http://127.0.0.1:${local.loki_port};
      }
      location = /api/v1/write {
        limit_except POST { deny all; }
        proxy_pass http://127.0.0.1:${local.prom_port};
      }
      location / { return 403; }
    }
  EOT

  loki_conf = <<-EOT
    auth_enabled: false
    server:
      http_listen_address: 127.0.0.1
      http_listen_port: ${local.loki_port}
      grpc_listen_address: 127.0.0.1
      grpc_listen_port: 9095
      log_level: warn
    common:
      instance_addr: 127.0.0.1
      path_prefix: /loki
      replication_factor: 1
      ring:
        kvstore:
          store: inmemory
      storage:
        filesystem:
          chunks_directory: /loki/chunks
          rules_directory: /loki/rules
    schema_config:
      configs:
        - from: "2026-01-01"
          store: tsdb
          object_store: filesystem
          schema: v13
          index:
            prefix: index_
            period: 24h
    limits_config:
      retention_period: ${var.observability_retention}
      reject_old_samples: true
      reject_old_samples_max_age: ${var.observability_retention}
      allow_structured_metadata: true
      volume_enabled: true
    compactor:
      working_directory: /loki/compactor
      retention_enabled: true
      delete_request_store: filesystem
    analytics:
      reporting_enabled: false
  EOT

  # remote write only (no scrape jobs of its own): the collectors in the workspaces send
  prom_conf = <<-EOT
    global:
      evaluation_interval: 1m
  EOT

  grafana_datasources = <<-EOT
    apiVersion: 1
    datasources:
      - name: Loki
        uid: loki
        type: loki
        access: proxy
        url: http://127.0.0.1:${local.loki_port}
        isDefault: true
      - name: Prometheus
        uid: prometheus
        type: prometheus
        access: proxy
        url: http://127.0.0.1:${local.prom_port}
  EOT

  # pgAdmin loader: whenever /servers.d changes, all entries replace pgAdmin's server list
  # (runs as root beside pgAdmin; pgAdmin's database belongs to uid 1000 -> su-exec)
  pgadmin_loader = <<-EOT
    #!/bin/sh
    while [ ! -f /var/lib/pgadmin/pgadmin4.db ]; do sleep 2; done
    sleep 5
    last=""
    while true; do
      now=$(cat /servers.d/*.json 2>/dev/null | md5sum)
      if [ "$now" != "$last" ]; then
        /venv/bin/python3 -c '
    import glob, json, sys
    servers = {}
    for f in sorted(glob.glob("/servers.d/*.json")):
        try:
            servers[str(len(servers) + 1)] = json.load(open(f))
        except Exception as e:
            print("skipped", f, e, file=sys.stderr)
    json.dump({"Servers": servers}, sys.stdout)
    ' > /tmp/servers.json
        chmod 644 /tmp/servers.json
        if (cd /pgadmin4 && su-exec 1000:1000 /venv/bin/python3 setup.py load-servers /tmp/servers.json --replace) >/tmp/load-servers.log 2>&1; then
          echo "$(date -Iseconds) loaded $(grep -o '"Host"' /tmp/servers.json | wc -l) database(s)"
          last="$now"
        else
          echo "$(date -Iseconds) load-servers failed: $(tail -3 /tmp/load-servers.log)"
        fi
      fi
      sleep 5
    done
  EOT
}

# host folders (created from inside the coder container as uid 1000; pgAdmin runs as that uid)
resource "terraform_data" "prepare" {
  triggers_replace = [var.pgadmin_dir]
  provisioner "local-exec" {
    command = "mkdir -p '${var.pgadmin_dir}/data' '${var.pgadmin_dir}/servers.d'"
  }
}

# ---- agent -----------------------------------------------------------------------------------
# Coder's app proxy always dials the AGENT (its tailnet address, the app's port) — an app must
# listen on the agent's localhost. So the application containers share the agent container's
# network namespace (network_mode container:..., the sidecar pattern): every app listens on
# 127.0.0.1:<own port> there and is not reachable from any network.
resource "coder_agent" "main" {
  arch = data.coder_provisioner.me.arch
  os   = "linux"

  metadata {
    display_name = "Databases in pgAdmin"
    key          = "servers"
    script       = "ls /servers.d/*.json 2>/dev/null | wc -l"
    interval     = 30
    timeout      = 2
  }
  metadata {
    display_name = "RAM"
    key          = "mem"
    script       = "coder stat mem"
    interval     = 10
    timeout      = 1
  }
}

module "code-server" {
  count    = local.run
  source   = "registry.coder.com/coder/code-server/coder"
  version  = "1.6.0"
  agent_id = coder_agent.main.id
  folder   = "/home/coder"
  order    = 1
}

# The agent container holds the network namespace of the whole workspace: on the workspace
# network with the fixed address the firewall lets through to port 5432 of the workspaces
# (pgAdmin connects from here).
resource "docker_container" "agent" {
  count      = local.run
  image      = var.workspace_image
  restart    = "unless-stopped"
  name       = "coder-${local.owner}-${local.ws}"
  hostname   = local.ws
  entrypoint = ["sh", "-c", coder_agent.main.init_script]
  env        = ["CODER_AGENT_TOKEN=${coder_agent.main.token}"]
  memory     = 1024
  networks_advanced {
    name         = var.network
    ipv4_address = var.pgadmin_ip
  }
  volumes {
    container_path = "/servers.d"
    host_path      = "${var.pgadmin_dir}/servers.d"
    read_only      = true
  }
  labels {
    label = "coder.owner"
    value = local.owner
  }
  labels {
    label = "coder.workspace_id"
    value = data.coder_workspace.me.id
  }
  depends_on = [terraform_data.prepare]
}

# ---- pgAdmin ---------------------------------------------------------------------------------
resource "coder_app" "pgadmin" {
  agent_id     = coder_agent.main.id
  slug         = "pgadmin"
  display_name = "pgAdmin"
  icon         = "/icon/database.svg"
  url          = "http://localhost:${local.pgadmin_port}"
  subdomain    = true
  share        = "authenticated"
  order        = 2
  healthcheck {
    url       = "http://localhost:${local.pgadmin_port}/misc/ping"
    interval  = 10
    threshold = 30
  }
}

resource "docker_container" "pgadmin" {
  count   = local.run
  image   = var.pgadmin_image
  restart = "unless-stopped"
  name    = "coder-${local.owner}-${local.ws}-pgadmin"
  # shares the agent's network namespace (see above): pgAdmin on 127.0.0.1, its connections to
  # the workspace databases leave from the agent's fixed address
  network_mode = "container:${docker_container.agent[0].id}"
  # root only to start: the image's entrypoint switches pgAdmin to PUID/PGID; the loader runs
  # beside it, pgAdmin is the main process
  user       = "root"
  # desktop mode always offers the PSQL tool (ENABLE_PSQL is ignored there), and psql's \! is a
  # shell in this container — for every Coder user. Without the psql binary the tool cannot
  # start (whatever binary path someone sets); pg_dump/pg_restore (backup/restore) stay.
  entrypoint = ["sh", "-c", "rm -f /usr/local/pgsql-*/psql /usr/local/pgsql-*/bin/psql; /usr/local/bin/pgadmin-loader & exec /entrypoint.sh"]
  upload {
    file       = "/usr/local/bin/pgadmin-loader"
    content    = local.pgadmin_loader
    executable = true
  }
  env = [
    "PUID=1000",
    "PGID=1000",
    # desktop mode = no login of its own (Coder decides who gets here); the image still wants a
    # first user for its setup, the desktop user is then used
    "PGADMIN_CONFIG_SERVER_MODE=False",
    "PGADMIN_CONFIG_MASTER_PASSWORD_REQUIRED=False",
    "PGADMIN_CONFIG_ALLOW_SAVE_PASSWORD=False",
    "PGADMIN_CONFIG_ENABLE_PSQL=False",
    "PGADMIN_DEFAULT_EMAIL=${data.coder_workspace_owner.me.email}",
    "PGADMIN_DEFAULT_PASSWORD=${data.coder_workspace.me.id}",
    "PGADMIN_LISTEN_ADDRESS=127.0.0.1",
    "PGADMIN_LISTEN_PORT=${local.pgadmin_port}",
    "PGADMIN_DISABLE_POSTFIX=1",
  ]
  memory = 1024
  volumes {
    container_path = "/var/lib/pgadmin"
    host_path      = "${var.pgadmin_dir}/data"
  }
  volumes {
    container_path = "/servers.d"
    host_path      = "${var.pgadmin_dir}/servers.d"
    read_only      = true
  }
  labels {
    label = "coder.owner"
    value = local.owner
  }
  labels {
    label = "coder.workspace_id"
    value = data.coder_workspace.me.id
  }
  depends_on = [terraform_data.prepare]
}


# ---- central logs + metrics ------------------------------------------------------------------
# Loki (logs) + Prometheus (metrics) store what the collectors in the workspaces deliver through
# the filter; Grafana shows both — for every Coder user (shared app, no login of its own:
# anonymous editor, Coder decides who gets here). All share the agent's network namespace;
# Loki, Prometheus and Grafana listen on its localhost only, the filter on the workspace
# address (port observability_port, opened in the firewall for the workspaces).
resource "coder_app" "grafana" {
  count        = var.observability == "true" ? 1 : 0
  agent_id     = coder_agent.main.id
  slug         = "grafana"
  display_name = "Logs & metrics"
  icon         = "/icon/grafana.svg"
  url          = "http://localhost:${local.grafana_port}"
  subdomain    = true
  share        = "authenticated"
  order        = 3
  healthcheck {
    url       = "http://localhost:${local.grafana_port}/api/health"
    interval  = 10
    threshold = 30
  }
}

resource "docker_container" "loki" {
  count        = local.obs
  image        = var.loki_image
  restart      = "unless-stopped"
  name         = "coder-${local.owner}-${local.ws}-loki"
  network_mode = "container:${docker_container.agent[0].id}"
  user         = "1000:1000"
  command      = ["-config.file=/etc/loki/coder.yaml"]
  memory       = 512
  upload {
    file    = "/etc/loki/coder.yaml"
    content = local.loki_conf
  }
  volumes {
    container_path = "/loki"
    host_path      = "${var.observability_dir}/loki"
  }
  labels {
    label = "coder.owner"
    value = local.owner
  }
  labels {
    label = "coder.workspace_id"
    value = data.coder_workspace.me.id
  }
}

resource "docker_container" "prometheus" {
  count        = local.obs
  image        = var.prometheus_image
  restart      = "unless-stopped"
  name         = "coder-${local.owner}-${local.ws}-prometheus"
  network_mode = "container:${docker_container.agent[0].id}"
  user         = "1000:1000"
  command = [
    "--config.file=/etc/prometheus/coder.yml",
    "--storage.tsdb.path=/prometheus",
    "--storage.tsdb.retention.time=${var.observability_retention}",
    "--web.listen-address=127.0.0.1:${local.prom_port}",
    "--web.enable-remote-write-receiver",
  ]
  memory = 512
  upload {
    file    = "/etc/prometheus/coder.yml"
    content = local.prom_conf
  }
  volumes {
    container_path = "/prometheus"
    host_path      = "${var.observability_dir}/prometheus"
  }
  labels {
    label = "coder.owner"
    value = local.owner
  }
  labels {
    label = "coder.workspace_id"
    value = data.coder_workspace.me.id
  }
}

resource "docker_container" "grafana" {
  count        = local.obs
  image        = var.grafana_image
  restart      = "unless-stopped"
  name         = "coder-${local.owner}-${local.ws}-grafana"
  network_mode = "container:${docker_container.agent[0].id}"
  user         = "1000:1000"
  memory       = 512
  env = concat([
    "GF_SERVER_HTTP_ADDR=127.0.0.1",
    "GF_SERVER_HTTP_PORT=${local.grafana_port}",
    # Coder decides who gets here: no login of its own, every visitor may explore + build dashboards
    "GF_AUTH_ANONYMOUS_ENABLED=true",
    "GF_AUTH_ANONYMOUS_ORG_ROLE=Editor",
    "GF_AUTH_DISABLE_LOGIN_FORM=true",
    "GF_AUTH_BASIC_ENABLED=false",
    "GF_USERS_ALLOW_SIGN_UP=false",
    "GF_ANALYTICS_REPORTING_ENABLED=false",
    "GF_ANALYTICS_CHECK_FOR_UPDATES=false",
    "GF_ANALYTICS_CHECK_FOR_PLUGIN_UPDATES=false",
    "GF_NEWS_NEWS_FEED_ENABLED=false",
    ], local.grafana_url == "" ? [] : ["GF_SERVER_ROOT_URL=${local.grafana_url}"])
  upload {
    file    = "/etc/grafana/provisioning/datasources/coder.yaml"
    content = local.grafana_datasources
  }
  volumes {
    container_path = "/var/lib/grafana"
    host_path      = var.grafana_dir
  }
  labels {
    label = "coder.owner"
    value = local.owner
  }
  labels {
    label = "coder.workspace_id"
    value = data.coder_workspace.me.id
  }
}

# the intake filter (see gateway_conf)
resource "docker_container" "gateway" {
  count        = local.obs
  image        = var.gateway_image
  restart      = "unless-stopped"
  name         = "coder-${local.owner}-${local.ws}-intake"
  network_mode = "container:${docker_container.agent[0].id}"
  memory       = 64
  upload {
    file    = "/etc/nginx/conf.d/default.conf"
    content = local.gateway_conf
  }
  labels {
    label = "coder.owner"
    value = local.owner
  }
  labels {
    label = "coder.workspace_id"
    value = data.coder_workspace.me.id
  }
  depends_on = [docker_container.loki, docker_container.prometheus]
}
