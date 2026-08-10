# The database node: a single PostgreSQL server (preinstalled on the image) that
# ships a nightly logical backup to the S3 store. konfig renders the backup
# script with the bucket and credentials, schedules it with cron, and runs it
# once on convergence so a backup lands immediately.

service "postgresql" {
  ensure = "running"
}

# Nightly backup: dump every database and upload it to S3 (an S3-compatible
# endpoint, here the MinIO store) with the aws cli. Runs as the postgres user,
# which reaches the local server over the peer-authenticated socket.
file "pg-backup-script" {
  path    = "/usr/local/bin/pg-backup.sh"
  mode    = "0750"
  owner   = "postgres"
  group   = "postgres"
  content = <<-EOT
    #!/usr/bin/env bash
    set -euo pipefail

    export AWS_ACCESS_KEY_ID='${value.s3_access_key}'
    export AWS_SECRET_ACCESS_KEY='${value.s3_secret_key}'

    stamp="$(date +%Y%m%dT%H%M%SZ)"
    dump="$(mktemp)"
    trap 'rm -f "$dump" "$dump.gz"' EXIT

    pg_dumpall > "$dump"
    gzip -f "$dump"
    aws --endpoint-url '${value.s3_endpoint}' s3 cp \
      "$dump.gz" "s3://${value.s3_bucket}/${hostname}-$stamp.sql.gz"
  EOT
}

cron "pg-backup" {
  ensure   = "present"
  command  = "/usr/local/bin/pg-backup.sh"
  schedule = "30 2 * * *"
  user     = "postgres"
  require  = ["file.pg-backup-script", "service.postgresql"]
}

# Take one backup as soon as the script is (re)written, so a converge produces a
# backup immediately rather than waiting for the nightly schedule.
cmd "pg-backup-now" {
  run       = "runuser -u postgres -- /usr/local/bin/pg-backup.sh"
  onchanges = ["file.pg-backup-script"]
  require   = ["service.postgresql"]
}

# Report when PostgreSQL stops so the self-heal reactor re-converges the node.
beacon "postgresql-down" {
  type    = "service"
  service = "postgresql"
}
