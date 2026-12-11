# Satchel

Satchel is a personal fork of [OpenMinis](https://github.com/OpenMinis/OpenMinis),
the on-device AI agent for iOS. The agent, the Linux sandbox and the integrations
are OpenMinis. What Satchel changes is the interface, which is reworked to feel
closer to the Claude and ChatGPT apps.

It is built mainly for use with [OpenCode](https://opencode.ai) as the provider.
Other providers should still work, but they are not what it is tested with.

## What is different

- A slide-out chat list with search, new chat and settings at the bottom
- Projects, each with its own instructions
- An Artifacts library for the files your chats produce
- An OpenCode usage screen
- Agent steps collapsed into one line per reply
- The model picker in the composer

## Status

A hobby project for one person's phone. iOS only, no App Store build and no
support. Expect rough edges.

## Building

Pushing a commit with `[build]` in its message to the `satchel` branch runs a
GitHub Actions workflow that produces an unsigned `.ipa`. Sign and install it
with your own certificate. See [BUILDING.md](BUILDING.md) for building locally.

## Branches

- `satchel` has Satchel's changes
- `main` tracks upstream OpenMinis

## Credit and licence

All credit for the underlying app goes to the OpenMinis contributors. Satchel is
not affiliated with or endorsed by the OpenMinis project. Licensed under GPL v3,
the same as upstream. See [LICENSE](LICENSE).
