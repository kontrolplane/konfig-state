# konfig-state

Desired state for the acme fleet, managed as code. Edit a file, open a pull
request, merge. The konfig controlplane reconciles every agent to match this
repository on each synchronisation, and anything removed from `konfig.hcl` is
removed from the fleet.

## Deploy

Point an organisation at this repository, trigger a synchronisation (or wait for
the two-minute poll loop), then check the status (last commit hash, last
synchronisation, and any parse error):

```sh
konfig git-source set https://github.com/acme/konfig-state.git main
konfig git-source sync
konfig git-source
```

Agents enrol into the organisation with its agent token and report facts such
as `role` and `environment`. The profiles below target agents by those facts.

## Enrolment facts

The baseline profile applies to every host and needs no fact. The tier profiles
select on a `role` fact, and the environment values select on an `environment`
fact. Set both on each host at enrolment.

| Host tier | Facts |
|-----------|-------|
| proxy | `role=proxy` and `environment=production` |
| database | `role=database` and `environment=production` |

Provide them to the installer through `KONFIG_AGENT_FACTS`:

```sh
KONFIG_AGENT_FACTS='role=proxy,environment=production'
```

Or write them to `/etc/konfig/facts`, one fact per line:

```
role=proxy
environment=production
```

Use `environment=staging` on staging hosts to pull the staging values instead.

## Fleet model

| Profile | Applies to | Contents |
|---------|-----------|----------|
| `baseline` | every host | base packages, time synchronisation, login banner, a `deploy` sudo user, sysctl hardening, timezone. Includes the `ssh-hardening` and `node-exporter` modules. |
| `proxy` | `role=proxy` | traefik edge router installed from the release binary. Redirects HTTP to HTTPS and requests Let's Encrypt certificates. Static configuration from the file store, a per-host dashboard router, restart on change. |
| `database` | `role=database` | postgresql, shared-memory tuning, a nightly postgres dump backup |

Values carry environment data exposed to documents as `value.<key>`. The
`fleet` value sets defaults such as `organisation`, `timezone`, and
`environment=development`. The `production` and `staging` values override them
by the `environment` fact, so `${value.environment}` in the login banner
resolves per host.

Requisites order work and propagate change. `require` sequences resources, so
the traefik service waits on its binary and configuration. `watch` restarts a
service when a file it depends on changes, so editing
`files/traefik/traefik.yml` restarts traefik.

## Layout

The manifest is `konfig.hcl`. The `profiles/` and `modules/` directories hold
the documents it references, and `files/` holds file-store content referenced by
`source = "konfig://..."`.

```
konfig.hcl
profiles/
  baseline.hcl
  proxy.hcl
  database.hcl
modules/
  ssh-hardening.hcl
  node-exporter.hcl
files/
  traefik/traefik.yml
```

Each `document = "..."` in the manifest points at the resource file holding the
actual `file`, `package`, and `service` blocks. Keeping each document in its own
`.hcl` leaves it syntax highlighted and rendered per agent at converge time.

## Before you deploy

Replace the placeholder SSH key in `profiles/baseline.hcl` (`authorized_keys`)
with your team's real public keys. Review the sudoers drop-in in the same file,
which grants the `deploy` group passwordless sudo. Set the Let's Encrypt contact
email in `files/traefik/traefik.yml` before pointing public routes at the
resolver.

## Adapting to other distributions

This targets a Debian or Ubuntu fleet (apt and systemd), using apt and systemd
names such as `postgresql`, `ssh`, and `chrony`. Traefik and node_exporter
install from release binaries, so those two are distribution independent. For a
mixed fleet, split the tier profiles and select by the `package_manager` or
`init` facts (for example `package_manager = apt`), or keep one profile per
operating system family. Agents report `package_manager` and `init`
automatically.
