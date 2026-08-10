file "sshd-hardening" {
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
  ensure = "running"
  watch  = ["file.sshd-hardening"]
}
