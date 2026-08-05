# redis. Package and service names are apt and systemd style; on other
# distributions adjust (see README).

package "redis-server" { ensure = "present" }

# Tuned configuration, served verbatim from the file store.
file "redis-configuration" {
  path    = "/etc/redis/redis.conf"
  source  = "konfig://redis/redis.conf"
  mode    = "0640"
  owner   = "redis"
  group   = "redis"
  require = ["package.redis-server"]
}

service "redis-server" {
  ensure  = "running"
  require = ["package.redis-server", "file.redis-configuration"]
  watch   = ["file.redis-configuration"]
}
