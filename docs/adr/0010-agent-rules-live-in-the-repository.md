# Agent rules live in the repository and are checked

## Context

A rule held in one assistant's memory or one tool's files doesn't reach another session or agent.

## Decision

- `AGENTS.md` holds the instructions, `CLAUDE.md` only imports it, and skills live in `.agents/skills` with links from `.claude/skills`.
- A rule a machine can judge is a check: `repo-check` and the Why job. An allow-list only shrinks.
- The checks are Swift in `Tools/RepoChecks`, not Python. Rules aren't moved to SwiftLint, whose disable comments would bypass the allow-lists.
- Instructions name no person, site or owned device.

## Consequences

- A check is code to maintain.
- No CI workflow runs an agent, and the repository holds no agent hooks.
- Not built: agents that take issues on their own (the `ai-factory` label only marks candidates), and a check that refuses dated report files ([#272](https://github.com/brandtdaniels/swift-insteon/issues/272)).

## Sources

- [#156](https://github.com/brandtdaniels/swift-insteon/pull/156), [#220](https://github.com/brandtdaniels/swift-insteon/pull/220), [#223](https://github.com/brandtdaniels/swift-insteon/pull/223), [#226](https://github.com/brandtdaniels/swift-insteon/pull/226), [#248](https://github.com/brandtdaniels/swift-insteon/pull/248)
- The choice against SwiftLint and the rule about names are the maintainer's and aren't recorded elsewhere in this repository.
