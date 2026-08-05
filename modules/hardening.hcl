# Hardens sshd via a drop-in, then reloads ssh on change. The including profile
# passes permit_root, which arrives here as params.permit_root.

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

# Reload sshd when the drop-in changes.
service "ssh" {
  ensure = "running"
  watch  = ["file.sshd-hardening"]
}
