group "system-information" {
  ensure = "present"
}

user "system-information" {
  ensure = "present"
  shell  = "/usr/sbin/nologin"
  home   = "/var/lib/system-information"
  require = [
    group.system-information,
  ]
}

archive "system-information" {
  source  = "https://github.com/kontrolplane/system-information/releases/download/v${value.system_information_version}/system-information_v${value.system_information_version}_linux_${arch}.tar.gz"
  path    = "/opt/system-information/${value.system_information_version}"
  creates = "/opt/system-information/${value.system_information_version}/system-information"
}

file "system-information-service" {
  path = "/etc/systemd/system/system-information.service"
  mode = "0644"
  require = [
    archive.system-information,
    user.system-information,
  ]
  content = <<-EOT
    [Unit]
    Description=system-information application
    After=network.target

    [Service]
    User=system-information
    Group=system-information
    ExecStart=/opt/system-information/${value.system_information_version}/system-information -port 8080
    Restart=on-failure

    [Install]
    WantedBy=multi-user.target
  EOT
}

command "reload-systemd-system-information" {
  run = "systemctl daemon-reload"
  on_changes = [
    file.system-information-service,
  ]
}

service "system-information" {
  ensure = "running"
  require = [
    command.reload-systemd-system-information,
  ]
  watch = [
    file.system-information-service,
  ]
}

beacon "system-information-down" {
  type    = "service"
  service = "system-information"
}
