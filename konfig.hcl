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

  # Prometheus, Loki, and Grafana are the whole of this tier, so the module
  # carries them and the profile document carries only what belongs to this
  # fleet's host. The versions are module parameters rather than values: they
  # are one fleet-wide choice each, and nothing selects a different one per
  # host, which is the same split the observability module's `version` uses.
  include "monitoring" {
    args = {
      prometheus_version = "3.14.0"
      loki_version       = "3.7.7"
      grafana_version    = "13.2.1"
      metrics_retention  = "15d"
      logs_retention     = "168h"
    }
  }

  # The three listeners the fleet pushes to and the operator opens. Nothing else
  # is opened: the stack collects nothing by reaching into a host, so it needs no
  # inbound path anywhere but here.
  include "firewall" {
    args = {
      ports = "22, 3000, 3100, 9090"
    }
  }
}

# The other tier this fleet has no host for. `in` again, so one profile covers a
# bastion and a jump host, and the firewall opens ssh and nothing else: a jump
# host that also served something would not be a jump host.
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

# An overlay rather than a tier: priority 20 puts it above whichever tier the
# host is in, and its selector is a fact the agent reports about itself rather
# than one an operator enrolled it with. Membership therefore changes on its own,
# which is the point - see the profile document.
#
# `equals "true"` because the agent sends the fact as a string, and only when its
# package manager could answer the question at all. A host that never reports it,
# because the patch facts are switched off or its package manager cannot say,
# does not match and is not silently treated as up to date.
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

# `exists` matches on the fact being reported at all, whatever it says. A host in
# a datacentre reports which one; what its value is does not matter here, only
# that there is one, so the tier gets the local time source instead of the public
# pool - a rack full of hosts walking out to pool.ntp.org is the thing the
# on-site server is there to stop.
#
# Priority 10 against `timing`'s 5: values merge lowest first, so this overrides
# `ntp_pool` for the hosts it matches and leaves `timezone` alone. That is the
# whole of value precedence in one block - the key not named here is inherited,
# not blanked.
#
# No host in the two-node example reports a `datacentre` fact, so nothing merges
# this today. It is the working example of `exists` that the operator table
# refers to.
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

# Every digest the fleet verifies, in two blocks selected by the agent's own
# `arch` fact — and deliberately only two, however many things get added to them.
#
# konfig merges every matching value into one flat `value` namespace, so which
# block a key sits in changes nothing a document reads. That makes the split a
# choice about the manifest's shape, and the shape that stays small is by arch
# rather than by concept: naming these for what they *select on* means a new tool
# is one line in each block, where naming them for what they *contain*
# (`application_versioning_amd64`, `monitoring_amd64`, ...) means a new pair of
# blocks and another five lines of requirement boilerplate every time.
#
# They are values rather than literals in the documents because one sha256 cannot
# cover two architectures and both sources interpolate ${arch}: the digest has to
# vary with the host the way the URL does. The version above stays fleet-wide and
# unselected, so bumping it is one edit rather than two that can disagree.
#
# An archive with no sha256 is fetched over the network and extracted on the
# strength of the URL alone, which is why these exist. The cost is that bumping a
# version without updating its digest fails the archive closed — which is the
# behaviour to want from a fleet-wide binary install. A host on an architecture
# with no digest here fails the same way, at render, rather than converging
# unverified.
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

# Where the fleet's telemetry goes. Every host reads these from the
# observability module in the baseline, so this is the one place the monitoring
# host is named — point it somewhere else and the whole fleet follows on its
# next converge.
#
# The ports are values rather than module parameters because two modules have to
# agree on them: the monitoring module binds the listeners and the observability
# module writes the endpoints Alloy pushes to. A parameter would be two defaults
# that can disagree, and the failure that produces is an agent that pushes into a
# closed port while both halves report converged.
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

  # Alloy, the telemetry agent every host runs. Separate from `version` above
  # because they are two projects on two release cadences; one parameter named
  # `version` covering both would make a node_exporter bump a silent Alloy bump.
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

  # How long each store keeps data. Prometheus spells a duration in days and
  # Loki in hours; these are passed through to each one's own configuration, so
  # they are spelled the way the thing reading them expects rather than
  # normalised here into a form neither accepts.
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

# `run` fires a function instead of a converge, with its own args: when a disk
# beacon crosses its usage threshold, rotate the journal on that host straight
# away. The reactor targets the agent the event came from.
reactor "reclaim_disk" {
  category = "beacon"
  event    = "disk_high"
  action   = "run"
  function = "command"

  args = {
    command = "journalctl --vacuum-size=200M"
  }
}

# `webhook` posts the event to an endpoint of your own, for the alerting that
# lives outside konfig. The body is the fleet event, so the receiver sees which
# agent and which beacon.
reactor "page_on_disk" {
  category    = "beacon"
  event       = "disk_high"
  action      = "webhook"
  webhook_url = "https://hooks.example.com/konfig/disk"
}

# Batched and fault-tolerant: ping every host a few at a time, and keep going
# when one does not answer, so a single unreachable host does not stop the sweep.
# Nothing schedules this one — trigger it with `konfig orchestrations run
# fleet_smoke_test` when you want it.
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

# A schedule can carry a selector and a batch of its own: re-converge the
# database tier one host at a time, so the tier is never all busy at once.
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
