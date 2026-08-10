# konfig-state: desired state for the acme fleet.
#
# Configuration as code: edit here, open a pull request, merge. The controlplane
# reconciles every agent to match this repository on each synchronisation.
# Anything removed here is removed there.
#
# Assumes a Debian or Ubuntu fleet (apt and systemd). See README.md for the
# fleet model and how to adapt to other distributions.

# Baseline: applied to every host (an empty selector matches all).
profile "baseline" {
  priority = 0
  document = "profiles/baseline.hcl"

  include "hardening" {
    args = { permit_root = "no" }
  }

  include "observability" {
    args = { version = "1.8.2" }
  }

  include "fail2ban" {
    args = { bantime = "1h" }
  }
}

# Edge tier: traefik reverse proxy and TLS terminator (role=edge).
profile "edge" {
  priority = 10
  document = "profiles/edge.hcl"
  requirement {
    fact     = "role"
    operator = "equals"
    value    = "edge"
  }

  include "firewall" {
    args = { ports = "22, 80, 443" }
  }
}

# Application tier (role=application).
profile "application" {
  priority = 10
  document = "profiles/application.hcl"
  requirement {
    fact     = "role"
    operator = "equals"
    value    = "application"
  }

  include "firewall" {
    args = { ports = "22, 8080" }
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

  include "firewall" {
    args = { ports = "22, 5432" }
  }
}

# Cache tier: redis (role=cache).
profile "cache" {
  priority = 10
  document = "profiles/cache.hcl"
  requirement {
    fact     = "role"
    operator = "equals"
    value    = "cache"
  }

  include "firewall" {
    args = { ports = "22, 6379" }
  }
}

# Shared data, exposed to documents as value.<key>.

# Fleet-wide defaults (match every host). environment defaults to development so
# value.environment always resolves; the environment-scoped values override it.
value "fleet" {
  priority = 0
  data = {
    organisation        = "acme"
    environment         = "development"
    timezone            = "UTC"
    administrator_email = "ops@acme.example"
    log_level           = "info"
    database_host       = "database.acme.internal"
    cache_host          = "cache.acme.internal"
    application_host    = "application.acme.internal"
    traefik_version     = "3.3.1"
    application_version = "1.10.2"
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

# Host hardening (currently the sshd drop-in).
module "hardening" {
  document = "modules/hardening.hcl"
  parameter "permit_root" {
    default = "no"
  }
}

# Metrics: the node_exporter, scraped by your monitoring stack.
module "observability" {
  document = "modules/observability.hcl"
  parameter "version" {
    default = "1.8.2"
  }
}

# Host firewall (nftables). Ports are a comma-separated TCP list, per tier.
module "firewall" {
  document = "modules/firewall.hcl"
  parameter "ports" {
    default = "22"
  }
}

# Brute-force protection (fail2ban) for the ssh service.
module "fail2ban" {
  document = "modules/fail2ban.hcl"
  parameter "bantime" {
    default = "1h"
  }
}

# Runtime behaviour, declared here like everything else.

# When a beacon reports a service down (the beacon blocks in the edge and
# application profiles), re-converge that host so desired state brings the
# service back.
reactor "self-heal" {
  category = "beacon"
  event    = "service_down"
  action   = "converge"
}

# Ordered rollout across the tiers: the database first, then the application a
# quarter at a time, then the edge. Trigger it with:
# konfig orchestrations run rolling-deploy
orchestration "rolling-deploy" {
  step "migrate-database" {
    function = "converge"
    requirement {
      fact     = "role"
      operator = "equals"
      value    = "database"
    }
  }

  step "restart-application" {
    function = "converge"
    batch    = "25%"
    require  = ["migrate-database"]
    requirement {
      fact     = "role"
      operator = "equals"
      value    = "application"
    }
  }

  step "reload-edge" {
    function = "converge"
    require  = ["restart-application"]
    requirement {
      fact     = "role"
      operator = "equals"
      value    = "edge"
    }
  }
}

# Enforce desired state every night, so out-of-band drift never lasts more than
# a day even between the controlplane's own drift checks.
schedule "nightly-converge" {
  cron     = "0 3 * * *"
  function = "converge"
}

# A legacy database host managed over SSH rather than with an agent. It carries
# the same role and environment facts, so the database profile targets it too
# once the SSH executor lands.
ssh_host "legacy-database" {
  address = "10.0.0.20"
  user    = "ops"
  facts = {
    role        = "database"
    environment = "production"
  }
}
