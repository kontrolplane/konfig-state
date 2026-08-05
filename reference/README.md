# Reference: reactors, schedules

Reactors, schedules describe runtime actions rather than
declarative state, so konfig does not synchronise them from git today. You apply
them with the `konfig` command against the controlplane. This directory
documents the ones this fleet uses, so they live alongside the configuration
they relate to and are easy to reproduce.

- [reactors.md](reactors.md): event-driven actions, including self-healing.
- [schedules.md](schedules.md): cron-driven runs.

When konfig gains git-synced reactors and schedules, these move into the
manifest and this directory goes away.
