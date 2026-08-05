# postgresql. Package/service names are apt/systemd style; on other distros
# adjust (see README).

package "postgresql" { ensure = "present" }

service "postgresql" {
  ensure  = "running"
  require = ["package.postgresql"]
}

# runtime shared-memory tuning (persist via /etc/sysctl.d in a later phase)
sysctl "kernel.shmmax" { value = "17179869184" } # 16 GiB
sysctl "kernel.shmall" { value = "4194304" }

# nightly logical backup, retained for a week
file "pg-backup-script" {
  path    = "/usr/local/bin/pg-backup.sh"
  mode    = "0750"
  content = <<-EOT
    #!/usr/bin/env bash
    set -euo pipefail
    dest=/var/backups/postgres
    mkdir -p "$dest"
    pg_dumpall -U postgres | gzip > "$dest/all-$(date +%F).sql.gz"
    find "$dest" -name '*.sql.gz' -mtime +7 -delete
  EOT
}

cron "pg-backup" {
  ensure   = "present"
  command  = "/usr/local/bin/pg-backup.sh"
  schedule = "30 2 * * *"
  user     = "postgres"
  require  = ["file.pg-backup-script", "package.postgresql"]
}
