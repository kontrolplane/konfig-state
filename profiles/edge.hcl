# Traefik edge router and TLS terminator. Installed from the official release
# binary (static) and run as a systemd service. It redirects HTTP to HTTPS and
# requests Let's Encrypt certificates for public routes. The static
# configuration ships from the file store; the routers are templated in this
# file. ${value.traefik_version} and ${arch} pick the release.

group "traefik" { ensure = "present" }

user "traefik" {
  ensure  = "present"
  shell   = "/usr/sbin/nologin"
  home    = "/var/lib/traefik"
  require = ["group.traefik"]
}

# State directory where traefik stores issued certificates. Owned by the traefik
# user so it can create acme.json with private permissions itself.
file "traefik-state" {
  path    = "/var/lib/traefik"
  ensure  = "directory"
  mode    = "0700"
  owner   = "traefik"
  group   = "traefik"
  require = ["user.traefik"]
}

archive "traefik" {
  source  = "https://github.com/traefik/traefik/releases/download/v${value.traefik_version}/traefik_v${value.traefik_version}_linux_${arch}.tar.gz"
  path    = "/opt/traefik/${value.traefik_version}"
  creates = "/opt/traefik/${value.traefik_version}/traefik"
}

# Static configuration (entrypoints, certificate resolver, dashboard), served
# verbatim from the file store.
file "traefik-configuration" {
  path    = "/etc/traefik/traefik.yml"
  source  = "konfig://traefik/traefik.yml"
  mode    = "0644"
  owner   = "traefik"
  group   = "traefik"
  require = ["user.traefik"]
}

# Dynamic configuration, templated with facts and values: a public route to the
# application tier (a real Let's Encrypt certificate) and the traefik dashboard
# on the internal hostname (a self-signed certificate, since Let's Encrypt
# cannot issue for .internal names).
file "traefik-dynamic" {
  path    = "/etc/traefik/dynamic/routers.yml"
  mode    = "0644"
  owner   = "traefik"
  group   = "traefik"
  require = ["user.traefik"]
  content = <<-EOT
    http:
      routers:
        application:
          rule: "Host(`application.${value.organisation}.example`)"
          service: application
          entryPoints:
            - websecure
          tls:
            certResolver: letsencrypt
        dashboard:
          rule: "Host(`${hostname}.${value.organisation}.internal`)"
          service: api@internal
          entryPoints:
            - websecure
          tls: {}
      services:
        application:
          loadBalancer:
            servers:
              - url: "http://${value.application_host}:8080"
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
  require = ["cmd.reload-systemd-traefik", "file.traefik-configuration", "file.traefik-state"]
  watch   = ["file.traefik-configuration", "file.traefik-dynamic", "file.traefik-service"]
}

# Report when traefik stops so the self-heal reactor can re-converge the host.
beacon "traefik-down" {
  type    = "service"
  service = "traefik"
}
