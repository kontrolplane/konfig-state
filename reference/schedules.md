# Schedules

A schedule fires a target on a five-field cron. The `kind` used here is `run`: a
fleet function against a selector.

Enforce desired state every night, so out-of-band drift never lasts more than a
day even between the controlplane's own drift checks.

`nightly-converge.json`:

```json
{
  "name": "nightly-converge",
  "cron": "0 3 * * *",
  "kind": "run",
  "target": {
    "selector": { "requirements": [] },
    "function": "converge"
  }
}
```

Register and list:

```sh
konfig schedules add -f nightly-converge.json
konfig schedules
```

The nightly postgres backup is a host-local `cron` resource in
`profiles/database.hcl`, which is the simpler choice for a job that runs on one
host. Schedules are for controlplane-driven, fleet-wide runs.
