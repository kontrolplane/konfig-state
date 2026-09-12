# konfig-state

desired state for the kontrolplane fleet, managed as code. edit a file, open a pull
request, merge. the konfig controlplane reconciles every agent to match this
repository on each sync, and anything removed from `konfig.hcl` is removed from
the fleet.

a reference example for a small platform: one application node backed by a
postgresql node, with a monitoring node collecting metrics and logs from both,
over a hardened baseline. targets a debian or ubuntu fleet using apt and
systemd.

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
| monitoring | `role=monitoring` and `environment=production` |
| storage | `role=storage` or `role=backup` (no host in the two-node example) |
| bastion | `role=bastion` or `role=jump` (no host in the two-node example) |

the `reboot_pending` overlay is the exception: it selects on `reboot_required`,
which the agent reports about itself when `KONFIG_PATCH_FACTS_ENABLED=true` is
set on the host, so nothing is enrolled for it and its membership changes on its
own.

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
| `monitoring` | `role=monitoring` | prometheus, loki, and grafana are the `monitoring` module: the prometheus release tarball verified against its digest and run from a `systemd_unit` with its remote-write receiver enabled, loki and grafana from grafana's apt repository, and both datasources provisioned so grafana is useful before anyone opens it. the profile document adds the fleet dashboard and a disk beacon on loki's store |
| `bastion` | `role=bastion` or `role=jump` | the jump host tier: a second sshd drop-in that adds to the hardening module's rather than arguing with it (sshd takes the first value it is given for a keyword, so 20- can only add to 10-), a reload on change instead of a second `service` resource, fail2ban with its own jail file, and a service beacon the `self_heal` reactor acts on. the firewall include opens ssh and nothing else. no host in this example reports those facts |
| `storage` | `role=storage` or `role=backup` | the backup tier: an nfs share mounted where backups land, its kernel module, a working copy of the operations scripts, a nightly cron entry that runs one of them, and a disk beacon watching the share fill. no host in this example reports those facts, so it converges nowhere, and these are the resource types a container cannot exercise |
| `reboot_pending` | `reboot_required=true` | an overlay at priority 20, above the tiers: a login-prompt notice naming the host and its pending update count, and a file beacon on apt's `/var/run/reboot-required` marker. it announces and observes rather than restarting anything - when a host reboots stays an operator's decision. the only profile here selected by a fact the agent reports about itself, so its membership changes with no edit to this repository |

each tier profile also includes the `firewall` module, which opens ssh plus that
tier's ports with nftables.

values carry environment data exposed to documents as `value.<key>`. the `fleet`
value sets defaults (organisation, timezone, the database host), and the
`production` and `staging` values override tuning such as `log_level` by the
`environment` fact. values merge in priority order, so the highest priority that
matches a host wins each key.

a value can also select on a fact the agent reports about itself rather than one
you enrol it with: `release_digests_amd64` and `release_digests_arm64` carry the
`sha256` of each release tarball and are chosen by the `arch` fact, because one
digest cannot cover two architectures and both `archive` sources interpolate
`${arch}`.

selectors are not limited to `equals`. this repository uses three of the five
operators, so the forms you reach for first have a working example:

| operator | where | matches |
|----------|-------|---------|
| `equals` | `application` and `database` profiles, `production`/`staging` values | the fact is exactly this value |
| `in` | `storage` profile | the fact is one of several values, so one profile covers a storage and a backup tier |
| `exists` | `datacentre_time` value | the host reports the fact at all, whatever its value. a host in a datacentre gets the local time source over the public pool, and which datacentre it names does not matter. no host in this example reports the fact |

