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
# cares about instead of replacing the file — that is what line_in_file is for.
#
# `regexp` is what makes it the one line rather than one more line. The package
# ships its own `pool 2.debian.pool.ntp.org iburst`, and a literal match does not
# recognise it, so konfig would append a second pool line and the host would sync
# against both. With the pattern the resource owns every pool line: the first is
# rewritten in place and any other is dropped, so changing value.ntp_pool moves
# the existing line instead of stacking another one under it.
line_in_file "ntp_pool" {
  path   = "/etc/chrony/chrony.conf"
  line   = "pool ${value.ntp_pool} iburst"
  regexp = "^pool "
  ensure = "present"
  require = [
    package.chrony,
  ]
}

# `enabled` is boot persistence, declared separately from whether the service is
# running now: without it konfig infers `true` from ensure = "running", and with
# it a host somebody disabled by hand is drift that the next converge corrects.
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

# A sudoers drop-in is dead weight on a host that has no sudo, and this package
# is also where `visudo` comes from - so it is both what makes the file below
# mean anything and what makes validating it possible.
package "sudo" {
  ensure = "present"
}

# `validate` runs against the candidate file before it is moved into place, and a
# non-zero exit fails the resource with the destination untouched. A sudoers file
# is the reason the field exists: a syntax error in this one costs the fleet its
# sudo, and it is written atomically either way.
#
# package.sudo is a requisite for exactly that reason: `visudo` has to exist
# before there is anything to validate with. Without it the validate command
# exits 127, which is indistinguishable from a rejected file, so the resource
# fails every converge and the drop-in is never written.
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
