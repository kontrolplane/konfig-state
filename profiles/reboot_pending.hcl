# The hosts waiting on a restart, selected by a fact konfig reports about
# itself.
#
# Every other profile here matches on something an operator wrote down at
# enrolment — `role`, `environment`. This one matches on `reboot_required`, which
# the agent works out on each beat from the host's own package metadata, so
# membership changes without anybody editing this repository: a host joins when
# apt leaves /var/run/reboot-required behind and leaves when the restart happens.
# That is the whole point of it. The console's profile page shows the count
# moving on its own, which is the clearest demonstration in this repository that
# facts select configuration rather than the other way round.
#
# It sits at priority 20, above the tiers at 10, so it layers over whichever tier
# the host is in rather than replacing it. An overlay is meant to be thin: three
# resources, none of which a tier profile also declares.
#
# What it deliberately does not do is reboot. A restart window is an operational
# decision with a blast radius — the database tier is converged one host at a
# time by `weekly_database_converge` for exactly that reason — so this profile
# announces and observes, and the restart stays something an operator triggers
# (`konfig run command --fact reboot_required=true`) or that unattended-upgrades
# is configured to do on its own.
#
# The patch facts are opt-in per host (KONFIG_PATCH_FACTS_ENABLED), so a fleet
# that never asks the patch question never matches this profile and pays nothing
# for it.

# /etc/issue.d does not exist on a stock debian, and a file resource does not
# create the directories above its path.
file "issue_directory" {
  path   = "/etc/issue.d"
  ensure = "directory"
  mode   = "0755"
}

# The notice lands in /etc/issue.d rather than /etc/motd because the baseline
# already owns /etc/motd: two profiles managing one path is one path with two
# answers, and which one a host ends up with is then a question about merge order
# instead of about what the fleet declared. issue.d is read by agetty at the
# console login prompt, which is where somebody who cannot ssh in is looking.
#
# `${name}` and `${pending_updates}` are the agent's own variables — its name and
# its facts — interpolated at render, so the file says which host and how many
# updates without this repository knowing either.
#
# `security_updates` is deliberately absent from this text. A package manager
# that cannot classify a security update omits that fact rather than reporting
# zero, and an unknown key fails the render closed. Naming it here would mean
# this profile converged on debian and failed on anything that cannot tell a
# security update from an ordinary one.
file "reboot_notice" {
  path = "/etc/issue.d/90-konfig-reboot.issue"
  mode = "0644"
  require = [
    file.issue_directory,
  ]
  content = <<-EOT
    ${name} is waiting on a restart to finish applying updates.
    ${pending_updates} package update(s) are pending on this host.
    managed by konfig — see konfig-state/profiles/reboot_pending.hcl

  EOT
}

# The marker apt writes when a package it installed needs a restart to take
# effect. A file beacon emits beacon.file_changed when it appears or its contents
# change, so the fleet announces the restart requirement on the events page at
# the moment it arises rather than at the next converge.
#
# The same event is available to a reactor: point one at file_changed to page
# somebody, the way page_on_disk does for disk_high.
beacon "reboot_marker" {
  type     = "file"
  path     = "/var/run/reboot-required"
  interval = 300
}
