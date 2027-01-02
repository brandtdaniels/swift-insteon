# Working in swift-insteon

Read [CONVENTIONS.md](CONVENTIONS.md) first. It sets the names, spelling and style that
`repo-check terms` and the other `repo-check` checks, in `Tools/RepoChecks`, hold the repository to.

These instructions are for any agent. `CLAUDE.md` only imports this file, and `.claude/skills` only
links to the skills in `.agents/skills`. `repo-check agent-instructions` holds both to that.

A decision that outlives its pull request gets a record in [docs/adr](docs/adr/README.md), in the
same pull request.

## What the packages know

- **The catalog describes the protocol; the code reads it.** What a device is and does comes from
  the Insteon device catalog (`InsteonDeviceCatalog`): its ALL-Link record data, operating flags,
  commands, linking changes and how a relay holds a state. InsteonCore, the `insteon` command, the
  in-memory modem and their tests name no real product or operating flag. A test builds its own
  catalog with invented names. If a behavior can't be expressed from the catalog, the catalog's
  schema grows a field in protocol terms; the code doesn't learn the device.
- **The command stays thin.** `insteon` depends only on InsteonCore, InsteonConfiguration and
  InsteonCLISupport. The server shares InsteonConfiguration and never imports InsteonCLISupport.
- **Facts come from hardware observations or public documents cited by exact title.** A value
  nobody has checked is marked unverified. A third-party page, such as a forum post, a hobbyist
  site or another project's code, is a lead to confirm in one of those, never a source.

## Layers and what each may know

- **InsteonProtocol, InsteonModem, InsteonLinking, InsteonHubClient, InsteonHubPro:** the wire.
  They know the protocol and no product.
- **InsteonDeviceCatalog and InsteonCore:** the catalog and what the code reads from it. Core
  decides what a device does; it names no product.
- **InsteonService:** one Insteon network, its operations, plans and one admission gate. It
  knows no HTTP, authentication, HTML or wire format.
- **InsteonServer** (its own package): the HTTP/JSON API, authentication, scopes, OpenAPI and
  the browser pages. It adapts the service and holds no device logic.
- **InsteonClient:** one connection to a service. It speaks the API and holds no UI.
- **Apps/InsteonApp and the `insteon` command:** thin. They call libraries and present results.
  `repo-check app-thin` and `repo-check cli-thin` hold the imports and the logic out.

A rule goes in the lowest layer that can state it. A layer that needs something it may not know
asks the layer below for a field or a method.

## Flow rules

These come up in review again and again. A write that changes a device's records goes plan,
then apply. The one exception is the service restoring a link a device lost
([ADR 0019](docs/adr/0019-lost-links-are-restored-without-a-plan.md)).

- **Plan then apply, with consent.** The plan reads and reports; it writes nothing. The apply
  takes the consent the plan gave, including its read fingerprint, and re-reads the hardware
  before the first write. A difference writes nothing and the plan is stale.
- **Judge consent first,** before anything else about the plan (unknown, expired, applied
  already), so a missing or wrong consent never reveals anything about the plan.
- **Three outcomes:** `applied`, `appliedUnverified` (every step made, the read back didn't
  finish) and `incomplete`. Never fold one into another, in the service, the API or the app.
- **A retry after an unknown outcome replays the same idempotency key.** Nothing blind-resends a
  write, in the service, the client or the app. The client reads the state before it decides.
- **A plan's life.** A failure before the first write leaves the plan usable. After any step was
  tried it is spent. A plan found stale is closed for good.
- **A refusal invalidates exactly what it made stale:** the cache entry it found wrong, no more
  and no less, and publishes no event for a request that sent nothing.
- **No address in log or error text.** Details name devices by structure, not by address; the
  log masks addresses.
- **OpenAPI error lists equal what the route emits,** code for code and status for status.
  Change the route, the OpenAPI description, the README's table and the tests together.
- **A refusal at one layer needs a way through at the next.** If the service refuses something
  a person can fix, the API says how, the client carries it and the app shows it.
- **Plan the whole flow, service to client to app, as one slice** before the first test, so a
  layer's refusal, outcome or consent isn't dropped by the next.

## Tests and hardware

- A test never waits on time: inject the clock, and `repo-check time-limits` and
  `repo-check concurrency` hold the rest.
