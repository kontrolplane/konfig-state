# The monitoring stack: Prometheus for metrics, Loki for logs, Grafana in front
# of both. Everything here receives rather than collects (the `observability`
# module on every host pushes to it), so this document names no host at all, and
# a new agent appears in Grafana as soon as it converges the baseline.

# Prometheus ships a release tarball per architecture, so it installs the way
# node_exporter does. Loki and Grafana come from the apt repository the
# `observability` module declares fleet-wide.
archive "prometheus" {
  source  = "https://github.com/prometheus/prometheus/releases/download/v${params.prometheus_version}/prometheus-${params.prometheus_version}.linux-${arch}.tar.gz"
  path    = "/opt/prometheus"
  sha256  = "${value.prometheus_sha256}"
  creates = "/opt/prometheus/prometheus-${params.prometheus_version}.linux-${arch}/prometheus"
}

group "prometheus" {
  ensure = "present"
}

user "prometheus" {
  ensure = "present"
  shell  = "/usr/sbin/nologin"
  home   = "/var/lib/prometheus"
  require = [
    group.prometheus,
  ]
}

# The TSDB, owned by the service account: systemd starts the unit in a directory
# that has to already be writable.
file "prometheus_data_directory" {
  path   = "/var/lib/prometheus"
  ensure = "directory"
  mode   = "0750"
  owner  = "prometheus"
  group  = "prometheus"
  require = [
    user.prometheus,
  ]
}

# Prometheus scrapes only itself; every other series arrives over remote write.
file "prometheus_configuration" {
  path  = "/etc/prometheus.yml"
  mode  = "0644"
  owner = "root"
  group = "prometheus"
  content = <<-EOT
    # managed by konfig
    global:
      scrape_interval: 15s
      evaluation_interval: 15s
      external_labels:
        fleet: "${value.organisation}"

    scrape_configs:
      - job_name: prometheus
        static_configs:
          - targets: ["127.0.0.1:${value.prometheus_port}"]
  EOT
}

# systemd_unit rather than the file/daemon-reload/service trio elsewhere in this
# repository: it owns the reload a changed unit needs, so there is none to forget.
#
# --web.enable-remote-write-receiver is what makes the push model work. It is off
# by default, and without it every agent's remote_write gets a 404 while
# Prometheus itself stays perfectly healthy.
systemd_unit "prometheus" {
  ensure  = "present"
  enabled = true
  state   = "started"
  require = [
    archive.prometheus,
    file.prometheus_configuration,
    file.prometheus_data_directory,
  ]
  content = <<-EOT
    [Unit]
    Description=Prometheus time series database
    Documentation=https://prometheus.io/docs/
    After=network-online.target
    Wants=network-online.target

    [Service]
    Type=simple
    User=prometheus
    Group=prometheus
    ExecStart=/opt/prometheus/prometheus-${params.prometheus_version}.linux-${arch}/prometheus \
      --config.file=/etc/prometheus.yml \
      --storage.tsdb.path=/var/lib/prometheus \
      --storage.tsdb.retention.time=${params.metrics_retention} \
      --web.listen-address=0.0.0.0:${value.prometheus_port} \
      --web.enable-remote-write-receiver
    ExecReload=/bin/kill -HUP $MAINPID
    Restart=on-failure
    RestartSec=30
    PrivateTmp=yes

    [Install]
    WantedBy=multi-user.target
  EOT
}

# The package ships the unit and the service account. What this replaces is its
# default configuration, which stores chunks under /tmp.
package "loki" {
  ensure  = "present"
  version = "${params.loki_version}"
}

