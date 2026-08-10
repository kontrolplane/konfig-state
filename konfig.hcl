# konfig-state: desired state for the acme fleet.
#
# Configuration as code: edit here, open a pull request, merge. The controlplane
# reconciles every agent to match this repository on each synchronisation.
# Anything removed here is removed there.
#
# The fleet is one application node backed by a single PostgreSQL node that
# ships nightly backups to an S3 store. Assumes a Debian or Ubuntu fleet (apt and
# systemd). See README.md for the model and how to adapt to other distributions.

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

# Application tier: a single application node (role=application).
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

# Database tier: a single PostgreSQL node that backs up to S3 (role=database).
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

    system_information_version = "0.1.0"

    # The database node and the application database/credentials.
    db_host         = "kontrolplane-postgresql-01"
    db_name         = "acme"
    db_app_user     = "acme"
    db_app_password = "acme-app-password"

    # The S3 store the database backs up to (the MinIO container). Demo
    # credentials; seal them (konfig seal) for anything real.
    s3_endpoint   = "http://kontrolplane-s3-01:9000"
    s3_bucket     = "backups"
    s3_access_key = "konfig"
    s3_secret_key = "konfig-secret"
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

# When a beacon reports a service down (the application and database profiles
# block one), re-converge that host so desired state brings the service back.
reactor "self-heal" {
  category = "beacon"
  event    = "service_down"
  action   = "converge"
}

# Ordered rollout: converge the database cluster first, then the application.
# Trigger it with: konfig orchestrations run rolling-deploy
orchestration "rolling-deploy" {
  step "converge-database" {
    function = "converge"
    requirement {
      fact     = "role"
      operator = "equals"
      value    = "database"
    }
  }

  step "converge-application" {
    function = "converge"
    require  = ["converge-database"]
    requirement {
      fact     = "role"
      operator = "equals"
      value    = "application"
    }
  }
}

# Enforce desired state every night, so out-of-band drift never lasts more than
# a day even between the controlplane's own drift checks. A function schedule
# fans the function out across every online agent on the cron.
schedule "nightly-converge" {
  cron     = "0 3 * * *"
  function = "converge"
}

# The other schedule kind: run an orchestration on a cron instead of a bare
# function. This triggers the rolling-deploy orchestration every Sunday at
# 04:00, converging the database first and then the application in order.
schedule "weekly-rollout" {
  cron          = "0 4 * * 0"
  orchestration = "rolling-deploy"
}
