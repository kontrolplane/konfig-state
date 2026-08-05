# postgresql. Package and service names are apt and systemd style; on other
# distributions adjust (see README). Network access (listen_addresses, pg_hba)
# lives in version-specific paths and is left to the operator.

package "postgresql" { ensure = "present" }

service "postgresql" {
  ensure  = "running"
  require = ["package.postgresql"]
}

# Runtime shared-memory tuning.
# 16 GiB.
sysctl "kernel.shmmax" { value = "17179869184" }

sysctl "kernel.shmall" { value = "4194304" }

# Nightly logical backup, retained for a week.
file "postgres-backup-script" {
  path    = "/usr/local/bin/postgres-backup.sh"
  mode    = "0750"
  content = <<-EOT
    #!/usr/bin/env bash
    set -euo pipefail
    destination=/var/backups/postgres
    mkdir -p "$destination"
    pg_dumpall -U postgres | gzip > "$destination/all-$(date +%F).sql.gz"
    find "$destination" -name '*.sql.gz' -mtime +7 -delete
  EOT
}

cron "postgres-backup" {
  ensure   = "present"
  command  = "/usr/local/bin/postgres-backup.sh"
  schedule = "30 2 * * *"
  user     = "postgres"
  require  = ["file.postgres-backup-script", "package.postgresql"]
}
