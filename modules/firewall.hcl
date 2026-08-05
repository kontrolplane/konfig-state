# Host firewall via nftables. The including profile passes the TCP ports to
# accept as a comma-separated params.ports; always include 22 so a converge
# cannot lock out SSH. The ruleset is a managed file, so converges stay
# idempotent and a change reloads it.

package "nftables" { ensure = "present" }

file "nftables-ruleset" {
  path    = "/etc/nftables.conf"
  mode    = "0644"
  require = ["package.nftables"]
  content = <<-EOT
    #!/usr/sbin/nft -f
    flush ruleset

    table inet filter {
      chain input {
        type filter hook input priority 0; policy drop;
        iif "lo" accept
        ct state established,related accept
        ct state invalid drop
        ip protocol icmp accept
        ip6 nexthdr ipv6-icmp accept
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

service "nftables" {
  ensure  = "running"
  require = ["package.nftables", "file.nftables-ruleset"]
  watch   = ["file.nftables-ruleset"]
}
