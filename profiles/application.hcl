# The acme-web application, deployed from a release binary and run as a systemd
# service. Replace the archive source with your real release artifact.
# ${value.application_version} and ${arch} pick the release.

group "acme-web" { ensure = "present" }

user "acme-web" {
  ensure  = "present"
  shell   = "/usr/sbin/nologin"
  home    = "/var/lib/acme-web"
  require = ["group.acme-web"]
}

archive "acme-web" {
  source  = "https://github.com/acme/acme-web/releases/download/v${value.application_version}/acme-web_${value.application_version}_linux_${arch}.tar.gz"
  path    = "/opt/acme-web/${value.application_version}"
  creates = "/opt/acme-web/${value.application_version}/acme-web"
}

# Application configuration, templated with the fleet's service addresses and
# the host's environment. Non-secret values only; secrets arrive through the
# systemd unit's environment file.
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
      host: ${value.database_host}
      port: 5432
    cache:
      host: ${value.cache_host}
      port: 6379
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
    # Secrets (the database password and similar) come from an out-of-band file
    # this repository never contains. The leading dash makes it optional so the
    # unit still starts before you provide it. See README.
    EnvironmentFile=-/etc/acme-web/secrets.env
    ExecStart=/opt/acme-web/${value.application_version}/acme-web --config /etc/acme-web/config.yaml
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

# Report when the application stops so the self-heal reactor can re-converge.
beacon "acme-web-down" {
  type    = "service"
  service = "acme-web"
}
