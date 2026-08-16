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
