# Reach a Hub only through something at home

## Context

A Hub's local interface is plain HTTP, so its password and every command cross the network unencrypted, and the Hub has no secure way to be reached from outside.

## Decision

The Hub stays on the local network. Away from home, a device reaches an always-on service at home, which talks to the Hub locally and offers its own authenticated interface, or joins the local network through a VPN or tunnel. No port is forwarded to the Hub, and the libraries don't use Insteon's cloud.

## Consequences

- Phone access to a Hub needs a computer at home or a VPN into the home network.
- The path from outside to the service is its own decision, recorded in [insteon-remote](https://github.com/brandtdaniels/insteon-remote).

## Sources

- "Reaching a Hub away from home" in the `InsteonHubClient` documentation.
- [#145](https://github.com/brandtdaniels/swift-insteon/pull/145)
