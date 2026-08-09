# konfig-state

Desired state for the acme fleet, managed as code. Edit a file, open a pull
request, merge. The konfig controlplane reconciles every agent to match this
repository on each synchronisation, and anything removed from `konfig.hcl` is
removed from the fleet.

This is a reference example for a small production platform: an edge proxy in
front of an application tier, backed by a database and a cache, over a hardened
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
| edge | `role=edge` and `environment=production` |
| application | `role=application` and `environment=production` |
| database | `role=database` and `environment=production` |
| cache | `role=cache` and `environment=production` |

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
| `edge` | `role=edge` | traefik reverse proxy from the release binary, HTTP to HTTPS redirect with Let's Encrypt certificates, proxies to the application tier, restart on change, a service beacon |
| `application` | `role=application` | the acme-web release binary, a templated configuration, a systemd service, restart on change, a service beacon |
| `database` | `role=database` | postgresql, shared-memory tuning, a nightly dump backup |
| `cache` | `role=cache` | redis with a tuned configuration, reload on change |

Each tier profile also includes the `firewall` module, which opens SSH plus
that tier's ports with nftables.

Values carry environment data exposed to documents as `value.<key>`. The `fleet`
value sets defaults (organisation, timezone, service hostnames, pinned
versions), and the `production` and `staging` values override tuning such as
`log_level` by the `environment` fact.

Requisites order work and propagate change. `require` sequences resources, so a
service waits on its binary and configuration. `watch` restarts a service when a
file it depends on changes.

## Layout

The manifest is `konfig.hcl`. The `profiles/` and `modules/` directories hold
the documents it references, and `files/` holds file-store content referenced
by `source = "konfig://..."`.

```
konfig.hcl
profiles/
  baseline.hcl
  edge.hcl
  application.hcl
  database.hcl
  cache.hcl
modules/
  hardening.hcl
  observability.hcl
  firewall.hcl
  fail2ban.hcl
files/
  traefik/traefik.yml
  redis/redis.conf
```

## Reactors, orchestrations, and schedules

Runtime behaviour is declared in `konfig.hcl` alongside the configuration. The
`self-heal` reactor re-converges a host when a beacon reports its service down.
The `rolling-deploy` orchestration rolls a release across the tiers in order
(database, then application at 25 percent a time, then edge); trigger it with
`konfig orchestrations run rolling-deploy`. The `nightly-converge` schedule
re-applies desired state every night. All three are reconciled from this
repository like everything else, so removing a block removes the object.

The `legacy-database` `ssh_host` shows the SSH inventory: a machine managed over
SSH rather than with an agent, carrying the same facts so the same profiles
target it. Listing it works today (`konfig ssh-hosts`); the SSH executor that
converges it is a later slice.

## Secrets

konfig does not manage secrets yet, so nothing secret lives in this repository.
The application reads its database password and similar from
`/etc/acme-web/secrets.env`, an environment file you place on the application
hosts out of band; its systemd unit loads it if present.

## Before you deploy

Replace the placeholder SSH key in `profiles/baseline.hcl` (`authorized_keys`)
with your team's real public keys, and review the sudoers drop-in in the same
file, which grants the `deploy` group passwordless sudo. Set the Let's Encrypt
contact email in `files/traefik/traefik.yml` and the public route in
`profiles/edge.hcl`, and point the `archive` source in
`profiles/application.hcl` at your real release artifact.

## Adapting to other distributions

This targets Debian or Ubuntu (apt and systemd), using names such as
`postgresql`, `redis-server`, `ssh`, and `chrony`. Traefik, node_exporter, and
the application install from release binaries, so those are distribution
independent. For a mixed fleet, split the tier profiles and select by the
`package_manager` or `init` facts (for example `package_manager = apt`), or keep
one profile per operating system family. Agents report `package_manager` and
`init` automatically.
