# konfig-state

desired state for the kontrolplane fleet, managed as code. edit a file, open a pull
request, merge. the konfig controlplane reconciles every agent to match this
repository on each sync, and anything removed from `konfig.hcl` is removed from
the fleet.

a reference example for a small platform: one application node backed by a
postgresql node, over a hardened baseline, with a k3s cluster alongside them.
targets a debian or ubuntu fleet using apt and systemd.

## deploy

point an organisation at this repository, trigger a sync (or wait for the
two-minute poll), then check status - last commit hash, last sync, any parse
error:

```sh
konfig git-source set https://github.com/kontrolplane/konfig-state.git main
konfig git-source sync
konfig git-source
```

check the repository before you push it, the same parse the controlplane does on
sync, plus module and document references:

```sh
konfig validate            # in a checkout of this repository
```

## enrolment facts

every host reports a `role` fact selecting its tier and an `environment` fact
(`production` or `staging`) selecting environment values. the baseline applies
to every host and needs no fact.

| host tier | facts |
|-----------|-------|
| application | `role=application` and `environment=production` |
| database | `role=database` and `environment=production` |
| kubernetes controlplane | `role=kubernetes-controlplane` and `environment=production` |
| kubernetes worker | `role=kubernetes-worker` and `environment=production` |
| storage | `role=storage` or `role=backup` (no host in the two-node example) |

provide them through `KONFIG_AGENT_FACTS`, or write them to `/etc/konfig/facts`,
one per line. use `environment=staging` on staging hosts to pull staging values.

```sh
KONFIG_AGENT_FACTS='role=application,environment=production'
```

## fleet model

| profile | applies to | contents |
|---------|-----------|----------|
| `baseline` | every host | base packages, `ca-certificates`, automatic security updates, time sync, a `deploy` sudo user, sysctl hardening, timezone, a login banner. includes the `hardening` and `observability` modules. |
| `application` | `role=application` | the application release binary (traefik/whoami as a runnable stand-in), a templated config pointing at the database, a systemd service, restart on change, a service beacon |
| `database` | `role=database` | postgresql, a systemd service, a service beacon |
| `kubernetes_controlplane` | `role=kubernetes-controlplane` | the k3s server: the config file holding the cluster token and the server flags, a systemd unit, restart on change, a service beacon. includes the `kubernetes` module |
| `kubernetes_worker` | `role=kubernetes-worker` | the k3s agent: the same binary and prerequisites pointed at a server instead, its own unit and beacon. includes the `kubernetes` module. no host in this example reports the fact, so like `storage` it converges nowhere until one does |
| `storage` | `role=storage` or `role=backup` | the backup tier: an nfs share mounted where backups land, its kernel module, a working copy of the operations scripts, a nightly cron entry that runs one of them, and a disk beacon watching the share fill. no host in this example reports those facts, so it converges nowhere, and these are the resource types a container cannot exercise |

each tier profile also includes the `firewall` module, which opens ssh plus that
tier's ports with nftables.

values carry environment data exposed to documents as `value.<key>`. the `fleet`
value sets defaults (organisation, timezone, the database host), and the
`production` and `staging` values override tuning such as `log_level` by the
`environment` fact. values merge in priority order, so the highest priority that
matches a host wins each key.

selectors are not limited to `equals`. this repository has a working example of
these forms:

| operator | where | matches |
|----------|-------|---------|
| `equals` | the `application`, `database`, and two kubernetes profiles, and the `production`/`staging`/`development` values | the fact is exactly this value |
| `in` | `storage` profile | the fact is one of several values, so one profile covers a storage and a backup tier |
| `matches` | `kubernetes` value | a glob, not a regular expression: `kubernetes-*` covers the controlplane and the worker roles without naming either, and a kubernetes tier added later picks the value up by being named the same way |

