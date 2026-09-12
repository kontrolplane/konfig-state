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

profile "monitoring" {
  priority = 10
  document = "profiles/monitoring.hcl"

  requirement {
    fact     = "role"
    operator = "equals"
    value    = "monitoring"
  }

  include "monitoring" {
    args = {
      prometheus_version = "3.14.0"
      loki_version       = "3.7.7"
      grafana_version    = "13.2.1"
      metrics_retention  = "15d"
      logs_retention     = "168h"
    }
  }

  # The three listeners the fleet pushes to; the stack never reaches into a host,
  # so it needs no inbound path anywhere else.
  include "firewall" {
    args = {
      ports = "22, 3000, 3100, 9090"
    }
  }
}

profile "bastion" {
  priority = 10
  document = "profiles/bastion.hcl"

  requirement {
    fact     = "role"
    operator = "in"
    values = [
      "bastion",
      "jump",
    ]
  }

  include "firewall" {
    args = {
      ports = "22"
    }
  }
}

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

# An overlay rather than a tier: priority 20 puts it above whichever tier the host
# is in, and it selects on a fact the agent reports about itself, so membership
# changes with no edit here. `equals "true"` because the fact arrives as a string,
# and a host that never reports it does not match rather than counting as current.
profile "reboot_pending" {
  priority = 20
  document = "profiles/reboot_pending.hcl"

  requirement {
    fact     = "reboot_required"
    operator = "equals"
    value    = "true"
  }
}

value "fleet" {
  priority = 0

  data = {
    organisation        = "kontrolplane"
    environment         = "development"
    administrator_email = "info@kontrolplane.dev"
    log_level           = "info"
  }
}

value "timing" {
  priority = 5

  data = {
    timezone = "UTC"
    ntp_pool = "pool.ntp.org"
  }
}

# `exists` matches on the fact being reported at all, whatever it says: a host in
# a datacentre gets the local time source instead of the public pool. Priority 10
# against `timing`'s 5 overrides `ntp_pool` and leaves `timezone` inherited.
value "datacentre_time" {
  priority = 10

  data = {
    ntp_pool = "ntp.datacentre.internal"
  }

  requirement {
    fact     = "datacentre"
    operator = "exists"
  }
}

value "application_versioning" {
  priority = 5

  data = {
    system_information_version = "1.0.0"
  }
}

# Split by `arch` rather than by concept: one sha256 cannot cover two
# architectures, and naming the blocks for what they select on means a new tool is
# one line in each instead of a new pair of blocks. An archive with no digest is
# extracted on the strength of its URL alone; a host on an architecture missing
# here fails at render rather than converging unverified.
value "release_digests_amd64" {
  priority = 5

  data = {
    node_exporter_sha256      = "6809dd0b3ec45fd6e992c19071d6b5253aed3ead7bf0686885a51d85c6643c66"
    system_information_sha256 = "43921c77a689aaf250c757c5b0a5d2d90ede51bb16f229171ebd2262456f0dfe"
    prometheus_sha256         = "f665c6da19eb7ba399c915d30c7d9793c9b417bf8a749b504bc470678631478d"
  }

  requirement {
    fact     = "arch"
    operator = "equals"
    value    = "amd64"
  }
}

value "release_digests_arm64" {
  priority = 5

  data = {
    node_exporter_sha256      = "627382b9723c642411c33f48861134ebe893e70a63bcc8b3fc0619cd0bfac4be"
    system_information_sha256 = "0db2c6f066168cbc31e440b8c32b861cb532adb42fa7b5322e73f24ded81de72"
    prometheus_sha256         = "077f3781ab7245dc04c9a3c9b78ba120fc8e41aa0dc97489b0af67247e50ba83"
  }

  requirement {
    fact     = "arch"
    operator = "equals"
    value    = "arm64"
  }
}

value "database" {
  priority = 5

  data = {
    db_host         = "kontrolplane-postgresql-01"
    db_name         = "kontrolplane"
    db_app_user     = "kontrolplane"
    db_app_password = "kontrolplane-app-password"
  }
}

# The one place the monitoring host is named. The ports are values rather than
# module parameters because two modules have to agree on them: `monitoring` binds
# the listeners and `observability` writes the endpoints Alloy pushes to.
value "monitoring" {
  priority = 5

  data = {
    monitoring_host = "kontrolplane-monitoring-01"
    prometheus_port = "9090"
    loki_port       = "3100"
    grafana_port    = "3000"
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

value "development" {
  priority = 10

  data = {
    environment = "development"
    log_level   = "debug"
  }

  requirement {
    fact     = "environment"
    operator = "equals"
    value    = "development"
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

  # Alloy, separate from `version` above: two projects on two release cadences.
  parameter "alloy_version" {
    default = "1.19.2-1"
  }
}

module "firewall" {
  document = "modules/firewall.hcl"

  parameter "ports" {
    default = "22"
  }
}

module "monitoring" {
  document = "modules/monitoring.hcl"

  parameter "prometheus_version" {
    default = "3.14.0"
  }

  parameter "loki_version" {
    default = "3.7.7"
  }

  parameter "grafana_version" {
    default = "13.2.1"
  }

  # Passed through to each store's own configuration, so they are spelled the way
  # it expects: Prometheus in days, Loki in hours.
  parameter "metrics_retention" {
    default = "15d"
  }

  parameter "logs_retention" {
    default = "168h"
  }
}

reactor "self_heal" {
  category = "beacon"
  event    = "service_down"
  action   = "converge"
}

# `run` fires a function instead of a converge, on the agent the event came from.
reactor "reclaim_disk" {
  category = "beacon"
  event    = "disk_high"
  action   = "run"
  function = "command"

  args = {
    command = "journalctl --vacuum-size=200M"
  }
}

# `webhook` posts the fleet event to an endpoint of your own, for alerting that
# lives outside konfig.
reactor "page_on_disk" {
  category    = "beacon"
  event       = "disk_high"
  action      = "webhook"
  webhook_url = "https://hooks.example.com/konfig/disk"
}

# Nothing schedules this one: run it with `konfig orchestrations run
# fleet_smoke_test`. `continue_on_failure` keeps one unreachable host from
# stopping the sweep.
orchestration "fleet_smoke_test" {
  step "ping_everything" {
    function            = "ping"
    batch               = "2"
    continue_on_failure = true
  }
}

orchestration "rolling_deploy" {
  step "converge_database" {
    function = "converge"

    requirement {
      fact     = "role"
      operator = "equals"
      value    = "database"
    }
  }

  step "converge_application" {
    function = "converge"
    require = [
      "converge_database",
    ]

    requirement {
      fact     = "role"
      operator = "equals"
      value    = "application"
    }
  }
}

schedule "nightly_converge" {
  cron     = "0 3 * * *"
  function = "converge"
}

schedule "weekly_rollout" {
  cron          = "0 4 * * 0"
  orchestration = orchestration.rolling_deploy
}

# A schedule can carry a selector and a batch of its own: one database host at a
# time, so the tier is never all busy at once.
schedule "weekly_database_converge" {
  cron     = "0 5 * * 1"
  function = "converge"
  batch    = "1"

  requirement {
    fact     = "role"
    operator = "equals"
    value    = "database"
  }
}
