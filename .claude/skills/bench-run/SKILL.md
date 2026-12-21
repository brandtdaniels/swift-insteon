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
2. Build the pull request's head commit, and record its SHA. A run on any other commit doesn't
   count.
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
- Before unlinking a device, test everything on it that can be tested safely: every command and
  setting its catalog entry lists, and the standard reads the entry doesn't list. Record its
  settings first, then put them back and read them back. Leave out a factory reset and any flag
  that could lock the device or cut it off, and say in the report what wasn't tested. Unlink last,
  after checking with the owner that nothing else is wanted.

## After the run

- Fill in the pull request template's Hardware test section: head commit, devices and firmware,
  plan and result, and the state the devices were left in. Paste no address, host or path.
- Restore each device from its backup if the run left it other than it was, and say so.
- A value the run confirmed or contradicted goes to the catalog as an observation (its
  `catalog-change` skill), with the firmware it was seen on. A value no run checked stays
  marked unverified.
