# Point chrony at a chosen NTP pool.
#
# chrony.conf ships with the distribution and konfig does not own it, so this
# edits the one line it cares about instead of replacing the file — that is what
# `line_in_file` is for. Owning the whole file with a `file` resource would fight
# whatever the package updates in it.

line_in_file "ntp-pool" {
  path    = "/etc/chrony/chrony.conf"
  line    = "pool ${params.pool} iburst"
  ensure  = "present"
  require = ["package.chrony"]
}

service "chrony" {
  ensure = "running"
  watch  = ["line_in_file.ntp-pool"]
}
