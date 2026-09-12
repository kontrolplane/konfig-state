# konfig-state

desired state for the kontrolplane fleet, managed as code. edit a file, open a pull
request, merge. the konfig controlplane reconciles every agent to match this
repository on each sync, and anything removed from `konfig.hcl` is removed from
the fleet.

a reference example for a small platform: one application node and a netbox
node backed by a postgresql node, over a hardened baseline. targets a debian or
ubuntu fleet using apt and systemd.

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
| netbox | `role=netbox` and `environment=production` |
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
| `netbox` | `role=netbox` | netbox itself is the `netbox` module: redis, the release tarball verified against its digest, a generated `SECRET_KEY` the repository never sees, a configuration pointing at the database tier, the wsgi service and its queue worker as `systemd_unit`s, a nightly housekeeping entry, and a beacon on each unit. the profile document adds the logrotate entry for what that cron writes |
| `storage` | `role=storage` or `role=backup` | the backup tier: an nfs share mounted where backups land, its kernel module, a working copy of the operations scripts, a nightly cron entry that runs one of them, and a disk beacon watching the share fill. no host in this example reports those facts, so it converges nowhere, and these are the resource types a container cannot exercise |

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
  netbox.hcl
  storage.hcl
modules/
  hardening.hcl
  observability.hcl
  firewall.hcl
  netbox.hcl
files/
  auto-upgrades.conf   # served verbatim
  motd                 # rendered with the agent's facts and value (render = true)
```

## resource types

between them the documents here use every resource type konfig manages except
`pkgrepo`, each one doing a job the fleet actually needs rather than standing
alone as a sample:

| resource | where | note |
|----------|-------|------|
| `package` `service` `file` `command` | `baseline`, tier profiles, modules | the everyday four. `service` declares `enabled` so boot persistence is converged, not inferred; `package` takes an optional `version` pin (shown commented in `storage`); the two `file`s that can lock the fleet out carry a `validate` guard |
| `user` `group` | `baseline` | the `deploy` account and its sudoers drop-in |
| `sysctl` | `baseline` | kernel tuning |
| `archive` | `observability`, `application` | a release tarball unpacked at a version, checked against a `sha256` before it is extracted |
| `beacon` | tier profiles, `storage` | watches a service or a mount and reports an event |
| `cron` | `storage` | a marked crontab entry konfig owns, running the checked-out script |
| `line_in_file` | `baseline` | the ntp pool line in `chrony.conf`, watched by the service. its `regexp` is what makes it *the* pool line: the package ships one of its own, and a literal match appends a second rather than replacing it |
| `block_in_file` | `hardening` | a marked block inside `limits.conf` |
| `git` | `storage` | the operations scripts, kept at a revision, that the cron entry runs |
| `systemd_unit` | `netbox` module | the wsgi service and its queue worker. it owns the daemon-reload a changed unit needs, which the `file` + `command` + `service` trio elsewhere in this repository leaves to the author |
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

the netbox tier needs a database that this repository does not create. the
`database` profile installs postgresql and starts it, and nothing more: no
`listen_addresses`, no `pg_hba.conf` entry, and no roles. that is fine for the
application tier, whose traefik/whoami stand-in never connects, but netbox does
connect, and it fails at its upgrade step until the database tier provides:

```sh
# on the database host, once
su - postgres -c "psql -c \"CREATE ROLE kontrolplane LOGIN PASSWORD 'kontrolplane-app-password'\""
su - postgres -c "psql -c 'CREATE DATABASE netbox OWNER kontrolplane'"
```

plus a `listen_addresses` that is not `localhost` and a `pg_hba.conf` line
admitting the netbox host. converging that from here means opening postgresql to
the network, which is a decision for whoever owns the database tier rather than
a default this example should ship, so it is written down here instead of
declared in `profiles/database.hcl`.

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
