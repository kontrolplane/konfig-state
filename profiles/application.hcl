# The application tier: a single application node. To keep this example runnable
# end to end it deploys traefik/whoami as a small real HTTP service standing in
# for your application; replace the archive source and ExecStart with your own
# release. Its configuration points at the PostgreSQL node.

group "acme-web" { ensure = "present" }

user "acme-web" {
  ensure  = "present"
  shell   = "/usr/sbin/nologin"
  home    = "/var/lib/acme-web"
  require = ["group.acme-web"]
}

archive "acme-web" {
  source  = "https://github.com/traefik/whoami/releases/download/v${value.application_version}/whoami_v${value.application_version}_linux_${arch}.tar.gz"
  path    = "/opt/acme-web/${value.application_version}"
  creates = "/opt/acme-web/${value.application_version}/whoami"
}

# Application configuration, templated with the cluster connection string. The
# stand-in does not read it, but it shows how konfig renders values into a real
# config file; your application would consume it.
file "acme-web-configuration" {
  path    = "/etc/acme-web/config.yaml"
  mode    = "0644"
  owner   = "acme-web"
  group   = "acme-web"
  require = ["user.acme-web"]
  content = <<-EOT
    server:
      address: ":8080"
    log:
      level: ${value.log_level}
    database:
      url: "postgresql://${value.db_app_user}@${value.db_host}/${value.db_name}?sslmode=disable"
  EOT
}

file "acme-web-service" {
  path    = "/etc/systemd/system/acme-web.service"
  mode    = "0644"
  require = ["archive.acme-web", "user.acme-web", "file.acme-web-configuration"]
  content = <<-EOT
    [Unit]
    Description=acme-web application
    After=network.target

    [Service]
    User=acme-web
    Group=acme-web
    # The database password comes from an out-of-band environment file. See the
    # secrets note in the README; the leading dash makes it optional.
    EnvironmentFile=-/etc/acme-web/secrets.env
    ExecStart=/opt/acme-web/${value.application_version}/whoami -port 8080
    Restart=on-failure

    [Install]
    WantedBy=multi-user.target
  EOT
}

cmd "reload-systemd-acme-web" {
  run       = "systemctl daemon-reload"
  onchanges = ["file.acme-web-service"]
}

service "acme-web" {
  ensure  = "running"
  require = ["cmd.reload-systemd-acme-web"]
  watch   = ["file.acme-web-configuration", "file.acme-web-service"]
}

beacon "acme-web-down" {
  type    = "service"
  service = "acme-web"
}
