# The jump host tier: the one host reachable from outside. No host in this
# example reports `role=bastion` or `role=jump`.

# sshd takes the *first* value it is given for a keyword, so 20- can only add to
# the hardening module's 10-konfig.conf. Anything the module already sets
# (PermitRootLogin, PasswordAuthentication, MaxAuthTries) has to change there.
#
# `validate` guards the candidate: a syntax error here is a bastion nobody can
# reach.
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

# A reload rather than a second `service "ssh"`: the hardening module already
# declares one, and the higher-priority profile would win the resource whole and
# drop the module's watch. `reload` also keeps the sessions already on it.
command "reload_sshd" {
  run = "systemctl reload ssh"
  on_changes = [
    file.sshd_bastion,
  ]
}

package "fail2ban" {
  ensure = "present"
}

# jail.d, not jail.conf: the package replaces its own on upgrade. This file is
# konfig's alone, so it needs no marker or regexp to share it.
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
    # Widen ignoreip to match wherever your operators actually are.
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

# If sshd stops here nothing behind it can be reached either; the self_heal
# reactor converges the agent that emitted beacon.service_down.
beacon "sshd" {
  type     = "service"
  service  = "ssh"
  interval = 60
}
