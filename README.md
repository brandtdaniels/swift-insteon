# swift-insteon

[![CI](https://github.com/brandtdaniels/swift-insteon/actions/workflows/ci.yml/badge.svg?branch=main)](https://github.com/brandtdaniels/swift-insteon/actions/workflows/ci.yml)
[![License: MIT](https://img.shields.io/badge/license-MIT-blue.svg)](LICENSE)

Swift packages for working with [Insteon](https://www.insteon.com) devices, from a modem or Hub to a service and an app.

| Library | Description |
| --- | --- |
| [InsteonCore](Packages/InsteonCore) | Keep track of the devices on a network, each with what the Insteon device catalog says about it: the library an app or a command builds on |
| [InsteonProtocol](Packages/InsteonProtocol) | The Insteon protocol as value types: messages for devices, the serial commands that carry them through a modem, and the IBIOS commands of a PowerLinc Controller |
| [InsteonModem](Packages/InsteonModem) | Control Insteon devices through a PowerLinc Modem or USB Adapter on a USB or serial port, or a PowerLinc Controller 2414S |
| [InsteonLinking](Packages/InsteonLinking) | Link devices to each other and to the modem: by writing their ALL-Link databases, remotely, or with their SET buttons |
| [InsteonHubClient](Packages/InsteonHubClient) | Control Insteon devices through an Insteon Hub on your local network, by driving its built-in modem with InsteonModem |
| [InsteonHubDiscovery](Packages/InsteonHubDiscovery) | Find Insteon Hubs and Hub Pros on your local network, by asking the network itself, browsing Bonjour for a Hub Pro, or asking Insteon Connect or Insteon's staging service |
| [InsteonHubPro](Packages/InsteonHubPro) | The requests only a Hub Pro has: adding Insteon devices to it, reading its settings and updating its software through its local interface. `HubProTransport` also lists its devices and runs commands on them, which InsteonCore, the service and the `insteon` command use. Reading the settings and those reads and commands have been run against a Hub Pro; adding, removing and updating haven't |
| [InsteonScheduling](Packages/InsteonScheduling) | Work out when schedules run, at clock times or around sunrise and sunset, in a network's time zone through daylight saving changes |
| [InsteonDeviceCatalog](Packages/InsteonDeviceCatalog) | Look a device up in the [Insteon device catalog](https://github.com/brandtdaniels/insteon-device-catalog) by the category, subcategory and firmware version it reports, to find what it is and can do, such as its groups, what its group commands mean and its heartbeat interval, and read its messages as named events |
| [InsteonNotifications](Packages/InsteonNotifications) | Let people know when their devices do something they care about, such as a leak sensor turning wet, a door opening or a sensor going quiet |
| [InsteonNetworking](Packages/InsteonNetworking) | The `HTTPClient` abstraction the Insteon clients send requests through |
| [InsteonService](Packages/InsteonService) | Serve one Insteon network: device queries and commands, monitoring, scenes, planning and applying device links and settings, schedules, notification rules, events and snapshots, behind one admission gate, with no HTTP in it |
| [InsteonServer](Packages/InsteonServer) | An optional HTTP/JSON API and browser pages for one InsteonService, with paired clients, scopes, server-sent events and a generated OpenAPI description; its own package, so its HTTP dependencies stay out of the libraries |
| [InsteonClient](Packages/InsteonClient) | One connection from an app to a service, over the local network or a remote route, with pairings, events that resume after a lost path, scenes, and device links planned then applied |
| [InsteonPluginKit](Packages/InsteonPluginKit) | What a Swift plugin for the service builds on: a client of its HTTP API, route registration, the event stream, and notifiers that deliver through ntfy or email. It depends on no other library here, and a plugin in any repository can use it |
| [InsteonConfiguration](Packages/InsteonConfiguration) | What the `insteon` command and the server read before they connect: the environment file, checked before it is read, and which modem or Hub to use |
| [InsteonDemo](Packages/InsteonDemo) | A made-up Insteon network with invented devices and scenes, for an app to run on with no Hub |

The package also has a command, [`insteon`](Packages/InsteonCLI), for driving a Hub or modem, and its devices, from a terminal: finding Hubs, reading ALL-Link databases, linking devices by their addresses or SET buttons, sending commands and watching events.

The [InsteonApp](Apps/InsteonApp) package holds the screens shared by an iPhone, iPad and Mac app: devices, scenes, a scene's members, adding or removing a device, and a device's settings. They call InsteonClient and the other libraries and present the results, and they run on InsteonDemo when no Hub is at hand. On a Mac, `Scripts/package-mac-app.sh` builds `Insteon.app` from them; add `--demo` when opening it to try it without a service (`open Insteon.app --args --demo`). CI builds the bundle and nobody has opened it yet, so it is unverified. There is no iPhone app to install.

## The service and its clients

One service serves one Insteon network, a Hub or modem and the devices linked to it. Run one for each network. [InsteonService](Packages/InsteonService) owns the device operations, monitoring, reconnection and snapshots. The optional [InsteonServer](Packages/InsteonServer) puts an authenticated HTTP/JSON API and browser pages in front of it, on an interface you choose, such as loopback behind a VPN's HTTPS proxy. Clients reach the service, and only the service talks to the Hub or modem. It needs no Insteon cloud subscription, and it supplies no VPN or public relay. Remote access is a route a client is paired with and a transport plugin supplies, such as [insteon-remote](https://github.com/brandtdaniels/insteon-remote); the service doesn't provide it.

The HTTP/JSON API, whose routes table and OpenAPI description are in the [InsteonServer](Packages/InsteonServer) README, covers:

- devices, with commands, status reads and a device's settings read and changed;
- scenes: listing them, reading their ALL-Link databases from the hardware, running a scene, and changing its members;
- device links: adding a device to the network or removing it, with its scenes if asked;
- schedules, timers and notification rules, and server-sent events a client can resume;
- clients and their scopes, paired with a QR code or a pairing document.

Each write that changes a device's records goes in two steps. A client asks for a plan, which reads what is stored and says what would be written, with its warnings and refusals. The person consents to that plan, and the client applies it. The service reads the hardware again first, writes nothing if the plan is stale, and says whether the result was applied, applied but not verified, or incomplete.

### What has been run on hardware

Reading the Hub Pro's settings and devices, and running commands on them, has been run against a Hub Pro. It is read only here: adding, removing and updating haven't been run, and it gives out no ALL-Link databases, so scene and link writes refuse on it. Link and settings writes have been run on a bench Hub 2 with test devices, and a write the catalog doesn't confirm for a device is refused or marked unverified. Tests run against an in-memory modem. The server is a prototype for local and VPN testing, and the app has been run on the demo network; each needs a run on your own hardware before you rely on it unattended.

InsteonScheduling and InsteonNotifications stand on their own: neither InsteonCore nor the `insteon` command uses them. They're kept for apps that want them. InsteonHubDiscovery reads a Hub Pro's settings with InsteonHubPro to recognize one. InsteonHubPro's adding, removing and updating follow the Hub Pro's local interface without having been run against a Hub Pro, so treat them as untested; nothing here calls them.

The [Supported Modems](Packages/InsteonModem/Sources/InsteonModem/InsteonModem.docc/SupportedModems.md) article lists every modem, Hub and controller, and how well each is supported.

## Requirements

- Swift 6.3 or later
- macOS 13, iOS 16, tvOS 16, watchOS 9, visionOS 1 or later, or Linux
- `SerialPort`, in InsteonModem, is available on macOS and Linux
- InsteonProtocol depends only on the Swift standard library; the other libraries use Foundation
- InsteonDeviceCatalog uses Apple's [swift-crypto](https://github.com/apple/swift-crypto), which is CryptoKit on Apple platforms, to check downloaded catalogs

## Installation

Add the package to your `Package.swift`:

```swift
.package(url: "https://github.com/brandtdaniels/swift-insteon", branch: "main")
```

Then add the libraries you need to your target:

```swift
.target(
  name: "MyApp",
  dependencies: [
    .product(name: "InsteonModem", package: "swift-insteon"),
    .product(name: "InsteonProtocol", package: "swift-insteon")
  ]
)
```

## Usage

### Talking to a modem

`Modem.withConnection` opens a modem, reads what it sends while your closure uses it, and closes it when the closure returns:

```swift
import InsteonModem
import InsteonProtocol

let lamp = InsteonAddress("1A.2B.3C")!

try await Modem.withConnection(SerialPort(path: "/dev/ttyUSB0")) { modem in
  // Returns once the lamp acknowledges the command, and throws if it rejects it.
  try await modem.request(StandardMessage(to: lamp, command: StandardDirectCommand.on(level: 0xFF)))
}
```

An Insteon Hub works the same way through its built-in modem:

```swift
import InsteonHubClient

let hub = Hub(endpoint: HubEndpoint(host: "192.168.1.20"), user: username, password: password)

try await Modem.withConnection(HubConnection(hub: hub)) { modem in
  try await modem.send(.getModemInfo)
}
```

The Hub's user name and password are printed on it. Keep them out of source code, for example in the keychain.

### Building messages

```swift
import InsteonProtocol

let lamp = InsteonAddress("1A.2B.3C")!

let turnOn = StandardMessage(to: lamp, command: StandardDirectCommand.on(level: 0xFF))
turnOn.hexString  // "1A2B3C0F11FF"

var userData = UserData()
userData[1] = 0x01

let getConfiguration = ExtendedMessage(
  to: lamp,
  command: ExtendedDirectCommand.getSet(),
  userData: userData
)
getConfiguration.hexString  // ends in "D1", the checksum i2CS devices require
```

Commands the typed catalogs don't cover can be sent as raw bytes with `Command(command1:command2:)`, or added by conforming your own type to `CommandConvertible`.

### From the terminal

Put the Hub's user name and password in `~/.config/insteon/env` (or `$XDG_CONFIG_HOME/insteon/env`), and make it readable only by you with `chmod 600 ~/.config/insteon/env`:

```sh
INSTEON_HUB_USERNAME=your-hub-user-name
INSTEON_HUB_PASSWORD=your-hub-password
```

Then:

```sh
swift run insteon --hub 192.168.1.20 info
swift run insteon --hub 192.168.1.20 link
swift run insteon --hub 192.168.1.20 device 1A.2B.3C on 50%
swift run insteon --help
```

With more than one Hub, keep each in `~/.config/insteon/hubs/NAME.env` and use `insteon --hub NAME info`; `insteon hubs` lists them. The command reads the credentials only from the environment or those files, never from its arguments or from a file in the current directory. It sends them only to a private IPv4 address, in `10.0.0.0/8`, `172.16.0.0/12` or `192.168.0.0/16`, given with `--hub` or `INSTEON_HUB_HOST`, and refuses a host name or any other address before sending anything. Requests go to the Hub directly, never through a proxy. `Scripts/install-insteon.sh [PREFIX]` installs it, with the Insteon device catalog it names products from, into `PREFIX/bin`, `~/.local/bin` by default. See [InsteonCLI](Packages/InsteonCLI) for every command.

## Documentation

Every public API is documented with DocC. Build the documentation in Xcode with **Product → Build Documentation**.

## Development

```sh
swift build
swift test
```

Each library lives in `Packages/<Name>`, with its sources, tests and DocC catalog, and is built from the root `Package.swift`. `Scripts/build-docs.sh` builds every library's documentation and fails on any warning.

[CONVENTIONS.md](CONVENTIONS.md) says how the docs name Insteon's products, commands and documents, and `repo-check terms` checks the forms it rules out.

CI also runs these checks, each a subcommand of `repo-check`, the Swift package in `Tools/RepoChecks`, which has their tests. `swift run --package-path Tools/RepoChecks repo-check all` runs every one of them but `allowlist-growth`, as CI does, and names the ones that failed; run one alone with `repo-check NAME`:

- `repo-check time-limits`: every async test has a `.timeLimit`, on itself or its suite.
- `repo-check concurrency`: the libraries add no unstructured task, `@unchecked Sendable`, `Task.sleep` or real clock outside a default argument; `Scripts/check-concurrency-allowlist.txt` lists the known ones, each with a reason, and only shrinks.
- `repo-check cli-thin`: the `insteon` command and every other interface leave device behavior to the libraries. An interface is any target `repo-check interface-layers` doesn't list as a library, so a new one is read by default.
- `repo-check device-neutral`: every package, app and tool, with its tests, names no real product or operating flag, apart from the catalog's package and InsteonProtocol, InsteonModem and InsteonHubClient, whose docs say which hardware they speak to; the words come from the bundled catalog, and `Scripts/check-device-neutral-allowlist.txt` lists the known ones and only shrinks.
- `repo-check device-conditionals`: no code outside the catalog's reader branches on a device's category, subcategory, product key, model number or engine, holds one as a literal, or enumerates device kinds; `Scripts/check-device-conditionals-allowlist.txt` lists the known lines and only shrinks, and `// device-neutral: RULE: REASON` excuses a line that is a sentinel or a protocol fact, each listed in `Scripts/check-device-conditionals-exemptions.txt`, which only shrinks too. InsteonProtocol numbers the categories and says which one a modem reports, so those two aren't findings there. An engine is a protocol fact in InsteonProtocol, InsteonCore, InsteonLinking, InsteonModem, InsteonHubClient and InsteonHubPro, so `engine-literal` reads only the other packages. The identities InsteonDemo and InsteonTestSupport report are invented, like a test's fixtures, so `identity-literal` doesn't read them there.
- `repo-check device-vocabulary`: no code outside the catalog's reader names what only the catalog defines: a command, action, event, reading, group type, group kind or capability as a string, a group kind or category as a member, or, in the packages `device-neutral` doesn't read, a product. The words come from the bundled catalog. The catalog's reader names no category either: what a category's devices do is the catalog's category fallback. In an interface, a catalog name that is one lowercase word, such as `open`, is left alone. There is no allow-list and no exemption comment.
- `repo-check workflows`: the workflows pin each action to a commit and each image to a digest, and give each job a time limit, apart from a job that calls a reusable workflow, which GitHub doesn't let set one; a local reusable workflow's jobs are checked like any other, and a remote one isn't read.
- `repo-check credentials`: no string in the sources interpolates a name or string literal whose words say it's a credential, such as `hub.password`, `bearerToken` or `"INSTEON_PASSWORD"`, and every interpolation closes on its line so the check can read it; `Scripts/check-credentials-allowlist.txt` lists the known ones, each with a reason, and only shrinks.
- `repo-check agent-instructions`: the instructions for agents are in `AGENTS.md` and the skills in `.agents/skills`, which any agent can read. A `CLAUDE.md` holds only the line `@AGENTS.md`, each `AGENTS.md` has one beside it, and `.claude/skills` holds only a link to each skill, whose front matter has a name and a description, one key and value to a line, with no unquoted value YAML would split at a colon.
- `repo-check terms`: names, spelling and the domain language of CONVENTIONS.md, in code, docs and comments.
- `repo-check server-layers`: the server's sources, tests and manifest don't use `InsteonCLISupport`.
- `repo-check command-layers`: the `insteon` command imports and depends on no Insteon module but InsteonCore, InsteonConfiguration and InsteonCLISupport.
- `repo-check interface-layers`: every target is an interface unless `InterfaceSources.libraries` in `Tools/RepoChecks` lists it as a library, and an interface imports no Insteon library but InsteonClient, InsteonConfiguration, InsteonCore, InsteonDemo, InsteonPluginKit, InsteonScheduling and InsteonService. A library imports no framework or module of an interface, and no source file is in a language the checks can't read, such as JavaScript, Kotlin, Rust or Go. `Scripts/check-interface-layers-allowlist.txt` lists the known imports by file, each with a reason, and only shrinks, so a new server route gets none.
- `repo-check generic-libraries`: InsteonNetworking, InsteonScheduling and InsteonPluginKit import no other Insteon module. The first two could each become a package of their own, and a plugin built on InsteonPluginKit takes in none of the service's or the server's code.
- `repo-check dependencies`: each `Package.swift` depends on no outside package but the ones `DependenciesCheck` in `Tools/RepoChecks` lists for it, and has no binary target. The root package's list is swift-crypto alone, so an app that depends on this repository resolves nothing else. A new manifest isn't listed, so it fails until review lists it or it moves to a repository of its own.
- `repo-check app-thin`: every Swift file under `Apps` but the tests imports only the libraries, another app's module and the frameworks that host an interface.
- `repo-check public-api`: the names of InsteonCore's public declarations, with their argument labels, match `Scripts/insteoncore-public-api.txt`, so adding, removing or renaming part of the API front ends build on shows in review. It reads names, not whole signatures or conformances, so a change to a type or a conformance doesn't show. After a deliberate change, run `repo-check public-api --update` and commit the list with it.

- `repo-check allowlist-growth`: on a pull request, no allow-list gains an entry compared with its base; it replaces the shell steps that did this.

CI lints the workflows with actionlint as well, which reads their syntax, expressions and the shell in their run steps.

`swift test --package-path Tools/RepoChecks` runs the checks' tests.

`bench-record`, the Swift package in `Tools/BenchRecord`, keeps the record of a hardware test, in a file outside the repository. For each device it lists the standard reads and every flag, setting and command the Insteon device catalog gives the device's identity and firmware version, and each is marked passed, differed, skipped, untestable or unsupported, with a reason for any but passed. `bench-record release` alone says a device may be unplugged: it refuses while an item or a standing observation is open or was skipped (what a device's own controls send takes a person, and may be skipped), while an open pull request waits for a run on the device's model, and until the device is unlinked. It and `unlink` read the pull requests with a signed-in `gh`. A command the catalog calls destructive or guards is off limits, and a guarded flag is only read. `bench-record unlink` and `bench-record report`, which prints the pull request's Hardware test section, refuse while an item is unmarked or when the working tree isn't the commit the run started on. So does `bench-record support`, which prints the catalog's record of what the tested firmware version supports. The marks are what the person or agent running the test says they did: those commands send nothing to a device.

`bench-record live --plan FILE` runs a test against a Hub as one command. It reads the settings of every device the plan uses, lists every step before any wait starts, switches the loads the plan names, and ends each wait as soon as the expected group command or SET press arrives. It exits with an error when a message never came. `bench-record live --help` shows the plan's form.

## License

The code in this repository is available under the MIT License. See [LICENSE](LICENSE).

Insteon is a trademark of its owner. This project is an independent implementation of the publicly documented Insteon protocol. It is not affiliated with, endorsed by or sponsored by Insteon or its owner, and the license covers only this project's code.
