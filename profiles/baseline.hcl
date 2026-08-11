package "curl" { ensure = "present" }

package "vim" { ensure = "present" }

package "htop" { ensure = "present" }

package "openssh-server" { ensure = "present" }

package "ca-certificates" { ensure = "present" }

package "unattended-upgrades" { ensure = "present" }

file "auto-upgrades" {
  path    = "/etc/apt/apt.conf.d/20auto-upgrades"
  mode    = "0644"
  require = ["package.unattended-upgrades"]
  content = <<-EOT
    APT::Periodic::Update-Package-Lists "1";
    APT::Periodic::Unattended-Upgrade "1";
  EOT
}

package "chrony" { ensure = "present" }

service "chrony" {
  ensure  = "running"
  require = ["package.chrony"]
}

file "login-banner" {
  path    = "/etc/motd"
  mode    = "0644"
  content = "${value.organisation} fleet, host ${hostname}, environment ${value.environment}.\nManaged by konfig. Make changes in the configuration repository, not by hand.\n"
}

group "deploy" {
  ensure = "present"
  gid    = "2000"
}

user "deploy" {
  ensure  = "present"
  uid     = "2000"
  gid     = "2000"
  shell   = "/bin/bash"
  home    = "/home/deploy"
  require = ["group.deploy"]
  authorized_keys = ["ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIExampleKeyReplaceMe deploy@kontrolplane"]
}

file "deploy-sudoers" {
  path    = "/etc/sudoers.d/deploy"
  mode    = "0440"
  content = "%deploy ALL=(ALL) NOPASSWD:ALL\n"
  require = ["group.deploy"]
}

sysctl "net.ipv4.conf.all.rp_filter" { value = "1" }

sysctl "net.ipv4.tcp_syncookies" { value = "1" }

sysctl "vm.swappiness" { value = "10" }

sysctl "kernel.unprivileged_bpf_disabled" { value = "1" }

command "set-timezone" {
  run    = "timedatectl set-timezone ${value.timezone}"
  unless = "test \"$(timedatectl show -p Timezone --value)\" = \"${value.timezone}\""
}
