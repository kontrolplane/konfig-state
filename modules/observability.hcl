archive "node_exporter" {
  source  = "https://github.com/prometheus/node_exporter/releases/download/v${params.version}/node_exporter-${params.version}.linux-${arch}.tar.gz"
  path    = "/opt/node_exporter"
  sha256  = "${value.node_exporter_sha256}"
  creates = "/opt/node_exporter/node_exporter-${params.version}.linux-${arch}/node_exporter"
}

file "node_exporter_service" {
  path = "/etc/systemd/system/node_exporter.service"
  mode = "0644"
  require = [
    archive.node_exporter,
  ]
  content = <<-EOT
    [Unit]
    Description=Prometheus Node Exporter
    After=network.target

    [Service]
    ExecStart=/opt/node_exporter/node_exporter-${params.version}.linux-${arch}/node_exporter
    Restart=on-failure
    DynamicUser=yes

    [Install]
    WantedBy=multi-user.target
  EOT
}

command "reload_systemd_node_exporter" {
  run = "systemctl daemon-reload"
  on_changes = [
    file.node_exporter_service,
  ]
}

service "node_exporter" {
  ensure  = "running"
  enabled = true
  require = [
    command.reload_systemd_node_exporter,
  ]
  watch = [
    file.node_exporter_service,
  ]
}

# Grafana's apt repository, declared here rather than on the monitoring tier
# because Alloy below is what every host needs from it, and the tier that also
# installs Loki and Grafana is one host out of the fleet.
#
# The signing key is fetched from key_url and written armoured under
# /etc/apt/keyrings, and the resource refreshes the index after a change, so a
# package from this repository is installable in the same converge that declares
# it. pkgrepo resources are ordered before package resources across the whole
# desired state, which is what lets the monitoring module install from this one
# without a `require` that could not cross documents anyway.
pkgrepo "grafana" {
  ensure      = "present"
  uri         = "https://apt.grafana.com"
  description = "Grafana OSS and the Grafana Labs agents"
  suites      = ["stable"]
  components  = ["main"]
  key_url     = "https://apt.grafana.com/gpg.key"
}

# Alloy is the fleet's telemetry agent: it scrapes the node_exporter above over
# the loopback and reads this host's journal, then pushes both to the monitoring
# tier.
#
# Pushing rather than being scraped is why nothing on this host has to be
# reachable from the monitoring host. node_exporter stays on 9100 for a local
# scraper, the journal is read as a file, and the only traffic that leaves is
# outbound to two endpoints - so the firewall module's port list per tier does
# not grow by one for every telemetry source added later.
package "alloy" {
  ensure  = "present"
  version = "${params.alloy_version}"
}

# Alloy runs as its own unprivileged user and the journal is root:systemd-journal
# 2640, so without this it starts cleanly and ships no logs at all. adm covers
# /var/log for a host whose journal is still forwarded to syslog.
#
# Guarded with `unless` rather than `creates`: group membership is the state to
# converge, and it is what an operator removing the account by hand would undo.
command "alloy_journal_access" {
  run    = "usermod --append --groups systemd-journal,adm alloy"
  unless = "id -nG alloy | grep -qw systemd-journal"
  require = [
    package.alloy,
  ]
}

# The endpoints come from the `monitoring` value rather than a parameter: which
# host receives the fleet's telemetry is one fleet-wide fact, and a value is
# what every document already reads it from. Nothing here names a tier, so this
# module converges the same on a host that happens to be the monitoring host.
file "alloy_configuration" {
  path  = "/etc/alloy/config.alloy"
  mode  = "0644"
  owner = "root"
  group = "root"
  require = [
    package.alloy,
  ]
  content = <<-EOT
    // managed by konfig

    prometheus.scrape "node_exporter" {
      targets = [{
        __address__ = "127.0.0.1:9100",
        instance    = "${hostname}",
        job         = "node",
      }]
      forward_to      = [prometheus.remote_write.fleet.receiver]
      scrape_interval = "15s"
    }

    prometheus.remote_write "fleet" {
      endpoint {
        url = "http://${value.monitoring_host}:${value.prometheus_port}/api/v1/write"
      }
    }

    // The unit name is the label that makes a journal searchable per service;
    // without this rule every entry arrives carrying only the host.
    //
    // `job` is set here rather than in the `labels` block below, and that is not
    // a style choice: loki.source.journal stamps its own component id as `job`
    // after the static labels are applied, so a job set there arrives as
    // "loki.source.journal.fleet". Relabel rules run last and are the only stage
    // that wins. Getting this wrong is silent - every service stays healthy,
    // every line reaches Loki, and only a query for job="systemd-journal"
    // returns nothing.
    loki.relabel "journal" {
      forward_to = []

      rule {
        source_labels = ["__journal__systemd_unit"]
        target_label  = "unit"
      }

      rule {
        target_label = "job"
        replacement  = "systemd-journal"
      }
    }

    loki.source.journal "fleet" {
      forward_to    = [loki.write.fleet.receiver]
      relabel_rules = loki.relabel.journal.rules
      labels        = {
        host        = "${hostname}",
        environment = "${value.environment}",
      }
    }

    loki.write "fleet" {
      endpoint {
        url = "http://${value.monitoring_host}:${value.loki_port}/loki/api/v1/push"
      }
    }
  EOT
}

service "alloy" {
  ensure  = "running"
  enabled = true
  require = [
    package.alloy,
    file.alloy_configuration,
    command.alloy_journal_access,
    service.node_exporter,
  ]
  watch = [
    file.alloy_configuration,
  ]
}

beacon "alloy_down" {
  type    = "service"
  service = "alloy"
}
