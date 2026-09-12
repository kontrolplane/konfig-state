# `validate` checks the candidate before it replaces the live one. This drop-in
# turns off password authentication, so a typo that stops sshd is a host with no
# way back in. The mkdir is there because `sshd -t` fails without /run/sshd.
file "sshd_hardening" {
  path     = "/etc/ssh/sshd_config.d/10-konfig.conf"
  mode     = "0644"
  validate = "mkdir -p /run/sshd && sshd -t -f %s"
  content  = <<-EOT
    # managed by konfig
    PermitRootLogin ${params.permit_root}
    PasswordAuthentication no
    KbdInteractiveAuthentication no
    X11Forwarding no
    MaxAuthTries 3
    ClientAliveInterval 300
    ClientAliveCountMax 2
  EOT
}

service "ssh" {
  ensure  = "running"
  enabled = true
  watch = [
    file.sshd_hardening,
  ]
}

# limits.conf belongs to the distribution, so konfig owns one marked block inside
# it rather than the whole file.
block_in_file "deploy_limits" {
  path   = "/etc/security/limits.conf"
  marker = "deploy_limits"
  ensure = "present"
  block  = <<-EOT
    deploy soft nofile ${params.nofile}
    deploy hard nofile ${params.nofile}
  EOT
}
