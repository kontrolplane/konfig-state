# The backup tier: the share backups land on, a working copy of the operations
# scripts, a nightly run of one of them, and a beacon watching the share fill. No
# host in this example reports `role=storage` or `role=backup`.

package "nfs-common" {
  ensure = "present"

  # A pin makes an out-of-band upgrade drift like any other change. Spell it the
  # way the host's package manager does; konfig passes it straight through. Left
  # commented because a pin is only as portable as the mirror behind it.
  # version = "1:1.3.4-6"
}

kernel_module "nfs" {
  ensure = "present"
  require = [
    package.nfs-common,
  ]
}

# A mount is labelled by its mount point: konfig runs `mount <device> <name>`.
mount "/srv/backups" {
  device  = "10.0.0.10:/exports/backups"
  fs_type = "nfs4"
  options = "rw,noatime,_netdev"
  ensure  = "mounted"
  require = [
    kernel_module.nfs,
  ]
}

package "git" {
  ensure = "present"
}

git "operations_scripts" {
  repository = "https://github.com/kontrolplane/operations.git"
  path       = "/opt/operations"
  revision   = "main"
  require = [
    package.git,
  ]
}

package "cron" {
  ensure = "present"
}

service "cron" {
  ensure  = "running"
  enabled = true
  require = [
    package.cron,
  ]
}

# Tagged with a marker comment, so konfig owns this entry without touching the
# rest of the crontab.
cron "nightly_backup" {
  ensure   = "present"
  schedule = "30 2 * * *"
  command  = "/opt/operations/bin/backup.sh /srv/backups >> /var/log/backup.log 2>&1"
  user     = "root"
  require = [
    git.operations_scripts,
    service.cron,
    mount["/srv/backups"],
  ]
}

# Emits beacon.disk_high, which the reclaim_disk and page_on_disk reactors act on.
beacon "backups_disk_high" {
  type        = "disk"
  mount_point = "/srv/backups"
  threshold   = 85
  interval    = 300
}
