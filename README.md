# konfig-state

desired state for the kontrolplane fleet, managed as code. edit a file, open a
pull request, merge. the konfig controlplane reconciles every agent to match this
repository on each sync, and anything removed from `konfig.hcl` is removed from
the fleet.

a reference example for a small platform: an application node, a postgresql
node, and a monitoring node collecting metrics and logs from both, over a
hardened baseline. targets a debian or ubuntu fleet using apt and systemd.

<img width="1509" height="851" alt="dashboard overview kontrolplane/konfig" src="https://github.com/user-attachments/assets/7b6a6945-563d-42f6-83c3-192cbfce86b7" />

## deploy

point an organisation at this repository, trigger a sync (or wait for the
two-minute poll), then check status (last commit hash, last sync, any parse
error):

```sh
konfig git-source set https://github.com/kontrolplane/konfig-state.git main
konfig git-source sync
konfig git-source
```

`konfig validate`, run in a checkout, is the same parse the controlplane does on
sync plus module and document references. run it before you push.

## enrolment facts

every host reports a `role` fact selecting its tier and an `environment` fact
(`production`, `staging`, or `development`) selecting environment values. the
baseline applies to every host and needs no fact.

| host tier | tier fact |
|-----------|-----------|
| application | `role=application` |
| database | `role=database` |
| monitoring | `role=monitoring` |
| storage | `role=storage` or `role=backup` (no host in this example) |
| bastion | `role=bastion` or `role=jump` (no host in this example) |

provide them through `KONFIG_AGENT_FACTS`, or write them to `/etc/konfig/facts`,
one per line:

```sh
KONFIG_AGENT_FACTS='role=application,environment=production'
```

the `reboot_pending` overlay is the exception. it selects on `reboot_required`,
which the agent reports about itself when `KONFIG_PATCH_FACTS_ENABLED=true` is
set on the host, so nothing is enrolled for it and its membership changes on its
own.

## fleet model

| profile | applies to | contents |
|---------|-----------|----------|
| `baseline` | every host | base packages, `ca-certificates`, automatic security updates, time sync, a `deploy` sudo user, sysctl hardening, timezone, a login banner. includes the `hardening` and `observability` modules |
| `application` | `role=application` | the `system-information` release binary unpacked at a pinned version and verified against its digest, a systemd unit, restart on change, and a service beacon |
| `database` | `role=database` | postgresql, a systemd service, a service beacon |
| `monitoring` | `role=monitoring` | prometheus, loki, and grafana are the `monitoring` module; the profile document adds the fleet dashboard and a disk beacon on loki's store |
| `bastion` | `role=bastion` or `role=jump` | a second sshd drop-in layering over the hardening module's, fail2ban with its own jail file, and a service beacon the `self_heal` reactor acts on |
| `storage` | `role=storage` or `role=backup` | an nfs share, its kernel module, a git working copy of the operations scripts, a nightly cron entry, and a disk beacon watching the share fill |
| `reboot_pending` | `reboot_required=true` | an overlay at priority 20: a login-prompt notice naming the host and its pending update count, and a file beacon on apt's reboot marker |

each tier profile also includes the `firewall` module, which opens ssh plus that
tier's ports with nftables.

`storage` and `bastion` match no host in this example, so they converge nowhere:
the console shows them applying to 0 agents. `storage` is here because it
exercises the resource types a container cannot: a kernel module, a real mount,
and a git working copy. `bastion` is here because a jump host is where the
hardening module's defaults stop being enough, which makes it the one place a
second drop-in has to layer over a module's.

`reboot_pending` announces and observes rather than restarting anything. when a
host reboots stays an operator's decision.

## values

values carry environment data exposed to documents as `value.<key>`. they merge
in priority order, so the highest priority that matches a host wins each key, and
a key a higher-priority value does not name is inherited rather than blanked.

| value | carries |
|-------|---------|
| `fleet` | organisation, default environment, administrator email, default log level |
| `timing` | timezone and ntp pool |
| `database` | the database host, name, and application credentials |
| `monitoring` | the monitoring host and the three listener ports |
| `production` `staging` `development` | tuning such as `log_level`, by the `environment` fact |
| `release_digests_amd64` `release_digests_arm64` | the `sha256` of each release tarball, by the `arch` fact |

the digests are values rather than literals in the documents because one digest
cannot cover two architectures and both `archive` sources interpolate `${arch}`.
the version they go with stays fleet-wide and unselected, so bumping it is one
edit rather than two that can disagree, and a version bumped without its digest
fails the archive closed.

selectors are not limited to `equals`. this repository uses three of the five
operators, so the forms you reach for first have a working example:

| operator | where | matches |
|----------|-------|---------|
| `equals` | `application` and `database` profiles, the environment values | the fact is exactly this value |
| `in` | `storage` and `bastion` profiles | the fact is one of several values, so one profile covers two tiers |
| `exists` | `datacentre_time` value | the host reports the fact at all, whatever its value. a host in a datacentre gets the local time source over the public pool, and which datacentre it names does not matter |

