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

archive "system_information" {
  source  = "https://github.com/kontrolplane/system-information/releases/download/v${value.system_information_version}/system-information_v${value.system_information_version}_linux_${arch}.tar.gz"
  path    = "/opt/system-information/${value.system_information_version}"
  sha256  = "${value.system_information_sha256}"
  creates = "/opt/system-information/${value.system_information_version}/system-information"
}

file "system_information_service" {
  path = "/etc/systemd/system/system-information.service"
  mode = "0644"
  require = [
    archive.system_information,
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

command "reload_systemd_system_information" {
  run = "systemctl daemon-reload"
  on_changes = [
    file.system_information_service,
  ]
}

service "system-information" {
  ensure  = "running"
  enabled = true
  require = [
    command.reload_systemd_system_information,
  ]
  watch = [
    file.system_information_service,
  ]
}

beacon "system_information_down" {
  type    = "service"
  service = "system-information"
}
