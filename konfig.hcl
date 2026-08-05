# konfig-state — desired state for the acme fleet.
#
# Config as code: edit here, open a PR, merge. The controlplane reconciles every
# agent to match this repo on each sync — anything removed here is removed there.
#
# Assumes a Debian/Ubuntu fleet (apt + systemd), the common real-world case.
# See README.md for the fleet model and how to adapt to other distros.

# --- baseline: applied to every host (empty selector matches all) ---
profile "baseline" {
  priority = 0
  document = "profiles/baseline.hcl"

  include "ssh-hardening" {
    args = { permit_root = "no" }
  }
  include "node-exporter" {
    args = { version = "1.8.2" }
  }
}

# --- web tier: traefik edge router (role=web) ---
profile "web" {
  priority = 10
  document = "profiles/web.hcl"
  requirement {
    fact     = "role"
    operator = "equals"
    value    = "web"
  }
}

# --- database tier: postgresql (role=db) ---
profile "database" {
  priority = 10
  document = "profiles/database.hcl"
  requirement {
    fact     = "role"
    operator = "equals"
    value    = "db"
  }
}

# --- shared data, exposed to documents as value.<key> ---

# fleet-wide defaults (match every host). env defaults to development so
# value.env always resolves; the env-scoped values below override it.
value "fleet" {
  priority = 0
  data = {
    org             = "acme"
    env             = "development"
    timezone        = "UTC"
    admin_email     = "ops@acme.example"
    log_level       = "info"
    traefik_version = "3.3.1"
  }
}

# production overrides, targeted by the env fact
value "production" {
  priority = 10
  data = {
    env       = "production"
    log_level = "warn"
  }
  requirement {
    fact     = "env"
    operator = "equals"
    value    = "prod"
  }
}

# staging overrides
value "staging" {
  priority = 10
  data = {
    env       = "staging"
    log_level = "debug"
  }
  requirement {
    fact     = "env"
    operator = "equals"
    value    = "staging"
  }
}

# --- reusable modules, included by profiles above ---
module "ssh-hardening" {
  document = "modules/ssh-hardening.hcl"
  parameter "permit_root" {
    default = "no"
  }
}

module "node-exporter" {
  document = "modules/node-exporter.hcl"
  parameter "version" {
    default = "1.8.2"
  }
}
