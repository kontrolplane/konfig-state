# A nightly database dump, kept for a fixed number of days. Shows the pieces a
# scheduled maintenance job needs: a script konfig owns, the cron entry that runs
# it, and the daemon that has to be running for the entry to fire.
#
# `destination` has no default, so a profile including this module must pass one:
# there is no safe guess for where backups belong.

package "cron" { ensure = "present" }

service "cron" {
  ensure  = "running"
  require = ["package.cron"]
}

file "backup-script" {
  path    = "/usr/local/bin/konfig-backup"
  mode    = "0755"
  content = <<-EOT
    #!/bin/sh
    # managed by konfig
    set -eu

    destination="${params.destination}"
    retention="${params.retention_days}"

    mkdir -p "$destination"
    stamp="$(date -u +%Y%m%dT%H%M%SZ)"
    su postgres -c "pg_dumpall" | gzip > "$destination/${value.db_name}-$stamp.sql.gz"

    # Drop dumps older than the retention window.
    find "$destination" -name '*.sql.gz' -mtime "+$retention" -delete
  EOT
}

cron "database-backup" {
  ensure   = "present"
  schedule = "30 2 * * *"
  command  = "/usr/local/bin/konfig-backup >> /var/log/konfig-backup.log 2>&1"
  user     = "root"
  require  = ["file.backup-script", "service.cron"]
}
