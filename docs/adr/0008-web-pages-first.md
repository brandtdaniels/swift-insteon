# The first interface is the web pages the server serves

## Context

A person needs to name devices and make schedules from a phone without calling the API.

## Decision

The interface to build first is the server's own web pages, in this order: device names, schedules, access from away. No Mac app is built unless the maintainer asks. The shared app under `Apps/InsteonApp` stays.

## Consequences

- A browser and a password manager are enough to sign in. Safari with a password manager is unverified.
- An app a person can install and pair is open: [#253](https://github.com/brandtdaniels/swift-insteon/issues/253).

## Sources

- The maintainer's decision. The reasons aren't recorded in this repository.
- [#280](https://github.com/brandtdaniels/swift-insteon/pull/280)
