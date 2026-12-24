# One service owns the hardware, and interfaces stay thin

## Context

A Hub keeps one buffer of what its modem hears, and whoever reads it clears it. Two programs driving one Hub take each other's replies. Logic repeated in each interface drifts.

## Decision

`InsteonService` owns queries, commands, events and one admission gate, and knows no HTTP, authentication or HTML. The server, client, command and app adapt it or call libraries. The `insteon` command and the server each claim a modem before driving it.

## Consequences

- A second program on the same computer is refused. A program on another computer isn't: a check across the local network isn't built.
- `repo-check` fails an interface that imports a library below `InsteonCore`.

## Sources

- [#145](https://github.com/brandtdaniels/swift-insteon/pull/145), [#219](https://github.com/brandtdaniels/swift-insteon/pull/219), [#232](https://github.com/brandtdaniels/swift-insteon/pull/232), [#242](https://github.com/brandtdaniels/swift-insteon/pull/242)
- [#256](https://github.com/brandtdaniels/swift-insteon/issues/256) tracks the check across the local network.
