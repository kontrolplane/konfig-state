package "postgresql" {
  ensure = "present"
}

service "postgresql" {
  ensure  = "running"
  enabled = true
  require = [
    package.postgresql,
  ]
}

beacon "postgresql_down" {
  type    = "service"
  service = "postgresql"
}
