# The monitoring tier: Prometheus, Loki, and Grafana are the `monitoring`
# module, included from konfig.hcl, because that stack is a complete install
# another fleet could take unchanged. What is left here is what belongs to
# *this* fleet's monitoring host rather than to the stack — the dashboard that
# describes this fleet, and the beacon watching the disk its data lands on.

# Provisioned dashboards are read from a directory at start, the same mechanism
# as the datasources in the module. The provider is declared here rather than
# there because the dashboards it loads are this fleet's, and a module that
# created the directory but never filled it would be wiring with nothing behind
# it.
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
        # This repository is the source of truth for the dashboard, so editing
        # it in the browser is a change that the next converge silently undoes.
        # Saying so here makes Grafana refuse the edit instead.
        disableDeletion: true
        allowUiUpdates: false
        options:
          path: /var/lib/grafana/dashboards
  EOT
}

# Served from files/ rather than inlined: a dashboard is a large generated
# document that an operator exports from Grafana and drops back in, and a
# heredoc would make every such round trip a diff against escaped JSON.
#
# No `render = true`. Dashboard JSON is full of Grafana's own ${...} template
# syntax, and rendering it would interpolate those as konfig variables and write
# out a dashboard with holes in it. The datasource uids it points at are fixed by
# the module, so there is nothing here to template anyway.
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

# Loki keeps every chunk on local disk, and this tier is the one host in the
# fleet whose disk fills because the fleet is working rather than because
# something is wrong. The compactor in the module enforces the retention period;
# this notices when that is not keeping up.
#
# /var/lib/loki rather than /: the beacon reports the filesystem the path is on,
# so naming the directory that grows says what is being watched. When it passes
# the threshold the agent emits beacon.disk_high, which is what makes the
# reclaim_disk and page_on_disk reactors in konfig.hcl fire — until this tier
# existed the only beacon emitting it was on the storage profile, which has no
# host, so both reactors were configuration that never ran.
beacon "monitoring_disk_high" {
  type        = "disk"
  mount_point = "/var/lib/loki"
  threshold   = 85
  interval    = 300
}
