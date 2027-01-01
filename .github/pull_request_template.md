<!-- Keep these five sections, in this order, and add no other "## " heading: put detail under
"### " headings inside a section. The Why job in CI holds a description to this shape. Text
before the first section is allowed. No "Generated with Claude Code" line, "Requested by" line or
claude.ai session or project link: the job fails a description that has one. -->

## Why

<!-- Why this change is needed, and what goes wrong without it. -->

## What changes

<!-- The behavior, in a sentence or two, as Given/When/Then where it helps. -->

## Checks

<!-- Tick what ran and passed. Name any check that didn't run, and why. -->

- [ ] CI passes on the head commit: Terms, macOS, Linux, iOS and Why
- [ ] Tests describe behavior and use invented devices in the core and command tests
- [ ] No allow-list entry added, and no device named or branched on outside the catalog (`repo-check device-neutral`, `repo-check device-conditionals`, `repo-check device-vocabulary`)
- [ ] No em dash or en dash in the code, docs, commits or this text

## Hardware test

Needed: <!-- "yes" when the change can alter what a device does (linking, settings, commands,
catalog data the code acts on); otherwise "no" and why not, on this line. -->

<!-- When needed, fill these in. CI keeps a ready pull request failing until "Head commit tested"
names its head commit, and a needed test, in a draft too, names its models on the "Models:" line:
product models separated by "; ", each with "(firmware 0xNN)" when the firmware matters, or "any".
The `bench-run` skill says how to run the test. -->

- Models:
- Head commit tested:
- Devices and firmware:
- Plan and result:
- State the devices were left in:

## Open decisions

<!-- What the reviewer has to decide before merging, one per line, or "None". -->
