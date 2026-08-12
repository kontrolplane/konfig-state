# A storage tier: an NFS export mounted on every host that carries the
# `role=storage` (or `role=backup`) fact.
#
# No host in the two-node demonstration reports those facts, so this profile
# converges nowhere — the console shows it applying to 0 agents. It is here to
# show the resource types a storage tier needs, which are the ones a container
# cannot exercise: a kernel module, a real mount, and a working copy checked out
# from git.

package "nfs-common" { ensure = "present" }

kernel_module "nfs" {
  ensure  = "present"
  require = ["package.nfs-common"]
}

mount "data" {
  device  = "10.0.0.10:/exports/data"
  fs_type = "nfs4"
  options = "rw,noatime,_netdev"
  ensure  = "mounted"
  require = ["kernel_module.nfs"]
}

package "git" { ensure = "present" }

# A working copy konfig keeps at a revision: handy for scripts or content that
# lives in their own repository rather than in the config repo.
git "operations-scripts" {
  repository = "https://github.com/kontrolplane/konfig-state.git"
  path       = "/opt/operations"
  revision   = "main"
  require    = ["package.git"]
}

# Watches free space and reports beacon.disk_low when the mount fills past the
# threshold. The webhook reactor in konfig.hcl listens for that event.
beacon "data-disk-low" {
  type        = "disk"
  mount_point = "/data"
  threshold   = 85
  interval    = 300
}
