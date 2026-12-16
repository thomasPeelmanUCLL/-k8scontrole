# Guidance for coding assistants

Before changing the platform, read the relevant pages in the
[platform layers index](docs/layers/README.md). These pages describe how the
infrastructure fits together and distinguish the current setup from the target.

- Use [the target architecture](docs/TARGET_ARCHITECTURE.md) for the intended
  end product and [production readiness](PRODUCTION_READINESS.md) for known
  risks and unfinished work.
- Check the relevant configuration and, when needed, live state. Documentation
  describes the last known state; planned or configured behavior is not proof
  that it is deployed or working.
- When a change affects a documented layer, update its page and clearly
  distinguish verified behavior from plans or unverified assumptions.
