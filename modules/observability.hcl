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

# Declared here rather than on the monitoring tier because Alloy below is what
# every host needs from it. pkgrepo resources are applied before package
# resources across the whole desired state, so the monitoring module installs
# Loki and Grafana from it without a `require` that could not cross documents.
pkgrepo "grafana" {
  ensure      = "present"
  uri         = "https://apt.grafana.com"
  description = "Grafana OSS and the Grafana Labs agents"
  suites      = ["stable"]
  components  = ["main"]
  key_url     = "https://apt.grafana.com/gpg.key"
}

# The fleet's telemetry agent: scrapes the node_exporter above over the loopback,
# reads this host's journal, and pushes both to the monitoring tier. Pushing is
# why nothing here has to be reachable from the monitoring host, and why a tier's
# port list does not grow with every telemetry source added later.
package "alloy" {
  ensure  = "present"
  version = "${params.alloy_version}"
}

# Without this Alloy starts cleanly and ships no logs at all: the journal is
# root:systemd-journal 2640 and it runs unprivileged. adm covers /var/log on a
# host still forwarding to syslog. `unless`, because membership is the state.
command "alloy_journal_access" {
  run    = "usermod --append --groups systemd-journal,adm alloy"
  unless = "id -nG alloy | grep -qw systemd-journal"
  require = [
    package.alloy,
  ]
}

# The endpoints come from the `monitoring` value rather than a parameter: which
# host receives the fleet's telemetry is one fleet-wide fact.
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

    // `job` is set here and not in the `labels` block below:
    // loki.source.journal stamps its own component id as `job` after the static
    // labels are applied, and relabel rules are the only stage that wins. Getting
    // it wrong is silent: every line still reaches Loki under the wrong job.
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
