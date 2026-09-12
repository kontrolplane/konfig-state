package "curl" {
  ensure = "present"
}

package "vim" {
  ensure = "present"
}

package "htop" {
  ensure = "present"
}

package "ripgrep" {
  ensure = "present"
}

package "openssh-server" {
  ensure = "present"
}

package "ca-certificates" {
  ensure = "present"
}

package "unattended-upgrades" {
  ensure = "present"
}

file "auto_upgrades" {
  path = "/etc/apt/apt.conf.d/20auto-upgrades"
  mode = "0644"
  require = [
    package.unattended-upgrades,
  ]
  source = "konfig://auto-upgrades.conf"
}

package "chrony" {
  ensure = "present"
}

# chrony.conf belongs to the distribution, so konfig manages the one line it
# cares about. `regexp` is what makes it *the* pool line: the package ships its
# own, and a literal match would append a second rather than replace it.
line_in_file "ntp_pool" {
  path   = "/etc/chrony/chrony.conf"
  line   = "pool ${value.ntp_pool} iburst"
  regexp = "^pool "
  ensure = "present"
  require = [
    package.chrony,
  ]
}

# `enabled` is boot persistence, declared rather than inferred from `ensure`, so
# a host somebody disabled by hand is drift the next converge corrects.
service "chrony" {
  ensure  = "running"
  enabled = true
  require = [
    package.chrony,
  ]
  watch = [
    line_in_file.ntp_pool,
  ]
}

file "login_banner" {
  path   = "/etc/motd"
  mode   = "0644"
  source = "konfig://motd"
  render = true
}

group "deploy" {
  ensure = "present"
  gid    = "2000"
}

user "deploy" {
  ensure = "present"
  uid    = "2000"
  gid    = "2000"
  shell  = "/bin/bash"
  home   = "/home/deploy"
  require = [
    group.deploy,
  ]
  authorized_keys = [
    "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIExampleKeyReplaceMe deploy@kontrolplane",
  ]
}

package "sudo" {
  ensure = "present"
}

# `validate` checks the candidate before it is moved into place; a syntax error
# here would cost the fleet its sudo. package.sudo is a requisite because without
# `visudo` the guard exits 127 and every converge fails the resource.
file "deploy_sudoers" {
  path     = "/etc/sudoers.d/deploy"
  mode     = "0440"
  content  = "%deploy ALL=(ALL) NOPASSWD:ALL\n"
  validate = "visudo -cf %s"
  require = [
    group.deploy,
    package.sudo,
  ]
}

sysctl "net.ipv4.conf.all.rp_filter" {
  value = "1"
}

sysctl "net.ipv4.tcp_syncookies" {
  value = "1"
}

sysctl "vm.swappiness" {
  value = "10"
}

sysctl "kernel.unprivileged_bpf_disabled" {
  value = "1"
}

command "set_timezone" {
  run    = "timedatectl set-timezone ${value.timezone}"
  unless = "test \"$(timedatectl show -p Timezone --value)\" = \"${value.timezone}\""
}
