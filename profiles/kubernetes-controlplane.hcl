# The k3s server: the kubernetes control plane, and on a single-server cluster a
# schedulable node as well. The binary and the node prerequisites come from the
# `kubernetes` module this profile includes; what is left here is the part that
# makes the node a server rather than an agent.
#
# konfig's job stops at the node process. What runs *inside* the cluster —
# deployments, services, ingresses — is cluster state, reconciled by whatever
# manages the cluster from the inside. Templating manifests into
# /var/lib/rancher/k3s/server/manifests from here would put two controllers on
# one object and neither would settle.

file "k3s_configuration_directory" {
  path   = "/etc/rancher/k3s"
  ensure = "directory"
  mode   = "0700"
}

# k3s reads this on start, so the cluster token and the server flags live in a
# file konfig owns rather than strung along the unit's ExecStart. The service
# watches it, so changing a flag restarts the server; 0600 because the token in
# it is what joins a node to the cluster.
#
# traefik is disabled because this fleet's ingress is not the cluster's business:
# the application tier already runs one outside kubernetes.
file "k3s_server_configuration" {
  path = "/etc/rancher/k3s/config.yaml"
  mode = "0600"
  require = [
    file.k3s_configuration_directory,
  ]
  content = <<-EOT
    token: "${value.k3s_token}"
    tls-san:
      - "${value.k3s_server}"
    write-kubeconfig-mode: "0600"
    disable:
      - traefik
  EOT
}

# `command.install_k3s` is quoted rather than written bare because it is declared
# in the `kubernetes` module, and a bare reference only resolves against the
# document it is written in. The id is the same either way, and the agent resolves
# it against the host's merged state — where the module's resources sit alongside
# this profile's. Drop the module from the include list and the converge fails
# naming this requisite, which is the right way for that mistake to surface.
file "k3s_server_service" {
  path = "/etc/systemd/system/k3s.service"
  mode = "0644"
  require = [
    "command.install_k3s",
    file.k3s_server_configuration,
  ]
  content = <<-EOT
    [Unit]
    Description=k3s server
    Wants=network-online.target
    After=network-online.target

    [Service]
    Type=notify
    ExecStart=/usr/local/bin/k3s-${value.k3s_version} server
    KillMode=process
    Delegate=yes
    LimitNOFILE=1048576
    TasksMax=infinity
    TimeoutStartSec=0
    Restart=always
    RestartSec=5s

    [Install]
    WantedBy=multi-user.target
  EOT
}

command "reload_systemd_k3s" {
  run = "systemctl daemon-reload"
  on_changes = [
    file.k3s_server_service,
  ]
}

# Watching both the unit and the config means a token rotation or a changed flag
# restarts the server on the same converge that writes it, instead of leaving the
# host declaring one thing and running another until someone notices.
service "k3s" {
  ensure  = "running"
  enabled = true
  require = [
    command.reload_systemd_k3s,
  ]
  watch = [
    file.k3s_server_service,
    file.k3s_server_configuration,
  ]
}

# The existing self_heal reactor matches beacon.service_down for any service, so
# this beacon re-converges a server that stopped without any new reactor.
beacon "k3s_server_down" {
  type    = "service"
  service = "k3s"
}