`not_equals` and `matches` (a glob, not a regular expression) are the two this
repository has no use for yet;
see the [configuration reference](https://github.com/kontrolplane/konfig/blob/main/docs/profiles-values-modules.md).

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
  monitoring.hcl
  bastion.hcl
  storage.hcl
  reboot_pending.hcl
modules/
  hardening.hcl
  observability.hcl
  firewall.hcl
  monitoring.hcl
files/
  auto-upgrades.conf   # served verbatim
  motd                 # rendered with the agent's facts and value (render = true)
  fleet-overview.json  # the grafana dashboard, served as-is (no render)
```

## resource types

between them the documents here use every resource type konfig manages, each one
doing a job the fleet actually needs rather than standing alone as a sample:

| resource | where | note |
|----------|-------|------|
| `package` `service` `file` `command` | `baseline`, tier profiles, modules | the everyday four. `service` declares `enabled` so boot persistence is converged, not inferred; `package` takes an optional `version` pin (shown commented in `storage`); the two `file`s that can lock the fleet out carry a `validate` guard |
| `user` `group` | `baseline` | the `deploy` account and its sudoers drop-in |
| `sysctl` | `baseline` | kernel tuning |
| `archive` | `observability`, `application` | a release tarball unpacked at a version, checked against a `sha256` before it is extracted |
| `beacon` | tier profiles, `storage`, `reboot_pending` | watches a service, a mount, or a file and reports an event. the file beacon on `reboot_pending` fires on apt's reboot marker appearing, so the fleet says it needs restarting at the moment it does rather than at the next converge |
| `cron` | `storage` | a marked crontab entry konfig owns, running the checked-out script |
| `line_in_file` | `baseline` | the ntp pool line in `chrony.conf`, watched by the service. its `regexp` is what makes it *the* pool line: the package ships one of its own, and a literal match appends a second rather than replacing it |
| `block_in_file` | `hardening` | a marked block inside `limits.conf` |
| `git` | `storage` | the operations scripts, kept at a revision, that the cron entry runs |
| `systemd_unit` | `monitoring` module | prometheus, which ships a tarball and no unit. it owns the daemon-reload a changed unit needs, which the `file` + `command` + `service` trio elsewhere in this repository leaves to the author |
| `pkgrepo` | `observability` module | grafana's apt repository, with its signing key fetched and the index refreshed, so `alloy` on every host and `loki`/`grafana` on the monitoring tier install from it |
| `mount` `kernel_module` | `storage` | the share backups land on, and the module it needs |

`line_in_file` and `block_in_file` exist for files konfig does not own outright.
where konfig owns the whole file, use `file`: pointing both at one path makes the
two fight, and the host never converges.

## telemetry

every host runs two things from the `observability` module in the baseline:
node_exporter, and grafana alloy. alloy scrapes node_exporter over the loopback
and reads the host's journal, then pushes both to the monitoring tier -
`remote_write` to prometheus and `/loki/api/v1/push` to loki.

that direction is the point. a pull-based prometheus needs a list of every host
written into its scrape config, which is a second inventory to keep in step with
the one the controlplane already has, and it is stale the moment a host is
enrolled. pushing means `modules/monitoring.hcl` names no host at all, nothing on
an application or database host has to be reachable from the monitoring host, and
a new agent appears in grafana as soon as it converges the baseline.

the monitoring host is named once, in the `monitoring` value:

| key | used by |
|-----|---------|
| `monitoring_host` | the endpoints alloy pushes to, on every host |
| `prometheus_port` `loki_port` | the listener the monitoring tier binds, and the endpoint alloy pushes to |
| `grafana_port` | grafana's listener |

the ports are values rather than module parameters because two modules have to
agree on them: `monitoring` binds the listeners and `observability` writes the
endpoints. a parameter would be two defaults that can disagree, and the failure
that produces is an agent pushing into a closed port while both halves report
converged.

grafana's datasources and the `fleet overview` dashboard are provisioned from
this repository, so a freshly converged host has both without anyone opening it.
the dashboard is `files/fleet-overview.json`, served with `source =
"konfig://fleet-overview.json"` and deliberately *not* rendered: dashboard json
is full of grafana's own `${...}` syntax, and rendering it would interpolate
those as konfig variables.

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

the monitoring tier is what made two of those reactors live. `beacon.disk_high`
was declared only on the `storage` profile, which no host reports facts for, so
`reclaim_disk` and `page_on_disk` were configuration that never fired. the disk
beacon on loki's store in `profiles/monitoring.hcl` is a real host emitting it.

orchestrations are ordered, multi-host workflows. `rolling_deploy` converges the
database first, then the application (`konfig orchestrations run
rolling_deploy`). `fleet_smoke_test` pings every host two at a time and keeps
going when one does not answer (`batch` and `continue_on_failure`).

schedules fire on a cron. `nightly_converge` re-applies desired state every
night, `weekly_rollout` runs the rolling deploy, and `weekly_database_converge`
shows a schedule with a selector and a batch of its own: one database host at a
time.

## agentless hosts

every host in this fleet runs an agent, so no `ssh_host` is declared. a machine
that cannot run one is declared with an `ssh_host` block instead: it is targeted
by facts like any other host and reached by the controlplane over ssh, so
`konfig run` fans out to agents and ssh hosts together, and the same profiles
converge onto it.

```hcl
ssh_host "appliance_01" {
  address = "192.0.2.10"
  user    = "konfig"
  port    = 22

  facts = {
    role        = "network"
    environment = "production"
  }
}
```

the controlplane only connects once `KONFIG_SSH_KEY` and
`KONFIG_SSH_KNOWN_HOSTS` are set, so such a declaration stays inert until then.

## secrets

the database password ships in the `database` value as plaintext to keep this
example runnable. for anything real, seal it: `konfig seal` encrypts a value to
your organisation's public key and prints an `ENC[...]` string safe to commit
inside a `value` block, and the controlplane opens it only while rendering an
agent's state.

```sh
konfig seal --value 'db-app-password'
# ENC[...]  paste this in place of the plaintext db_app_password value
```

sealing needs `KONFIG_MASTER_KEY` set on the controlplane: it wraps each
organisation's sealing private key at rest, so without it secrets are simply off
and `konfig seal` answers `501 secrets are not enabled on this controlplane`.
generate one per deployment and keep it - lose it and every sealed value in this
repository is unreadable.

```sh
head -c 32 /dev/urandom | base64      # KONFIG_MASTER_KEY, 32 bytes base64
```

the organisation's keypair is created the first time a sealing key is asked for,
so there is no key to provision by hand. anyone who can log in can seal, because
sealing only needs the public half; opening happens on the controlplane while it
renders an agent's state, and never in the console or the CLI.

a value can also reference a secret the controlplane resolves at render time
rather than sealing it, for fleets whose secrets already live somewhere else.
both schemes are closed until an operator opens them, because this repository is
untrusted input - anyone who can open a pull request chooses what is in it:

| scheme | needs | reads |
|--------|-------|-------|
| `env://NAME` | `SECRETS_ENV_ALLOW` listing the names a config repo may read (`APP_*` matches a prefix) | that variable in the controlplane's environment |
| `file://PATH` | `SECRETS_FILE_ROOT` set to one directory | that file, if it resolves inside the root after symlinks |

konfig's own secrets (`KONFIG_MASTER_KEY`, `JWT_SIGNING_TOKEN`, the agent tokens,
the database url) are refused even when the allow-list would match them. an
unresolved reference is left in place as a marker with an error in the
controlplane log, so a broken secret reads as broken rather than as empty.

