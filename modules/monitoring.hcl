# The monitoring stack: Prometheus for metrics, Loki for logs, Grafana in front
# of both. A complete, self-contained tier another fleet could take unchanged.
#
# Everything here receives rather than collects. The fleet's telemetry agent is
# the `observability` module on every host, which scrapes its own node_exporter
# and reads its own journal, then pushes both here. That direction is the whole
# design: a pull-based Prometheus would need a list of every host in the fleet
# written into its scrape config, which is a second inventory to keep in step
# with the one the controlplane already has — and it goes stale the moment a
# host is enrolled. Pushing means this document names no host at all, and a new
# agent appears in Grafana as soon as it converges the baseline.
#
# The cost is that the three listeners below are reachable from the fleet
# network, which is why the tier's firewall args open exactly those three ports
# and nothing else.

# Prometheus publishes a real release tarball per architecture, so it installs
# the way node_exporter does: `archive` against a digest, and a unit written
# here. Loki and Grafana come from Grafana's apt repository instead — the
# `observability` module declares it fleet-wide for Alloy, and pkgrepo resources
# are applied before package resources across the whole desired state, so these
# install from it without needing a `require` this document cannot express.
archive "prometheus" {
  source  = "https://github.com/prometheus/prometheus/releases/download/v${params.prometheus_version}/prometheus-${params.prometheus_version}.linux-${arch}.tar.gz"
  path    = "/opt/prometheus"
  sha256  = "${value.prometheus_sha256}"
  creates = "/opt/prometheus/prometheus-${params.prometheus_version}.linux-${arch}/prometheus"
}

group "prometheus" {
  ensure = "present"
}

# nologin: the only thing that runs as prometheus is the unit below.
user "prometheus" {
  ensure = "present"
  shell  = "/usr/sbin/nologin"
  home   = "/var/lib/prometheus"
  require = [
    group.prometheus,
  ]
}

# The TSDB. Owned by the service account rather than created by it, because
# systemd starts the unit in a directory that has to already be writable.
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

# Prometheus scrapes only itself. Every other series arrives over remote write
# from the fleet's Alloy instances, so there are no targets to list here.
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

# systemd_unit rather than the file/daemon-reload/service trio the rest of this
# repository spells out by hand: a unit file is a systemd concept, and this
# resource owns the reload a changed unit needs. Written that way there is no
# reload to forget, and no window where systemd runs the old unit while the
# report already reads converged.
#
# --web.enable-remote-write-receiver is what makes the push model work. It is
# off by default, and without it every agent's remote_write gets a 404 while
# Prometheus itself stays perfectly healthy — a fleet with no metrics and
# nothing reporting an error.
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

# Loki from Grafana's apt repository. Its package ships the unit and the loki
# service account; what it ships and this document replaces is the default
# configuration, which stores chunks under /tmp.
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

    # v13/tsdb is the current schema. Loki refuses to start on a schema older
    # than its store, so this is pinned rather than left to the package default.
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

    # Single-binary Loki keeps every chunk forever unless a compactor is told to
    # delete. Without this the retention above is a number nothing acts on, and
    # the disk beacon on the tier profile is what eventually notices.
    compactor:
      working_directory: /var/lib/loki/compactor
      retention_enabled: true
      delete_request_store: filesystem
  EOT
}

# The package creates the loki user but not its data directory, and the unit
# runs as that user, so without this Loki starts and fails to write its first
# chunk. path_prefix above is what points at it.
#
# nogroup rather than loki: the deb adds a system user with no group of its own,
# so loki's primary group is nogroup and a directory owned by a "loki" group
# would be one the service cannot write to - if useradd had even left a group of
# that name to chgrp to.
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

# Datasources as provisioning rather than clicks: Grafana reads this directory
# at start, so the two datasources exist on a host that has never been opened.
# `isDefault` on Prometheus is what makes a new panel query metrics without
# picking a source first.
#
# 0640 root:grafana because the directory the package ships is root:grafana
# 0750, and a file grafana cannot read is one it silently starts without.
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

# Grafana has no drop-in directory for grafana.ini, and rewriting the file the
# package owns means owning every default in it forever. Its environment
# overrides are the supported way in, and a systemd drop-in is where they can be
# set without touching /etc/default/grafana-server, which the unit reads for
# CONF_FILE and the paths and which an upgrade rewrites.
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

# systemd reads units from disk once, so the drop-in above takes effect at the
# next daemon-reload - which on an unattended host is the next reboot.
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
