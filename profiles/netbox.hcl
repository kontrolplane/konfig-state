# The netbox tier: NetBox itself is the `netbox` module, included from
# konfig.hcl, because it is a complete application install that another fleet
# could take unchanged. What is left here is what belongs to *this* fleet's
# netbox host rather than to NetBox — the rotation of the log its nightly
# housekeeping entry writes.
#
# The module's cron entry redirects into /var/log/netbox-housekeeping.log and
# nothing truncates it. On a host that converges for a year that is a file which
# only grows, so the tier that creates it also rotates it.

package "logrotate" {
  ensure = "present"
}

file "netbox_housekeeping_logrotate" {
  path = "/etc/logrotate.d/netbox-housekeeping"
  mode = "0644"
  require = [
    package.logrotate,
  ]
  content = <<-EOT
    /var/log/netbox-housekeeping.log {
      weekly
      rotate 8
      compress
      delaycompress
      missingok
      notifempty
      create 0640 netbox netbox
    }
  EOT
}
