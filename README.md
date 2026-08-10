# konfig-state

desired state for the acme fleet, managed as code. edit a file, open a pull
request, merge. the konfig controlplane reconciles every agent to match this
repository on each sync, and anything removed from `konfig.hcl` is removed from
the fleet.

a reference example for a small platform: one application node backed by a
postgresql node that ships nightly backups to an s3 store, over a hardened
baseline. targets a debian or ubuntu fleet using apt and systemd.

## deploy

point an organisation at this repository, trigger a sync (or wait for the
two-minute poll), then check status - last commit hash, last sync, any parse
error:

```sh
konfig git-source set https://github.com/acme/konfig-state.git main
konfig git-source sync
konfig git-source
```

## enrolment facts

every host reports a `role` fact selecting its tier and an `environment` fact
(`production` or `staging`) selecting environment values. the baseline applies
to every host and needs no fact.

| host tier | facts |
|-----------|-------|
| application | `role=application` and `environment=production` |
| database | `role=database` and `environment=production` |

provide them through `KONFIG_AGENT_FACTS`, or write them to `/etc/konfig/facts`,
one per line. use `environment=staging` on staging hosts to pull staging values.

```sh
KONFIG_AGENT_FACTS='role=application,environment=production'
```

## fleet model

| profile | applies to | contents |
|---------|-----------|----------|
| `baseline` | every host | base packages, `ca-certificates`, automatic security updates, time sync, a `deploy` sudo user, sysctl hardening, timezone, a login banner. includes the `hardening`, `observability`, and `fail2ban` modules. |
| `application` | `role=application` | the application release binary (traefik/whoami as a runnable stand-in), a templated config pointing at the database, a systemd service, restart on change, a service beacon |
| `database` | `role=database` | postgresql, a backup script that dumps every database and uploads it to s3, a nightly cron, an immediate backup on convergence, a service beacon |

each tier profile also includes the `firewall` module, which opens ssh plus that
tier's ports with nftables.

the database backs up to an s3-compatible object store. that store (minio in the
compose demo) is the backup destination, not a member of the fleet, so it runs
no agent. `s3_endpoint`, `s3_bucket`, and credentials live in the `fleet` value.

values carry environment data exposed to documents as `value.<key>`. the `fleet`
value sets defaults (organisation, timezone, the database host, the s3 target),
and the `production` and `staging` values override tuning such as `log_level` by
the `environment` fact.

requisites order work and propagate change. `require` sequences resources, so a
service waits on its binary and config. `watch` restarts a service when a file
it depends on changes. `onchanges` runs a command only when a dependency
changed, so the database backs up the moment its script is written.

## layout

the manifest is `konfig.hcl`. `profiles/` and `modules/` hold the documents it
references.

```
konfig.hcl
profiles/
  baseline.hcl
  application.hcl
  database.hcl
modules/
  hardening.hcl
  observability.hcl
  firewall.hcl
  fail2ban.hcl
```

## reactors, orchestrations, and schedules

runtime behaviour is declared in `konfig.hcl` alongside the config. the
`self-heal` reactor re-converges a host when a beacon reports its service down.
the `rolling-deploy` orchestration converges the database first, then the
application; trigger it with `konfig orchestrations run rolling-deploy`. the
`nightly-converge` schedule re-applies desired state every night. all are
reconciled from this repository, so removing a block removes the object.

## secrets

the database password and s3 credentials ship in the `fleet` value as plaintext
to keep this example runnable. for anything real, seal them: `konfig seal`
encrypts a value to your organisation's public key and prints an `ENC[...]`
string safe to commit inside a `value` block, and the controlplane opens it only
while rendering an agent's state.

```sh
konfig seal --value 'your-s3-secret-key'
# ENC[...]  paste this in place of the plaintext s3_secret_key value
```

a value can also reference a secret the controlplane resolves at render time
(`env://NAME` or `file://PATH`) rather than sealing it. see the konfig secrets
guide for sealing, rotation, and the external reference schemes.

## before you deploy

replace the placeholder ssh key in `profiles/baseline.hcl` (`authorized_keys`)
with your team's real public keys, and review the sudoers drop-in in the same
file, which grants the `deploy` group passwordless sudo. point the `archive`
source and `ExecStart` in `profiles/application.hcl` at your real release
artifact instead of the traefik/whoami stand-in, and set the s3 endpoint,
bucket, and (sealed) credentials in `konfig.hcl` for your own object store.

## adapting to other distributions

this targets debian or ubuntu (apt and systemd), using names such as
`postgresql`, `ssh`, and `chrony`, and the aws cli for backups. whoami and
node_exporter install from release binaries, so those are distribution
independent. for a mixed fleet, split the tier profiles and select by the
`package_manager` or `init` facts (for example `package_manager = apt`), or keep
one profile per operating system family. agents report `package_manager` and
`init` automatically.
