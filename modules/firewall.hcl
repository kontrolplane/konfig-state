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
    # Replace only this table, never the whole ruleset: `flush ruleset` also
    # deletes tables other tools own — notably Docker's nat rules, which are what
    # make the embedded DNS resolver at 127.0.0.11 work, so a reload would break
    # name resolution for everything on the host.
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

# The ruleset above is careful not to flush; the unit that loads it is not.
# Debian ships `ExecStop=/usr/sbin/nft flush ruleset`, so *stopping* nftables
# deletes every table on the host — including the ones other tools own and this
# module went out of its way to leave alone. A watch below restarts the service,
# and a restart is a stop, so changing the ruleset file was enough to trigger it.
#
# On a containerised host that flush takes out Docker's nat table, which is what
# DNATs 127.0.0.11:53 to the embedded resolver. Nothing recreates it short of
# recreating the container: name resolution stays dead, and the first package
# that is not already in the image fails to install while every other resource
# still reports unchanged.
#
# The drop-in narrows the stop to the one table this module owns. The bare
# `ExecStop=` matters: systemd appends to a list-valued directive, so without it
# the flush would still run first. The `-` prefix keeps a stop from failing the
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

# systemd reads units from disk once. Without a reload the drop-in takes effect
# at the next daemon-reload, which on an unattended host is the next reboot —
# and the stop that reboot performs is exactly the one it was written to fix.
command "nftables_daemon_reload" {
  run = "systemctl daemon-reload"
  on_changes = [
    file.nftables_service_override,
  ]
}

# Enabled explicitly: a ruleset that is not loaded at boot leaves the host open
# between the reboot and the next converge.
#
# Ordered after the drop-in and its reload so the first restart this resource
# performs is already the narrowed one.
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
