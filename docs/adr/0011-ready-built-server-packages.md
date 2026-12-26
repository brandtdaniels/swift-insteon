# The server is offered ready-built

## Context

Building the server needs a Swift toolchain, which stops anyone who isn't a developer.

## Decision

- A version tag on main publishes a release with the server and its programs for Linux (x86_64 and arm64) and macOS (arm64), after each package has run: the Linux ones on a system with no Swift, the Mac one on a runner that has Xcode, where the test refuses any library the package does not bring or macOS does not have.
- On Linux the Swift runtime is linked into each program. A Mac package brings the Swift libraries an older macOS lacks.
- The Mac programs are signed only for their own integrity. They aren't notarized, which needs a paid developer membership.
- There is no Windows package: the server doesn't build there.

## Consequences

- A download from a browser on a Mac is held by macOS until the person allows it.
- What is linked in travels with its license, so a new toolchain or dependency is looked at for both.
- macOS 14, and a Mac without Xcode, are unverified.

## Sources

- [#293](https://github.com/brandtdaniels/swift-insteon/pull/293)
