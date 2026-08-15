# Everything a k3s node needs before it has a role: the kernel prerequisites, the
# tuning a kubelet runs out of without, and the k3s binary itself. Both the
# controlplane and the worker tier include it, so a server and an agent are
# prepared identically and only their k3s role differs.
#
# overlay backs the container filesystem and br_netfilter is what puts bridged
# traffic through iptables, which is how a Service ClusterIP reaches a pod on the
# same node. k3s loads both itself at runtime; they are declared so a host missing
# one is drift konfig reports rather than a cluster that half works.
#
# These are `command` and not `kernel_module` on purpose. konfig decides a module
# is loaded by looking for it in /proc/modules, where a module compiled *into* the
# kernel never appears — so on any host whose kernel has these built in (the
# demonstration containers, and plenty of real distribution kernels) the resource
# would run `modprobe` on every converge and fail every time, because there is no
# .ko to load. Guarding on the capability instead of the module is both correct
# and portable: /proc/filesystems lists overlay however it got there, and the
# bridge-nf sysctl keys exist only once bridge netfilter is available.
command "load_overlay" {
  run    = "modprobe overlay"
  unless = "grep -qw overlay /proc/filesystems"
}

command "load_br_netfilter" {
  run    = "modprobe br_netfilter"
  unless = "test -e /proc/sys/net/bridge/bridge-nf-call-iptables"
}

# Set after the thing that creates the keys: they do not exist until bridge
# netfilter is available, and a sysctl write to a missing key fails.
sysctl "net.bridge.bridge-nf-call-iptables" {
  value = "1"
  require = [
    command.load_br_netfilter,
  ]
}

sysctl "net.bridge.bridge-nf-call-ip6tables" {
  value = "1"
  require = [
    command.load_br_netfilter,
  ]
}

sysctl "net.ipv4.ip_forward" {
  value = "1"
}

# The kubelet opens an inotify instance per container it watches, and the kernel
# defaults are reached long before a node is full — the symptom is pods stuck
# starting with "too many open files" from a component that has plenty of file
# descriptors.
#
# These would read better as module parameters, one per tier. They are literals
# because `konfig validate` renders params and values to empty placeholders and
# then rejects a sysctl with an empty value, so `value = "${params.x}"` is a
# resource that converges correctly and fails validation.
sysctl "fs.inotify.max_user_instances" {
  value = "512"
}

sysctl "fs.inotify.max_user_watches" {
  value = "524288"
}

# The kubelet refuses to start with swap enabled unless it is explicitly
# configured for it. `swapoff -a` handles the running system; the guard makes it
# a no-op on the converges after the first.
command "disable_swap" {
  run    = "swapoff -a"
  unless = "test -z \"$(swapon --show --noheadings)\""
}

# ...and this is what survives a reboot. /etc/fstab belongs to the host, so the
# swap line is commented in place rather than rewritten: konfig does not own this
# file and a `file` resource pointed at it would fight whatever else edits it.
# The original line is kept behind the marker, so re-enabling swap is uncommenting
# it rather than reconstructing it.
command "disable_swap_fstab" {
  run    = "sed -i '/^[^#].*[[:space:]]swap[[:space:]]/ s/^/# disabled by konfig: /' /etc/fstab"
  unless = "test -z \"$(grep -E '^[^#].*[[:space:]]swap[[:space:]]' /etc/fstab)\""
}

# k3s ships as a single static binary rather than a distribution package or a
# tarball, so neither `package` nor `archive` fits: `archive` unpacks a .tar.gz,
# and `file` sources from konfig's own store, not an arbitrary URL. `command`
# with a `creates` guard is the resource for it — the download runs once per
# version and is an unchanged no-op on every converge after.
#
# The versioned path is what makes a version bump a real change rather than a
# silent one: the guard misses, the new binary lands beside the old, and the unit
# files in the tier profiles (which interpolate the same value) point at it. curl
# comes from the baseline profile, which every host gets.
#
# The release asset is named for the architecture, and not uniformly — amd64 is
# plain `k3s`, every other architecture carries a suffix — so the mapping happens
# in the shell rather than as a ${arch} interpolation. The `+` in a k3s version
# tag is percent-encoded in the download URL.
command "install_k3s" {
  creates = "/usr/local/bin/k3s-${value.k3s_version}"
  run     = <<-EOT
    set -eu
    case ${arch} in
      amd64) asset=k3s ;;
      arm64) asset=k3s-arm64 ;;
      *) echo "no k3s release asset for ${arch}" >&2; exit 1 ;;
    esac
    url="https://github.com/k3s-io/k3s/releases/download/v${value.k3s_version}%2Bk3s1/$asset"
    curl -fsSL "$url" -o /usr/local/bin/.k3s-${value.k3s_version}.partial
    chmod 0755 /usr/local/bin/.k3s-${value.k3s_version}.partial
    mv /usr/local/bin/.k3s-${value.k3s_version}.partial /usr/local/bin/k3s-${value.k3s_version}
  EOT
}
