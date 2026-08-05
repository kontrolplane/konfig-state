# nginx reverse proxy. The static site config ships from the file store
# (files/nginx/konfig.conf), served verbatim and cached on the agent by hash.

package "nginx" { ensure = "present" }

# our site config, by reference — content lives in the repo under files/
file "nginx-site" {
  path    = "/etc/nginx/conf.d/konfig.conf"
  source  = "konfig://nginx/konfig.conf"
  mode    = "0644"
  require = ["package.nginx"]
}

# drop the stock default site so ours is authoritative
file "nginx-default" {
  path   = "/etc/nginx/sites-enabled/default"
  ensure = "absent"
}

service "nginx" {
  ensure  = "running"
  require = ["package.nginx"]
  watch   = ["file.nginx-site"] # reload nginx when the config changes
}