file "loki_configuration" {
  path  = "/etc/loki/config.yml"
  mode  = "0644"
  owner = "root"
  group = "root"
  require = [
    package.loki,
  ]
  content = <<-EOT
    # managed by konfig
    auth_enabled: false

    server:
      http_listen_address: 0.0.0.0
      http_listen_port: ${value.loki_port}
      grpc_listen_port: 9096
      log_level: ${value.log_level}

    common:
      instance_addr: 127.0.0.1
      path_prefix: /var/lib/loki
      replication_factor: 1
      ring:
        kvstore:
          store: inmemory
      storage:
        filesystem:
          chunks_directory: /var/lib/loki/chunks
          rules_directory: /var/lib/loki/rules

    # Pinned rather than left to the package default: Loki refuses to start on a
    # schema older than its store.
    schema_config:
      configs:
        - from: 2024-01-01
          store: tsdb
          object_store: filesystem
          schema: v13
          index:
            prefix: index_
            period: 24h

    limits_config:
      retention_period: ${params.logs_retention}
      reject_old_samples: false

    # Without a compactor the retention above is a number nothing acts on.
    compactor:
      working_directory: /var/lib/loki/compactor
      retention_enabled: true
      delete_request_store: filesystem
  EOT
}

# The package creates the loki user but not its data directory, so without this
# Loki starts and fails to write its first chunk. nogroup rather than loki: the
# deb adds a system user with no group of its own.
file "loki_data_directory" {
  path   = "/var/lib/loki"
  ensure = "directory"
  mode   = "0750"
  owner  = "loki"
  group  = "nogroup"
  require = [
    package.loki,
  ]
}

service "loki" {
  ensure  = "running"
  enabled = true
  require = [
    package.loki,
    file.loki_configuration,
    file.loki_data_directory,
  ]
  watch = [
    file.loki_configuration,
  ]
}

package "grafana" {
  ensure  = "present"
  version = "${params.grafana_version}"
}

# Grafana reads this directory at start, so both datasources exist on a host
# nobody has opened. 0640 root:grafana matches the directory the package ships; a
# file grafana cannot read is one it silently starts without.
file "grafana_datasources" {
  path  = "/etc/grafana/provisioning/datasources/konfig.yaml"
  mode  = "0640"
  owner = "root"
  group = "grafana"
  require = [
    package.grafana,
  ]
  content = <<-EOT
    # managed by konfig
    apiVersion: 1

    datasources:
      - name: Prometheus
        uid: konfig-prometheus
        type: prometheus
        access: proxy
        url: http://127.0.0.1:${value.prometheus_port}
        isDefault: true
        editable: false

      - name: Loki
        uid: konfig-loki
        type: loki
        access: proxy
        url: http://127.0.0.1:${value.loki_port}
        editable: false
  EOT
}

# grafana.ini has no drop-in directory, and rewriting it means owning every
# default in it forever. Environment overrides are the supported way in, set here
# rather than in /etc/default/grafana-server, which an upgrade rewrites.
file "grafana_server_override" {
  path = "/etc/systemd/system/grafana-server.service.d/konfig.conf"
  mode = "0644"
  require = [
    package.grafana,
  ]
  content = <<-EOT
    [Service]
    Environment=GF_SERVER_HTTP_PORT=${value.grafana_port}
    Environment=GF_LOG_LEVEL=${value.log_level}
    Environment=GF_ANALYTICS_REPORTING_ENABLED=false
    Environment=GF_ANALYTICS_CHECK_FOR_UPDATES=false
  EOT
}

# Without this the drop-in takes effect at the next reboot.
command "grafana_daemon_reload" {
  run = "systemctl daemon-reload"
  on_changes = [
    file.grafana_server_override,
  ]
}

# grafana-server, not grafana: the package names its unit for the daemon.
service "grafana-server" {
  ensure  = "running"
  enabled = true
  require = [
    package.grafana,
    file.grafana_datasources,
    command.grafana_daemon_reload,
  ]
  watch = [
    file.grafana_datasources,
    file.grafana_server_override,
  ]
}

beacon "prometheus_down" {
  type    = "service"
  service = "prometheus"
}

beacon "loki_down" {
  type    = "service"
  service = "loki"
}

beacon "grafana_down" {
  type    = "service"
  service = "grafana-server"
}
