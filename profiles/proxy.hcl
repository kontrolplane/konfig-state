# Traefik edge router. Installed from the official release binary (static, so
# distribution-agnostic) and run as a systemd service. The static configuration
# ships from the file store; a host-specific dashboard router is templated in
# this file. ${value.traefik_version} and ${arch} pick the release.

group "traefik" { ensure = "present" }

user "traefik" {
  ensure  = "present"
  shell   = "/usr/sbin/nologin"
  home    = "/var/lib/traefik"
  require = ["group.traefik"]
}

archive "traefik" {
  source  = "https://github.com/traefik/traefik/releases/download/v${value.traefik_version}/traefik_v${value.traefik_version}_linux_${arch}.tar.gz"
  path    = "/opt/traefik/${value.traefik_version}"
  creates = "/opt/traefik/${value.traefik_version}/traefik"
}

# Static configuration (entrypoints, providers, dashboard), served verbatim from
# the file store, content-addressed and cached on the agent by hash.
file "traefik-configuration" {
  path    = "/etc/traefik/traefik.yml"
  source  = "konfig://traefik/traefik.yml"
  mode    = "0644"
  owner   = "traefik"
  group   = "traefik"
  require = ["user.traefik"]
}

# Dynamic configuration: a per-host dashboard router, templated with facts and
# values.
file "traefik-dynamic" {
  path    = "/etc/traefik/dynamic/dashboard.yml"
  mode    = "0644"
  owner   = "traefik"
  group   = "traefik"
  require = ["user.traefik"]
  content = <<-EOT
    http:
      routers:
        dashboard:
          rule: "Host(`${hostname}.${value.organisation}.internal`)"
          service: api@internal
          entryPoints:
            - web
  EOT
}

file "traefik-service" {
  path    = "/etc/systemd/system/traefik.service"
  mode    = "0644"
  require = ["archive.traefik", "user.traefik"]
  content = <<-EOT
    [Unit]
    Description=Traefik edge router
    After=network.target

    [Service]
    User=traefik
    Group=traefik
    ExecStart=/opt/traefik/${value.traefik_version}/traefik --configFile=/etc/traefik/traefik.yml
    Restart=on-failure
    AmbientCapabilities=CAP_NET_BIND_SERVICE

    [Install]
    WantedBy=multi-user.target
  EOT
}

cmd "reload-systemd-traefik" {
  run       = "systemctl daemon-reload"
  onchanges = ["file.traefik-service"]
}

service "traefik" {
  ensure  = "running"
  require = ["file.traefik-service", "file.traefik-configuration"]
  watch   = ["file.traefik-configuration", "file.traefik-dynamic", "file.traefik-service"]
}
