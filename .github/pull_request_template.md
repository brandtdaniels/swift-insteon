## Why

<!-- Which objective this serves, written as "Objective N" (CLAUDE.md lists them), and what goes
wrong without it. CI fails a description without it. -->

## What changes

<!-- The behavior, in a sentence or two. -->

## Checks

- [ ] CI passes on the head commit: Terms, macOS, Linux, iOS and Why
- [ ] Tests describe behavior and use invented devices in the core and command tests
- [ ] No allow-list entry added, and no device named or branched on outside the catalog (`repo-check device-neutral`, `repo-check device-conditionals`)
- [ ] No em dash or en dash in the code, docs, commits or this text

## Hardware test

Complete this section when the change can alter what a device does (linking, settings, commands,
catalog data the code acts on). Otherwise write "Not device-affecting" and say why.

- Head commit tested:
- Devices and firmware:
- Plan and result: <!-- link or paste the report -->
- State the devices were left in:

The `bench-run` skill says how to run the test. Mark the pull request ready only after this
section is filled in.
