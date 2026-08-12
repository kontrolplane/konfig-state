profile "baseline" {
  priority = 0
  document = "profiles/baseline.hcl"

  include "hardening" {
    args = {
      permit_root = "no"
      nofile      = "65535"
    }
  }

  include "observability" {
    args = { version = "1.8.2" }
  }

  include "timekeeping" {
    args = { pool = "time.cloudflare.com" }
  }
}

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

  include "backups" {
    args = {
      destination    = "/var/backups/postgresql"
      retention_days = "14"
    }
  }
}

# A tier the demonstration fleet has no host for: `in` matches either fact value,
# so one profile covers a storage and a backup tier.
profile "storage" {
  priority = 10
  document = "profiles/storage.hcl"

  requirement {
    fact     = "role"
    operator = "in"
    values   = ["storage", "backup"]
  }
}

value "fleet" {
  priority = 0

  data = {
    organisation               = "kontrolplane"
    environment                = "development"
    timezone                   = "UTC"
    administrator_email        = "ops@kontrolplane.example"
    log_level                  = "info"
    system_information_version = "1.0.0"
    db_host                    = "kontrolplane-postgresql-01"
    db_name                    = "kontrolplane"
    db_app_user                = "kontrolplane"
    db_app_password            = "kontrolplane-app-password"
  }
}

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

# Secrets never sit in the repository in the clear. A value can hold a marker the
# controlplane resolves as it dispatches: `ENC[...]` sealed with `konfig seal`, or
# a reference to the controlplane's own environment or filesystem. The console
# shows the marker, never the plaintext.
value "credentials" {
  priority = 10

  data = {
    db_backup_password = "env://KONFIG_DB_BACKUP_PASSWORD"
    grafana_api_key    = "file:///run/secrets/grafana_api_key"
    # db_replica_password = "ENC[7Y+24x3UpzaHVz79Zqj2JDLcQ9fCCYNg1qtE...]"
  }

  requirement {
    fact     = "role"
    operator = "equals"
    value    = "database"
  }
}

# `exists` targets hosts that report a fact at all, whatever its value: these
# hosts sit in a datacentre and pull its local mirror.
value "datacentre" {
  priority = 20

  data = {
    apt_mirror = "http://mirror.internal/debian"
  }

  requirement {
    fact     = "datacenter"
    operator = "exists"
  }
}

# `not_equals` is the inverse: everything that is not production gets the noisier
# defaults, including hosts that report no environment fact at all.
value "non-production" {
  priority = 5

  data = {
    log_level        = "debug"
    retain_dumps_for = "3"
  }

  requirement {
    fact     = "environment"
    operator = "not_equals"
    value    = "production"
  }
}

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

module "hardening" {
  document = "modules/hardening.hcl"

  parameter "permit_root" {
    default = "no"
  }

  parameter "nofile" {
    default = "16384"
  }
}

module "observability" {
  document = "modules/observability.hcl"

  parameter "version" {
    default = "1.8.2"
  }
}

module "firewall" {
  document = "modules/firewall.hcl"

  parameter "ports" {
    default = "22"
  }
}

module "timekeeping" {
  document = "modules/timekeeping.hcl"

  parameter "pool" {
    default = "pool.ntp.org"
  }
}

# `destination` has no default: a profile including this module must say where
# the dumps go, and konfig reports the missing arg rather than guessing.
module "backups" {
  document = "modules/backups.hcl"

  parameter "destination" {}

  parameter "retention_days" {
    default = "7"
  }
}

reactor "self-heal" {
  category = "beacon"
  event    = "service_down"
  action   = "converge"
}

# `run` fires a function instead of a converge, with its own args: when a disk
# beacon reports low space, rotate the journal on that host straight away. The
# reactor targets the agent the event came from.
reactor "reclaim-disk" {
  category = "beacon"
  event    = "disk_low"
  action   = "run"
  function = "command"

  args = {
    command = "journalctl --vacuum-size=200M"
  }
}

# `webhook` posts the event to an endpoint of your own, for the alerting that
# lives outside konfig. The body is the fleet event, so the receiver sees which
# agent and which beacon.
reactor "page-on-disk" {
  category    = "beacon"
  event       = "disk_low"
  action      = "webhook"
  webhook_url = "https://hooks.example.com/konfig/disk"
}

# Batched and fault-tolerant: ping every host a few at a time, and keep going
# when one does not answer, so a single unreachable host does not stop the sweep.
# Nothing schedules this one — trigger it with `konfig orchestrations run
# fleet-smoke-test` when you want it.
orchestration "fleet-smoke-test" {
  step "ping-everything" {
    function            = "ping"
    batch               = "2"
    continue_on_failure = true
  }
}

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

schedule "nightly-converge" {
  cron     = "0 3 * * *"
  function = "converge"
}

schedule "weekly-rollout" {
  cron          = "0 4 * * 0"
  orchestration = "rolling-deploy"
}

# A schedule can carry a selector and a batch of its own: refresh the package
# index on the database tier one host at a time, so the tier is never all busy at
# once. `matches` is a glob against the fact, not a regular expression.
schedule "weekly-apt-refresh" {
  cron     = "0 5 * * 1"
  function = "command"
  batch    = "1"

  args = {
    command = "apt-get update"
  }

  requirement {
    fact     = "hostname"
    operator = "matches"
    value    = "kontrolplane-postgresql-*"
  }
}

# Machines that cannot run an agent are declared here and targeted by facts like
# any other host. The controlplane reaches them over SSH, so `konfig run` fans out
# to agents and these together. It only connects once KONFIG_SSH_KEY and
# KONFIG_SSH_KNOWN_HOSTS are set on the controlplane.
ssh_host "edge-router-01" {
  address = "192.0.2.10"
  user    = "konfig"
  port    = 22

  facts = {
    role        = "network"
    environment = "production"
    vendor      = "vyos"
  }
}
