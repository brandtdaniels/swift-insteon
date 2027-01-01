# The catalog describes devices, and the code names none

## Context

Code written per device grows with each product, and a wrong guess about a device writes wrong bytes to it.

## Decision

What a device is and does comes from the [Insteon device catalog](https://github.com/brandtdaniels/insteon-device-catalog). Code and tests outside the catalog's reader name no product, operating flag or device kind. A behavior the catalog can't express becomes a schema field in protocol terms.

The protocol's common messages are the exception in how they are read: the library encodes and reads them in Swift, and tests hold that code to the bundled catalog's definitions. Nothing takes those bytes from the catalog at run time, so a downloaded catalog can't change what they are.

## Consequences

- A new device is a data change.
- A change to a common message's bytes or minimum engine is a package change with its catalog refresh.
- `repo-check device-neutral`, `device-conditionals` and `device-vocabulary` refuse a violation.
- One category fallback is still Swift code in the catalog reader: [catalog #135](https://github.com/brandtdaniels/insteon-device-catalog/issues/135).

## Sources

- "What the packages know" in AGENTS.md.
- [#112](https://github.com/brandtdaniels/swift-insteon/pull/112), [#131](https://github.com/brandtdaniels/swift-insteon/pull/131), [#219](https://github.com/brandtdaniels/swift-insteon/pull/219), [#243](https://github.com/brandtdaniels/swift-insteon/pull/243)
