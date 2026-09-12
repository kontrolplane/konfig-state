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

profile "netbox" {
  priority = 10
  document = "profiles/netbox.hcl"

  requirement {
    fact     = "role"
    operator = "equals"
    value    = "netbox"
  }

  # NetBox is the whole of this tier, so the module carries it and the profile
  # document carries only what belongs to this fleet's host. `version` is a
  # module parameter while the digest below is a value, the same split the
  # observability module uses: the version is one fleet-wide choice, and the
  # digest has to live where a requirement can select it.
  include "netbox" {
    args = {
      version = "4.6.10"
      port    = "8001"
      workers = "3"
    }
  }

  # 8001 rather than 8080: nothing forces the choice on a per-host tier, but
  # keeping the two application ports distinct means a future host that runs
  # both tiers does not need this reconciled first.
  include "firewall" {
    args = {
      ports = "22, 8001"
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

# NetBox ships no built artifact, only GitHub's generated source tarball, so the
# digest is what makes the download trustworthy.
#
# It sits here rather than in the two arch-selected blocks above because NetBox
# is pure Python: one tarball serves every architecture and its `source`
# interpolates no `${arch}`. Those blocks exist because one digest cannot cover
# two architectures; this one can, so splitting it would be two lines that can
# disagree in place of one that cannot.
value "netbox" {
  priority = 5

  data = {
    netbox_db_name = "netbox"
    netbox_sha256  = "b619f7eca409dc94707faf7b9c38e1dc9c476b7c88c312f91b66182124d997e4"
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
}

module "firewall" {
  document = "modules/firewall.hcl"

  parameter "ports" {
    default = "22"
  }
}

module "netbox" {
  document = "modules/netbox.hcl"

  parameter "version" {
    default = "4.6.10"
  }

  parameter "port" {
    default = "8001"
  }

  # gunicorn workers. Upstream's rule of thumb is one per core plus one; three
  # suits the two-core hosts this fleet runs on and is small enough that the
  # default does not overcommit a smaller one.
  parameter "workers" {
    default = "3"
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
