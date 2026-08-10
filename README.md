# konfig-state

Desired state for the acme fleet, managed as code. Edit a file, open a pull
request, merge. The konfig controlplane reconciles every agent to match this
repository on each synchronisation, and anything removed from `konfig.hcl` is
removed from the fleet.

This is a reference example for a small platform: one application node backed by
a PostgreSQL node that ships nightly backups to an S3 store, over a hardened
baseline. It targets a Debian or Ubuntu fleet using apt and systemd.

## Deploy

Point an organisation at this repository, trigger a synchronisation (or wait for
the two-minute poll loop), then check the status (last commit hash, last
synchronisation, and any parse error):

```sh
konfig git-source set https://github.com/acme/konfig-state.git main
konfig git-source sync
konfig git-source
```

## Enrolment facts

Every host reports a `role` fact selecting its tier and an `environment` fact
(`production` or `staging`) selecting the environment values. The baseline
applies to every host and needs no fact.

| Host tier | Facts |
|-----------|-------|
| application | `role=application` and `environment=production` |
| database | `role=database` and `environment=production` |

Provide them to the installer through `KONFIG_AGENT_FACTS`, or write them to
`/etc/konfig/facts`, one fact per line:

```sh
KONFIG_AGENT_FACTS='role=application,environment=production'
```

Use `environment=staging` on staging hosts to pull the staging values instead.

## Fleet model

| Profile | Applies to | Contents |
|---------|-----------|----------|
| `baseline` | every host | base packages, `ca-certificates`, automatic security updates, time synchronisation, a `deploy` sudo user, sysctl hardening, timezone, a login banner. Includes the `hardening`, `observability`, and `fail2ban` modules. |
| `application` | `role=application` | the application release binary (traefik/whoami as a runnable stand-in for your app), a templated configuration pointing at the database, a systemd service, restart on change, a service beacon |
| `database` | `role=database` | postgresql, a backup script that dumps every database and uploads it to S3, a nightly cron, an immediate backup on convergence, a service beacon |

Each tier profile also includes the `firewall` module, which opens SSH plus that
tier's ports with nftables.

The database backs up to an S3-compatible object store. That store (MinIO in the
compose demo) is the backup destination, not a managed member of the fleet, so
it runs no agent. The `s3_endpoint`, `s3_bucket`, and credentials live in the
`fleet` value.

Values carry environment data exposed to documents as `value.<key>`. The `fleet`
value sets defaults (organisation, timezone, the database host, the S3 target),
and the `production` and `staging` values override tuning such as `log_level` by
the `environment` fact.

Requisites order work and propagate change. `require` sequences resources, so a
service waits on its binary and configuration. `watch` restarts a service when a
file it depends on changes. `onchanges` runs a command only when a dependency
changed, so the database takes a backup the moment its script is written.

## Layout

The manifest is `konfig.hcl`. The `profiles/` and `modules/` directories hold
the documents it references.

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

## Reactors, orchestrations, and schedules

Runtime behaviour is declared in `konfig.hcl` alongside the configuration. The
`self-heal` reactor re-converges a host when a beacon reports its service down.
The `rolling-deploy` orchestration converges the database first, then the
application; trigger it with `konfig orchestrations run rolling-deploy`. The
`nightly-converge` schedule re-applies desired state every night. All are
reconciled from this repository like everything else, so removing a block
removes the object.

## Secrets

The database password and the S3 credentials ship in the `fleet` value as
plaintext to keep this example runnable. For anything real, seal them: `konfig
seal` encrypts a value to your organisation's public key and prints an `ENC[...]`
string safe to commit inside a `value` block, and the controlplane opens it only
while rendering an agent's state.

```sh
konfig seal --value 'your-s3-secret-key'
# ENC[...]  paste this in place of the plaintext s3_secret_key value
```

A value can also reference a secret the controlplane resolves at render time
(`env://NAME` or `file://PATH`) rather than sealing it. See the konfig secrets
guide for sealing, rotation, and the external reference schemes.

## Before you deploy

Replace the placeholder SSH key in `profiles/baseline.hcl` (`authorized_keys`)
with your team's real public keys, and review the sudoers drop-in in the same
file, which grants the `deploy` group passwordless sudo. Point the `archive`
source and `ExecStart` in `profiles/application.hcl` at your real release
artifact instead of the traefik/whoami stand-in, and set the S3 endpoint,
bucket, and (sealed) credentials in `konfig.hcl` for your own object store.

## Adapting to other distributions

This targets Debian or Ubuntu (apt and systemd), using names such as
`postgresql`, `ssh`, and `chrony`, and the aws cli for backups. whoami and
node_exporter install from release binaries, so those are distribution
independent. For a mixed fleet, split the tier profiles and select by the
`package_manager` or `init` facts (for example `package_manager = apt`), or keep
one profile per operating system family. Agents report `package_manager` and
`init` automatically.
