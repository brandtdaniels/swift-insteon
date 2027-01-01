---
name: bench-run
description: Run the hardware test a pull request needs on a bench Hub 2 and devices, and report it in the template. Use before marking ready a change that writes to a device, changes what is written, or changes catalog data the code acts on.
---

# Running a bench test

The tests use an in-memory modem and invented catalogs; only a bench run shows that a device
does what the code expects. AGENTS.md, "Tests and hardware", says when one is needed.

## Before the run

1. Confirm with the owner which devices are on the bench and may be written. Use no other
   device, and don't assume one is available because the catalog or a backup names it. Find out
   which are powered by reading them, not by asking.
2. Build the pull request's head commit, then start the run's record beside the backups, outside
   the repository, and add each device by the identity it reported:
   `swift run --package-path Tools/BenchRecord bench-record start --record FILE`, then `add`.
   `bench-record --help` lists the steps.
3. Write the plan first: the commands, the devices by structure (not address), what each step
   should do and what result passes. Share it before any write.
4. Back up each device's ALL-Link database and the modem's before the first write. Keep the
   backup and every output outside the repository; they hold addresses.

## Asking the owner to plug in or press

Each ask costs the owner a trip, so make one that covers everything. Ask them only to plug
devices in. Ask for a button press only when the owner wants one for a particular problem;
otherwise mark `observe/controller` as `skipped`, with why.

- Read each powered device's settings first, and have the run switch what it can: a load on a
  dimmer stands in for a person's hand. Ask for nothing the run can do or learn itself.
- Write every unit and step in one file and send what `bench-record ask FILE` prints, as it is. It
  names each unit by its label's ID and model, and each press by its button, tap or hold, and how
  often or how long. Ask for no optional press.
- Start listening before saying so, and don't ask for a press before that.
- Finish the review before the run, so that a changed head doesn't bring a unit back.
- Ask before anything that makes a loud noise, such as sounding an alarm, even when the command
  is one the run must cover. Leave it for a time the owner agrees to.

## With the server up

A Hub 2 takes one client, so the `insteon` command needs `insteon-server` stopped, and while it
is stopped its schedules, alerts and remote access are down. Do each step through the server's
API when it has a route. The server's README and `/api/v1/openapi.json` list the routes and the
scope each one needs. Never print the credential.

| Step | Route |
| --- | --- |
| Identify, read status, on and off (with a level) a main group | `POST /api/v1/devices/{address}/commands` |
| Read and change catalog settings | `/api/v1/devices/{address}/settings` |
| Add or remove a link by writing records, plan then apply | `/api/v1/links/plans` |
| Change a scene's members, plan then apply | `/api/v1/scenes/{number}/plans` |
| Run a scene the modem controls | `POST /api/v1/scenes/{number}/commands` |
| Read the ALL-Link databases from the hardware | `POST /api/v1/scenes/refresh` (`?device=ADDRESS` reads the modem's and that one device's) |
| Back up | `GET /api/v1/backup` |

The backup and the plans come from the server's cache. Refresh, and check that the devices on
the bench answered, before the backup and before the first plan.

These have no route. Stop the server for them and start it again afterwards:

- Linking and unlinking with the SET button or linking mode, cancelling linking, and factory reset
- Ping, beep, instant change, fast on and off, self test, and other commands outside the catalog
  settings
- Restoring from a backup, `transfer`, `observe`, `watch` with raw messages and `modem send`
- Facts about the modem that the backup doesn't hold

The health route reports the Hub or modem only. It says ready while no device answers.

## During the run

- One client per modem. Never run the `insteon` command against a Hub 2 the server holds.
- A Hub Pro is read only: no ALL-Link database reads or writes through it.
- Plan, then apply. Stop at the first result that differs from the plan and report it; don't
  retry a write whose outcome is unknown. Read the state first.
- Battery devices answer only when awake. A silent answer says nothing about the device.
- A device test covers every command, for the one firmware version the device reports, and
  nothing is carried from another version. `bench-record list` gives what to test on each device;
  `bench-record mark` each item as it's done. Mark `unsupported` only what a device that was reached
  refused or did nothing with; no answer is `differed`.
- Before letting a device go, mark the observations `bench-record list` shows under `observe/`,
  each with what was seen.

## Letting a device go

- Only `bench-record release` says a device may be unplugged. Don't tell anyone it may be until
  that command says so, and quote what it printed.
- It is refused while a catalog item or observation is open or was skipped (`observe/controller`,
  which takes a person, may be skipped), while an open pull request waits for a run on the
  device's model, or while the device is linked.
- Unlink or remove a device only after `bench-record unlink` gives the step, which asks for all of
  that but the unlink. Then read both sides back, mark `release/unlinked` and run `release`.
- Run each waiting pull request's test while the device is here. Where this bench can't, mark it
  `untestable` with why.

## After the run

- Paste what `bench-record report` prints as the pull request's Hardware test section. Its "Models:" line is
  what a run is matched to devices by; a pull request waiting for a run has one already. It refuses
  while an item is open or the head isn't the commit tested.
- Restore each device from its backup if the run left it other than it was, and say so.
- Give each tested device's `bench-record support` output to the catalog's `commandSupport`,
  through its `catalog-change` skill. It refuses while an item is open.
- A value the run confirmed or contradicted goes to the catalog as an observation (its
  `catalog-change` skill), with the firmware it was seen on. A value no run checked stays
  marked unverified.
