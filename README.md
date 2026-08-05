# konfig-state

Desired state for the acme fleet, managed as code. Edit a file, open a pull
request, merge. The konfig controlplane reconciles every agent to match this
repository on each sync, and anything removed from `konfig.hcl` is removed from
the fleet.

## Deploy

Point an organisation at this repository once:

```sh
konfig git-source set https://github.com/acme/konfig-state.git main
konfig git-source sync        # or wait for the 2-minute poll loop
konfig git-source             # last sha, last sync, any parse error
```

Agents enrol into the organisation with its agent token and report facts such
as `role` and `env`. The profiles below target agents by those facts.

## Fleet model

| Profile | Applies to | Contents |
|---------|-----------|----------|
| `baseline` | every host | base packages, time sync, motd, a `deploy` sudo user, sysctl hardening, timezone. Includes the `ssh-hardening` and `node-exporter` modules. |
| `proxy` | `role=proxy` | traefik edge router installed from the release binary, static config from the file store, a per-host dashboard router, restart on change |
| `database` | `role=db` | postgresql, shared-memory tuning, a nightly `pg_dumpall` backup cron |

Values carry environment data exposed to documents as `value.<key>`. The
`fleet` value sets defaults such as `org`, `timezone`, and `env=development`.
The `production` and `staging` values override them by the `env` fact, so
`${value.env}` in the motd resolves per host.

Requisites order work and propagate change. `require` sequences resources, so
the traefik service waits on its binary and config. `watch` restarts a service
when a file it depends on changes, so editing `files/traefik/traefik.yml`
restarts traefik.

## Layout

```
konfig.hcl              # manifest: profile, value, and module blocks (authoritative)
profiles/
  baseline.hcl          # document for the baseline profile
  proxy.hcl
  database.hcl
modules/
  ssh-hardening.hcl     # parameterised, included by baseline
  node-exporter.hcl
files/
  traefik/traefik.yml   # file-store content, referenced by source = "konfig://traefik/traefik.yml"
```

`konfig.hcl` is the manifest. Each `document = "..."` points at the resource
file holding the actual `file`, `package`, and `service` blocks. Keeping each
document in its own `.hcl` leaves it syntax highlighted and rendered per agent
at converge time.

## Before you deploy

Replace the placeholder SSH key in `profiles/baseline.hcl` (`authorized_keys`)
with your team's real public keys. Review the sudoers drop-in in the same file,
which grants the `deploy` group passwordless sudo.

## Adapting to other distributions

This targets a Debian or Ubuntu fleet (apt and systemd), using apt and systemd
names such as `postgresql`, `ssh`, and `chrony`. Traefik and node_exporter
install from release binaries, so those two are distribution independent. For a
mixed fleet, split the tier profiles and select by the `package_manager` or
`init` facts (for example `package_manager = apt`), or keep one profile per
operating system family. Agents report `package_manager` and `init`
automatically.
