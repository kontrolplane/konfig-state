package "postgresql" {
  ensure = "present"
}

service "postgresql" {
  ensure = "running"
  require = [
    package.postgresql,
  ]
}

beacon "postgresql_down" {
  type    = "service"
  service = "postgresql"
}
