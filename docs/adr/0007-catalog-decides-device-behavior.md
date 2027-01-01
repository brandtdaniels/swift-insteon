# The catalog describes devices, and the code names none

## Context

Code written per device grows with each product, and a wrong guess about a device writes wrong bytes to it.

## Decision

What a device is and does comes from the [Insteon device catalog](https://github.com/brandtdaniels/insteon-device-catalog). Code and tests outside the catalog's reader name no product, operating flag or device kind. A behavior the catalog can't express becomes a schema field in protocol terms.

## Consequences

- A new device is a data change.
- `repo-check device-neutral`, `device-conditionals` and `device-vocabulary` refuse a violation.
- One category fallback is still Swift code in the catalog reader: [catalog #135](https://github.com/brandtdaniels/insteon-device-catalog/issues/135).

## Sources

- "What the packages know" in AGENTS.md.
- [#112](https://github.com/brandtdaniels/swift-insteon/pull/112), [#131](https://github.com/brandtdaniels/swift-insteon/pull/131), [#219](https://github.com/brandtdaniels/swift-insteon/pull/219), [#243](https://github.com/brandtdaniels/swift-insteon/pull/243)
