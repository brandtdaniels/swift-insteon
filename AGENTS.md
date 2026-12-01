# Agent instructions

For any coding agent working in this repository. [CLAUDE.md](CLAUDE.md) has the full rules,
[CONVENTIONS.md](CONVENTIONS.md) the names, spelling and style, and the
[README](README.md) what each package does. Read CONVENTIONS.md first.

## What this is

Swift packages for Insteon devices: the protocol, modems and Hubs, linking, a device catalog
that says what each device is and does, a service for one Insteon network, an optional HTTP/JSON
API server, a client, and an app, with the `insteon` command. Facts come from hardware
observations or public documents cited by exact title; a value nobody has checked is marked
unverified.

## Layout

- `Packages/`: the libraries. InsteonCore reads the InsteonDeviceCatalog and knows no real
  product. InsteonService serves one Insteon network and knows no HTTP. InsteonServer (its own
  package) is the HTTP/JSON API. InsteonClient is a connection to a service. InsteonCLI is the
  `insteon` command.
- `Apps/InsteonApp`: the shared app screens. The app and the command are thin: they call
  libraries and present results.
- `Tools/RepoChecks`: `repo-check`, the checks CI runs. `Scripts/`: documentation and install
  scripts and the allow-lists, which only shrink.

## Build and test

In each package you touched: `swift build -Xswiftc -warnings-as-errors` and `swift test`.
CLAUDE.md, "Before pushing", lists every check, including each `repo-check NAME`
(`swift run --package-path Tools/RepoChecks repo-check NAME`), the app builds and
`Scripts/build-docs.sh`.

## Process

1. Specify the behavior as Given/When/Then, then write failing tests from the outside in.
   Tests never wait on time and use invented devices.
2. Make them pass, refactor, one logical change per commit, no attribution lines.
3. A write is a plan, then an apply with consent. CLAUDE.md, "Flow rules", lists the rules
   that bite: three outcomes, idempotent retry, no addresses in text, OpenAPI equal to the
   routes.
4. Open a draft pull request. CI runs Terms, macOS, Linux and iOS and all must pass. A change
   that can alter what a device does needs a bench hardware test before it is ready.
5. No em dash or en dash anywhere. Never force-push.

The `swift-insteon-change` skill in `.claude/skills` is a checklist for each kind of change.
