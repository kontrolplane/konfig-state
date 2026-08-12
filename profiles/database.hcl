package "postgresql" {
  ensure = "present"
}

service "postgresql" {
  ensure = "running"
  require = [
    package.postgresql,
  ]
}

beacon "postgresql-down" {
  type    = "service"
  service = "postgresql"
}
