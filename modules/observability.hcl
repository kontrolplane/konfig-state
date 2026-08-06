# Prometheus node_exporter, installed from the official release tarball (a
# static binary, so it works on any distribution) and run as a systemd service.
# The including profile passes version as params.version. ${arch} is the agent's
# reported architecture (amd64 or arm64), matching the release naming.

archive "node-exporter" {
  source  = "https://github.com/prometheus/node_exporter/releases/download/v${params.version}/node_exporter-${params.version}.linux-${arch}.tar.gz"
  path    = "/opt/node_exporter"
  creates = "/opt/node_exporter/node_exporter-${params.version}.linux-${arch}/node_exporter"
}

file "node-exporter-service" {
  path    = "/etc/systemd/system/node_exporter.service"
  mode    = "0644"
  require = ["archive.node-exporter"]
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

cmd "reload-systemd-node-exporter" {
  run       = "systemctl daemon-reload"
  onchanges = ["file.node-exporter-service"]
}

service "node_exporter" {
  ensure  = "running"
  require = ["cmd.reload-systemd-node-exporter"]
  watch   = ["file.node-exporter-service"]
}
