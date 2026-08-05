# konfig-state

Desired state for the **acme** fleet, managed as code. Edit here, open a PR,
merge — the konfig controlplane reconciles every agent to match this repo on
each sync. Anything removed from `konfig.hcl` is removed from the fleet.

## Deploy

Point your organisation at this repo once:

```sh
konfig git-source set https://github.com/acme/konfig-state.git main
konfig git-source sync        # or wait for the 2-minute poll loop
konfig git-source             # last sha, last sync, any parse error
```

Agents enrol into the org with its agent token and report facts (`role`, `env`,
…); the profiles below target them by those facts.

## Fleet model

| Profile | Applies to | What it does |
|---------|-----------|--------------|
| `baseline` | every host | base packages, time sync, motd, a `deploy` sudo user, sysctl hardening, timezone; includes the `ssh-hardening` and `node-exporter` modules |
| `web` | `role=web` | traefik edge router (installed from the release binary), static config from the file store + a per-host dashboard router, restart on change |
| `database` | `role=db` | postgresql, shared-memory tuning, a nightly `pg_dumpall` backup cron |

**Values** carry environment data exposed to documents as `value.<key>`:
`fleet` sets defaults (org, timezone, `env=development`); `production` and
`staging` override by the `env` fact. So `${value.env}` in the motd resolves
per host.

**Requisites** wire ordering and change propagation: `require` orders resources
(the traefik service waits on its binary and config), and `watch` restarts a
service when its config changes (edit `files/traefik/traefik.yml` → traefik
restarts).

## Layout

```
konfig.hcl              # manifest: profile / value / module blocks (authoritative)
profiles/
  baseline.hcl          # document for the baseline profile
  web.hcl
  database.hcl
modules/
  ssh-hardening.hcl     # parameterised, included by baseline
  node-exporter.hcl
files/
  traefik/traefik.yml   # file-store content, referenced by source = "konfig://traefik/traefik.yml"
```

`konfig.hcl` is the manifest; each `document = "..."` points at the resource
file that carries the actual `file`/`package`/`service`/… blocks, kept in its
own `.hcl` so it stays syntax-highlighted and is rendered per agent at converge.

## Before you deploy

- **Replace the placeholder SSH key** in `profiles/baseline.hcl` (`authorized_keys`)
  with your team's real public keys.
- **Review the sudoers drop-in** — `%deploy` gets passwordless sudo.

## Adapting to other distros

This targets a **Debian/Ubuntu** fleet (apt + systemd), using apt/systemd
package and service names (`postgresql`, `ssh`, `chrony`). node_exporter is a
static binary, so it is distro-agnostic. For a mixed fleet, either split the
tier profiles and select by the `package_manager` / `init` facts (e.g.
`package_manager = apt`), or keep one profile per OS family. Agents report
`package_manager` and `init` automatically for exactly this.