`not_equals` and `matches` (a glob, not a regular expression) are the two this
repository has no use for yet; see the
[configuration reference](https://github.com/kontrolplane/konfig/blob/main/docs/profiles-values-modules.md).

requisites order work and propagate change. `require` sequences resources, so a
service waits on its binary and config. `watch` restarts a service when a file it
depends on changes. `on_changes` runs a command only when a dependency changed.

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
  motd                 # rendered with the agent's facts and values (render = true)
  fleet-overview.json  # the grafana dashboard, served as-is (no render)
```

## resource types

between them the documents here use every resource type konfig manages, each one
doing a job the fleet actually needs rather than standing alone as a sample:

| resource | where | note |
|----------|-------|------|
| `package` `service` `file` `command` | `baseline`, tier profiles, modules | the everyday four. `service` declares `enabled` so boot persistence is converged, not inferred; `package` takes an optional `version` pin (shown commented in `storage`); the `file`s that can lock the fleet out carry a `validate` guard |
| `user` `group` | `baseline`, `application`, `monitoring` module | service accounts, and the `deploy` account with its sudoers drop-in |
| `sysctl` | `baseline` | kernel tuning |
| `archive` | `observability`, `application`, `monitoring` module | a release tarball unpacked at a version, checked against a `sha256` before it is extracted |
| `beacon` | tier profiles, modules | watches a service, a mount, or a file and reports an event |
| `cron` | `storage` | a marked crontab entry konfig owns, running the checked-out script |
| `line_in_file` | `baseline` | the ntp pool line in `chrony.conf`, watched by the service. its `regexp` is what makes it *the* pool line: the package ships one of its own, and a literal match appends a second rather than replacing it |
| `block_in_file` | `hardening` | a marked block inside `limits.conf` |
| `git` | `storage` | the operations scripts, kept at a revision, that the cron entry runs |
| `systemd_unit` | `monitoring` module | prometheus, which ships a tarball and no unit. it owns the daemon-reload a changed unit needs, which the `file` + `command` + `service` trio elsewhere leaves to the author |
| `pkgrepo` | `observability` module | grafana's apt repository, with its signing key fetched and the index refreshed |
| `mount` `kernel_module` | `storage` | the share backups land on, and the module it needs |

`line_in_file` and `block_in_file` exist for files konfig does not own outright.
where konfig owns the whole file, use `file`: pointing both at one path makes the
two fight, and the host never converges.

## telemetry

every host runs two things from the `observability` module in the baseline:
node_exporter, and grafana alloy. alloy scrapes node_exporter over the loopback
and reads the host's journal, then pushes both to the monitoring tier:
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
the dashboard is `files/fleet-overview.json`, served with
`source = "konfig://fleet-overview.json"` and deliberately *not* rendered:
dashboard json is full of grafana's own `${...}` syntax, and rendering it would
interpolate those as konfig variables.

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

all three match on events the agent actually emits (`beacon.service_down`,
`beacon.disk_high`): a reactor whose pattern never occurs is valid config that
simply never fires, and nothing reports that for you. the disk beacon on loki's
store is what makes the two disk reactors live. before the monitoring tier
existed, the only beacon emitting `disk_high` was on `storage`, which has no
host.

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
generate one per deployment and keep it: lose it and every sealed value in this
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
untrusted input, and anyone who can open a pull request chooses what is in it:

| scheme | needs | reads |
|--------|-------|-------|
| `env://NAME` | `SECRETS_ENV_ALLOW` listing the names a config repo may read (`APP_*` matches a prefix) | that variable in the controlplane's environment |
| `file://PATH` | `SECRETS_FILE_ROOT` set to one directory | that file, if it resolves inside the root after symlinks |

konfig's own secrets (`KONFIG_MASTER_KEY`, `JWT_SIGNING_TOKEN`, the agent tokens,
the database url) are refused even when the allow-list would match them. an
unresolved reference is left in place as a marker with an error in the
controlplane log, so a broken secret reads as broken rather than as empty.

## before you deploy

replace the placeholder ssh key in `profiles/baseline.hcl` (`authorized_keys`)
with your team's real public keys, and review the sudoers drop-in in the same
file, which grants the `deploy` group passwordless sudo.

point the `archive` source and `ExecStart` in `profiles/application.hcl` at your
real release artifact instead of the `system-information` stand-in, and put its
`sha256` in both `release_digests_*` values.

the `database` profile installs postgresql and starts it, and nothing more: no
`listen_addresses`, no `pg_hba.conf` entry, and no roles. nothing in this example
connects to it over the network, so a tier you add that does needs those provided
first. opening postgresql to the network is a decision for whoever owns the
database tier rather than a default this example ships.

grafana's initial credentials are the package default, `admin` / `admin`, and it
prompts for a new password at first sign-in. this repository does not set one:
`GF_SECURITY_ADMIN_PASSWORD` in the systemd drop-in would put it in the process
environment where every user on the host can read it from `/proc`. seal a value
and provision it properly, or change it in the browser once.

## adapting to other distributions

this targets debian or ubuntu (apt and systemd), using names such as
`postgresql`, `ssh`, and `chrony`. node_exporter, prometheus, and the application
binary install from release tarballs, so those are distribution independent.

for a mixed fleet, split the tier profiles and select by the `package_manager` or
`init` facts (for example `package_manager = apt`), or keep one profile per
operating system family. agents report both automatically.
