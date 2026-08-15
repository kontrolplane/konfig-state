# The backup tier: mounts the share backups are written to, keeps a working copy
# of the operations scripts, runs one of them nightly, and watches the share fill.
#
# No host in the two-node example reports `role=storage` or `role=backup`, so
# this profile converges nowhere — the console shows it applying to 0 agents. It
# is here because these are the resource types a container cannot exercise: a
# kernel module, a real mount, and a git working copy.

package "nfs-common" {
  ensure = "present"

  # A package can be pinned, and then an out-of-band upgrade is drift like any
  # other change. Spell the version the way the host's package manager does
  # (konfig passes it straight to apt/apk/dnf); the release suffix and a dpkg
  # epoch are the packager's, so "1.3.4" is satisfied by "1:1.3.4-6". Left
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

# The scripts the backup job runs, kept at a revision rather than copied in.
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

# konfig owns this entry by name and tags it with a marker comment, so it can be
# changed or removed without touching the rest of the crontab.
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

# Watches the share the backups land on. When it passes the threshold the agent
# emits beacon.disk_high, which the reclaim_disk and page_on_disk reactors act on.
beacon "backups_disk_high" {
  type        = "disk"
  mount_point = "/srv/backups"
  threshold   = 85
  interval    = 300
}
