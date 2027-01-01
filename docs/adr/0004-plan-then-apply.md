# Device writes are planned, consented to, then applied, and never resent blind

## Context

A write to an ALL-Link database can be half done, and a lost answer leaves its outcome unknown.

## Decision

A plan reads and reports and writes nothing (but see [restoring a lost link](0019-lost-links-are-restored-without-a-plan.md)). Applying takes consent that names the plan's read fingerprint and re-reads the hardware first. The outcomes `applied`, `appliedUnverified` and `incomplete` stay separate. A retry after an unknown outcome replays the same idempotency key.

## Consequences

- A change on the hardware between plan and apply makes the plan stale, and nothing is written.
- Recorded answers to idempotency keys are kept in memory for a bounded time, so a server restart forgets them.

## Sources

- [#154](https://github.com/brandtdaniels/swift-insteon/pull/154), [#176](https://github.com/brandtdaniels/swift-insteon/pull/176)
- "Flow rules" in AGENTS.md.
