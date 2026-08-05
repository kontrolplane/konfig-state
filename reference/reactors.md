# Reactors

A reactor maps an event pattern to an action. The edge and application profiles
publish a beacon when their service stops (the `beacon` blocks in `edge.hcl` and
`application.hcl`); the self-heal reactor turns that event into a converge,
which re-applies desired state and brings the service back.

Self-heal a stopped service:

```sh
konfig reactors add self-heal --on beacon.service_down --action converge
```

Send a webhook when a host drops offline:

```sh
konfig reactors add alert-offline --on agent.offline --action webhook \
  --webhook https://hooks.acme.example/konfig
```

List and remove:

```sh
konfig reactors
konfig reactors rm self-heal
```

Event names this fleet reacts to are `beacon.service_down`, `beacon.service_up`,
and `agent.offline`. Converge and run actions are debounced per reactor and
agent, so a misconfigured rule cannot spin into a loop.
