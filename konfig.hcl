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

module "fail2ban" {
  document = "modules/fail2ban.hcl"

  parameter "bantime" {
    default = "1h"
  }
}

reactor "self-heal" {
  category = "beacon"
  event    = "service_down"
  action   = "converge"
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
