# Applied to every host. Agent facts (${hostname}) and value.<key> interpolate.

# Base packages every host needs.
package "curl" { ensure = "present" }

package "vim" { ensure = "present" }

package "htop" { ensure = "present" }

# SSH access to every host (the deploy user's keys land below). Also what
# fail2ban's sshd jail watches.
package "openssh-server" { ensure = "present" }

# Trusted certificate authority bundle, required for HTTPS: package downloads and
# the archive fetches in other profiles.
package "ca-certificates" { ensure = "present" }

# Automatic security updates.
package "unattended-upgrades" { ensure = "present" }

# Turn on the periodic run. The package already ships the security origin, so
# this is what makes updates actually apply.
file "auto-upgrades" {
  path    = "/etc/apt/apt.conf.d/20auto-upgrades"
  mode    = "0644"
  require = ["package.unattended-upgrades"]
  content = <<-EOT
    APT::Periodic::Update-Package-Lists "1";
    APT::Periodic::Unattended-Upgrade "1";
  EOT
}

# Time synchronisation.
package "chrony" { ensure = "present" }

service "chrony" {
  ensure  = "running"
  require = ["package.chrony"]
}

# Login banner naming the host and its environment.
file "login-banner" {
  path    = "/etc/motd"
  mode    = "0644"
  content = "${value.organisation} fleet, host ${hostname}, environment ${value.environment}.\nManaged by konfig. Make changes in the configuration repository, not by hand.\n"
}

# A non-root operator account with SSH access.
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
  # Replace with your team's real public keys before deploying.
  authorized_keys = ["ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIExampleKeyReplaceMe deploy@acme"]
}

# Passwordless sudo for the deploy group.
file "deploy-sudoers" {
  path    = "/etc/sudoers.d/deploy"
  mode    = "0440"
  content = "%deploy ALL=(ALL) NOPASSWD:ALL\n"
  require = ["group.deploy"]
}

# Kernel and network hardening (runtime sysctls).
sysctl "net.ipv4.conf.all.rp_filter" { value = "1" }

sysctl "net.ipv4.tcp_syncookies" { value = "1" }

sysctl "vm.swappiness" { value = "10" }

sysctl "kernel.unprivileged_bpf_disabled" { value = "1" }

# Keep the timezone consistent across the fleet.
cmd "set-timezone" {
  run    = "timedatectl set-timezone ${value.timezone}"
  unless = "test \"$(timedatectl show -p Timezone --value)\" = \"${value.timezone}\""
}
