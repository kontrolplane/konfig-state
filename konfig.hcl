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

profile "kubernetes_controlplane" {
  priority = 10
  document = "profiles/kubernetes-controlplane.hcl"

  requirement {
    fact     = "role"
    operator = "equals"
    value    = "kubernetes-controlplane"
  }

  include "kubernetes" {}

  # 6443 is the api server, 10250 the kubelet the control plane scrapes and execs
  # through, and 8472/udp the flannel vxlan overlay every node carries pod traffic
  # over.
  include "firewall" {
    args = {
      ports     = "22, 6443, 10250"
      udp_ports = "8472"
    }
  }
}

profile "kubernetes_worker" {
  priority = 10
  document = "profiles/kubernetes-worker.hcl"

  requirement {
    fact     = "role"
    operator = "equals"
    value    = "kubernetes-worker"
  }

  include "kubernetes" {}

  # A worker serves no api, so it opens the kubelet and the overlay and nothing
  # else.
  include "firewall" {
    args = {
      ports     = "22, 10250"
      udp_ports = "8472"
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
    administrator_email = "ops@kontrolplane.example"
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

value "database" {
  priority = 5

  data = {
    db_host         = "kontrolplane-postgresql-01"
    db_name         = "kontrolplane"
    db_app_user     = "kontrolplane"
    db_app_password = "kontrolplane-app-password"
  }
}

# Cluster settings shared by every kubernetes node, server and worker alike.
# `matches` is a glob against the fact (not a regular expression), so one value
# covers role=kubernetes-controlplane and role=kubernetes-worker without naming
# either, and a tier added later picks it up by being named the same way.
#
# k3s_token is the cluster token: the server writes it and every agent joins with
# it, so it is a shared secret and belongs in `konfig seal` before this reaches a
# real fleet, exactly like db_app_password below it. It is plaintext here for the
# same reason — to keep the example runnable.
value "kubernetes" {
  priority = 5

  data = {
    k3s_version = "1.36.3"
    k3s_server  = "kontrolplane-kubernetes-controlplane-01"
    k3s_token   = "kontrolplane-cluster-token"
  }

  requirement {
    fact     = "role"
    operator = "matches"
    value    = "kubernetes-*"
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

  parameter "udp_ports" {
    default = ""
  }
}

# No parameters: what the tiers differ on (the k3s version, the server address,
# the cluster token) is fleet-wide data that both this module and the tier
# profiles read, so it lives in the `kubernetes` value instead. A module
# parameter would only reach the module.
module "kubernetes" {
  document = "modules/kubernetes.hcl"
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

# The server first, then the workers one at a time. `batch` matters more here
# than in rolling_deploy: converging a worker can restart its k3s-agent, which
# takes the node NotReady for a few seconds, and a whole tier doing that at once
# is an outage rather than a rollout. konfig moves the node's workload nowhere —
# draining is the cluster's own business — so the batch is what keeps enough
# capacity up to absorb the pods that reschedule.
orchestration "kubernetes_rollout" {
  step "converge_controlplane" {
    function = "converge"

    requirement {
      fact     = "role"
      operator = "equals"
      value    = "kubernetes-controlplane"
    }
  }

  step "converge_workers" {
    function = "converge"
    batch    = "1"
    require = [
      "converge_controlplane",
    ]

    requirement {
      fact     = "role"
      operator = "equals"
      value    = "kubernetes-worker"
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

# Machines that cannot run an agent are declared here and targeted by facts like
# any other host. The controlplane reaches them over SSH, so `konfig run` fans out
# to agents and these together. It only connects once KONFIG_SSH_KEY and
# KONFIG_SSH_KNOWN_HOSTS are set on the controlplane.
ssh_host "edge_router_01" {
  address = "192.0.2.10"
  user    = "konfig"
  port    = 22

  facts = {
    role        = "network"
    environment = "production"
    vendor      = "vyos"
  }
}
