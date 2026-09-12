package "nftables" {
  ensure = "present"
}

file "nftables_ruleset" {
  path = "/etc/nftables.conf"
  mode = "0644"
  require = [
    package.nftables,
  ]
  content = <<-EOT
    #!/usr/sbin/nft -f
    # Replace only this table: `flush ruleset` would also delete tables other
    # tools own, notably Docker's nat rules behind the 127.0.0.11 resolver.
    table inet filter
    delete table inet filter

    table inet filter {
      chain input {
        type filter hook input priority 0; policy drop;
        iif "lo" accept
        ct state established,related accept
        ct state invalid drop
        ip protocol icmp accept
        ip6 nexthdr icmpv6 accept
        tcp dport { ${params.ports} } accept
      }
      chain forward {
        type filter hook forward priority 0; policy drop;
      }
      chain output {
        type filter hook output priority 0; policy accept;
      }
    }
  EOT
}

# Debian ships `ExecStop=/usr/sbin/nft flush ruleset`, so stopping nftables wipes
# every table on the host, and the watch below makes a ruleset change a restart,
# which is a stop. This narrows it to the one table the module owns.
#
# The bare `ExecStop=` matters: systemd appends to a list-valued directive, so
# without it the flush still runs first. The `-` keeps a stop from failing the
# unit when the table is already gone.
file "nftables_service_override" {
  path = "/etc/systemd/system/nftables.service.d/override.conf"
  mode = "0644"
  require = [
    package.nftables,
  ]
  content = <<-EOT
    [Service]
    ExecStop=
    ExecStop=-/usr/sbin/nft delete table inet filter
  EOT
}

# Without this the drop-in takes effect at the next reboot, and the stop that
# reboot performs is exactly the one it was written to fix.
command "nftables_daemon_reload" {
  run = "systemctl daemon-reload"
  on_changes = [
    file.nftables_service_override,
  ]
}

# Enabled explicitly: a ruleset not loaded at boot leaves the host open until the
# next converge. Ordered after the drop-in so the first restart is the narrowed one.
service "nftables" {
  ensure  = "running"
  enabled = true
  require = [
    package.nftables,
    file.nftables_ruleset,
    file.nftables_service_override,
    command.nftables_daemon_reload,
  ]
  watch = [
    file.nftables_ruleset,
  ]
}
