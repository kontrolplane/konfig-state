# What belongs to *this* fleet's monitoring host rather than to the stack: the
# Prometheus/Loki/Grafana install is the `monitoring` module.

# Grafana reads provisioned dashboards from this directory at start. The provider
# lives here rather than in the module because the dashboards it loads are this
# fleet's.
file "grafana_dashboard_directory" {
  path   = "/var/lib/grafana/dashboards"
  ensure = "directory"
  mode   = "0750"
  owner  = "grafana"
  group  = "grafana"
}

file "grafana_dashboard_provider" {
  path  = "/etc/grafana/provisioning/dashboards/konfig.yaml"
  mode  = "0640"
  owner = "root"
  group = "grafana"
  require = [
    file.grafana_dashboard_directory,
  ]
  content = <<-EOT
    # managed by konfig
    apiVersion: 1

    providers:
      - name: konfig
        orgId: 1
        folder: konfig
        type: file
        # This repository is the source of truth, so Grafana refuses browser
        # edits rather than letting the next converge silently undo them.
        disableDeletion: true
        allowUiUpdates: false
        options:
          path: /var/lib/grafana/dashboards
  EOT
}

# Served from files/ so an export from Grafana can be dropped straight back in.
# Deliberately not rendered: dashboard JSON is full of Grafana's own ${...}
# syntax, which konfig would interpolate away.
file "fleet_overview_dashboard" {
  path   = "/var/lib/grafana/dashboards/fleet-overview.json"
  source = "konfig://fleet-overview.json"
  mode   = "0640"
  owner  = "grafana"
  group  = "grafana"
  require = [
    file.grafana_dashboard_directory,
  ]
}

# Loki keeps every chunk on local disk. The module's compactor enforces the
# retention period; this notices when that is not keeping up, and emits the
# beacon.disk_high the reclaim_disk and page_on_disk reactors act on.
beacon "monitoring_disk_high" {
  type        = "disk"
  mount_point = "/var/lib/loki"
  threshold   = 85
  interval    = 300
}
