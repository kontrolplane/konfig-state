# The bastion tier: the one host reachable from outside, and therefore the one
# whose ssh configuration is worth more than the baseline's.
#
# No host in the two-node example reports `role=bastion` or `role=jump`, so this
# profile converges nowhere — the console shows it applying to 0 agents, the way
# the storage tier does. It is here because a jump host is where the hardening
# module's defaults stop being enough, and because that makes it the natural
# place to show a second drop-in layering over a module's.

# sshd reads /etc/ssh/sshd_config.d/*.conf in glob order and takes the *first*
# value it is given for a keyword, so a later file cannot override an earlier
# one. 20- therefore adds to the hardening module's 10-konfig.conf; it does not
# argue with it. Anything the module already sets (PermitRootLogin,
# PasswordAuthentication, MaxAuthTries) has to change there, through the
# module's own parameters, and nothing here silently tries.
#
# AllowTcpForwarding is the exception worth pointing at: the hardening module
# leaves it alone precisely because a jump host is the one machine that needs it,
# and turning it off fleet-wide would have made this tier impossible to express
# as an addition.
#
# `validate` runs `sshd -t` against the candidate before it is moved into place,
# the same guard and for the same reason as the module's: this file restricts who
# may log in at all, so a syntax error in it is a bastion nobody can reach.
file "sshd_bastion" {
  path     = "/etc/ssh/sshd_config.d/20-bastion.conf"
  mode     = "0644"
  validate = "mkdir -p /run/sshd && sshd -t -f %s"
  content  = <<-EOT
    # managed by konfig
    AllowGroups deploy
    AllowTcpForwarding yes
    PermitTunnel no
    LoginGraceTime 20
    MaxSessions 4
    MaxStartups 10:30:60
    Banner /etc/issue.net
  EOT
}

# A reload rather than a `service` resource, because the baseline's hardening
# module already declares `service "ssh"` and watches its own drop-in. Declaring
# it a second time here would not add a watch to that service — each profile is
# rendered as its own document and the higher priority one wins the resource
# whole — so this tier would quietly take over the service and drop the module's
# watch on 10-konfig.conf.
#
# `reload`, not `restart`: sshd re-reads its configuration without dropping the
# sessions already on it, which on a bastion is every operator currently working
# through it.
command "reload_sshd" {
  run = "systemctl reload ssh"
  on_changes = [
    file.sshd_bastion,
  ]
}

package "fail2ban" {
  ensure = "present"
}

# jail.d is where a local jail belongs: the package's own jail.conf is replaced
# on upgrade, and a change made there is lost the next time the package is. This
# file is konfig's, so nothing else writes it and no marker or regexp is needed
# to share it.
file "fail2ban_sshd_jail" {
  path = "/etc/fail2ban/jail.d/sshd.local"
  mode = "0644"
  require = [
    package.fail2ban,
  ]
  content = <<-EOT
    # managed by konfig
    [sshd]
    enabled = true
    port = ssh
    backend = systemd
    maxretry = 4
    findtime = 600
    bantime = 3600
    # The deploy user's key is the only way in, so a repeated failure is somebody
    # else's attempt by definition. ignoreip keeps the fleet's own ranges out of
    # the ban list; widen it to match wherever your operators actually are.
    ignoreip = 127.0.0.1/8 ::1
  EOT
}

service "fail2ban" {
  ensure  = "running"
  enabled = true
  require = [
    package.fail2ban,
    file.fail2ban_sshd_jail,
  ]
  watch = [
    file.fail2ban_sshd_jail,
  ]
}

# If sshd stops on the one host that is reachable from outside, nothing else on
# this tier can be reached either. The self_heal reactor converges the agent that
# emitted beacon.service_down, which puts the service back the way this profile
# declares it.
beacon "sshd" {
  type     = "service"
  service  = "ssh"
  interval = 60
}
