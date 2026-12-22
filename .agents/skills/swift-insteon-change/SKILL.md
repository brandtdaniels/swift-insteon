---
name: swift-insteon-change
description: Make a change in swift-insteon, such as a read route, a write route or plan/apply flow, a client call, an app screen, a catalog-driven feature, or docs and OpenAPI. Use when adding or changing behavior in the packages, server, client or app.
---

# Changing swift-insteon

Read AGENTS.md and CONVENTIONS.md first. AGENTS.md has the layers, the flow rules and the
"Before pushing" list of local checks; run that list, don't copy it here.

## The loop

1. Name the objective the change serves and what goes wrong without it; it opens the pull
   request's Why section. Write the behavior as Given/When/Then. Name the layers it crosses.
2. Write failing tests from the outside in: the API route or client call, then the service,
   then core. No test waits on time; inject the clock. Invented devices and catalogs only.
3. Make them pass, then refactor green.
4. Update the docs, the OpenAPI description and the routes table in the same commit.
5. One logical change per commit. No attribution lines, no dashes of any kind.
6. Run the checks in AGENTS.md "Before pushing", with real exit codes.
7. Open a draft pull request from the template, its five sections in order and no others, and
   wait for Terms, macOS, Linux, iOS and Why.
8. Run `/code-review` (high for anything that writes). Check each claim against the current
   head, fix with a new commit, never a force push.
9. Ready only after the hardware gate below (the `bench-run` skill).

## Checklists

### (a) A read route
- Reads from the cache or the hardware, and says which. A list never takes the admission gate.
- Answers `modemUnavailable` before sending anything when the modem is away.
- A stale or partial answer says so in the body (`stale`, `whole`, a reason per item).
- The scope the route needs is in the route table; the error codes are in OpenAPI.
- Hub Pro behavior stated: read only, no ALL-Link databases.

### (b) A write route or plan/apply flow
- Plan writes nothing and reports steps, warnings, refusals and `isApplicable`.
- Apply: consent judged first, then the plan's existence, age and use. Read the hardware again,
  compare with the fingerprint, write nothing if it differs (`planStale`, closed for good).
- Three outcomes: `applied`, `appliedUnverified`, `incomplete`. Each has a test.
- A failure before the first write leaves the plan usable. After any step it is spent.
- A retry after an unknown outcome replays the same idempotency key. Nothing resends a write.
- A refusal invalidates exactly the cache it made stale, and publishes no event if nothing sent.
- No address in a log line or error text.
- Error codes the route emits equal the OpenAPI list, code and status.
- Every refusal has a way through at the next layer: the API says how, the client carries it,
  the app shows it.
- Mark any value no hardware run has checked as unverified.

### (c) A client call
- Calls the service's own roles and the API as documented; no logic the service should own.
- A read lost on its path is asked again on a fresh path. A write that may have reached a
  device is never sent again by the client: report the interruption, read the state.
- Carries the plan's consent, fingerprint and idempotency key through unchanged, and surfaces
  all three outcomes and every refusal.
- Tested against the real router with an in-memory modem, not a stub of the API.

### (d) An app screen
- Calls libraries and presents. No protocol, scene or connection logic; `repo-check app-thin`
  limits the imports.
- Shows every outcome and refusal in words from CONVENTIONS.md (scene, source, member, network).
- Runs on InsteonDemo so it can be tested and screenshot with no Hub.
- Builds for macOS and the iOS Simulator (commands in AGENTS.md).

### (e) A catalog-driven feature
- The behavior comes from a catalog field. If it can't, grow the catalog's schema in protocol
  terms; don't teach core a product.
- Core, the command, the in-memory modem and their tests name no real product or operating
  flag; the test builds a catalog with invented names. `repo-check device-neutral` checks it,
  `repo-check device-conditionals` rules out branching on a kind of device, and
  `repo-check device-vocabulary` rules out naming a catalog command, event or group kind. AGENTS.md and
  CONVENTIONS.md say how each list of exceptions works.
- Refresh the bundled catalog with `Scripts/update-device-catalog.sh`.
- A value the catalog doesn't confirm is unverified, and a write that depends on it is refused
  or marked.

### (f) Docs and OpenAPI
- Say HTTP API or JSON API, never REST. A network is an Insteon network: no "home" for what it
  holds. Cite documents by title. State what's true, not when it became true.
- The routes table, the prose, the OpenAPI description and the tests agree on codes, scopes
  and fields.
- Every public declaration has a DocC comment; `Scripts/build-docs.sh` passes with no warning.
- A README claim about hardware names what was run on a bench Hub 2 and devices, and what
  wasn't. Don't overstate.
- `repo-check terms` passes; no em dash or en dash.

### (g) Monitoring and notifications
- A trigger comes from what the catalog names: a profile's event, a group command, or a
  heartbeat group going quiet. No rule, notifier or test names a real product.
- A notice names the device by its name in the network and the rule that fired, never an
  address.
- A notifier is a plugin, a client of the event stream over the HTTP contract; the service holds
  no delivery channel.
- Silence and a modem going away are cases of their own, with tests: a device that stops
  answering and a modem that does both reach the person.
- Cooldowns and silence windows use an injected clock; no test waits on time.

## The hardware gate

A change that writes to a device, changes what is written, or changes catalog data the code
acts on needs a run on a bench (a Hub 2 and devices) at the pull request's head before it is
ready. Write "Needed: yes" in the template's Hardware test section and fill in head commit,
devices and firmware, plan and result, and the state the devices were left in. A Hub Pro is read
only. Otherwise write "Needed: no" and why not, on the same line.

## Pull request hygiene

- Draft until the checks and the hardware gate pass. Describe the behavior, not the diff.
- An allow-list only shrinks; CI fails a pull request that adds a line.
- Check `git log -1 --format=%ae` against the repository's identity before every push.
- No attribution lines in commits or the pull request text. No private paths or values.
