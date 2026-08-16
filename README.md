# konfig-state

desired state for the kontrolplane fleet, managed as code. edit a file, open a pull
request, merge. the konfig controlplane reconciles every agent to match this
repository on each sync, and anything removed from `konfig.hcl` is removed from
the fleet.

a reference example for a small platform: one application node backed by a
postgresql node, over a hardened baseline. targets a debian or ubuntu fleet
using apt and systemd.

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
| `storage` | `role=storage` or `role=backup` | the backup tier: an nfs share mounted where backups land, its kernel module, a working copy of the operations scripts, a nightly cron entry that runs one of them, and a disk beacon watching the share fill. no host in this example reports those facts, so it converges nowhere, and these are the resource types a container cannot exercise |

each tier profile also includes the `firewall` module, which opens ssh plus that
tier's ports with nftables.

values carry environment data exposed to documents as `value.<key>`. the `fleet`
value sets defaults (organisation, timezone, the database host), and the
`production` and `staging` values override tuning such as `log_level` by the
`environment` fact. values merge in priority order, so the highest priority that
matches a host wins each key.

selectors are not limited to `equals`. this repository uses one of each operator,
so there is a working example of every form:

| operator | where | matches |
|----------|-------|---------|
| `equals` | `application` and `database` profiles, `production`/`staging` values | the fact is exactly this value |
| `in` | `storage` profile | the fact is one of several values, so one profile covers a storage and a backup tier |
| `exists` | `datacentre-time` value | the host reports the fact at all, whatever its value |

`not_equals` and `matches` (a glob, not a regular expression) round out the set;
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
  storage.hcl
modules/
  hardening.hcl
  observability.hcl
  firewall.hcl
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
| `sysctl` | `baseline` | kernel tuning |
| `archive` | `observability`, `application` | a release tarball unpacked at a version |
| `beacon` | tier profiles, `storage` | watches a service or a mount and reports an event |
| `cron` | `storage` | a marked crontab entry konfig owns, running the checked-out script |
| `line_in_file` | `baseline` | the ntp pool line in `chrony.conf`, watched by the service |
| `block_in_file` | `hardening` | a marked block inside `limits.conf` |
| `git` | `storage` | the operations scripts, kept at a revision, that the cron entry runs |
| `mount` `kernel_module` | `storage` | the share backups land on, and the module it needs |

`line_in_file` and `block_in_file` exist for files konfig does not own outright.
where konfig owns the whole file, use `file`: pointing both at one path makes the
two fight, and the host never converges.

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

orchestrations are ordered, multi-host workflows. `rolling_deploy` converges the
database first, then the application (`konfig orchestrations run
rolling_deploy`). `fleet_smoke_test` pings every host two at a time and keeps
going when one does not answer (`batch` and `continue_on_failure`).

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

the database password ships in the `database` value as plaintext to keep this
example runnable. for anything real, seal it: `konfig seal` encrypts a value to
your organisation's public key and prints an `ENC[...]` string safe to commit
inside a `value` block, and the controlplane opens it only while rendering an
agent's state.

```sh
konfig seal --value 'db-app-password'
# ENC[...]  paste this in place of the plaintext db_app_password value
```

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

## adapting to other distributions

this targets debian or ubuntu (apt and systemd), using names such as
`postgresql`, `ssh`, and `chrony`. whoami and node_exporter install from release
binaries, so those are distribution independent. for a mixed fleet, split the tier profiles and select by the
`package_manager` or `init` facts (for example `package_manager = apt`), or keep
one profile per operating system family. agents report `package_manager` and
`init` automatically.
