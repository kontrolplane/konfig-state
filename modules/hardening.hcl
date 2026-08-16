# `validate` checks the candidate file before it replaces the live one, and a
# non-zero exit leaves the working config in place. This drop-in turns off
# password authentication, so a typo that stops sshd from starting takes the
# key-based login down with it and there is no way back in.
#
# `sshd -t` needs its privilege separation directory to exist and exits non-zero
# without it, which would reject every candidate including the good ones, so the
# guard creates it first.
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

# limits.conf belongs to the distribution, so konfig manages one marked block
# inside it rather than the whole file. Everything between the markers is
# rewritten on change; everything outside is left alone.
block_in_file "deploy_limits" {
  path   = "/etc/security/limits.conf"
  marker = "deploy_limits"
  ensure = "present"
  block  = <<-EOT
    deploy soft nofile ${params.nofile}
    deploy hard nofile ${params.nofile}
  EOT
}
