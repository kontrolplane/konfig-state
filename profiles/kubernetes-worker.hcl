# The k3s agent: a node that runs pods and nothing else. Same binary and same
# prerequisites as the controlplane tier — both include the `kubernetes` module —
# so the only difference is the subcommand the unit runs and the two settings that
# point the agent at a server.
#
# No host in this example reports role=kubernetes-worker, so like the storage
# tier this profile converges nowhere until one does. Give a host the fact and it
# joins; that is the whole enrolment.

file "k3s_configuration_directory" {
  path   = "/etc/rancher/k3s"
  ensure = "directory"
  mode   = "0700"
}

# The agent needs the address of a server and the cluster token, which is the
# same token the server writes — that is what k3s joins on. Both come from the
# `kubernetes` value, which matches either role, so there is one place to change
# them for the whole cluster.
file "k3s_agent_configuration" {
  path = "/etc/rancher/k3s/config.yaml"
  mode = "0600"
  require = [
    file.k3s_configuration_directory,
  ]
  content = <<-EOT
    server: "https://${value.k3s_server}:6443"
    token: "${value.k3s_token}"
  EOT
}

file "k3s_agent_service" {
  path = "/etc/systemd/system/k3s-agent.service"
  mode = "0644"
  require = [
    "command.install_k3s",
    file.k3s_agent_configuration,
  ]
  content = <<-EOT
    [Unit]
    Description=k3s agent
    Wants=network-online.target
    After=network-online.target

    [Service]
    Type=notify
    ExecStart=/usr/local/bin/k3s-${value.k3s_version} agent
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

command "reload_systemd_k3s_agent" {
  run = "systemctl daemon-reload"
  on_changes = [
    file.k3s_agent_service,
  ]
}

service "k3s-agent" {
  ensure  = "running"
  enabled = true
  require = [
    command.reload_systemd_k3s_agent,
  ]
  watch = [
    file.k3s_agent_service,
    file.k3s_agent_configuration,
  ]
}

beacon "k3s_agent_down" {
  type    = "service"
  service = "k3s-agent"
}
