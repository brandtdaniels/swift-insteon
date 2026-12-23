# A change that reaches a device needs a bench run

## Context

Tests use an in-memory modem and invented catalogs, so they can't show that a device does what the code expects.

## Decision

A change that writes to a device, changes what is written, or changes catalog data the code acts on stays a draft until a bench run on its head commit is reported. A value no run has checked is marked unverified.

## Consequences

- Work can wait on a person with the hardware.
- The `bench-run` skill and `Tools/BenchRecord` hold the procedure.
- The Why job fails a ready pull request that says a run is needed and names no head commit.

## Sources

- "Tests and hardware" in AGENTS.md.
- [#128](https://github.com/brandtdaniels/swift-insteon/pull/128), [#220](https://github.com/brandtdaniels/swift-insteon/pull/220), [#226](https://github.com/brandtdaniels/swift-insteon/pull/226), [#237](https://github.com/brandtdaniels/swift-insteon/pull/237)
