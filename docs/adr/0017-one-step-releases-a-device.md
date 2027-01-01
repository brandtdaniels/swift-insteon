# One step says a device may be unplugged

## Context

A person plugs a device in for a test. Being told it can be unplugged, and then being asked to plug it in again, costs them work that one thorough visit avoids. A link left on a device or the modem slows the network.

## Decision

Only `bench-record release` says a device may be unplugged. It is refused while a catalog item or a standing observation is open or was skipped, except what a device's own controls send, which takes a person at the device and may be skipped; while an open pull request waits for a hardware run on the device's model, and until every link is gone from both sides and read back. Where GitHub can't be read it refuses.

## Consequences

- The record can't stop anyone saying something without running it. The `bench-run` skill holds that part.
- A test this bench can't run is set aside as `untestable`, with why.
- A pull request whose Hardware test section or "Models:" line can't be read holds every device.
- It reads the repositories whose pull requests name models: this package's and the catalog's.

## Sources

- `Tools/BenchRecord` and its tests.
- The maintainer's requirement that a device is learned completely before it is let go, without asking a person to operate each one.
