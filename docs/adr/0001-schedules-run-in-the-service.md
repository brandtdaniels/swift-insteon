# Schedules and timers run in the service, not in the Hub

## Context

A person wants routines and control from a phone without depending on Insteon's cloud. The `InsteonHubClient` documentation says that a Hub 2 (model 2245) runs timers only through that cloud, never through its local interface. A Hub 2242 runs timers on its own. The document or observation behind the Hub 2 statement isn't recorded.

## Decision

The service that stays running at home runs schedules and timers and sends the same commands a client sends. It never writes a clock, schedule or time zone to a Hub, modem or device.

## Consequences

- Routines keep running with the internet down and after a Hub is replaced.
- The service needs a computer that stays on, so without one it runs no schedules.
- A Hub 2242's own timers are outside this decision: `InsteonHubClient` can write them, and those requests are unverified on a Hub.

## Sources

- [#39](https://github.com/brandtdaniels/swift-insteon/pull/39), [#58](https://github.com/brandtdaniels/swift-insteon/pull/58), [#167](https://github.com/brandtdaniels/swift-insteon/pull/167)
- `InsteonHubClient` and `InsteonScheduling` documentation; "Schedules and timers" in the server README.