`exists` (the host reports the fact at all, whatever its value) and `not_equals`
round out the set, and nothing here uses them; see the [configuration
reference](https://github.com/kontrolplane/konfig/blob/main/docs/profiles-values-modules.md).

requisites order work and propagate change. `require` sequences resources, so a
service waits on its binary and config. `watch` restarts a service when a file
it depends on changes. `on_changes` runs a command only when a dependency
changed.

## layout

the manifest is `konfig.hcl`. `profiles/` and `modules/` hold the documents it
references, and `files/` holds artifacts served to agents by name with
`source = "konfig://<name>"` (add `render = true` to template one before it is
written).

```
konfig.hcl
profiles/
  baseline.hcl
  application.hcl
  database.hcl
  kubernetes-controlplane.hcl
  kubernetes-worker.hcl
  storage.hcl
modules/
  hardening.hcl
  observability.hcl
  firewall.hcl
  kubernetes.hcl
files/
  auto-upgrades.conf   # served verbatim
  motd                 # rendered with the agent's facts and value (render = true)
```

## resource types

between them the documents here use every resource type konfig manages, each one
doing a job the fleet actually needs rather than standing alone as a sample:

| resource | where | note |
|----------|-------|------|
| `package` `service` `file` `command` | `baseline`, tier profiles, modules | the everyday four. `service` declares `enabled` so boot persistence is converged, not inferred; `package` takes an optional `version` pin (shown commented in `storage`) |
| `user` `group` | `baseline` | the `deploy` account and its sudoers drop-in |
| `sysctl` | `baseline`, `kubernetes` | kernel tuning. a sysctl value has to be a literal: `konfig validate` renders values and params to empty placeholders and then rejects an empty one, so `value = "${params.x}"` converges but fails validation |
| `archive` | `observability`, `application` | a release tarball unpacked at a version |
| `beacon` | tier profiles, `storage` | watches a service or a mount and reports an event |
| `cron` | `storage` | a marked crontab entry konfig owns, running the checked-out script |
| `line_in_file` | `baseline` | the ntp pool line in `chrony.conf`, watched by the service |
| `block_in_file` | `hardening` | a marked block inside `limits.conf` |
| `git` | `storage` | the operations scripts, kept at a revision, that the cron entry runs |
| `mount` | `storage` | the share the backups land on |
| `kernel_module` | `storage`, `kubernetes` | the module the nfs mount needs, and `overlay`/`br_netfilter` for a k3s node |

`line_in_file` and `block_in_file` exist for files konfig does not own outright.
where konfig owns the whole file, use `file`: pointing both at one path makes the
two fight, and the host never converges.

## the kubernetes tier

the cluster is k3s, and konfig manages it the way it manages any other tier: the
`kubernetes` module puts the node prerequisites and the k3s binary on every
kubernetes host, and the two tier profiles differ only in the subcommand their
unit runs and the settings that point an agent at a server.

k3s ships as one static binary rather than a package or a tarball, so neither
`package` nor `archive` fits — `archive` unpacks a `.tar.gz` and a `file` source
comes from konfig's own store, not an arbitrary url. the module fetches it with a
`command` guarded by `creates`, under a path carrying the version, so the
download runs once per version and a bump is a real change rather than a silent
one. the release asset is named for the architecture and not uniformly (amd64 is
plain `k3s`, everything else carries a suffix), so the mapping is a `case` in the
shell rather than an `${arch}` interpolation.

**konfig's job stops at the node process.** what runs *inside* the cluster —
deployments, services, ingresses — is cluster state, reconciled by whatever
manages the cluster from the inside. templating manifests into
`/var/lib/rancher/k3s/server/manifests` from a profile would put two controllers
on one object and neither would settle.

joining a node is the one place where "edit a file, open a pull request, merge"
does not describe the whole lifecycle. `k3s_token` in the `kubernetes` value is a
pre-shared cluster token: the server writes it and every agent joins with it, so
it has to exist before the first converge rather than being produced by one. that
is why k3s is a better fit here than kubeadm, whose bootstrap tokens expire and
whose `init`/`join` konfig could only guard with `creates` — a resource that
reports "converged" from the presence of a file while the cluster behind it
degrades. seal the token before this reaches a real fleet; see
[secrets](#secrets).

`k3s kubectl` is how you reach the cluster from a server: the binary is not
installed through the k3s install script, so the `kubectl`, `crictl`, and `ctr`
symlinks that script would create are not there.

## reactors, orchestrations, and schedules

runtime behaviour is declared in `konfig.hcl` alongside the config, and all of it
is reconciled from this repository, so removing a block removes the object.

reactors act on fleet events, one per action kind:

- `self_heal` re-converges a host when a beacon reports its service down
  (`action = "converge"`).
- `reclaim_disk` vacuums the journal on the host whose disk beacon fired
  (`action = "run"`, with args).
- `page_on_disk` posts the same event to an endpoint of your own
  (`action = "webhook"`).

all three match on the events the agent actually emits (`beacon.service_down`,
`beacon.disk_high`): a reactor whose pattern never occurs is valid config that
simply never fires, and nothing reports that for you.

`self_heal` matches `service_down` for any service, so the k3s beacons are
covered by it and the kubernetes tiers add no reactor of their own.

orchestrations are ordered, multi-host workflows. `rolling_deploy` converges the
database first, then the application (`konfig orchestrations run
rolling_deploy`). `kubernetes_rollout` does the same for the cluster — the server
first, then the workers one at a time, because converging a worker can restart
its `k3s-agent` and take the node NotReady for a few seconds. konfig moves the
node's workload nowhere (draining is the cluster's own business), so the `batch`
is what keeps enough capacity up to absorb the pods that reschedule.
`fleet_smoke_test` pings every host two at a time and keeps going when one does
not answer (`batch` and `continue_on_failure`).

schedules fire on a cron. `nightly_converge` re-applies desired state every
night, `weekly_rollout` runs the rolling deploy, and `weekly_database_converge`
shows a schedule with a selector and a batch of its own: one database host at a
time.

## agentless hosts

`edge_router_01` is declared as an `ssh_host`: a machine that cannot run an
agent, targeted by facts like any other host and reached by the controlplane over
ssh. `konfig run` fans out to agents and ssh hosts together. the controlplane
only connects once `KONFIG_SSH_KEY` and `KONFIG_SSH_KNOWN_HOSTS` are set, so the
declaration is inert until then.

## secrets

the database password ships in the `database` value as plaintext, and the k3s
cluster token in the `kubernetes` value alongside it, to keep this example
runnable. for anything real, seal both: `konfig seal` encrypts a value to
your organisation's public key and prints an `ENC[...]` string safe to commit
inside a `value` block, and the controlplane opens it only while rendering an
agent's state.

```sh
konfig seal --value 'db-app-password'
# ENC[...]  paste this in place of the plaintext db_app_password value
```

the cluster token is worth sealing first: it is what joins a node to the cluster,
so anyone holding it can add one.

a value can also reference a secret the controlplane resolves at render time
(`env://NAME` or `file://PATH`) rather than sealing it. the console displays the
marker, never the plaintext. see the konfig secrets guide for sealing, rotation,
and the external reference schemes.

## before you deploy

replace the placeholder ssh key in `profiles/baseline.hcl` (`authorized_keys`)
with your team's real public keys, and review the sudoers drop-in in the same
file, which grants the `deploy` group passwordless sudo. point the `archive`
source and `ExecStart` in `profiles/application.hcl` at your real release
artifact instead of the traefik/whoami stand-in.

for the cluster, set `k3s_server` in the `kubernetes` value to a name your worker
hosts actually resolve, replace `k3s_token` with a sealed one, and check
`k3s_version` against the [k3s releases](https://github.com/k3s-io/k3s/releases) —
it is pinned to a release that existed when this was written, not tracked.

## adapting to other distributions

this targets debian or ubuntu (apt and systemd), using names such as
`postgresql`, `ssh`, and `chrony`. whoami, node_exporter, and k3s install from
release binaries, so those are distribution independent. for a mixed fleet, split the tier profiles and select by the
`package_manager` or `init` facts (for example `package_manager = apt`), or keep
one profile per operating system family. agents report `package_manager` and
`init` automatically.
