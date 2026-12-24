# Each client has its own revocable, scoped token

## Context

One shared password can't be taken back from one device, and a helper that faces the network shouldn't hold the key to everything.

## Decision

A client has a name, a scope and a token the service can revoke alone. The scopes are `read`, `control`, `routes` and `admin`. `routes` reads and registers routes and sends no command. The gateway password acts as `admin`. The service stores a salted hash of each token.

## Consequences

- A lost phone is revoked without pairing the others again.
- A transport plugin needs only `routes`.

## Sources

- [#158](https://github.com/brandtdaniels/swift-insteon/pull/158), [#235](https://github.com/brandtdaniels/swift-insteon/pull/235)
