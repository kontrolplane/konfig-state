# konfig-state: desired state for the acme fleet.
#
# Configuration as code: edit here, open a pull request, merge. The controlplane
# reconciles every agent to match this repository on each sync. Anything removed
# here is removed there.
#
# Assumes a Debian or Ubuntu fleet (apt and systemd). See README.md for the
# fleet model and how to adapt to other distributions.

# Baseline: applied to every host (an empty selector matches all).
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

# Proxy tier: traefik edge router (role=proxy).
profile "proxy" {
  priority = 10
  document = "profiles/proxy.hcl"
  requirement {
    fact     = "role"
    operator = "equals"
    value    = "proxy"
  }
}

# Database tier: postgresql (role=database).
profile "database" {
  priority = 10
  document = "profiles/database.hcl"
  requirement {
    fact     = "role"
    operator = "equals"
    value    = "database"
  }
}

# Shared data, exposed to documents as value.<key>.

# Fleet-wide defaults (match every host). environment defaults to development so
# value.environment always resolves; the environment-scoped values below
# override it.
value "fleet" {
  priority = 0
  data = {
    organisation        = "acme"
    environment         = "development"
    timezone            = "UTC"
    administrator_email = "ops@acme.example"
    log_level           = "info"
    traefik_version     = "3.3.1"
  }
}

# Production overrides, targeted by the environment fact.
value "production" {
  priority = 10
  data = {
    environment = "production"
    log_level   = "warn"
  }
  requirement {
    fact     = "environment"
    operator = "equals"
    value    = "production"
  }
}

# Staging overrides.
value "staging" {
  priority = 10
  data = {
    environment = "staging"
    log_level   = "debug"
  }
  requirement {
    fact     = "environment"
    operator = "equals"
    value    = "staging"
  }
}

# Reusable modules, included by the profiles above.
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
