file "sshd_hardening" {
  path    = "/etc/ssh/sshd_config.d/10-konfig.conf"
  mode    = "0644"
  content = <<-EOT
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
