package "nftables" {
  ensure = "present"
}

# `udp_ports` defaults to empty and the rule is omitted entirely when it is, so a
# tier that needs no udp keeps the ruleset it had. It exists for the kubernetes
# tiers: the flannel overlay is vxlan, which is udp, and no amount of
# established/related tracking lets a node reach a pod on another node without it.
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
        tcp dport { ${params.ports} } accept%{if params.udp_ports != ""}
        udp dport { ${params.udp_ports} } accept%{endif}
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

# Enabled explicitly: a ruleset that is not loaded at boot leaves the host open
# between the reboot and the next converge.
service "nftables" {
  ensure  = "running"
  enabled = true
  require = [
    package.nftables,
    file.nftables_ruleset,
  ]
  watch = [
    file.nftables_ruleset,
  ]
}
