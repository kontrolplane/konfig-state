# Applied to every host. Agent facts (${hostname}) and value.<key> interpolate.

# --- base packages every box should have ---
package "curl" { ensure = "present" }
package "vim" { ensure = "present" }
package "htop" { ensure = "present" }
package "chrony" { ensure = "present" } # time sync

service "chrony" {
  ensure  = "running"
  require = ["package.chrony"]
}

# --- login banner naming the host and its environment ---
file "motd" {
  path    = "/etc/motd"
  mode    = "0644"
  content = "${value.org} fleet, host ${hostname}, environment ${value.env}.\nManaged by konfig. Make changes in the config repo, not by hand.\n"
}

# --- a non-root operator account with SSH access ---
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

# passwordless sudo for the deploy group
file "deploy-sudoers" {
  path    = "/etc/sudoers.d/deploy"
  mode    = "0440"
  content = "%deploy ALL=(ALL) NOPASSWD:ALL\n"
  require = ["group.deploy"]
}

# --- kernel / network hardening (runtime sysctls) ---
sysctl "net.ipv4.conf.all.rp_filter" { value = "1" }
sysctl "net.ipv4.tcp_syncookies" { value = "1" }
sysctl "vm.swappiness" { value = "10" }
sysctl "kernel.unprivileged_bpf_disabled" { value = "1" }

# --- keep the timezone consistent across the fleet ---
cmd "set-timezone" {
  run    = "timedatectl set-timezone ${value.timezone}"
  unless = "test \"$(timedatectl show -p Timezone --value)\" = \"${value.timezone}\""
}
