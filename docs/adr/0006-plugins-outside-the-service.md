# Transports and notifiers are plugins outside the service

## Context

Remote access and alert delivery need outside networks, credentials and dependencies that the service shouldn't carry.

## Decision

The service publishes routes and notification events over its HTTP API and holds no transport or delivery code. A plugin is a separate process that uses `InsteonPluginKit` or the API. `insteon-notifier` delivers by ntfy and by email, two channels that fail differently. A transport that needs a binary dependency lives in its own repository.

## Consequences

- A channel or transport changes without changing the service.
- Each plugin is one more process to install and keep running.
- Delivery through a real ntfy server or mail provider is marked unverified in the server README.

## Sources

- [#160](https://github.com/brandtdaniels/swift-insteon/pull/160), [#238](https://github.com/brandtdaniels/swift-insteon/pull/238), [#244](https://github.com/brandtdaniels/swift-insteon/pull/244), [#247](https://github.com/brandtdaniels/swift-insteon/pull/247)
