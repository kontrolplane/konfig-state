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
    args = {
      version = "1.8.2"
    }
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
    args = {
      ports = "22, 8080"
    }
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
    args = {
      ports = "22, 5432"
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
    values = [
      "storage",
      "backup",
    ]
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
    ntp_pool                   = "pool.ntp.org"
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

# `exists` matches on a fact being reported at all, whatever its value: a host
# that says which datacentre it is in syncs time from that datacentre's own
# server instead of the public pool. The baseline reads value.ntp_pool.
value "datacentre-time" {
  priority = 20

  data = {
    ntp_pool = "ntp.internal"
  }

  requirement {
    fact     = "datacenter"
    operator = "exists"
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
    require = [
      "converge-database",
    ]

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
  orchestration = orchestration.rolling-deploy
}

# A schedule can carry a selector and a batch of its own: re-converge the
# database tier one host at a time, so the tier is never all busy at once.
schedule "weekly-database-converge" {
  cron     = "0 5 * * 1"
  function = "converge"
  batch    = "1"

  requirement {
    fact     = "role"
    operator = "equals"
    value    = "database"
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
