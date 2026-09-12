# The hosts waiting on a restart, selected by `reboot_required`, a fact the
# agent works out on each beat, so membership changes with no edit here. The
# patch facts are opt-in per host (KONFIG_PATCH_FACTS_ENABLED).
#
# It announces and observes rather than restarting: when a host reboots stays an
# operator's decision (`konfig run command --fact reboot_required=true`).

# /etc/issue.d does not exist on a stock debian, and a file resource does not
# create the directories above its path.
file "issue_directory" {
  path   = "/etc/issue.d"
  ensure = "directory"
  mode   = "0755"
}

# issue.d rather than /etc/motd, which the baseline already owns: two profiles
# managing one path is one path with two answers. agetty reads it at the console
# login prompt, where somebody who cannot ssh in is looking.
#
# `security_updates` is deliberately absent: a package manager that cannot
# classify one omits the fact rather than reporting zero, and an unknown key
# fails the render closed.
file "reboot_notice" {
  path = "/etc/issue.d/90-konfig-reboot.issue"
  mode = "0644"
  require = [
    file.issue_directory,
  ]
  content = <<-EOT
    ${name} is waiting on a restart to finish applying updates.
    ${pending_updates} package update(s) are pending on this host.
    managed by konfig (see konfig-state/profiles/reboot_pending.hcl)

  EOT
}

# Apt's restart marker. The beacon emits beacon.file_changed when it appears, so
# the requirement shows up at the moment it arises rather than at the next
# converge. A reactor can act on it the way page_on_disk does for disk_high.
beacon "reboot_marker" {
  type     = "file"
  path     = "/var/run/reboot-required"
  interval = 300
}
