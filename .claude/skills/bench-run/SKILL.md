---
name: bench-run
description: Run the hardware test a pull request needs on a bench Hub 2 and devices, and report it in the template. Use before marking ready a change that writes to a device, changes what is written, or changes catalog data the code acts on.
---

# Running a bench test

The tests use an in-memory modem and invented catalogs; only a bench run shows that a device
does what the code expects. CLAUDE.md, "Tests and hardware", says when one is needed.

## Before the run

1. Confirm with the owner which devices are on the bench and may be written. Use no other
   device, and don't assume one is available because the catalog or a backup names it.
2. Build the pull request's head commit, then start the run's record beside the backups, outside
   the repository, and add each device by the identity it reported:
   `swift run --package-path Tools/BenchRecord bench-record start --record FILE`, then `add`.
   `bench-record --help` lists the steps.
3. Write the plan first: the commands, the devices by structure (not address), what each step
   should do and what result passes. Share it before any write.
4. Back up each device's ALL-Link database and the modem's before the first write. Keep the
   backup and every output outside the repository; they hold addresses.

## During the run

- One client per modem. Never run the `insteon` command and the server against the same Hub 2 at
  once.
- A Hub Pro is read only: no ALL-Link database reads or writes through it.
- Plan, then apply. Stop at the first result that differs from the plan and report it; don't
  retry a write whose outcome is unknown. Read the state first.
- Battery devices answer only when awake. A silent answer says nothing about the device.
- `bench-record list` gives what to test on each device; `bench-record mark` each item as it's done.
- Unlink or remove a device only after `bench-record unlink` gives the step. It refuses while an
  item is open.

## After the run

- Paste what `bench-record report` prints as the pull request's Hardware test section. It refuses
  while an item is open or the head isn't the commit tested.
- Restore each device from its backup if the run left it other than it was, and say so.
- A value the run confirmed or contradicted goes to the catalog as an observation (its
  `catalog-change` skill), with the firmware it was seen on. A value no run checked stays
  marked unverified.