- Tests use an in-memory modem and invented catalogs. They don't show that a device does what
  the code expects.
- **The hardware gate:** a change that writes to a device, changes what is written, or changes
  catalog data the code acts on needs a bench run (a bench Hub 2 and devices) on the pull
  request's head before it is ready. A Hub Pro is read only. A value no run has checked is
  marked unverified in the code, the docs and the API. The `bench-run` skill (`.agents/skills`)
  is how to run one.
- **A device test covers every command**, recorded per firmware version, with nothing carried
  from one version to another. `bench-record` refuses its report, its unlink step and the
  catalog's support record while any item is unmarked.
- **A device is let go by one step.** Nobody is told a device may be unplugged unless
  `bench-record release` said so.
- **A person only plugs devices in.** Ask for no button press unless the owner wants one for a
  particular problem. What they are asked to do is one list that `bench-record ask` prints.

## Review

- Run `/code-review` before marking ready: low for docs and tests, medium for a read route or
  a screen, high for anything that writes. Rerun it on the head after a fix.
- Verify a review claim against the current head before acting on it. A finding can be about a
  line already changed, or wrong.
- Fix what a review finds in the same pull request, or in the next one. File an issue only for
  work that waits on hardware or a decision, or is too large to do at once.
- Never force-push; add a commit. Commit messages and pull request text carry no attribution
  lines: no "Generated with Claude Code" line, no "Requested by" line and no claude.ai session or
  project link, which the Why job fails.
- The `swift-insteon-change` skill (`.agents/skills`) is the checklist for a change.

## How a change goes

1. Specify the behavior as Given/When/Then and agree it before writing code.
2. Write the failing tests first, from the outside in: the command or public API, then the
   internals. Tests state behavior and never wait on time.
3. Make them pass, then refactor with the tests green.
4. One logical change per commit, one that `Scripts/check-commits.sh` accepts.
5. Open a draft pull request from `.github/pull_request_template.md`, keeping its five sections in order:
   Why, What changes, Checks, Hardware test, Open decisions. Put detail under `###` headings. The
   Why job fails a description that drops, renames, reorders or adds a section, leaves one empty,
   or whose Hardware test doesn't open with "Needed: yes" or "Needed: no" and why not.
   CI runs Terms, macOS, Linux, iOS and Why. All must pass on the head commit.
6. A change that can alter what a device does needs a hardware test on the pull request's head
   before it is marked ready. Its Hardware test section says "Needed: yes", and the Why job fails a
   ready pull request until "Head commit tested" names its head commit.

## Before pushing

- `swift build -Xswiftc -warnings-as-errors` and `swift test` in the packages you touched.
- In `Tools/RepoChecks`: `swift build -Xswiftc -warnings-as-errors` and `swift test`, then `swift run --package-path Tools/RepoChecks repo-check all`, which runs every check CI runs from the working tree and names the ones that failed.
- In `Apps/InsteonApp`: `swift test`, and `xcodebuild build -scheme InsteonApp-Package` for `-destination 'platform=macOS'` and `'generic/platform=iOS Simulator'`. The app is thin like the command: `repo-check cli-thin` and `repo-check app-thin` read its sources.
- `repo-check public-api --update` when InsteonCore's public API changes.
- `Scripts/build-docs.sh` with no warning when a DocC comment or article changes.
- An allow-list file only shrinks; CI fails a pull request that adds a line.
- No em dash or en dash anywhere, in code, comments, docs, commit messages or pull request text.
- `Scripts/check-commits.sh origin/main` passes. It refuses a commit that an AI tool authored or is
  credited in, and CI runs it. In a clone that hasn't had it, run `Scripts/check-commits.sh --setup`
  first. Where a tool or a hook asks for an agent's identity, the check wins.
- Where a check can't run, such as a session with no Swift toolchain, say which checks didn't run
  and let CI run them. Never report a check as passing that didn't run.

## Catalog updates

The package bundles a copy of the catalog as a fallback and downloads newer catalogs of the same
MAJOR.MINOR at run time. Refresh the bundled copy with `Scripts/update-device-catalog.sh`, which also
refreshes the command file the core is tested against. A new
MAJOR.MINOR needs a package change that reads it.
