# Satchel

Satchel is an AI agent that lives on your iPhone. You chat with a model of your
choice, and it can do real work on the phone: run code in a built-in Linux
system, use a browser, read and write files, and build small apps you can keep
and open from a home-screen style grid.

It is a personal fork of [OpenMinis](https://github.com/OpenMinis/OpenMinis),
currently based on OpenMinis 1.16.
The agent, the Linux sandbox and the integrations come from OpenMinis. Satchel
reworks the interface to feel closer to the Claude and ChatGPT apps, and adds
the features listed below.

Satchel is built mainly for [OpenCode](https://opencode.ai) as the provider.
Other providers should work but are not what it is tested with.

## What Satchel adds

**Chat**

- A chat list that slides in from the left and follows your finger
- Projects, each with its own instructions
- An Artifacts library for the files your chats produce
- A model picker in the composer with pinned models, and a separate choice of
  model for handed-off work
- The model's steps collapsed into one line per reply
- Replies in a serif reading face, with one shared style across the app

**Apps**

- Ask a model to build an app and keep it in the Apps grid
- Two kinds: web apps, and native apps drawn from built-in iOS pieces (lists,
  cards, charts, maps, forms, a shared audio player with lock screen controls)
- Apps made by a model arrive switched off until you approve them
- "Change with a Model" to send an app back to a chat for changes

**Browser**

- A full browser with tabs, favourites and add-ons
- "Do it in the browser": the model works in the page in front of you, and you
  can stop it or take over at any time
- A model can always use tabs it opened, and one of yours only when you hand
  that tab over
- The model stops and asks before anything that cannot be undone, such as
  paying, booking or sending in your name

**Linux system**

- Recorded speed-up code for the most used programs (Python, Node, BusyBox,
  OpenSSL, SQLite, NumPy and others), built in and on by default
- An optional Live JIT, for use when iOS has granted the app JIT permission
  through SideStore or StikDebug
- Native file search and listing tools, so models do not wait on `grep` and
  `find` inside Linux

**Other**

- A usage screen: limits and balances from OpenCode, OpenRouter, DeepSeek, Moonshot, SiliconFlow and Claude or Codex subscriptions, plus tokens used per model for any provider
- A terminal with "Ask for a Command" and saved commands
- Settings in five groups, with search

## Status

A hobby project for one person's phone. iOS only. It is meant to be sideloaded
and will never be an App Store build, so it uses features Apple would not
approve. There is no support. Expect rough edges.

English only for now. The other languages inherited from OpenMinis are partly
out of date.

## Installing

There are no releases. Build an unsigned `.ipa` (below), then sign and install
it with [SideStore](https://sidestore.io) or your own certificate.

## Building

**On a Mac with Xcode 26**

1. Clone the repository with its submodules and check out the `satchel` branch.
2. Build the dependencies with the scripts in `deps/` (the Linux engine is
   `deps/build_ish.sh`). See [BUILDING.md](BUILDING.md).
3. Optional but recommended: record the speed-up code with
   `deps/aot/tools/record_ci.sh`, then copy `deps/aot-prebuilt/libish_aot.a`
   over `deps/libs/libish_aot.a`. Without this step the app works but the Linux
   system is several times slower.
4. Build the `Minis` scheme in `src/ios/Minis.xcodeproj` for a generic iOS
   device with code signing switched off, and zip the `.app` inside a `Payload`
   folder to make the `.ipa`.

**On GitHub**

Pushing a commit with `[build]` in its message to the `satchel` branch runs a
workflow that produces an unsigned `.ipa` as a build artifact. A second
workflow, "Record speed-up code", records the Linux speed-up code and caches it
for the app build.

## Branches

- `satchel` has Satchel's changes
- `main` tracks upstream OpenMinis

## Credit and licence

All credit for the underlying app goes to the OpenMinis contributors. Satchel
is not affiliated with or endorsed by the OpenMinis project. The Linux engine is
OpenMinis's fork of [iSH](https://ish.app).

Licensed under GPL v3, the same as upstream. See [LICENSE](LICENSE) and
[THIRD_PARTY_LICENSES.md](THIRD_PARTY_LICENSES.md).
