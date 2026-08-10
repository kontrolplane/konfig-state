# Brute-force protection via fail2ban. Watches the ssh journal and bans repeat
# offenders. The including profile passes the ban duration as params.bantime.

package "fail2ban" { ensure = "present" }

file "fail2ban-jail" {
  path    = "/etc/fail2ban/jail.local"
  mode    = "0644"
  require = ["package.fail2ban"]
  content = <<-EOT
    [DEFAULT]
    # Ban with nftables (the firewall this fleet uses); the default iptables
    # action would need iptables installed.
    banaction = nftables-multiport

    [sshd]
    enabled  = true
    backend  = systemd
    maxretry = 5
    bantime  = ${params.bantime}
  EOT
}

service "fail2ban" {
  ensure  = "running"
  require = ["package.fail2ban", "file.fail2ban-jail"]
  watch   = ["file.fail2ban-jail"]
}
