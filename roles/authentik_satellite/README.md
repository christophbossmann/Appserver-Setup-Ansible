# authentik_satellite — one Authentik for several hosts

Which Authentik a host uses is a setting of its **setup profile**: `authentik_controller`
(`group_vars/<profile>`), like `vpn_controller` for the tailnet.

| profile | `authentik_controller` | effect |
|---|---|---|
| prod_setup | the host itself | own Authentik, as before (`authentik_local`) |
| dev_setup | the PROD host | **no Authentik of its own**; its apps live in PROD's Authentik |

Derived in `group_vars/all/authentik.yml`: `authentik_local`, `authentik_edge_host` (the
hostname of the Authentik this host uses), `authentik_public_url`, `authentik_oidc_issuer_base`
and `authentik_client_suffix` (`''` locally, `-dev` on the DEV satellite). Every app's OIDC
config derives issuer and `client_id` from these (`coder-dev`, `grafana-dev`, …), so one
Authentik can hold the PROD app and its DEV twin.

## What the role does

**On the controller** (`authentik_local`): for every inventory host whose
`authentik_controller` is this host it renders `satellite-<global_host>.yaml` into the
Authentik blueprint folder — from **that host's variables** (`hostvars`: its
`authentik_forward_auth_apps`, `authentik_oauth_apps`, `caddy_services`, suffix). The
satellites' hostvars are the source of truth; the controller's run can always rebuild the
files (also after a restore). A host whose file is here but whose controller is no longer this
host gets the same file with `state: absent` — its providers, apps, scope mappings and outpost
go away. A host missing from the inventory (commented out) is **not touched**: its file stays.
Changed files are applied at once (`ak apply_blueprint`; discovery alone runs hourly).

**On the satellite** (`not authentik_local`):

1. writes its own `satellite-<global_host>.yaml` on the controller (`delegate_to`), so app
   changes land without a controller run, and applies it;
2. reads the token of its outpost `satellite-<global_host>` over the controller's API
   (bootstrap token, like `roles/authentik_bootstrap/tasks/ldap.yml`) — the outpost is created
   by the blueprint, bound to **only this host's forward-auth providers**;
3. runs the outpost as `goauthentik/proxy` (`stacks/authentik_outpost`, image follows
   `authentik_version`) on the loopback port the embedded outpost used to have —
   `caddy_authentik_outpost` (roles/caddy) stays the same; the container is recreated when the
   token changes. It talks to the controller over its **public https URL**, not over the
   tailnet (DEV and PROD still never reach each other there).

In `playbooks/server-all.yml` the own stack, `box_restore authentik` and
`authentik_bootstrap` run only where `authentik_local`; a satellite first retires its old
Authentik stack (`compose_retire`, data stays in `/opt/authentik` and `@authentik`) because the
outpost takes its port, then this role runs. The controller's run keeps the satellites' files.

## Switching

- **DEV onto PROD's Authentik:** PROD run `--tags authentik` first (creates the satellite's
  objects; the PROD apps are untouched), then DEV run `--tags authentik,monitoring,coder,caddy`
  (retire, outpost, Grafana/Coder with the new client_ids, Caddy without the authentik route).
- **Own Authentik on DEV again:** `authentik_controller: "{{ inventory_hostname }}"` and
  `authentik: external` back in its `caddy_services`; a DEV run starts the old stack with its
  data, a PROD run writes the `absent` version of the satellite file (objects removed).
- **PROD test on the DEV VM** (`prod_setup`): own Authentik, nothing on PROD.

## Gotchas

- **`sub` changes** when an app moves to another Authentik: Coder re-links by email on the
  first login (`user_links`), Grafana may need `oauth_allow_insecure_email_lookup` or the
  old user removed. Dozzle (headers only) is unaffected.
- **PROD's Authentik down = no login on DEV.** Break-glass: Coder's bootstrap admin
  (roles/coder), Grafana's local admin.
- Authentik upgrades are tested on DEV only in a PROD test now (`playbooks/authentik-upgrade.yml`
  refuses to run on a satellite).
- The client secrets of the DEV twins are the same vault values as the PROD apps' (one vault);
  a compromise of DEV therefore exposes them — distinct `vault_authentik_oauth_<name>_dev_secret`
  values would be the next hardening step.