## before you deploy

the `database` profile installs postgresql and starts it, and nothing more: no
`listen_addresses`, no `pg_hba.conf` entry, and no roles. nothing in this example
connects to it over the network — the application tier's traefik/whoami stand-in
never does — so a tier you add that does connect needs those provided first, and
opening postgresql to the network is a decision for whoever owns the database
tier rather than a default this example ships.

grafana's initial credentials are the package default, `admin` / `admin`, and it
prompts for a new password at first sign-in. this repository does not set one:
`GF_SECURITY_ADMIN_PASSWORD` in the systemd drop-in would put it in the process
environment where every user on the host can read it from `/proc`. seal a value
and provision it properly, or change it in the browser once.

replace the placeholder ssh key in `profiles/baseline.hcl` (`authorized_keys`)
with your team's real public keys, and review the sudoers drop-in in the same
file, which grants the `deploy` group passwordless sudo. point the `archive`
source and `ExecStart` in `profiles/application.hcl` at your real release
artifact instead of the traefik/whoami stand-in.

## adapting to other distributions

this targets debian or ubuntu (apt and systemd), using names such as
`postgresql`, `ssh`, and `chrony`. whoami and node_exporter install from release
binaries, so those are distribution independent. for a mixed fleet, split the tier profiles and select by the
`package_manager` or `init` facts (for example `package_manager = apt`), or keep
one profile per operating system family. agents report `package_manager` and
`init` automatically.
