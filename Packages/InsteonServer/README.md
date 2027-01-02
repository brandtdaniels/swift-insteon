# InsteonServer

An optional Swift HTTP service for one Hub or serial modem on macOS 14 or later, or Linux.
The service, HTML pages and request handling are implemented in Swift. A small, locally served
browser helper submits controls in the background and replaces the affected device card.
There are no required Insteon subscriptions or public cloud relays.

A remote client connects through a user-supplied VPN to the computer on your network that runs the service.
Only the service connects to the Hub or serial modem. The Hub doesn't need to be routed to
remote clients. The server's dependencies are declared in this directory's `Package.swift`,
outside the root libraries' and existing CLI's dependency graph.

## Ready-built packages

A release of this repository holds the server and the programs that go with it, already built, so
the computer that runs them needs no Swift:

| Package | Runs on |
| --- | --- |
| `insteon-server-linux-x86_64.tar.gz` | Linux on Intel or AMD: Ubuntu 22.04, Debian 12 or newer |
| `insteon-server-linux-arm64.tar.gz` | Linux on ARM, with the same systems |
| `insteon-server-macos-arm64.tar.gz` | macOS 15 or later on Apple silicon; 14 is unverified |

Each holds `bin/` (the `insteon` command, `insteon-server`, `insteon-notifier`,
`insteon-health-ping`, `insteon-mcp` and the device catalog), `service/` (the launchd and systemd
files) and the licenses. On Linux, install libcurl first, such as with `sudo apt install libcurl4`.
`SHA256SUMS`, published with them, checks a download.

Unpack it, then put everything in `bin/` in one directory, such as `~/.local/bin`:

```sh
tar -xzf insteon-server-linux-x86_64.tar.gz
mkdir -p ~/.local/bin
cp -R insteon-server-linux-x86_64/bin/. ~/.local/bin/
```

Put that directory on your `PATH`, which macOS doesn't do by itself:

```sh
export PATH="$HOME/.local/bin:$PATH"
```

Write `~/.config/insteon/env` as Run on a computer on your network says, then run the programs by
name:

```sh
insteon-server
insteon-server pair --name Phone --advertise-url http://insteon.local:8080
```

To keep it running, use the files in the package's `service/` directory, which expect the programs
in `~/.local/bin`. On Linux, copy `insteon-server.service` to `~/.config/systemd/user/`, then run
`systemctl --user daemon-reload`, `systemctl --user enable --now insteon-server` and
`loginctl enable-linger "$USER"`. On a Mac, copy `insteon-server.plist` to
`~/Library/LaunchAgents/`, replace `YOU` with your user name, then run
`launchctl bootstrap gui/$(id -u) ~/Library/LaunchAgents/insteon-server.plist`.

The rest of this document is written for a checkout. With a package, skip every `swift build`,
`install` and `cp` from `.build`, and run the program by its name wherever it says `swift run`. To
upgrade, stop the services first and remove the old programs before copying.

The macOS programs aren't notarized, so macOS may refuse one downloaded with a browser until you
allow it under System Settings > Privacy & Security.

`Scripts/package-server.sh NAME` builds a package from a checkout.

## Run on a computer on your network

Swift 6.3 or later is required. From the repository root:

```sh
swift run --package-path Packages/InsteonServer insteon-server --help
```

The server reads the CLI's protected `~/.config/insteon/env`, or
`$XDG_CONFIG_HOME/insteon/env`. An explicit `--env-file` can name another file. Process
environment variables take precedence. The server serves one Hub: run one server per Hub,
each with its own `--env-file` (the CLI's `hubs/NAME.env` files are written in the same form, and a Hub Pro's file holds only its `INSTEON_HUB_HOST`).
Use the Hub's local credentials, not an Insteon
account login:

```dotenv
INSTEON_HUB_HOST=192.168.4.50
INSTEON_HUB_PORT=25105
INSTEON_HUB_USERNAME=your-local-hub-user
INSTEON_HUB_PASSWORD=your-local-hub-password
INSTEON_GATEWAY_PASSWORD=replace-with-a-separate-random-password
```

Replace the example address with the Hub's address. Generate the gateway password locally:

```sh
openssl rand -hex 32
```

Put that output in `INSTEON_GATEWAY_PASSWORD`, without sharing or committing it. It must be
32 through 1024 bytes and contain no control characters. The environment file must be owned
by the user running the service and must not be writable by anyone else:

```sh
chmod 700 ~/.config/insteon
chmod 600 ~/.config/insteon/env
```

Start with the loopback listener on port 8080:

```sh
swift run --package-path Packages/InsteonServer insteon-server
```

Open `http://127.0.0.1:8080/` on that computer. Log in as `insteon` using the separate gateway
password. The listener opens at once and serves the saved device list while the Hub's ALL-Link database is read. The server then asks each listed device that has no identity yet what it is, which changes nothing on it. Use Identify on a device that didn't answer
to learn its capabilities, then Read status, On or Off. A percentage field is shown only when
the main group dims. Device names and controls come from the catalog through InsteonCore.

For remote testing, bind explicitly to the computer's VPN interface address. Replace this
example with that computer's actual VPN IPv4 address:

```sh
swift run --package-path Packages/InsteonServer insteon-server --listen 100.100.20.30
```

Connect the client to the same private VPN, then open `http://100.100.20.30:8080/`. The server
port is independent of the Hub's port. Do not advertise a route to the Hub, forward either
port through the router, or publish a public tunnel. Keep that computer awake and the
service running. A private listener doesn't itself encrypt HTTP: use the encrypted VPN
path. Wildcard addresses, host names and public listener addresses are refused.

A USB or serial modem uses the same service:

```sh
swift run --package-path Packages/InsteonServer insteon-server --serial /dev/ttyUSB0
```

On macOS, use the modem's actual `/dev/cu.*` path. Run one controlling service per modem;
don't run the CLI's `watch` or other controller processes against the same modem while the
service is active.

## The device catalog

The server reads the Insteon device catalog when it starts. It uses the copy `insteon catalog update`
saved in the per-user cache directory (`$XDG_CACHE_HOME/insteon/catalog.json`, or
`~/.cache/insteon/catalog.json`) when that copy has the same format as the bundled one, is at least
as new and keeps the bundled copy's guards. Otherwise it uses the bundled copy, and logs one warning
if a cached copy was there and was passed over. The log says which copy is in use, and a new copy
takes effect when the server restarts.

The server downloads nothing unless you turn it on with `--catalog-updates` or
`INSTEON_CATALOG_UPDATES=1`. It then asks the catalog's site, over HTTPS, at start and once a day,
and saves a newer copy that passes the same checks as `insteon catalog update`. The request carries
nothing about your Hub or network, though the site sees your public address. The server uses a
downloaded copy from its next start, which includes a restart by launchd or systemd after a crash or
a reboot. The download goes into the cache the `insteon` command reads, so a command run by the same
account uses it at once.

The cache directory comes from the server's environment, the same variables the command reads. A
server run by launchd or systemd with a different `HOME` or `XDG_CACHE_HOME` reads another cache
than the one `insteon catalog update` writes in your shell, and stays on the bundled copy.

A cached catalog has not been run against hardware: no bench run has checked a device written by
the server from a newer cached copy. A newer copy passes the same guard check as the bundled one,
and until a run checks it, treat what the server writes from a cached copy as unverified.

## Signing in

Opening the page in a browser shows a sign-in form. The user name is `insteon` and the password
is the gateway password, so Safari and password managers can save both. Signing in sets a cookie
that keeps that browser signed in for a year, across restarts of the service. Sign out on the
page makes that browser forget it, and until it signs in again the service ignores a password that
browser still sends from its own password box. Changing the gateway password ends every session; the service
keeps no list of sessions, so that is the only way to end a copied one.

The cookie opens the browser pages and the two API reads the page makes, the device list and the
event stream. Every other API route still takes its credential in the `Authorization` header. The
cookie carries no `Secure` attribute, because the service itself speaks plain HTTP, so keep it on
loopback or a private network as described below. A browser also sends it to other web servers on
the same host, whatever their port, so don't run one you don't trust there. A browser that asks
for a browser page without signing in is sent to the form; any other request is answered 401.

## Devices page

The page at `/` lists the devices under their rooms, then those with no room, then those the
service has never identified or had an answer from. Each row switches its device with On and Off,
marking the side the cached state is on. More on a row holds the level, Read status, Identify, the
name and room, and what the device is. The tabs at the top lead to the schedules page. With
scripting on, a row moves as soon as its room changes or its device first answers.

## Device names

Each device's row has a form, under More, to name it and say which room it is in. The names are the service's
own: the device list and the browser page give them to every client, nothing is sent to the
device, and no name comes from the Hub or from an Insteon account. `PUT
/api/v1/devices/1A.2B.3C/label` with `{"name":"Tree lights","room":"Living room"}` does the same;
an absent or empty field removes it. Names are kept in `gateway-names.json` beside the state file
(mode 600); a file the server can't read stops it before it listens, and is left as it is. A backup
carries each name, not the room.

## Scenes page

`/scenes` lists the scenes the service holds, by number, with the devices that respond to each, and
says when the list may be incomplete. A scene the modem controls has On and Off; one a device
controls runs only from that device. A run that the modem didn't report as reaching every device
says so, and does not change the states on the devices page. Read scenes from devices reads them
again, as `POST /api/v1/scenes/refresh` does.

## Scene page

Change devices, under a scene the modem controls on the Scenes page, lists its devices. New scene
opens an empty one on the lowest number nothing controls. Choosing a device to add or remove shows
how many link records the change writes and deletes, as `POST /api/v1/scenes/{number}/plans` does,
and writes nothing. Ticking the box applies that plan once, and the page says whether every step was
made and read back, made but not read back, or only partly made.

## Settings tab

Says whether the modem is connected and, if not, why, how many devices did not answer the last time,
the time zone schedules run in or that the schedules could not be read, and warns when the latest
changes could not be saved. It signs the browser out. It asks no hardware anything.

## Settings page

More on a device's row leads to its settings. Opening the page asks the device for them, as `GET
/api/v1/devices/{address}/settings` does, and shows each with the control its kind takes. A form
writes one setting and says whether the device reported the new value, did not report it, or
reported another, and how many other settings changed with it. A setting the catalog marks `inferred` or `conflicting` is
marked unverified and asks for a tick before it writes.

## Removal page

Remove device, under More on a device's row, shows what removing it would delete from the modem's
link records and from the device's, as `POST /api/v1/links/plans` with `remove` does. Opening the
page writes nothing. Ticking the box and pressing Remove applies that plan once. The page says
whether every record was deleted and read back, deleted but not read back, or only partly deleted.
A device in scenes is removed only after a second step that names them.

## Schedules page

`/schedules`, linked from the page, lists the schedules with their next runs, adds one (on or off,
at a clock time or around sunset or sunrise, on chosen days) and removes one. It makes the same
schedules the API does (see Schedules and timers), with a run the service was stopped for still
happening up to 15 minutes late. Its times are in the service's time zone, which the page names,
or the page says that the computer doesn't have the configured one.

## Browser controls

With browser scripting enabled, Identify, Read status, On and Off update only their device
card. Other cards, their edited values and the page's scroll position remain intact. Buttons
on the active card are disabled while a request is pending to prevent repeated submissions.
Errors and persistence warnings appear on that card. A lost response never triggers an
automatic retry, because the device may already have acted.

The helper uses the existing authenticated forms and form protection. Requests marked
`X-Insteon-Fragment: device` receive a Swift-rendered article instead of a redirect. Ordinary
forms remain available without scripting and redirect to an anchor on the affected card.
The helper is served from the authenticated `/controls.js` endpoint, with no external assets,
inline scripts or script evaluation. With live updates connected, successful controls from
other clients refresh the affected card automatically. The live status line shows connection
state. Reconnecting or returning to a backgrounded page refreshes cached information to cover
missed events. Unsaved level inputs, focus and viewport position are preserved; a background
read cannot overwrite an in-flight or newer local command response.

Live synchronization uses authenticated `GET /devices/{address}` card fragments and the cached
device list. Busy or failed cache reads are retried with backoff; stalled reads time out, and
page suspension cancels obsolete reads. Hardware commands are never retried automatically.
No extra hardware command is sent to refresh a card. Physical activity notifications don't
imply a confirmed new reading; use Read status when a fresh hardware reading is needed.

## HTTPS for remote access

For regular remote use, bind the Swift service to loopback and put your private VPN's HTTPS
proxy in front of it. On the Mac, run the service without `--listen`:

```sh
swift run --package-path Packages/InsteonServer insteon-server
```

In another terminal, configure the HTTPS proxy for that local port:

```sh
sudo tailscale serve --bg http://127.0.0.1:8080
```

Follow the HTTPS setup prompt if needed. Use the printed `https://…ts.net` address in the
browser and as the website in your password manager. Authenticate with the same service user
and password. The HTTPS address is restricted to the private VPN; the Swift service and Hub
are contacted locally. Keep that computer awake and the service running. See the
[HTTPS proxy reference](https://tailscale.com/kb/1312/serve) for installation-specific details.

A direct HTTP connection over the encrypted VPN protects traffic on that VPN path. HTTPS
also supplies a secure browser origin and an address suitable for password-manager launching.

## API

Authenticate every endpoint with the gateway password (HTTP Basic, as the website does) or, on
the API routes, with a client token (see Clients, scopes and pairing). A browser that signed in is also accepted (see Signing
in). Only the sign-in form answers with no credential. There is no public health,
discovery or device endpoint: even the health report is authenticated, because when the Hub is
away is itself information about the household. A credential may list and, with the `control`
scope, command all devices known by this service. Per-device permissions aren't implemented.

| Method | Path | Behavior |
| --- | --- | --- |
| GET | `/` | Swift-generated HTML, with cached values and explicit POST controls |
| GET, POST | `/login` | The sign-in form, and signing in with it (no credential needed) |
| POST | `/logout` | Forget this browser's session |
| GET, POST | `/schedules` | The browser's schedules page, and adding a schedule from its form |
| POST | `/schedules/{id}/delete` | Remove a schedule from its form |
| GET, POST | `/scenes` | The browser's scenes page, and reading the scenes from the devices again from its form |
| POST | `/scenes/{number}` | Turn a scene on or off from its form |
| GET, POST | `/scenes/{number}/edit` | A scene's devices, and changing them from the page's form |
| GET | `/settings` | The browser's Settings tab |
| GET, POST | `/devices/1A.2B.3C/settings` | The browser's page of one device's settings, and changing one from its form |
| GET, POST | `/devices/1A.2B.3C/remove` | What removing a device would delete, and removing it from the page's form |
| POST | `/devices/1A.2B.3C/remove/read` | Read the device's links again from the removal page |
| GET | `/api/v1/devices` | `{ "version": 1, "devices": [...], "stale": false, "cause": null }`; doesn't poll hardware. `stale` is `true`, with the `cause`, while the Hub or modem is away. The list holds every address the service knows, including each one the modem's records name; a modem that kept records from an earlier network names devices that answer nothing. Each device has `isIdentified`, whether the service holds the identity it reported. `?answered=true` lists only the devices the service has identified or had an answer from, and `?answered=false`, like no parameter, lists them all; any other value, or the parameter given twice, is `invalidQuery` (400) |
| GET | `/api/v1/health` | Readiness, modem state, ages; sends nothing to hardware (see Staying up) |
| POST | `/api/v1/devices/1A.2B.3C/commands` | Identify, read status, On or Off for a known device's main group; an `admin` Identify also takes a new address |
| PUT | `/api/v1/devices/1A.2B.3C/label` | Name a device and say its room (`admin`; see Device names) |
| GET | `/api/v1/devices/1A.2B.3C/settings` | The settings the catalog lists for a device, with the values the device reports (`control`; see Device settings) |
| PUT | `/api/v1/devices/1A.2B.3C/settings/{key}` | Change one setting and read it back (`admin`; see Device settings) |
| GET | `/api/v1/events` | Server-sent JSON events, numbered; resumes from `Last-Event-ID` (see Event ids and resuming) |
| GET | `/api/v1/openapi.json` | The OpenAPI 3.1 description of every route below, generated from the server's route table |
| GET, POST | `/api/v1/clients` | List the clients, or create one and its pairing document (`admin`) |
| DELETE | `/api/v1/clients/{id}` | Revoke a client (`admin`) |
| POST | `/api/v1/clients/{id}/pairing` | Replace a client's credential and return its pairing document (`admin`) |
| GET | `/api/v1/notification-rules` | List the notification rules (`read`; see Notifications) |
| PUT, DELETE | `/api/v1/notification-rules/{id}` | Store or remove a rule (`admin`) |
| POST | `/api/v1/notification-rules/{id}/acknowledgment` | Acknowledge a rule's current notice, which stops its reminders (`control`; see Notifications) |
| GET | `/api/v1/schedules` | List the schedules with their next runs (`read`; see Schedules and timers) |
| PUT, DELETE | `/api/v1/schedules/{id}` | Store or remove a schedule (`admin`) |
| GET | `/api/v1/timers` | List the timers that haven't fired (`read`) |
| PUT, DELETE | `/api/v1/timers/{id}` | Start, restart or cancel a timer (`admin`) |
| GET | `/api/v1/routes` | List the routes transport plugins registered (`read`; see Writing a plugin) |
| PUT, DELETE | `/api/v1/routes/{kind}` | Register or remove a transport's route (`routes` or `admin`) |
| GET | `/api/v1/backup` | A backup of the cached network, the format `insteon backup` writes (`admin`; see Backups) |
| GET | `/api/v1/scenes` | The scenes of the network from the cached ALL-Link databases (`read`; see Scenes) |
| POST | `/api/v1/scenes/{number}/commands` | Turn a scene the modem controls on or off (`control`; see Scenes) |
| POST | `/api/v1/scenes/{number}/plans` | Plan adding and removing a scene's members from the cache; writes and sends nothing (`admin`; see Scenes) |
| POST | `/api/v1/scenes/{number}/plans/{id}/apply` | Write a plan's ALL-Link records, with consent that names the plan (`admin`; see Scenes) |
| POST | `/api/v1/links/plans` | Plan adding a device to the network or removing it from the cache; writes and sends nothing (`admin`; see Linking) |
| POST | `/api/v1/links/plans/{id}/apply` | Write a link plan's ALL-Link records, with consent that names the plan (`admin`; see Linking) |
| POST | `/api/v1/scenes/refresh` | Read the ALL-Link databases from the hardware, then list the scenes (`control`; see Scenes) |
| GET | `/devices/1A.2B.3C` | Authenticated card fragment from cached state; no hardware polling |

JSON commands need `Content-Type: application/json` and `X-Insteon-Request: 1`. Example body:

```json
{"action":"on","levelPercent":50}
```

`action` is `identify`, `status`, `on` or `off`. `levelPercent` is optional, accepted only
for `on`, from 0 through 100, and only when the catalog says the device dims. Unknown fields,
invalid addresses and malformed values are refused. Request bodies are limited to 8 KiB.
Every failure of an API route is the JSON body described under Errors, without hardware diagnostics.
Ordinary browser form failures redirect to the device page with an inline message on the affected
device's card. Refreshing that page doesn't repeat the command. While the service is busy,
the website retains its last displayed device list so the message and controls remain visible.
Expired or malformed browser forms return to that page with an explanation and send no
device command. The refreshed controls use the active form key.

A successful control returns `outcome: "acknowledged"`, not a claim that status was read
back. A status request returns `outcome: "read"` with a structured `status` object containing
`group`, `kind`, `value`, `isOn` and, where applicable, `percent` or `label`. Clients need not
parse display text. Every receipt reports `persistence` independently: `notConfigured`,
`notAttempted`, `saved` or `failed`. A failed snapshot save preserves a successful HTTP response
and the known device acknowledgment or reading. Browser controls show a save warning.
A network timeout can leave the hardware outcome unknown: read status before deciding whether
to repeat a command. The server doesn't queue or automatically retry controls.
Concurrent controller operations receive 409.

The event stream reports identities, SET button presses, group commands, heartbeats, status
change notifications and explicit service command completions. A `commandCompleted` event has
`address` and a `completion` object containing `action`, optional `levelPercent`, and `result`.
The result has the same receipt shape as the command API, including `outcome`, optional
structured `status`, and independent `persistence`. An acknowledged On/Off isn't a status
readback. Failed or refused commands don't produce a completion, and no extra hardware read
is sent to generate events. These completions cover commands sent through this service.
Subscribe before issuing commands to receive them. Passive events don't imply that cached values have been refreshed. The browser
subscribes to completion and identity events and refreshes affected cards from cached state;
native clients can subscribe and request status as needed. A client that reconnects with the
id of the last event it saw is replayed what it missed, or told to refresh (see Event ids and
resuming). The browser reconnects after any closure with backoff from 0.5 to 30 seconds.

An idle stream carries a `: keepalive` comment every 15 seconds and ends cleanly after 10
minutes, so a client whose network vanished without closing the connection releases its slot;
a browser reconnects at once. At most 16 streams are open at once, and opening one more ends
the oldest. The listener accepts 32 connections, so streams never take more than half. A
connection that sends no complete request within 30 seconds, or whose write doesn't finish
within 30 seconds, is closed. Event responses end during graceful server shutdown. The HTTP
adapter buffers at most 64 pending events per response; a client that falls behind is
disconnected, and reconnects from the last id it saw.

## Clients, scopes and pairing

The gateway password is one credential for the whole household, and it can't be taken back from
one phone without changing it everywhere. A client is its own credential: a name, a scope and a
token that the service can revoke alone.

| Scope | Allows |
| --- | --- |
| `read` | List devices, read health, follow events, read the API description. |
| `control` | Everything `read` allows, and send commands to devices. |
| `routes` | Everything `read` allows, and register and remove routes. It sends no commands. A remote-access plugin's scope. |
| `admin` | Everything the others allow, and create, list, revoke and re-pair clients. |

A `routes` token can still replace any route, so it can point every later pairing document at a transport it runs: keep it as secret as an `admin` token. It sends no commands and manages no clients, which is what it narrows. The scopes are not one ladder, because `control` and `routes` don't allow each other. A server older than this scope can't read a client list that holds a `routes` client, so roll the server and the clients forward together and don't create one before then.

The gateway password acts as `admin`, so nothing that works with it changes. A client token goes
in `Authorization: Bearer <token>`, on the API routes only. The browser routes (`/`,
`/controls.js`, `/devices/{address}`) take the gateway password or a signed-in browser's cookie, not
a client token, and keep their form key protection. Each operation in the OpenAPI description lists the least scope it needs, so the route
table is the one place a scope is decided: an operation can't be added without one. A client
whose scope is too low gets `forbidden` (403, `sent` false) and nothing reaches a device. A
token that is wrong, altered or revoked gets `authenticationFailed`, the same as a wrong password.

| Method | Path | Behavior |
| --- | --- | --- |
| GET | `/api/v1/clients` | The clients: `id`, `name`, `scope` and `createdAt`. Never a token. |
| POST | `/api/v1/clients` | Body `{"name":"Phone","scope":"control"}`. Creates a client and returns `{ "version": 1, "client": {...}, "pairing": {...} }`, where `pairing.credential` is the token. |
| DELETE | `/api/v1/clients/{id}` | Revokes the client: 204. |
| POST | `/api/v1/clients/{id}/pairing` | Gives the client a fresh credential and returns the pairing document. |

All four need the `admin` scope, `X-Insteon-Request: 1`, and for the POST that creates a client,
`Content-Type: application/json`. The service keeps at most 64 clients. A name is 1 through 64
characters without control characters, and two clients may share one.

### Pairing

A pairing document is one JSON object that carries a credential and the ways to reach the
service. A QR code, a link or a file can carry it, and a client reads it the same way each time.

```json
{
  "version": 1,
  "serviceId": "3f2a0c5d9e8b4a71b6d0c2e4f8a91357",
  "name": "Network",
  "credential": "<the client's token, shown once>",
  "scope": "control",
  "api": "/api/v1",
  "routes": [
    { "kind": "lan", "url": "http://insteon.local:8080" }
  ]
}
```

A client tries `routes` in order and uses the first that answers `GET /api/v1/health` with the
credential. It skips a route `kind` it doesn't know and ignores fields it doesn't know, so a
transport or a field can be added inside version 1. `serviceId` is chosen once and stays with the
service, so a client can tell two networks apart. The `lan` route is `http://LISTEN:PORT` from
`--listen` and `--port`, or `--advertise-url` when the address a client uses differs, such as a
name the router resolves. The service never binds a public address, so a route that crosses the
internet is a `kind` that a separate transport process supplies: it registers the route with the
service, and each document issued after a registration lists it after the `lan` route (see Writing a plugin).

```sh
swift run --package-path Packages/InsteonServer insteon-server pair --name Phone --advertise-url http://insteon.local:8080
```

`pair` creates a `control` client (`--scope read|control|routes|admin` chooses another), prints the
document, and on a terminal follows it with a QR code. `--no-qr` prints the document only, and
output that isn't a terminal never has the code. Run it with the same `--state` as the server: it
writes the client file, and a running server recognizes the client at once. It needs neither the
gateway password nor a modem. A document that is too long for a QR code, which holds about 2,900
bytes, is printed without one.

### Keeping tokens safe

- A token is `<id>.<secret>`. The secret is 32 bytes from the operating system's secure random
  generator, shown once, in the creation response or the `pair` output.
- The service keeps a salted SHA-256 of the secret, never the token. The comparison reads every
  byte, whatever the first difference. A token can't be recovered from the service.
- The clients live in `<state>-clients.json` beside the state file, readable only by the current
  user: `gateway.json` has `gateway-clients.json`. The state file's own format and its promise to
  hold no credentials stay as they are. A client file that can't be read, or is in a format this
  server doesn't know, is left as it is and the server stops with `client_file_unusable`; move it
  aside to start with no clients.
- No log record, error body or message carries a token or the password. The request log records a
  route and a code, as before.

### Revoking and rotating

`DELETE /api/v1/clients/{id}` takes effect at once. The client's next request is refused with
`authenticationFailed`, and its open event streams end, so a lost phone stops receiving events
without waiting for its stream's 10-minute limit. A pairing document made for it is useless from
then on, whichever route it names.

`POST /api/v1/clients/{id}/pairing` rotates: the client keeps its id, name and scope, its old
token stops working, its open streams end, and the response is a document with the fresh token.
To replace a lost device, revoke its client and pair a new one. To change what a client may do,
revoke it and create another with the other scope: a scope never changes in place.

To rotate the gateway password itself, change `INSTEON_GATEWAY_PASSWORD` and restart the server;
clients are unaffected.

## Assistant access

`insteon-mcp` lets an assistant that speaks the Model Context Protocol, such as Claude Desktop, use
the service. The assistant starts it and talks to it on standard input and output; it asks a running
`insteon-server` over the HTTP API, holds no Hub password and listens on no port.

| Tool | Does | Needs |
| --- | --- | --- |
| `list_devices` | Names, rooms and addresses of the devices somebody named or the service has heard from, from the cache. | `read` |
| `get_state` | Asks one device for its state. | `control` |
| `turn_on`, `turn_off` | Switches one device, with an optional `level` in percent for `turn_on`. | `control` |

A device is given by its name, by its room and name, or by its address. A name two devices share
switches neither. A command is sent once. The one exception is a refusal that sets off a repair, which writes link records (see [Lost links](#lost-links)). When no answer says whether it arrived, the tool says so
and asks the assistant to read the state before anything else.

Build it, and give it a client of its own, which can be revoked without touching any other:

```sh
swift build -c release --package-path Packages/InsteonServer --product insteon-mcp
mkdir -p ~/.local/bin
cp Packages/InsteonServer/.build/release/insteon-mcp ~/.local/bin/
(umask 077; swift run -c release --package-path Packages/InsteonServer insteon-server pair \
  --name Assistant --scope control --no-qr | jq -r .credential > ~/.config/insteon/mcp.token)
```

The last line needs `jq`. Give `pair` the same `--state` as the server, if the server has one, and
check that the token file is not empty.

For Claude Desktop, add this to `claude_desktop_config.json` (Settings, Developer, Edit Config), with
your own user name in the paths, and restart the app:

```json
{
  "mcpServers": {
    "insteon": {
      "command": "/Users/YOU/.local/bin/insteon-mcp",
      "args": ["--token-file", "/Users/YOU/.config/insteon/mcp.token"]
    }
  }
}
```

`--service URL` names a server on another computer. A token sent over plain HTTP is readable on the
way, so keep such a path private (see HTTPS for remote access). A `control` client can switch any
device, and the assistant decides which to switch, so leave its
confirmation of tool calls turned on. What the tools return, names and rooms among it, goes to
whoever runs the assistant's model.

This is for an assistant on the same computer. An assistant on a phone can't start a program on your
computer: it needs an MCP server it reaches over the internet, with its own sign-in, which this is
not. No assistant application has been run against it: its tests speak the protocol to the real
server over a scripted modem.

## Event ids and resuming

Each frame of `/api/v1/events` is one event with an SSE `id:` and a JSON `data:` line:

```
id: 9f3a0c41d27e5b86-42
data: {"version":1,"runId":"9f3a0c41d27e5b86","sequence":42,"kind":"commandCompleted", ...}
```

- A **run** is one start of the service, named by `runId`, an opaque token of letters and digits
  that is different at every start. Its events are numbered `sequence` 1, 2, 3 and so on, shared by
  every client: all clients see the same number for the same event. Numbers restart with a new run.
- The `id:` is `<runId>-<sequence>`: the run and the number together, because a number means
  something only with its run. Treat it as opaque and send it back unchanged.
- Every kind of event is numbered: `commandCompleted`, `identified`, `setButtonPressed`,
  `groupCommand`, `heartbeat`, `statusChanged`, `labelChanged`, `notification`, `modemUnavailable` and
  `reconnected`. `labelChanged` says a person changed a device's name or room: the device is
  `address`, and a client reads the list of devices again.
- A comment line (`: connected`, `: keepalive`) is not an event and has no id. A new stream with no
  id sent first writes a bare `id:` with the run's current position and no data, so a browser that
  sees no event before it reconnects can still resume.
- The server keeps the newest **256** events in memory, with no age limit. Nothing is written to
  disk, and a restart forgets them.

A client resumes by sending the last id it saw as the `Last-Event-ID` header, which a browser's
`EventSource` does by itself when it reconnects, or as the `lastEventId` query parameter for a
client that can't set headers (the header wins). The stream starts according to the client's id:

| Client's id | The stream starts with |
| --- | --- |
| In this run, and everything after it is still kept | The events after it, in order, then live events. No gap. |
| In this run, but newer events were dropped (`tooOld`), or numbered past the newest (`ahead`) | A `gap` event, then live events. |
| From another run, or not an id the server made (`otherRun`) | A `gap` event, then live events. |
| None | A bare `id:` with the current position, the modem's state if it is away, then live events. |

A `gap` event tells the client it missed events the server can't replay, so it refreshes
everything it shows (the device list and each card) and continues from the events that follow:

```
id: 9f3a0c41d27e5b86-42
data: {"version":1,"kind":"gap","reason":"tooOld","runId":"9f3a0c41d27e5b86","sequence":42}
```

`reason` is `otherRun`, `tooOld` or `ahead`; `runId` and `sequence` are the run's current
position, and the `id:` is the same position. A gap is an ordinary frame, not a named SSE event, so
`EventSource.onmessage` receives it; branch on `kind`. After a gap, an away modem is announced with a
`modemUnavailable` event at the current number.

Resuming doesn't repeat a command and doesn't read hardware. The 10 minute lifetime of a stream
and a client that falls more than 64 events behind both end the stream cleanly; the client
reconnects with its last id and, while the missed events are still kept, resumes without a refresh.
The browser helper refreshes its cards on a gap and on its first connection, not on a resume. A
reconnect after a server restart is a gap, and so replaces the browser's form keys.

## Notifications

The service evaluates notification rules against what devices report, and publishes a `notification`
event on `/api/v1/events` each time one fires. It sends nothing itself: a separate process, a notifier,
follows the stream and delivers the notification by push, email or webhook. The service never holds a
push credential or opens a connection out of the house.

### Rules

| Method | Path | Behavior |
| --- | --- | --- |
| GET | `/api/v1/notification-rules` | `{ "version": 1, "rules": [...] }`, in the order they were added (`read`) |
| PUT | `/api/v1/notification-rules/{id}` | Adds the rule, or replaces the rule with that identifier (`admin`) |
| DELETE | `/api/v1/notification-rules/{id}` | Removes the rule, which stops firing at once (`admin`) |
| POST | `/api/v1/notification-rules/{id}/acknowledgment` | Acknowledges the rule's notice of the outage under way, which stops its reminders (`control`) |

A write needs `Content-Type: application/json` and `X-Insteon-Request: 1`. The identifier is in the path:
letters, digits, `-`, `_` and `.`, at most 64 characters. The body is the rule without it, and unknown
fields are refused:

```json
{
  "name": "Basement leak",
  "trigger": { "kind": "event", "event": "wet", "device": "1A.2B.3C" },
  "cooldownSeconds": 300,
  "enabled": true,
  "includeDetail": false
}
```

- `name`: 1 through 64 characters, without control characters.
- `trigger`: `{ "kind": "event", "event": "wet", "device": "1A.2B.3C" }` fires when the device reports an
  event its product's catalog profile names, in lower camel case. When the catalog has a profile for the
  device, the event must be one it names. `{ "kind": "groupCommand", "command1": 19, "group": 5,
  "device": "1A.2B.3C" }` fires when the device sends that command to that group (1 through 255), for a
  product whose profile names no event for it. A heartbeat is not a group command here.
  `{ "kind": "silence", "device": "1A.2B.3C" }` fires once when a device whose product sends a heartbeat
  has not been heard from (any message counts) for three of its product's heartbeat intervals. The device
  catalog gives the interval. It fires again only after the device is heard from and goes silent anew. The server checks
  every five minutes while the modem is connected, and counts from when the rule was added. Time the modem was
  away or the server was stopped is not counted against a device, so an outage does not make every sensor look
  silent, and a Hub or a server that restarts often still lets a dead sensor be reported. A rule for a device whose heartbeat timing the catalog doesn't give, because it has no profile for it, the
  profile leaves it out or the device isn't identified, is refused as `silenceNotWatchable`. A stored rule for
  such a device stays until it is removed, never fires, and is listed with `"unwatched": true`. Any stored rule
  can be renamed or turned off with its trigger unchanged.
  `{ "kind": "modemUnavailable", "forSeconds": 900 }` fires once when the modem (the Hub) has been unavailable
  for that long, 300 through 86400 seconds, so a reconnect that takes less is no notice. It has no device, so its
  notification carries no address. The server checks every five minutes, so it can come up to five minutes late,
  and an outage that starts the run counts from the start, because the server cannot say when it began. It fires
  again only in a later outage, and after the rule's cooldown.
- `repeatSeconds`: only for a `modemUnavailable` trigger, 0 (the default) or 300 through 86400. With it, the rule
  reminds every `repeatSeconds` while the outage lasts, until someone acknowledges it or the modem is back, so a
  notice that was missed or slept through comes again. Each reminder is a `notification` event with `reminder` 1,
  2 and so on. A value on any other trigger is refused as `invalidNotificationRule`. The cooldown spaces the
  notices of separate outages; reminders within one outage follow `repeatSeconds` alone. A repeating rule whose
  notice of a new outage falls in its cooldown gives it when the cooldown ends, if the outage still lasts. Since
  the service checks every five minutes, a reminder can come up to five minutes late or 30 seconds early.
- `cooldownSeconds`: 0 (the default) through 604800. After a rule fires it stays quiet for this long.
- `enabled`: `true` by default. A disabled rule never fires.
- `includeDetail`: `false` by default (see Content-free by default).

The device must be one the service knows, and the service keeps at most 64 rules. Rules take effect on the
next device report, with no restart. Replacing a rule with one that has the same trigger, such as renaming
it, keeps its cooldown running; a different trigger starts afresh. Removing or disabling a rule stops it
at once.

Rules are kept in `<state file name>-notification-rules.json` beside the state file (for the default
state file, `gateway-notification-rules.json`), readable only by the current user and replaced atomically
on each change. A change is saved before it applies, so a failed save changes nothing and answers
`notificationRulesNotSaved`. A file the server can't read, or that is in a newer format, is left as it is
and the server refuses to start; move it aside to start with no rules.

What the rules remember is kept in `<state file name>-notification-state.json` beside it, readable only by the
current user and replaced atomically: the outage under way with its notices and acknowledgments, each rule's
cooldown, which silences were already reported and when each watched device was last heard from. So a restart
repeats no notice. It is written when one of these changes a notice and at each five-minute check, so a server
that is killed can lose up to five minutes of what it heard. Because it is rebuilt as the server runs, a file
that can't be read doesn't stop the server: it is renamed to end in `.unreadable-` and a random id, the log
says so, and the memory starts over, so a notice already sent may be sent again. A save that fails is logged.

A notice is remembered as sent when the server publishes it, and events are kept only in memory, so a notice no
notifier received before the server stopped isn't sent again. A silent sensor is reported again only after it
is heard from and goes silent anew.

Five error codes are added: `invalidNotificationRule` (400), `silenceNotWatchable` (422),
`unknownNotificationRule` (404), `notificationRuleLimitReached` (409) and `notificationRulesNotSaved` (500). A rule for a device the service
doesn't know is `unknownDevice`. See Errors.

### Acknowledging a notice

`POST /api/v1/notification-rules/{id}/acknowledgment` (`control`, with `X-Insteon-Request: 1` and no body) stops
the reminders of a rule that repeats, until the next outage. It answers `{"version":1,"acknowledged":true}` when the
rule had notified of the outage under way, and `false` when there is nothing to acknowledge (the modem is
connected, or the rule hasn't notified yet), which changes nothing: the notice still goes out when it is due.
A client that answers one notice may add `?noticedAt=` with that event's `firedAt`: a notice from before the outage
under way then acknowledges nothing, and a value that isn't a time is `invalidQuery`.
Acknowledging again is harmless, and a rule the service doesn't have is `unknownNotificationRule`. The
acknowledgment holds across a server restart during the outage, if it could be saved; the log says when it
couldn't. An outage that ends and begins again while the server is stopped can't be told apart from one that
lasted: an acknowledged one stays acknowledged, and a rule that notified once says nothing more. The time the
server was stopped doesn't count toward an outage's length.

```sh
curl -s -X POST -H "Authorization: Bearer $(cat phone.token)" -H 'X-Insteon-Request: 1' \
  http://127.0.0.1:8080/api/v1/notification-rules/hub-down/acknowledgment
```

A reminder sent by `insteon-notifier` says which reminder it is and that acknowledging stops it; with
`--include-detail` it also names this route for the rule, since the rule's identifier is detail. Reaching the
route from a phone takes the same private VPN as any other client, unless the notifier's ntfy push carries
an Acknowledge button (below). The tests drive the reminders and the
acknowledgment with an injected clock and a scripted Hub. One run (December 2026, main at 25aa5f4) checked
them with a real Hub 2 whose connection to the server was cut: with `forSeconds` and `repeatSeconds` at 300 the
notice came 8 minutes 37 seconds into the outage and the reminders 5 minutes apart. After the acknowledgment
nothing more came in the 13 minutes the outage went on. A later run that month unplugged the Hub 2: the push
and the email arrived, and a tap on an iPhone acknowledged the outage. No run with real hardware has restarted
the server since it began keeping what the rules remember.

### The event

```
id: 9f3a0c41d27e5b86-43
data: {"version":1,"runId":"9f3a0c41d27e5b86","sequence":43,"kind":"notification","ruleId":"basement-leak","ruleName":"Basement leak","address":"1A.2B.3C","firedAt":"2027-01-15T08:00:00Z"}
```

A `notification` is numbered and kept like every other event, so `Last-Event-ID` resumes it, and a client
that fell behind the newest 256 events gets a `gap` instead of missing one silently. The browser page
ignores it.

#### Content-free by default

A notification carries the rule's identifier and name, the device's address and the time, and nothing
else. A rule with `includeDetail: true` adds `name`, the event that fired it, such as `wet`. A reminder of a rule that
repeats adds `reminder`, 1 for the first reminder and so on; a first notice has none. A notifier
that sends a message out of the house puts no more in it than the rule's name and the time unless the
person turned detail on.

### Writing a notifier

A notifier is an ordinary client of the stream (Writing a plugin says how to write one):

1. Create a `read` client (`POST /api/v1/clients`) and give the notifier its token.
2. Follow `GET /api/v1/events` with `Authorization: Bearer <token>`, and act only on frames whose `kind`
   is `notification`. Ignore every other kind, and any field or kind it doesn't know.
3. Deliver once. Record the id of the last notification delivered, and send it as `Last-Event-ID` when
   reconnecting. The server replays what was missed, so the notifier delivers a notification only when its
   id is newer than the one it recorded in the same `runId`.
4. A `gap`, or an id from another run, means notifications may have been missed. Keep the recorded id as
   the run's new position and decide whether to tell the person. Delivery that fails is the notifier's to
   retry; the service is not waiting for it.

### When the service itself is down

A notification comes from the service, so it can't say that the service stopped, that the computer it
runs on lost power or its network, or that the Hub stayed away while nothing was left to send it.
`insteon-health-ping` is a dead man's switch for those cases. It reads `GET /api/v1/health` at once
and then every interval, and pings an outside check-in monitor only when the service is `ready`, its
modem is connected and, for a Hub, `lastPollAgeSeconds` is at most 120. The monitor alerts you when the pings stop. Anything else sends nothing: a service
that is `starting` or `degraded`, a modem that is away, a service that doesn't answer. It never retries a
ping between checks, never follows a redirect (the check-in address goes nowhere else), and it stops
with status 1 when the service refuses its token.

Any monitor that alerts when a check-in address goes quiet works, and none is required: a free
Healthchecks project, or an Uptime Kuma push monitor you host yourself on another computer or network.
Host it anywhere but the computer it watches. Set the monitor's period to the interval and its grace to
cover a Hub restart, such as two intervals, since a short Hub outage withholds a ping too.

```sh
curl -s -u "insteon:$INSTEON_GATEWAY_PASSWORD" -H 'X-Insteon-Request: 1' -H 'Content-Type: application/json' \
  -d '{"name":"Health ping","scope":"read"}' http://127.0.0.1:8080/api/v1/clients | jq -r .pairing.credential > health-ping.token
INSTEON_PLUGIN_TOKEN=$(cat health-ping.token) INSTEON_HEALTH_PING_URL=https://monitor.example/ping/your-check \
  swift run --package-path Packages/InsteonServer insteon-health-ping --interval 300
```

- `INSTEON_PLUGIN_TOKEN`: a `read` client's token.
- `INSTEON_HEALTH_PING_URL`: the monitor's check-in address, `https` only. Anyone who has it can ping in
  your place, so keep it in the protected environment file your service manager reads (for example
  systemd's `EnvironmentFile=`), never in the repository or on the command line.
- `--interval`: 60 through 86400 seconds, 300 by default.

The ping is an empty `GET` and carries nothing about the network: no device, rule or Hub detail.
The log (standard error) says each check's result and never includes the token or the address.
The tests run the health ping against the real server's health route with a scripted Hub. One run (December
2026) used `https://ntfy.sh` as the monitor and got its alert after the server was stopped. Check yours the
same way: see your monitor record a ping, then stop the service and wait for the alert.

#### ntfy as the monitor

A scheduled ntfy message needs no account: each ping replaces the message waiting under one sequence ID
(`sid`), so it is delivered only when the pings stop.

```dotenv
INSTEON_HEALTH_PING_URL=https://ntfy.sh/YOUR_TOPIC/publish?sid=insteon-health&delay=35m&title=Insteon+health+ping+stopped
```

Quote the value if a shell reads the file. Use `--interval 900` with that delay: each ping counts against
ntfy.sh's daily message limit (250 a day per address in December 2026), which your alerts share. ntfy.sh
holds the message, so this doesn't cover an outage of ntfy.sh itself. Before you stop the health ping for
good, cancel the waiting message with `curl -X DELETE https://ntfy.sh/YOUR_TOPIC/insteon-health`.

### Getting notifications on your phone

`insteon-notifier` follows the stream and delivers each notification to every
channel you configure. Both channels are free and neither needs an account with this project:

- **ntfy** publishes to a topic that the ntfy app on your phone subscribes to. The public server
  `https://ntfy.sh` needs no account; there the topic's name is the only thing that keeps others from
  reading it, so make it long and random (`openssl rand -hex 16`). A server you host yourself, or a
  reserved topic, can take an access token.
- **Email** goes through a mail server you have an account on, such as your provider's SMTP submission
  server with an app password. It is sent with `curl`, which macOS and most Linux systems include. TLS is
  required: `smtps://host:465`, or `smtp://host:587` with STARTTLS.

Configure both if you can. A push can be delayed or dropped by the phone's operating system, and an email
by a spam filter; two paths that fail differently make a missed alert less likely. Each channel keeps its
own place in the stream (`ntfy.json`, `email.json` in `--state-directory`), so a channel that is down
catches up when it is back, and the other doesn't wait for it.

```dotenv
INSTEON_PLUGIN_TOKEN=a-read-clients-token
INSTEON_NTFY_TOPIC=a-long-random-topic-name
# INSTEON_NTFY_SERVER=https://ntfy.sh
# INSTEON_NTFY_TOKEN=an-access-token
# INSTEON_NTFY_PRIORITY=4
# INSTEON_NTFY_REPLY_TOPIC=a-second-long-random-topic-name
# INSTEON_ACK_TOKEN=a-control-clients-token
INSTEON_MAIL_SERVER=smtps://smtp.example.org:465
INSTEON_MAIL_USERNAME=you@example.org
INSTEON_MAIL_PASSWORD=an-app-password
INSTEON_MAIL_FROM=you@example.org
INSTEON_MAIL_TO=you@example.org
# INSTEON_CURL=/usr/bin/curl
```

With `INSTEON_NTFY_REPLY_TOPIC` and `INSTEON_ACK_TOKEN` set, a push for a rule that repeats until
acknowledged carries an **Acknowledge** button. Tapping it publishes `ack <rule id> <notice time>` to the reply
topic; the notifier follows that topic and acknowledges the rule with the control token, which never leaves its
computer. So a phone needs no route to the service. The button itself shows nothing when tapped, so the
notifier then pushes what came of it. The button carries the reply topic's address, so whoever
can read your alert topic can also stop an outage's reminders, and can do nothing else: the notifier acts on
no other message. It also carries the rule's identifier through ntfy, with or without `--include-detail`, so
choose identifiers you don't mind ntfy seeing. A tap that arrives more than 10 minutes late is ignored, and a
push says so. A tap on a button from an earlier outage acknowledges nothing, except on a button an earlier version sent, which names no time. A tap while the notifier is down can
be lost, and the next reminder carries the button again.

Make the control client for this alone
(`insteon-server pair --name "Alert button" --scope control --no-qr`; the token is the `credential` field of the
document). The phone publishes without a credential, so on an ntfy server that needs a token the reply topic must
also accept anonymous writes. At startup the notifier asks the service whether it takes the token, and ntfy
whether the reply topic can be read; if either says no, it logs that and pushes a warning, and goes on delivering
alerts. It can't check that anonymous writes are accepted. One run (December 2026) acknowledged a real outage from
an iPhone on `https://ntfy.sh`.

Keep these in a protected environment file that only your service manager reads (for example systemd's
`EnvironmentFile=`, mode 600), never in the repository or on a command line. Then:

```sh
swift run --package-path Packages/InsteonServer insteon-notifier --state-directory ~/.local/state/insteon-notifier
```

A channel is on when its first variable (`INSTEON_NTFY_TOPIC`, `INSTEON_MAIL_SERVER`) is set, and the
notifier refuses to start with none, or with a value a channel can't use, naming the variable and never
its value. A message carries the rule's name as its title and the time it fired, in the time zone of the
computer the notifier runs on, with its offset from UTC; `--include-detail` adds the device and the
event. No request follows a redirect, so an answer can't send a token on to another address: set the
final address of the service, of your ntfy server and of the check-in monitor. The mail password goes to
`curl` on its standard input, never on its command line, and `curl` ignores your `.curlrc`, so name a
private mail server's certificate authority in `CURL_CA_BUNDLE`; the message goes in a temporary file
readable only by you, removed after the send. A failed delivery is retried with backoff, and the log says why it failed. A refusal retrying can't fix (an ntfy 4xx other than 408
and 429, such as a refused token or a message too large, or `curl` unable to start or to log in) is
logged as undeliverable and skipped, so one refusal never holds back a later alert on that channel. Watch
the log for those lines: they mean a setting is wrong.

The tests check each request and message against fakes, and the mail settings were checked by hand with
`curl` against a local mail server that required STARTTLS and a password. One run
(December 2026) published a notice and two reminders to a topic on `https://ntfy.sh`, and the ntfy app on an
iPhone listed all three. Another delivered an outage notice through Gmail with an app password. Check your
own setup the same way: add a rule, make it fire, and look for it on each channel.

### Versioning

Everything here is additive inside `/api/v1`: four routes, four error codes and one event kind, with
optional fields on rules (`repeatSeconds`) and events (`reminder`). A rules file written before `repeatSeconds`
reads the same. A client that doesn't know `notification` ignores it, as the browser
page does. Changing a field's meaning, the content-free default or the event id needs `/api/v2`.

## Schedules and timers

The service runs schedules and timers itself, with no cloud, so a network keeps its routines when the internet is
down and after a Hub is replaced. A schedule sends a device command at a time on chosen days; a timer sends one
after a delay. An action is one of the service's own commands, turn a device's main group on (at a percentage for
a device that dims) or off, sent the way a client's command is. Reading needs the `read` scope and changing needs `admin`.

| Method and path | What it does |
| --- | --- |
| `GET /api/v1/schedules` | `{ "version": 1, "schedules": [...] }`, each with `nextRun` (`read`) |
| `PUT /api/v1/schedules/{id}` | Adds the schedule, or replaces the one with that identifier (`admin`) |
| `DELETE /api/v1/schedules/{id}` | Removes it, which stops at once (`admin`) |
| `GET /api/v1/timers` | `{ "version": 1, "timers": [...] }`, each with `dueAt` and `remainingSeconds` (`read`) |
| `PUT /api/v1/timers/{id}` | Starts the timer, or restarts the one with that identifier (`admin`) |
| `DELETE /api/v1/timers/{id}` | Cancels it (`admin`) |

```sh
curl -X PUT http://127.0.0.1:8080/api/v1/schedules/porch -u insteon:"$INSTEON_GATEWAY_PASSWORD" \
  -H 'X-Insteon-Request: 1' -H 'Content-Type: application/json' \
  -d '{"name":"Porch light","when":{"time":{"kind":"sunset","offsetSeconds":-900},"weekdays":["monday","tuesday"]},"action":{"device":"1A.2B.3C","action":"on","levelPercent":80}}'
```

`when.time` is `{"kind":"clock","hour":18,"minute":30}`, or `{"kind":"sunrise"}` or `{"kind":"sunset"}` with an
`offsetSeconds` of at most 12 hours either way. `weekdays` defaults to every day. A schedule is checked when it is stored:
the device is known and offers the action (on and off, and a percentage only for a device that dims), a sun time needs
a location, and a clock time needs a time zone the host has. The service keeps at most 64 schedules and 64 timers.

### Time zone and location

`--time-zone NAME` (an IANA name such as `America/Los_Angeles`) and `--latitude` and `--longitude` say where the network's devices are.
The server remembers what it was started with in the schedules file, so a later start without them keeps them, and a
start with a new time zone recomputes every schedule from its wall-clock time. Without a time zone the computer's is used.
Without a location, sunrise and sunset schedules are refused with `locationNotConfigured`. A time zone the host's
time zone database doesn't have is not guessed at: clock times are refused with `timeZoneUnavailable`, and
`GET /api/v1/health` lists it under `notes`.

### Daylight saving time

A clock time is wall-clock time in the network's time zone, converted each day with the host's time zone database, so a
schedule follows daylight saving changes with no edit:

- A time that doesn't exist on the night the clocks spring forward (02:30 when 02:00 becomes 03:00) runs once, when the
  skipped span ends (03:00). In a zone with a half-hour change it runs when that half hour ends.
- A time that happens twice on the night the clocks fall back (01:30) runs once, at its first occurrence.
- Sunrise and sunset are worked out in UTC for the date and shown in local time, so they need no special case.
- A timer counts elapsed time, so a change of the clock neither lengthens nor shortens it.

### Missed runs

A run happens when the service handles it less than a minute after its time. If the service was stopped across a run
time, or the clock was set past it, the run is skipped and reported as `missed`; it isn't replayed. A schedule with
`"catchUp": true` still runs when it is less than 15 minutes late. A run is never retried: when the Hub or modem is away
the run is reported `unavailable`, and the next day's run is unaffected. An edit takes effect at once and keeps nothing of the
old schedule's last run.

### Timers across a restart

A timer is stored with the time it has left. A restart picks up what a graceful stop saved, so a timer set for 5 minutes
that ran for 2 fires 3 minutes after the restart. A server that stopped without saving restarts a timer with the time it
had when it was last stored.

### The event

Each run publishes a numbered `schedule` event on `/api/v1/events` with `scheduleId`, `name`, `source` (`schedule` or
`timer`), the device as `address`, `outcome`, `firedAt` and `nextRun` (null for a timer). `outcome` is `acknowledged`,
`missed`, `unavailable` (`cause` says why), `refused` (`reason` is the error code the same command would answer with) or
`unknown` (the command may have reached the device). The browser page ignores the event.

### What a Hub's own clock does and doesn't do

The service never writes a clock, a schedule or a time zone to a Hub, a modem or a device, and an Insteon device keeps no
schedule of its own that the service sets. A Hub Pro reports its local time in its settings; the service reads it when it
connects and adds a `hubClockDrift` health note when it differs from the service's by more than a minute. The Hub's clock
doesn't run the service's schedules, and a Hub's own schedules, which depended on the vendor's cloud for its clock and
daylight saving changes, are neither read nor changed.

### Versioning

Everything here is additive inside `/api/v1`: four routes, nine error codes, one event kind, a `notes` field on health,
and the options above. A client that doesn't know `schedule` ignores it.

## Writing a plugin

Remote access and notification delivery aren't features of the service. Each is a separate process that
speaks the HTTP contract, so any transport works with any front end and a plugin can be written in any
language. A plugin can't crash or stall the service, because it shares nothing with it but the contract.
The service never binds a public address and holds no push credential: a transport carries bytes to the
service's loopback port, and a notifier turns events into deliveries.

The plugins in this package use the same routes and the same credentials a plugin in another language
would. The service ships no transport: [insteon-remote](https://github.com/brandtdaniels/insteon-remote)
is one, in a repository of its own.

| Target | What it is |
| --- | --- |
| [`InsteonPluginKit`](../InsteonPluginKit) | The HTTP client, route registration, event stream reader, `Notifier`, `Deliverer`, the ntfy and email deliverers and `HealthPing` the plugins share. Foundation only, and a library of the root package. |
| `insteon-notifier` | Follows the event stream and delivers each notification to every configured channel: an ntfy push, an email, or both (see Getting notifications on your phone). |
| `insteon-health-ping` | Pings an outside check-in monitor while the service is ready and connected to its modem (see When the service itself is down). |

None of them depends on the service's own targets, and the service and the `insteon` command don't depend
on them. `InsteonPluginKit` is a product of the root package, so a Swift plugin in a repository of its own
can depend on it by the repository's URL. The others are in the server's package, which SwiftPM can't reach
by URL.

### Writing a transport

A transport accepts connections from where the client is, carries them to the service, and tells the
service how a client reaches it. The service lists that in the pairing documents it issues.

1. Create a `routes` client for the transport (`POST /api/v1/clients`, or `insteon-server pair --scope routes`).
   Registering a route changes what every later pairing document says, so it needs `routes` or `admin`. A
   `control` client can't do it, because it could point every client at a route it runs. A `routes` client
   sends no commands and manages no clients.
2. Carry each connection to the service's loopback port. Forward bytes, don't read HTTP: then
   authentication and scopes, `Idempotency-Key` replay, and event streams that stay open and resume with
   `Last-Event-ID` behave exactly as on the LAN, and a connection that drops resumes with the last id.
3. Register the route with `PUT /api/v1/routes/{kind}` and the body `{"ticket":"..."}`. Remove it with
   `DELETE /api/v1/routes/{kind}` when the transport stops. A transport that dies without removing its route
   leaves a hint a client will skip; registering the same kind again replaces the ticket in place.

| Method | Path | Behavior |
| --- | --- | --- |
| GET | `/api/v1/routes` | `{ "version": 1, "routes": [ { "kind": "...", "ticket": "..." } ] }`, in the order they were registered (`read`) |
| PUT | `/api/v1/routes/{kind}` | Registers the route, or replaces the ticket of the route with that kind and keeps its place (`routes` or `admin`) |
| DELETE | `/api/v1/routes/{kind}` | Removes the route (`routes` or `admin`) |

A write needs `Content-Type: application/json` and `X-Insteon-Request: 1`. The `kind` is the transport's
identifier: 1 through 32 lowercase letters, digits and `-`, starting with a letter, and not `lan`, which is
the service's own. The service keeps at most 8 routes, in `<state file name>-routes.json` beside the state
file, readable only by the current user and replaced atomically on each change, so a registration survives a
restart. A file the server can't read, or that is in a newer format, is left as it is and the server refuses
to start with `routes_file_unusable`; move it aside to start with none.

**A ticket is an opaque locator.** It is 1 through 1024 printable ASCII characters without spaces, and only
the transport that registered it reads it: an address, a node identifier, a capability URL. The service
never interprets it. A ticket is not a secret and not a credential. A client still needs its own token
whatever route it takes, and any `read` client can list the tickets. Keep anything that grants access out
of a ticket.

Every pairing document the service issues after a registration lists the registered routes after the `lan`
route, in registration order, and so does `insteon-server pair`, which reads the same file. A document
issued earlier is unchanged and keeps working: routes are hints a client tries in order, so a client
that holds an older document reaches the service by the routes it has, and learns of a new transport when
it pairs again. A client skips a kind it doesn't know.

### Writing a notifier

A notifier is a client with a `read` token that follows `GET /api/v1/events`. The steps are under
Notifications, Writing a notifier. In short:

- Act only on `notification` frames and ignore every other kind.
- Record the id of the last event you handled and send it as `Last-Event-ID` when you reconnect, so a
  restart delivers nothing twice. `Notifier` in `InsteonPluginKit` records it after the delivery, so a crash between
  the two repeats at most that one notification.
- On a `gap` (or an id from another run), notifications may have been missed and can't be replayed.
  Re-list the rules with `GET /api/v1/notification-rules`, tell the person if you choose to, and continue
  from the id of the `gap` frame.
- Retry a failing delivery with backoff. The service never waits for a notifier.
- Put no more in a message than the rule's name and the time unless the person opted into detail.

`InsteonPluginKit`'s `Notifier` does this. It takes a `Deliverer`
(`deliver(_ payload: DeliveryPayload) async throws`), a state store and a clock, so its backoff is tested
without waiting. `insteon-notifier` is built on it (see Getting notifications on your phone).

### Plugin versioning

Everything in this section is additive inside `/api/v1`: three routes, four error codes, and no change to an
existing response. A client or plugin written against an earlier `/api/v1` keeps working. Specifically:

- A pairing document gains only entries in `routes` and stays version 1. A client ignores a route kind it
  doesn't know and a field it doesn't know.
- A new transport is a new `kind`. It needs no change to the service, to the clients that don't know it, or
  to the other transports.
- A transport or notifier reads the contract from `/api/v1/openapi.json`, which lists these routes, their
  scopes and their error codes, generated from the same table that serves them.
- The routes file and the notifier's state file are versioned (`"version": 1`). A file in a newer format is
  left as it is rather than rewritten.
- Changing the meaning of a ticket, the registration order, or the `lan` route being first needs `/api/v2`.

## Backups

`GET /api/v1/backup` (`admin`) answers with the same document format `insteon backup` writes, as JSON with a `checksum`: the modem's address and ALL-Link database, each device's ALL-Link database, name and identity, the notification rules, the routes and the schedules (each without the time it runs next). Timers are left out, because a timer is a countdown and not configuration. It answers from the cache and sends nothing to the Hub or modem, so a device the service holds no ALL-Link database copy for is listed with the reason `notCached`; run `insteon backup` for a backup that reads each device. The document holds no gateway password, client token or Hub address. A rules, routes, schedules or names file that can't be read fails the request with `notificationRulesNotSaved`, `routeRegistrationsNotSaved`, `schedulesNotSaved` or `deviceNamesNotSaved`, rather than leaving it out.

```sh
curl -s -H "Authorization: Bearer $(cat admin.token)" $BASE/api/v1/backup > network.json
insteon backup --check network.json
```

## Scenes

`GET /api/v1/scenes` (`read`) lists the scenes of the network: each group from 1 through 254 that the modem controls (`writable`) and each that a device controls (read only, because the modem can't run or change it), with the devices that respond to it and the three link data bytes each holds. Group 0, the modem's group a Hub links devices in, and group 255 are not scenes and are not listed, and neither is a group a device controls that only the modem answers, such as its report to a Hub; a record of either with no other half is in `looseHalfLinks`. It answers from the ALL-Link databases the service has cached and sends nothing to the Hub or modem. `whole` is false, and the reason is listed, while a device's database is not held (`unreadable`, each entry an `address` and the `reason` it is not held), a record names a device with no database (`unlisted`), the modem's database is not held (`modemUnread`) or a record has no other half (`halfLinks` of a scene, `looseHalfLinks`). A listing that is not whole is never shown as complete.

Each member also carries what its three data bytes mean, as the Insteon device catalog gives them for the identity the service has recorded for that device: `bytes` lists each byte's `name`, `label`, `value`, the `valueName` where the catalog names the value, and `verification`, how sure the catalog is (`observed`, `documented`, `inferred` or `conflicting`). A member the catalog doesn't describe has `described: false` and no `bytes`; its raw `data` is always there. `undescribedMembers` lists the devices with at least one such member. `described: false` also holds while a device's identity has not been read yet or no catalog is loaded, so it can change once the service identifies the device.

```sh
curl -s -H "Authorization: Bearer $(cat read.token)" $BASE/api/v1/scenes
```

`POST /api/v1/scenes/refresh` (`control`, with `X-Insteon-Request: 1` and no body) reads the ALL-Link database of the modem and of each device from the hardware (with `?device=1A.2B.3C`, the modem's and that one device's, and an address the service has never heard of is `unknownDevice`), one request at a time, and answers with the same JSON as `GET /api/v1/scenes` lists after the read. It only reads: nothing is written to the modem or to a device. A device that does not answer is listed under `unreadable`, and the refresh still succeeds with `whole: false`. The `reason` is `noAnswer` (it timed out), `modemStoppedEchoing` or `hubStoppedAnswering` (the modem did not confirm sending the request, or the Hub stopped answering), `rejectedModem` (the device turned the modem away, as an i2CS device does until it is linked to it), `damagedRecords` (the checksums failed on both reads), `failed` (another error), or `notCached` (no refresh has tried it since the service started). The reasons are kept in memory until a refresh reads that device again (a full refresh replaces every reason, a one-device refresh only that device's) and are not saved, so a restart reports `notCached` until a refresh runs. The service logs one warning for each device a refresh left unread, with its address and reason. A device is asked once, and one that does not answer costs the modem's own time out (about 25 seconds on a Hub 2), so a refresh with several silent devices takes that long for each; cancel the request to stop it between devices. A device whose copy still matches the delta it reports is not read again. The read holds the service's one admission gate for as long as it lasts, so another operation, or a second refresh, is refused as `busy` and nothing is queued. While the modem is not connected it answers `modemUnavailable` before sending anything. A Hub Pro does not give out its ALL-Link databases, so it answers `databasesUnavailable` (422). A refresh that fails midway is safe to repeat (`sent: false`).

```sh
curl -s -X POST -H "Authorization: Bearer $(cat control.token)" -H "X-Insteon-Request: 1" $BASE/api/v1/scenes/refresh
```

`POST /api/v1/scenes/{number}/commands` (`control`, with `X-Insteon-Request: 1` and `Content-Type: application/json`) runs a scene the modem controls. The body is `{"action": "on"}` or `{"action": "off"}` and nothing else: a level is refused as `invalidCommand`, because each member recalls the on-level its own link data holds. The service sends the scene's ALL-Link group one Light On at full level or one Light Off through the modem and waits for the modem's ALL-Link cleanups. It sends nothing to a device and does not read the members afterward, so `GET /api/v1/devices` keeps the levels it held until a device is read or reports.

The answer is a receipt: `scene`, `action`, `outcome` (`acknowledged`, meaning the modem acknowledged sending the group command), `acknowledged` and `unacknowledged` (the members that did and did not acknowledge their cleanup; one that did not may still have acted), `isComplete` (the modem's report that it reached every member), `responderCount` and `persistence`. A modem that passes no per-member acknowledgment up, as a Hub 2 does not, leaves `acknowledged` empty and carries its report in `isComplete`. An empty `acknowledged` never means that no member acted. The command counts as sent once the modem echoes it (the echo wait, 5 seconds). After that the service waits for the modem's cleanup report while cleanup traffic keeps arriving (a member's acknowledgment or NAK, or a failure report), gives up after a quiet period of 15 seconds with none, and never waits longer than 60 seconds in all (unverified, from bench runs on a Hub 2; see Advanced settings). A member that does not answer makes the modem retry its cleanup before it reports, so the wait is not sized from the member count. If the report does not come, the answer is still 200 with `outcome` `acknowledged` and `isComplete` false: the cleanups' end is unknown, and the members may have acted. `responderCount` is how many controller records the modem holds for the group, a member that can't be read or doesn't answer included, so it says how many were expected. When the run ends in `outcomeUnknown`, the `scene` event's receipt has no result to count the modem's records from, so its `responderCount` falls back to the members in the listing, each device once, which leaves out a member that could not be read. Only a command the modem never echoed is `outcomeUnknown`. Each run logs at debug level how long it took and, when the modem reported them, how long after it accepted the command the cleanup status report and the first cleanup failure report came (`statusReportSeconds`, `failureReportSeconds`, `none` when absent).

A number that is not a group from 1 through 254 is `invalidScene` (400). A number the service has not read, or a group a device controls, is `unknownScene` (404); a scene with no members is `sceneEmpty` (422). Nothing is sent for either. While the modem is not connected it answers `modemUnavailable` before sending anything, and while another operation holds the service's gate it answers `busy`. If the modem refuses the command it answers `modemRejected` (`sent: false`); if the modem never echoes the command, it answers `outcomeUnknown` with `sent: true`. The service never sends a scene command twice by itself. With an `Idempotency-Key` header a repeat of the same run returns the recorded answer with `Idempotent-Replay: true` and sends nothing; a refusal that sent nothing is not recorded. A scene number is a canonical decimal, such as `3`: `005` and `+5` are `invalidScene`. Each run that completes publishes a numbered `scene` event on `/api/v1/events` with `scene`, `name` (null while a scene has no name), `source` (`api`), `action`, `acknowledged`, `unacknowledged`, `isComplete` and `firedAt`. A run that ends in `outcomeUnknown` also publishes a `scene` event, with `isComplete` false and empty `acknowledged` and `unacknowledged`, so a client reads the members again. A run refused before anything is sent publishes nothing. A scene run by a member's button or by the command line is not reported, because the modem does not report its own group sends.

```sh
curl -s -X POST -H "Authorization: Bearer $(cat control.token)" -H "X-Insteon-Request: 1" -H "Content-Type: application/json" -d '{"action":"off"}' $BASE/api/v1/scenes/3/commands
```

### Planning a scene's members

`POST /api/v1/scenes/{number}/plans` (`admin`, with `X-Insteon-Request: 1` and `Content-Type: application/json`) answers what adding and removing members of a scene would write. It writes nothing and sends nothing: the service plans from the ALL-Link databases it has cached and the Insteon device catalog, so it never takes the admission gate and works while the modem is away. Applying a plan is the next route, and it needs consent that names the plan: the `admin` scope never stands for it.

The body is `{"add": [{"device": "1A.2B.3C", "onLevel": 255, "rampRate": 31}], "remove": ["4D.5E.6F"]}`. A removal is an address, for all of the device's records of the scene, or `{"device": "4D.5E.6F", "group": 2}` for one group of it, such as one button of a keypad; the modem's record of the device goes when no group of it stays in the scene. Either list can be left out, at least one device is needed, and each list takes at most 32. A device named twice for the same group, or in both lists, is refused in the plan as `duplicateEntry` or `addedAndRemoved`, and a keypad's groups can each be named once. `onLevel` and `rampRate` are bytes from 0 through 255 and can be left out: the record then holds full on (255) and 0.5 s (28). `group` (1 through 255) is the device's own group that answers the scene, such as one button of a keypad; left out, it is the device's main group, and a group the catalog doesn't give the device is refused as `unknownGroup`. Unknown fields are refused as `invalidMembership` (400), and an address that is not an Insteon address is `invalidAddress`. The scene is a group from 1 through 254 (`invalidScene`, 400, for any other number). A Hub Pro gives out no ALL-Link databases, so a plan on one is `databasesUnavailable` (422). A number no controller uses is a scene to create, so its first member can be planned; a group a device controls is `unknownScene` (404), including a number only an unlisted report group uses.

The answer is a plan:

- `planId` is a SHA-256 over the scene, the steps and the records they were made from, the same as the consent's `readFingerprint`, so plans made from different cached databases never share an id. `expiresAt` is five minutes after the plan was made, on the service's clock. The service keeps a plan that can be applied in memory by its `planId` until then, and a restart forgets it.
- `steps` lists each write in the order it would be made: `order`, `kind`, `target` (`modem` or the device's address), `effect` (`write` or `delete`), and the `record` with its `role`, `group`, `address`, the three `data` bytes and the `memoryAddress` in a device's database (null for the modem's). For a member's responder record, `data` is the on-level, the ramp rate and the member's own group, as the catalog gives them for the device's group. An addition is the member's record, then the modem's, and a removal is the modem's record, then the member's, so an i2CS device keeps its record of the modem until its last write. A device's responder record also carries `dataFields`: what the catalog says each data byte is (`position`, `name`, `label`, `value`, `valueName`, `perGroup`), so a client names what it writes without knowing the record's layout. It is empty when the catalog doesn't describe the bytes, and for the modem's records. A device with no free slot gets `markEndOfDatabase` first, which moves the end of its database down one slot.
- `devices` says for each device named whether it takes a remote write (`acceptsRemoteWrite`), with its `engine` and `product`. An i1 device doesn't, an i2 device does only when the catalog confirms it runs i2, and an i2CS device rejects a modem it isn't linked to, which the plan reads from its cached database holding no responder record of the modem. A step's `risks` name what else can go wrong: `movesEndOfDatabase`, and `rejectsModemOnceUnlinked` for the write that removes an i2CS device's last responder record of the modem, which can't be read back.
- `warnings` and `refusals` are lists of `{code, device, detail}`. A device that is a member with the same record gets no step and the warning `alreadyMember`; one that isn't a member of a scene it is removed from gets `notAMember`; one with only half of its link in place gets the missing half and `halfLinkCompleted`. A device whose catalog entry says nothing about one of the three data bytes of its responder record gets 0x00 for it and the warning `unverifiedLinkData`, naming the byte: what the device keeps there is unverified. A refusal means the plan can't be applied as it is: `databaseNotCached` (the service holds no copy, so refresh the scenes; a null `device` is the modem's), `unknownGroup`, `duplicateEntry`, `addedAndRemoved`, `notIdentified`, `notInCatalog`, `unsupportedEngine`, `rejectsModem`, `damagedRecords`, `noEndOfDatabase`, `databaseFull`, `unexpectedDatabaseLayout` (the cached records are not in descending order with the end last, so nothing is written over them), `groupCannotRespond`, `undescribedLinkData`, `unknownLinkDataByte`, `valueNotTaken`, `valueOutOfRange`, and `notYetSupported`. A member whose record would change in place (another on-level or ramp rate) is listed as an `updateDeviceRecord` step with `updateInPlace: true` and refused as `notYetSupported`, because writing over a record in use has not been tried on hardware; until it is, configuring a member is a removal and an addition.
- `isApplicable` is true when the plan has steps and no refusal, and `consent` is then `{"writeLinkRecords": true, "readFingerprint": "sha256:..."}`, the consent that applying a database link plan takes. The fingerprint names the steps and the records they were made from. A plan that can't be applied has a null `consent`.

```sh
curl -s -X POST -H "Authorization: Bearer $(cat control.token)" -H "X-Insteon-Request: 1" -H "Content-Type: application/json" -d '{"add":[{"device":"1A.2B.3C","onLevel":255,"rampRate":31}],"remove":["4D.5E.6F"]}' $BASE/api/v1/scenes/4/plans
```

### Applying a plan

`POST /api/v1/scenes/{number}/plans/{id}/apply` (`admin`, with `X-Insteon-Request: 1`, `Content-Type: application/json` and an optional `Idempotency-Key`) writes the ALL-Link records of a plan, where `{id}` is the plan's `planId`. The body is the consent the plan answered with and nothing else:

```json
{"consent": {"writeLinkRecords": true, "readFingerprint": "sha256:..."}}
```

There is no `force` field, any other field is `invalidCommand`, and a field of the wrong type (`consent` that isn't an object, `writeLinkRecords` that isn't true or false, `readFingerprint` that isn't a string) is `invalidBody` (400): a plan only adds records to a free slot or the end of a database, or clears the records of a link between a member and the modem, so it never overwrites a record in use. Consent is never implied by the `admin` scope. A body with no consent, a false or missing `writeLinkRecords`, or no fingerprint is `consentRequired` (422), and a fingerprint of another plan is `consentMismatch` (422). Neither sends anything, and neither uses up the plan.

The service answers `unknownPlan` (404) for a plan it never made for that scene or has forgotten in a restart, `planExpired` (410) for one older than five minutes by its clock, and `planNotApplicable` (422) for one with a refusal or no steps, which can never be applied. A plan is used once: after any step was tried, the same plan again is `planAlreadyApplied` (409). A plan refused as stale wrote nothing and can never be applied: asking again is `planStale` again. A repeat with the same `Idempotency-Key` and consent returns the recorded answer with `Idempotent-Replay: true` and writes nothing; a refusal that wrote nothing is not recorded. A Hub Pro takes no database write: `databasesUnavailable`. While the modem is not connected it answers `modemUnavailable` before anything is sent.

The service then takes its one admission gate (`busy` while another operation holds it, and nothing is queued) and reads the modem's database and the database of each device a step writes to from the hardware, never from its cache. If any differs from what the plan was made from, it writes nothing and answers `planStale` (409): refresh the scenes and plan again. Otherwise it makes each step in the plan's order through the same writes as the command line's database writer. A record in use is never overwritten. A device's record goes into a free slot or into the end's, with the end marked one slot below first, so the database always has an end. Each device write is read back from its slot, and a record that reads back differently is written once more and never a third time. The modem's records are added or deleted with Manage ALL-Link Record and read back from the modem. The steps stop after the first that fails. A request canceled before the first step writes, or a device that does not answer the read of its slot before anything was written, answers `canceled` or `deviceNotAnswering` with `sent` false and leaves the plan usable A step whose slot read fails is `notReached`, never `unanswered`, because nothing was written for it. Last, the modem's database and each device's are read again and compared with what the steps that were made should have left, and the databases it changed are read into the service's cache, so `GET /api/v1/scenes` shows the change without a refresh.

The answer lists every step with its `outcome`:

| Outcome | Meaning |
| --- | --- |
| `written` | The record read back as written. |
| `writtenOnRetry` | It read back differently once, was written again, and then read back as written. |
| `unverifiable` | The step removed an i2CS device's last responder record of the modem. The device rejects the modem from then on, so the record can't be read back. |
| `notWritten` | It read back differently after two writes. The steps after it were not made. |
| `rejected` | The device or the modem rejected the write each time. |
| `unanswered` | The device or the modem did not answer, so whether it took is not known. |
| `notReached` | An earlier step failed, so it was not made. |

When every step was made and both databases read back as planned, the answer is 200 with `outcome` `applied` and `isComplete` true. When every step was made and no record differs but reading the databases again did not finish (a device did not answer the read, or the modem failed it), the answer is 200 with `outcome` `appliedUnverified`, `isComplete` false and a `message` that says to refresh the scenes and check; nothing says a record is wrong, and the answer is recorded for an `Idempotency-Key` like any apply. Otherwise, when a step failed or was not reached or a record read back differently, it is 502 with the code `outcomeUnknown` and `sent` true, and the same body: `outcome` `incomplete`, `written` and `notWritten` counts, every step's outcome, `mismatches` (each record the final read found other than expected, `target` `modem` or a device's address, with `expected` and `found`), `cacheReload` (`reloaded`, or `failed` when the service could not read the modem's database and the databases of the devices the steps touched into its cache, so the listing holds the old records until the scenes are refreshed; a device that rejects the modem once its last responder record of it is removed is expected to be unreadable, so it is listed in `expectedUnreadable` and does not make this `failed`), `modemChecked`, `deviceChecks` (`checked`, `rejectsModemAfterUnlinking`, `unanswered` or `notRead` for each device the plan writes; `notRead` says a read failed for a reason that is not the device's, such as the connection closing), and `interruption` (`canceled` when the request was canceled between steps, or `failed` with a description when the modem or the connection failed). The steps before the first failure stay written, and nothing is rolled back or repeated beyond the one retry, so a client plans again from a fresh read.

Either answer publishes a numbered `sceneMembership` event on `/api/v1/events`, a kind of its own: a `scene` event is a run and has an `action`, and this has none. It carries `scene`, `source` (`api`), `outcome` (`applied`, `appliedUnverified` or `incomplete`, as in the answer), `stepsMade`, `stepsNotMade` and `firedAt`, so a client that sees an outcome other than `applied` reads the scenes again. A request refused before the first step publishes nothing.

```sh
curl -s -X POST -H "Authorization: Bearer $(cat admin.token)" -H "X-Insteon-Request: 1" -H "Content-Type: application/json" -H "Idempotency-Key: apply-4-1" -d '{"consent":{"writeLinkRecords":true,"readFingerprint":"sha256:..."}}' $BASE/api/v1/scenes/4/plans/sha256:.../apply
```

### Advanced settings

These tune how long a scene run waits and how often a Hub is polled. The standard values are unverified, so a bench run on a Hub 2 can show whether they fit; each setting is a flag, with an environment variable of the same name in capitals with the `INSTEON_` prefix, and the flag wins over the variable, which wins over the standard value. The variable can be in the process's environment or in the environment file (the process's winning), like the Hub's settings; the log level's variable is the exception, since logging starts before the file is read. A value out of range stops the server at start with its own code and exit status 78 (`scene_echo_wait_invalid`, `scene_cleanup_quiet_invalid`, `scene_cleanup_cap_invalid`); the message names the flag and the variable, never the value.

| Flag | Variable | Standard | Range | What it is |
| --- | --- | --- | --- | --- |
| `--scene-echo-wait-ms` | `INSTEON_SCENE_ECHO_WAIT_MS` | 5000 | 1 through 60000 | How long a run waits for the modem to accept the group command. No echo is `outcomeUnknown`. |
| `--scene-cleanup-quiet-ms` | `INSTEON_SCENE_CLEANUP_QUIET_MS` | 15000 | 2150 up to the cap | How long a run waits for more cleanup traffic before it gives up on the report. It can't be shorter than 2150, the Insteon Developer's Guide's time for the first cleanup. When you set only a shorter cap, it is the cap, so setting just the cap works; a quiet period you set that passes the cap is refused as the quiet period. |
| `--scene-cleanup-cap-ms` | `INSTEON_SCENE_CLEANUP_CAP_MS` | 60000 | 2150 through 300000 | The longest a run waits for the report however much traffic comes, so a run holds the admission gate for a bounded time. |
| `--hub-poll-interval-ms` | `INSTEON_HUB_POLL_INTERVAL_MS` | 500 | 50 through 5000 | How often a Hub's buffer is read while the service waits for a reply. A shorter interval sees a reply sooner and sends more requests to the Hub. Unverified. Health lists it as `hub.pollIntervalMs`. |

`GET /api/v1/health` lists every value in use as `tuning`: an array of `{name, value, unit, source}` with the unit `ms` and a source of `default`, `flag` or `environment`, for example `scenes.echoWaitMs`. A client ignores a name it doesn't know. The settings are grouped by who uses them, so other groups of settings can be added in the same way.

## Linking

A client with the `admin` scope can ask what adding a device to the network or removing it would write, before anything is written, and then apply the plan. Planning reads the cache and the catalog and writes and sends nothing, so it never takes the admission gate and works while the modem is away. Applying a plan writes, and needs consent that names the plan.

### Lost links

When a device refuses a command (status, On or Off) as not linked to the modem, and the modem's ALL-Link database still holds records for it, the service links the two again with Enter Linking Mode, asks once more and answers with `linkRepair`: `applied`, or `incomplete` when a link or its link data is missing. The service must hold the device's identity. If the command then fails, only the `linkChanged` event reports the repair. It needs no button press and no consent, and it writes the catalog's link data into the device. It does nothing for a device the modem holds no record for, such as a removed one, and through a Hub Pro. A repair that fails leaves the `notLinked` refusal, and isn't tried again for ten minutes, or until a command to that device succeeds. Any client that may send the command can cause a repair, without the `admin` scope. Scene links aren't restored: apply the scene again. This was seen working on an i2CS on/off module running firmware 0x48, which had lost its records of the modem; other devices are unverified. That module still answered a status request without a link, so only On or Off set off the repair. To finish an `incomplete` repair, stop the server, which holds the modem, link the device again with `insteon link ADDRESS` and start the server again: planning an add leaves records already there as they are.

### Planning a device's addition or removal

`POST /api/v1/links/plans` (`admin`, with `X-Insteon-Request: 1` and `Content-Type: application/json`) takes `{"action": "add", "device": "1A.2B.3C", "method": "database"}` and, for a removal, an optional boolean `cascade` (below), and nothing else, at most 8 KiB. `action` is `add` or `remove`, and `device` is the device's address. `method` says how the links are made: `database` writes the ALL-Link records of the device and the modem directly, for a device that answers the modem and whose database can be read and written remotely, as `insteon link ADDRESS --database --dry-run` plans them. The SET button and linking mode are not methods of this route. Any other body is `invalidLinkRequest` (400), and an address that is not an Insteon address is `invalidAddress`. A Hub Pro gives out no ALL-Link databases, so a plan on one is `databasesUnavailable` (422).

The service plans from the ALL-Link databases it has cached, which `POST /api/v1/scenes/refresh` reads, so a device that was never read is a refusal in the plan (`databaseNotCached`), not an error. The planner is the one the command line uses on databases it reads from the devices, so the steps, the records in place and the fingerprint are the ones a plan read from the devices would hold if the cache were current. Applying a plan reads both databases again and writes nothing if either changed. For a device the service has never heard, send it Identify with the `admin` scope (`POST /api/v1/devices/{address}/commands`), then refresh the scenes, then plan. A device that answers joins the device list, and nothing removes it from there. An i2CS device that isn't linked to the modem is then refused as `rejectsModem` (and may still be `notIdentified`), and needs a link made with its SET button or the `insteon` command.

The answer is a plan, in the shape of a scene's:

- `planId` is the plan's SHA-256 fingerprint, over the device, the modem, the direction, the steps and the records they were made from, the same as the consent's `readFingerprint`. `expiresAt` is five minutes after the plan was made, on the service's clock. The service keeps a plan that can be applied in memory by its `planId` until then, and a restart forgets it. A plan with no steps, or with a refusal, has a null `planId` and is not kept: nothing can be applied.
- `steps` lists each write in the order it would be made: `order`, `kind`, `target` (`modem` or the device's address), `effect` (`write` or `delete`), the `record` with its `role`, `group`, `address`, the three `data` bytes and the `memoryAddress` in the device's database (null for the modem's), and `risks`. An `add` writes the records the catalog gives the device's links to a Hub that are missing and leaves the others as they are: a record in use is never written over, a device with no free slot gets `markEndOfDatabase` first (risk `movesEndOfDatabase`), and the records the catalog's links need that are already in place are listed in `linksInPlace`. A `remove` deletes every record of a link between the device and the modem, the modem's first, then the device's controller records, and its responder records last, so an i2CS device keeps a responder record of the modem until its last write. Every one of those steps carries the risk `removesLink`, and the last device step of an i2CS device also carries `rejectsModemOnceUnlinked`: the device rejects the modem from then on, so that write can't be read back. The device's records that name a device the modem does not know are listed as `orphans` and left in place.
- `devices` says whether the device takes a remote write (`acceptsRemoteWrite`), with its `engine` and `product`. An i1 device doesn't, an i2 device does only when the catalog confirms it runs i2, and an i2CS device rejects a modem it isn't linked to, which the plan reads from its cached database holding no responder record of the modem.
- `warnings` and `refusals` are lists of `{code, device, detail}`. Warnings: `alreadyLinked` and `notLinked` (no steps), `partlyLinked`, `removesEveryLink` (how many records go), `orphansLeftInPlace`, `scenesMayBeIncomplete`, `scenesMayIncludeHubLink`, and for a cascade `removesFromScenes` and `scenesLeftInPlace`. A refusal means the plan can't be applied as it is: `notIdentified` (the service holds no identity for the address), `notInCatalog`, `noCatalogLinks`, `undescribedLinkData`, `unknownLinkDataByte`, `unsupportedEngine`, `rejectsModem`, `damagedRecords`, `noEndOfDatabase`, `databaseFull`, `databaseNotCached` (a null `device` is the modem's), `unexpectedDatabaseLayout` (the cached records are not in descending order with the end last, so nothing is written over them), `wouldOverwriteRecord`, and for a removal `deviceInScenes` and `sceneRemovalRefused` (below).
- `isApplicable` is true when the plan has steps and no refusal, and `consent` is then `{"writeLinkRecords": true, "readFingerprint": "sha256:..."}`, the consent that applying a database link plan takes. A plan that can't be applied has a null `consent`.

A removal of a device the catalog doesn't describe is planned from the records alone, as `insteon unlink ADDRESS --database` does. An addition needs the device's identity and the catalog's links.

#### Removing a device that is in scenes

A removal writes every record of a link between the device and the modem, and a scene the modem controls is such a link: the modem's controller record for the device in the scene and the device's responder record for it. So removing a device that is a member of one of the modem's scenes takes it out of that scene. A removal that would write looks at the scenes the service knows, from the same cached databases, and the plan's `scenes` lists those the device is in, in the order of their numbers, with no address: `number` (1 through 254), `role` (`member` answers the scene, `source` starts it and other devices answer it), `controlledBy` (`modem` or `device`) and `removed` (whether the plan takes the device out of the scene). The links the catalog gives the device to a Hub (the modem's group 0, or whichever group the catalog names) are not scenes while the device is the only member of the group, and a group another device joined is a scene. Group 0, group 255 and a group the device controls that only the modem answers are not scenes. Two devices that each control a scene of the same number are two scenes in the list. A removal that writes nothing, and an addition, have no `scenes` and no guard.

- **Without `cascade`** the plan is refused with `deviceInScenes`, lists the scenes, has no steps, a null `planId` and a null `consent`, and nothing can be applied. A person sees what the device is part of before it is removed, and chooses to take it out of the scenes first or to ask again with `cascade`.
- **With `"cascade": true`** the removal is the same plan, with the same steps, fingerprint and consent, and the plan marks each scene the modem controls as `removed` and warns `removesFromScenes`. The scene planner's removal of the device from each of those scenes is made too, and every step it makes must be one of the plan's: if it refuses, or finds no record to remove, or makes a step the unlink doesn't, the whole plan is refused as `sceneRemovalRefused` and names the scene. One apply with the one consent removes the device from its scenes and then unlinks it, under every rule of applying a link plan: the hardware read, the fingerprint, the read before each slot, the three outcomes, the read back to the end, the cache reload of the device and the modem and no other, and no address in a detail.
- **A scene another device controls** (the device answers a button of a remote, or controls a scene that other devices answer) is listed with `removed` false in both cases. The service does not change another device's records, so a cascade leaves these scenes as they are, says so in a `scenesLeftInPlace` warning and writes nothing to the other devices. A device still answers a remote's button after it is removed from the network, until it is removed from that scene at the remote.

A limit: the service changes no other device's records, so a cascade never takes the device out of a scene another device controls. Those scenes stay, listed and warned, until the device is taken out of them at the controlling device.

**An incomplete list.** The scene list is what the cached databases show. When any device's database, or the modem's, was not read whole, or a record has no other half, the plan warns `scenesMayBeIncomplete` (with or without `cascade`, and on a refusal too): the device may be in scenes the plan does not list, and a plan with no `scenes` is not a promise that there are none. The `device` of this warning is null and means the listing as a whole, not the modem as it does in `databaseNotCached`, which is a different finding: a plan that can't be made. A removal takes the device out of every scene it holds a record of the modem for, including scenes the plan does not list because their controllers could not be read, so a cascade under this warning removes more than `scenes` shows. Refresh the scenes (`POST /api/v1/scenes/refresh`) and plan again.

**A device the catalog does not describe.** When the catalog gives no links between the device and a Hub (or the service holds no identity for it), a link can't be told from a scene, so every group 1 through 254 that the modem controls and the device is in is listed as a scene, and the plan warns `scenesMayIncludeHubLink` (the `device` is the device). Without `cascade` the removal is refused as `deviceInScenes`. With `cascade` the plan is made, takes the device out of those scenes with the records of its links, and warns `removesFromScenes` with the note that the scenes could not be checked, because the scene planner can't plan them without the catalog; `sceneRemovalRefused` is never answered for such a device. A group the catalog names for the device's own link is a scene only when another device is in it: the modem holds a record of another device in the group, or another device holds a record that names the group, whether or not its database was read.

The `planId` covers the modem's records and the device's, which is what the plan writes and what applying it reads again, so a change to them that turns a link group into a scene changes the `planId`. The scenes another device controls come from that device's cached database, which neither the `planId` nor applying a plan reads again: the list of those scenes is as old as the cache, and a plan never writes another device's records.

The warnings of a removal (`removesEveryLink`, `orphansLeftInPlace`, `scenesMayBeIncomplete`, `scenesMayIncludeHubLink`) are in a refusal for `deviceInScenes` or `sceneRemovalRefused` too, so a client sees what the removal would do before it asks again with `cascade`.

`insteon unlink ADDRESS --database` reads the databases from the devices and does not ask about scenes: it takes a device out of the modem's scenes with the rest of its links, as it did.

`cascade` true on an addition, or a value that is not a boolean (a number, a string or null), is `invalidLinkRequest`; `cascade` false on an addition is taken and changes nothing. A cascade for a device in no scene adds nothing: the plan is the one without it.

```sh
curl -s -X POST -H "Authorization: Bearer $(cat admin.token)" -H "X-Insteon-Request: 1" -H "Content-Type: application/json" -d '{"action":"add","device":"1A.2B.3C","method":"database"}' $BASE/api/v1/links/plans
```

### Applying a link plan

`POST /api/v1/links/plans/{id}/apply` (`admin`, with `X-Insteon-Request: 1`, `Content-Type: application/json` and an optional `Idempotency-Key`) writes the records of a plan from `POST /api/v1/links/plans`, in the plan's order, through the same write, read-back and retry-once path as `insteon link ADDRESS --database`. The body is `{"consent": {"writeLinkRecords": true, "readFingerprint": "sha256:..."}}` and nothing else, at most 8 KiB; `readFingerprint` is the plan's `consent.readFingerprint`, which is its `planId`. There is no `force`: a plan never overwrites a record in use, and a field this route does not take is `invalidCommand`. Consent is never implied by the `admin` scope: a missing or false `writeLinkRecords`, or no fingerprint, is `consentRequired` (422), and a fingerprint of another plan is `consentMismatch` (422). Consent is judged before the plan is looked up and before the modem is considered, so a request that never agreed learns nothing about the plans the service holds or about the modem, and a fingerprint other than the plan's in the path is `consentMismatch` at once.

What the service does, in order:

1. **Before anything is sent.** A plan whose steps do not fit the databases they name (every step on the device must carry a memory address, every step on the modem none) is `planNotApplicable`, with nothing sent, and the plan stays as it was. A plan the service does not hold is `unknownPlan` (404), one older than five minutes by its injected clock is `planExpired` (410), and a plan that was used is `planAlreadyApplied` (409).
2. **The admission gate.** Another operation holding it is `busy`, with nothing sent and the plan usable. A Hub Pro takes no database write: `databasesUnavailable`. A modem that is away is `modemUnavailable`.
3. **The read from the hardware.** It reads the modem's database and the device's, never from its cache, and compares them with what the plan was made from. Records are compared by the link each holds (the role, the group, the other device and the three data bytes), and not by flag bits a copy of a database cannot know, such as the hop counts. A difference writes nothing and closes the plan as stale: `planStale` (409), and asking again says `planStale`, not that the plan was applied.
4. **Every slot, just before it is written.** The service reads the slot again, including a slot below the end of the database where a new end goes, and writes only if it holds exactly what the plan assumed. Otherwise the steps stop; if that is before the first step it is `planStale`, and after it the answer says how many steps were made.
5. **The steps.** Each step is written and read back, written once more if it reads back differently, and the steps stop after the first that fails. Nothing is rolled back.
6. **The reading afterward.** The modem's database and the device's are read again and compared with what the steps made should have left. The reading runs to its end even when the request is canceled after something was written, and what it gathered is kept when a read fails.
7. **The cache.** The service reads the databases it changed into its cache inside the same turn, and `cacheReload` says `reloaded` or `failed`. A device of the i2CS engine that rejects the modem once its last responder record of the modem is removed is expected unreadable: it is listed in `expectedUnreadable` and does not make `cacheReload` `failed`.

The answer is one of three, with each step's `outcome` (`written`, `writtenOnRetry`, `unverifiable`, `notWritten`, `rejected`, `unanswered` or `notReached`), the `mismatches` the reading afterward found, `modemChecked`, `deviceChecks` (`checked`, `rejectsModemAfterUnlinking`, `unanswered` or `notRead`), `interruption` and `interruptionDetail`, `cacheReload`, `expectedUnreadable` and `persistence`:

| `outcome` | Status | Means |
| --- | --- | --- |
| `applied` | 200 | Every step was made and both databases read back as planned. |
| `appliedUnverified` | 200 | Every step was made and no record was found other than expected, but reading the databases again did not finish. Nothing says a record is wrong; a client refreshes the databases and checks. |
| `incomplete` | 502 `outcomeUnknown`, `sent` true | A step was not made, or a record read back differently. The answer is also the error body, so a client sees which records were written and which were not. |

`interruptionDetail` names steps by their number and carries no device address, in keeping with the error contract. A failure before the first step is not an outcome: a device that does not answer a read is `deviceNotAnswering` (504), the modem failing is `modemRejected` or `modemUnavailable`, and a canceled request is `canceled`, each with `sent` false, nothing written and the plan still usable. Once any step was tried the plan is closed, whatever happens next, so a retry never writes the same steps twice: ask for a new plan from a fresh read.

With an `Idempotency-Key`, a repeat of the same apply returns the recorded answer with `Idempotent-Replay: true` and writes nothing. Only an answer that may have written something is recorded (`applied`, `appliedUnverified` and `incomplete`); a refusal that sent nothing is not, so a retry after a `busy` or a `deviceNotAnswering` runs again. A key used for another plan or another consent is `idempotencyKeyReused`.

Either answer publishes a numbered `linkChanged` event on `/api/v1/events`, a kind of its own: it is neither a `scene` run nor a `sceneMembership` change. It carries the device as `address`, `source` (`api`), `outcome` (`applied`, `appliedUnverified` or `incomplete`), `stepsMade`, `stepsNotMade` and `firedAt`. Links the service makes again on its own (see Lost links) publish the same event with `source` `repair`, counting links as steps.

```sh
curl -s -X POST -H "Authorization: Bearer $(cat admin.token)" -H "X-Insteon-Request: 1" -H "Content-Type: application/json" -H "Idempotency-Key: link-1" -d '{"consent":{"writeLinkRecords":true,"readFingerprint":"sha256:..."}}' $BASE/api/v1/links/plans/sha256:.../apply
```

## Device settings

What a device lets a person set (a ramp rate, an on-level, a light's brightness) comes from the Insteon device catalog, never from the service: the same description `insteon device ADDRESS settings` and `insteon device ADDRESS set` read. A client lists the settings, shows each as the catalog says, and writes one at a time.

### Reading a device's settings

`GET /api/v1/devices/{address}/settings` (`control`) asks the device and answers `{"version": 1, "address": "1A.2B.3C", "productName": "...", "settings": [...]}`. It needs `control`, not `read`, because it sends requests to the device, and it takes the service's one admission gate while it does (`busy`, with nothing queued). Each entry has the setting's `key` and `label`, its `section` and `summary`, and what it takes: `kind` is `toggle` (choices `on` and `off`), `choice` (one of `choices`), `buttons`, `number` (a number in `unit`, between `minimum` and `maximum` when the catalog gives them), `byte` (written as `0x1C`) or `reading` (a value the device reports and nothing writes). `isWritable` says the catalog gives a way to write it and does not keep it as it is; `isAdvanced` says a settings page keeps it out of sight unless asked. `value` is the value as the page shows it, such as `on`, `0.5 s` or `50%`, with the `raw` byte and the factory `defaultValue` when the catalog has one. A value the device did not report is `null`: a device that does not answer a request is an answer, not a failure of the listing. `deviceAnswered` is `false` when the device reported nothing, because it is silent or refused every request, so every value is `null`; `true` when it reported anything; and `null` when nothing was asked of it. A read in which the device answered at all marks the exchange and saves a checkpoint; one it answered nothing does neither. A value that is per button has an entry for each button the device was asked about, with its `button`. A product the catalog describes no settings for lists none. It writes nothing to the device.

### Changing a setting

`PUT /api/v1/devices/{address}/settings/{key}` (`admin`, with `X-Insteon-Request: 1`, `Content-Type: application/json` and an optional `Idempotency-Key`) takes `{"value": "on"}`, with `"button": 2` for a value that is per button, and nothing else. `{key}` is a `key` from the listing. The shape of the path comes first: a key that is not a letter followed by letters, digits, `.`, `_` and `-` (a label with a space, even percent-encoded) is `invalidSetting` (400). A well-formed key that is not the catalog's exact key for the device (another case, or a label with no space) is `unknownSetting` (404). A setting the listing marks `isWritable` false is `settingNotWritable` whatever the value is; a value is judged only for a setting that can be written. It needs `admin`, not `control`, because a setting changes what the device does, and a plan is not needed: one value of one device is written, never a record of a database.

The service reads the setting from the device before it writes, writes once, and reads it again, and the answer says only what it read:

- `applied` (200): the device reported the requested value afterward.
- `appliedUnverified` (200): the device acknowledged the write but did not report the setting afterward, so the change is not confirmed. `reported` is `null` and a `message` says to read the settings.
- `notChanged` (502 `settingNotChanged`, `sent` true): the device reported another value, which `reported` holds. The body is the write's answer plus `code`, `sent` and `requestId`, so a client reads one shape.

`before` is the value the device reported before the write, and `alsoChanged` lists each other setting whose value the write changed as a side effect (some devices turn a flag on when a value that is not zero is written). A write the service refuses before anything is sent: a setting the catalog does not list (`unknownSetting`), one it gives no way to write or keeps as it is because a wrong value can cut the device off from the modem (`settingNotWritable`), a value or a button the setting does not take, or turning on a setting that is only ever turned off so a device is never left locked (`settingValueRefused`), a Hub Pro (`settingsUnavailable`), the modem away (`modemUnavailable`), or another operation running (`busy`). A request that fails after it was sent, or is canceled, is `outcomeUnknown` or `canceled` with `sent` true, and a client reads the settings before it writes again. The service never repeats a write.

With an `Idempotency-Key`, a repeat of the same write (device, key, value and button) returns the recorded answer with `Idempotent-Replay: true` and sends nothing; the same key for another write is `idempotencyKeyReused`. A refusal that sent nothing is not recorded. Every setting is guarded by the catalog's own rules, the ones `insteon device ADDRESS set` applies: a flag that could cut a device off from the modem is never written (`settingNotWritable`), and one that locks linking is only ever turned off (turning it on is `settingValueRefused`).

A write records the device's answer in the service's cache (`lastAnsweredAt` in `GET /api/v1/devices`), saves a checkpoint (`persistence` in the answer) and publishes a numbered `settingChanged` event on `/api/v1/events`: the device as `address`, the setting's key as `name`, the button as `group` (null unless the setting is per button), `source` (`api`), `outcome` (`applied`, `appliedUnverified` or `notChanged`) and `firedAt`, and no value. A write that fails or is canceled after it may have been sent (`outcomeUnknown` or `canceled`, `sent` true) publishes the same event with `outcome` `unknown`; the device answered nothing, so that failure marks no exchange and saves no checkpoint. A failure before the write was sent publishes none. A client that follows the event reads the settings again.

The log carries no address: `device settings read` and `device setting written` at debug and info, `device setting written without confirmation` and `device setting not changed` at warning, and `device setting refused` at debug with the error's `code`.

```sh
curl -s -H "Authorization: Bearer $(cat control.token)" $BASE/api/v1/devices/1A.2B.3C/settings
curl -s -X PUT -H "Authorization: Bearer $(cat admin.token)" -H "X-Insteon-Request: 1" -H "Content-Type: application/json" -H "Idempotency-Key: set-1" -d '{"value":"on"}' $BASE/api/v1/devices/1A.2B.3C/settings/glow
```

## Persistence and lifecycle

The service writes its own network snapshot at
`$XDG_STATE_HOME/insteon/gateway.json`, or `~/.local/state/insteon/gateway.json`. Use
`--state /absolute/path/gateway.json` for another file. It is separate from the CLI's cache
and contains no credentials. Use a dedicated state file for each configured modem or Hub.
The file is saved after successful operations and during startup and graceful shutdown;
passive events aren't stored as history. The schedules, the timers and the network's time zone and location are kept in
`gateway-schedules.json` beside it (mode 600, written atomically); a file the server can't read stops it before it
listens and is left as it is.

Control-C or SIGTERM stops the HTTP service and closes the hardware session. The server first cancels the reads
in flight, a scene refresh or a read of a device's settings, including one waiting on a device that never
answers: each answers `canceled` (503), keeps what it had read, and publishes no event. A request that writes
finishes on its own. It then closes the listener, and a connection still open 10 seconds after the stop began (an
event stream, for example) is closed, with a warning in the log. The server ends with exit status 0. A lost Hub or modem
connection doesn't stop the server; it reconnects as described under Staying up. A corrupt or
unsupported state file is refused rather than overwritten.

## The API contract

`GET /api/v1/openapi.json` (authenticated like every route) returns an OpenAPI 3.1 description of
the server: every route, its parameters and headers (`X-Insteon-Request`, `Idempotency-Key`,
`Last-Event-ID`, and the `Idempotent-Replay` response header), the request and response schemas,
every error code with its HTTP status and `sent` value, and the event stream's frames, including
`gap` and its reasons. The bytes are the same on every request.

The description is generated from the Swift types that implement the server, so it can't drift:
the router registers its routes from the same table the description is built from, the error codes
come from the enumeration the errors use, and the tests encode the real response types and check
that they satisfy the schemas. A browser route (`/`, `/login`, `/logout`, `/controls.js`, `/devices/{address}`) is listed
under the `browser` tag and isn't part of the versioned contract.

A client app:

- reads the document once, or generates its types from it, and sends it the gateway password with
  any user name (Basic authentication);
- branches on `code` in an error body, never on `message`, and on `sent` before it repeats a command;
- repeats a command it didn't get an answer to with the same `Idempotency-Key`;
- follows `/api/v1/events` with the last id it saw, and refreshes everything it shows on a `gap`;
- ignores fields, event kinds and error codes it doesn't know.

### Versioning

The path carries the version: everything under `/api/v1` keeps the meaning it has. These are
additive, so they happen inside `/api/v1`:

- a new route, or a new optional request field or header;
- a new credential kind or scope, as long as every credential that worked keeps working and every
  operation keeps the scope it needed;
- a new field in a response or event, and a new value of a field that documents itself as open
  (error `code`, event `kind`, `cause`);
- a new error code, with the status and `sent` its class already has;
- a new event kind, which a client that doesn't know it ignores.

These are breaking and need `/api/v2`:

- removing or renaming a route, a field or an enumeration value, or changing a field's type, range
  or meaning;
- making an optional request field required, or refusing a request that was accepted;
- changing the HTTP status or `sent` of an existing error code, or reclassifying a failure into a
  different code;
- changing the format of an event `id` (`<runId>-<sequence>`) or the rules for resuming from it;
- revoking what a credential could do: requiring a higher scope for an operation, or dropping a
  credential kind;
- changing how the gateway password authenticates.

A client must tolerate additions. The wording of `message` and the order of keys aren't part of the
contract.

## Errors

Every non-2xx response from a route under `/api/` is JSON with the same shape:

```json
{"version":1,"code":"outcomeUnknown","message":"...","sent":true,"requestId":"..."}
```

- `code` is a stable string to branch on. It never changes meaning inside `/api/v1`.
- `message` is for a person. It carries no device address, host or credential, and its wording
  can change.
- `sent` is `true` only when a command that changes a device may have reached it, so repeating
  the command could repeat the change. A read (status, identify), a refusal before anything was
  sent, and a device's own rejection report `false`: nothing changed, and repeating is safe.
  Only `outcomeUnknown` and a control that was `canceled` report `true`.
- `requestId` is the `request_id` of the log record for the same request.
- `cause` is present only for `modemUnavailable`.

The request log's `code` is the same string, so a client's report and the log line match. The
browser's own routes (`/`, `/devices/{address}`) keep their HTML and plain-text responses with the
same status for the same failure.

| Code | Status | `sent` | When |
| --- | --- | --- | --- |
| `authenticationRequired` | 401 | false | No Authorization header, or a password a signed-out browser still sends, which is ignored. `WWW-Authenticate` is set, except for a browser. |
| `authenticationFailed` | 401 | false | The password or token is wrong, altered or revoked. |
| `forbidden` | 403 | false | The credential's scope doesn't allow the operation. Nothing was sent. |
| `invalidClient` | 400 | false | A client needs a name of 1 through 64 characters and a scope of `read`, `control`, `routes` or `admin`, and no other field. |
| `unknownClient` | 404 | false | No client has that id. |
| `clientLimitReached` | 409 | false | The service keeps at most 64 clients. |
| `clientsNotSaved` | 500 | false | The client file couldn't be read or written, so nothing changed. |
| `invalidNotificationRule` | 400 | false | A rule needs a name of 1 through 64 characters, a valid trigger and cooldown, and no other field. |
| `silenceNotWatchable` | 422 | false | The device catalog doesn't say how often the device of a `silence` rule sends a heartbeat, for a new rule or a changed trigger. |
| `unknownNotificationRule` | 404 | false | No rule has that id. |
| `notificationRuleLimitReached` | 409 | false | The service keeps at most 64 rules. |
| `notificationRulesNotSaved` | 500 | false | The rules file couldn't be read or written, so nothing changed. |
| `invalidSchedule` | 400 | false | A schedule needs a name, at least one weekday, a clock time or a sunrise or sunset offset of at most 12 hours, an on or off action, and no other field. |
| `invalidTimer` | 400 | false | A timer needs a name, a delay of 1 through 604800 seconds, an on or off action, and no other field. |
| `unknownSchedule` | 404 | false | No schedule has that id. |
| `unknownTimer` | 404 | false | No timer has that id. |
| `scheduleLimitReached` | 409 | false | The service keeps at most 64 schedules. |
| `timerLimitReached` | 409 | false | The service keeps at most 64 timers. |
| `locationNotConfigured` | 409 | false | A sunrise or sunset schedule needs the server's `--latitude` and `--longitude`. |
| `timeZoneUnavailable` | 409 | false | The configured time zone isn't in the host's time zone database, so a time of day can't be worked out. |
| `schedulesNotSaved` | 500 | false | The schedules file couldn't be read or written, so nothing changed. |
| `invalidDeviceName` | 400 | false | A name or room is over 64 characters or has a control character, or the body has another field. |
| `deviceNamesNotSaved` | 500 | false | The device names file couldn't be read or written, so nothing changed. |
| `invalidRouteRegistration` | 400 | false | A route needs a `kind` of 1 through 32 lowercase letters, digits and `-` that starts with a letter and isn't `lan`, a `ticket` of 1 through 1024 printable ASCII characters without spaces, and no other field. |
| `unknownRouteRegistration` | 404 | false | No route is registered for that kind. |
| `routeRegistrationLimitReached` | 409 | false | The service keeps at most 8 routes. |
| `routeRegistrationsNotSaved` | 500 | false | The routes file couldn't be read or written, so nothing changed. |
| `invalidAddress` | 400 | false | The address in the path isn't an Insteon address. |
| `invalidCommand` | 400 | false | The body isn't valid JSON for a command: unknown field, unknown action, wrong type. |
| `invalidLevel` | 400 | false | The percentage is outside 0 through 100, or the device or action doesn't take one. |
| `invalidIdempotencyKey` | 400 | false | The `Idempotency-Key` header is malformed. |
| `unknownDevice` | 404 | false | The service doesn't know the device. |
| `invalidScene` | 400 | false | The scene number is not a group from 1 through 254. |
| `invalidMembership` | 400 | false | A membership change needs `add` and `remove` lists of at most 32 devices each, at least one in all, with an `onLevel` and `rampRate` of 0 through 255, and no other field. |
| `invalidLinkRequest` | 400 | false | A link plan needs `action` (`add` or `remove`), `device` (an Insteon address), `method` (`database`), a boolean `cascade` only on a removal (`false` is also taken on an addition), and no other field. |
| `unknownScene` | 404 | false | The service holds no scene of that number that the modem controls. |
| `sceneEmpty` | 422 | false | The scene has no members, so nothing was sent. |
| `routeNotFound` | 404 | false | No such route. |
| `apiMarkerMissing` | 403 | false | `X-Insteon-Request: 1` is missing. |
| `bodyTooLarge` | 413 | false | The body is over 8 KiB. |
| `unsupportedMediaType` | 415 | false | The content type isn't `application/json`. |
| `requestRejected` | as the transport chose | false | Another malformed request. |
| `busy` | 409 | false | Another command is running. Nothing was queued. |
| `idempotencyKeyReused` | 422 | false | The `Idempotency-Key` was used for a different command. |
| `notIdentified` | 409 | false | The device never reported what it is and doesn't answer, so no control was sent. |
| `notLinked` | 409 | false | The device rejected the modem because it isn't linked to it. |
| `unsupportedControl` | 422 | false | The device has no such control. |
| `deviceRejected` | 422 | false | The device answered with a NAK. |
| `modemRejected` | 503 | false | The modem refused the command (a NAK). |
| `modemUnavailable` | 503 | false | The Hub or modem is away, or the Hub rejected its credentials. `cause` says why; a Hub target that doesn't answer is `hubUnreachable`, a serial modem that doesn't is `modemUnreachable`. |
| `canceled` | 503 | true for a control, false for a read | The request was canceled while it ran. |
| `databasesUnavailable` | 422 | false | The network doesn't give out its ALL-Link databases, as a Hub Pro doesn't, so a scenes refresh and a scene membership plan have nothing to read. |
| `deviceNotAnswering` | 504 | false | A read got no answer, or failed in the modem. |
| `outcomeUnknown` | 502 | true | A control may have reached the device and no answer proves what happened. Read status before repeating it. |
| `invalidSetting` | 400 | false | A setting write needs a `value` of 1 through 64 characters without control characters or surrounding spaces, an optional `button` from 1 through 255, no other field, and a key in the path of a letter followed by letters, digits, `.`, `_` and `-`. |
| `unknownSetting` | 404 | false | The catalog lists no such setting for the device. |
| `settingNotWritable` | 422 | false | The catalog gives no way to write the setting, or keeps it as it is because a wrong value can cut the device off from the modem. |
| `settingValueRefused` | 422 | false | The setting doesn't take that value, or that button, or it is only ever turned off. |
| `settingsUnavailable` | 422 | false | A Hub Pro gives out no device settings, so a read or a write of them is refused. |
| `settingNotChanged` | 502 | true | The device was sent the write and reported another value afterward. The body is the write's answer, with `reported`. |

A client retries on its own judgment: `sent: false` is safe to repeat once the cause is gone;
`sent: true` is not, until status has been read. The server never repeats a command itself.

## Repeating a command safely

A client that doesn't get a response can't tell whether a control reached the device. Send
`Idempotency-Key: <token>` with a command POST, and repeat the same request with the same key to
find out: the server returns the recorded answer and sends nothing.

- The key is a token the client picks, 1 through 128 characters from `A-Z a-z 0-9 . _ ~ : -`, such
  as a UUID. Any other form is `400 invalidIdempotencyKey`. The header is optional; without it every
  request is sent.
- The same key with the same command (device, action and level; JSON key order and spacing don't
  matter) returns the recorded status and body with `Idempotent-Replay: true`. A recorded failure
  carries the repeated request's own `requestId`.
- The same key with a different command or device is `422 idempotencyKeyReused`, and nothing is sent.
- A repeat that arrives while the first is still running waits for its answer and gets it with
  `Idempotent-Replay: true`. It doesn't send a second command.
- What is recorded: a success, and a failure whose `sent` is `true` (`outcomeUnknown`, a canceled
  control). Those are the answers a client can't recreate by asking again. A failure with
  `sent: false` (`busy`, `modemUnavailable`, `notIdentified`, any refusal) is never recorded: nothing
  changed, so repeating it costs nothing, and it may succeed once its cause is gone. After a `409 busy`
  the client repeats the same key.
- Memory is bounded: 256 answers, each kept 10 minutes from when it was recorded. The oldest leaves
  first when the store is full. The record lives in memory only, so a restart forgets it; a client
  that repeats a key after a restart sends the command again, after reading status.
- Keys belong to the authenticated principal. The gateway has one password, so one principal; a
  per-client scope changes the scope, not the rule.
- The server never repeats a command on its own, and browser form posts don't use keys.

## One program at a time

Before it opens a Hub 2 or a serial modem, the server takes that modem's claim, a lock file in the
per-user cache directory (`$XDG_CACHE_HOME/insteon/claims/`, or `~/.cache/insteon/claims/`), and
holds it for as long as it runs. The `insteon` command takes the same claim, so while the server
runs, a command on the same computer and the same cache directory is refused before it sends
anything, and is told to use the server's HTTP API. A server that finds the claim held, by a
command or another server, stops at start with `modem_in_use` and exit status 69; launchd or
systemd starts it again. A Hub Pro takes no claim. With neither `HOME` nor `XDG_CACHE_HOME` set,
or a claim file that can't be made or locked, such as in a read-only cache directory or on a file
system without `flock`, the server logs a warning and runs unguarded; set `XDG_CACHE_HOME` to a
local directory it can write to.

The claim guards one computer and one cache directory: a command on another computer, or run with
another `HOME` or `XDG_CACHE_HOME`, isn't refused. The claim names the address and port the server was
given, so a server that reaches a Hub through a forwarder claims the forwarder and leaves the Hub unguarded. A check across the local network is not built,
and no bench run has checked what a Hub 2 does with two programs polling it.

## Serving a Hub Pro

`insteon-server --hub ADDRESS` serves a Hub Pro the same way, when no `INSTEON_HUB_USERNAME` and `INSTEON_HUB_PASSWORD` are set: a Hub Pro has no user name or password, and a host that answers as one is served through its local HTTP interface. The API, the website and the errors are the same.

- The server asks the Hub Pro one request at a time, because a Hub Pro can stop answering under load. It reads the Hub Pro's settings and device list when it connects, and describes each device so the catalog can describe it.
- A Hub Pro sends nothing on its own, so the server polls every device's level at an interval and publishes a device event when a level changes. `--poll-interval SECONDS` sets it: 5 seconds by default and 2 at the least. A change made at a device is seen at the next poll.
- A command is sent once and only when the Hub Pro lists it for the device. One the Hub Pro doesn't confirm is `outcomeUnknown` with `sent: true`, and is never sent again.
- A Hub Pro that doesn't answer is `hubUnreachable`, like a Hub, and the server reconnects by itself. A failed poll is how it finds out.
- The server never adds or removes a device on a Hub Pro, changes a link or starts an update: use the Hub Pro's SET buttons to add or remove a device. Scenes, groups, settings and ALL-Link databases aren't offered for a Hub Pro.

## Staying up while the Hub is away

The HTTP listener never depends on the Hub. If the Hub is unplugged, restarting, unreachable
or rejecting the credentials, or a serial modem is unplugged, the server keeps running and
keeps retrying (1 second doubling to 60 seconds, with jitter; 15 minutes after rejected
credentials). Nothing exits the process.

| State | Commands | Device list and page | Events |
| --- | --- | --- | --- |
| Starting (first connection pending) | 503, cause `connecting` or the failure's cause | Saved list, `stale: true` | `modemUnavailable` once a cause is known |
| Hub or modem away | 503, code `modemUnavailable`, `sent: false`, cause and a guided message | Saved list, `stale: true`, banner naming the cause | `modemUnavailable` with `cause` and `message` |
| Back | Work again, no restart | Fresh after the ALL-Link database is read | `reconnected`: clients refresh every card |

A refused command is never queued or repeated, and a reconnection never replays one. The 503
body is `{"version":1,"code":"modemUnavailable","sent":false,"cause":"hubUnreachable","message":"..."}`.
Causes are `connecting`, `hubUnreachable`, `credentialsRejected`, `hubErrorStatus`,
`modemUnreachable` and `connectionLost`. A command that was already sent when the connection
dropped fails with 502, `outcomeUnknown` and `sent: true`; read status before repeating it.

`GET /api/v1/health` needs the same authentication and sends nothing to hardware:

```json
{"version":1,"status":"starting","modem":{"connected":false,"cause":"hubUnreachable"},"lastExchangeAgeSeconds":null,"lastPollAgeSeconds":null,"snapshotAgeSeconds":3600,"lastDeviceAnswerAgeSeconds":null,"unansweredDevices":0,"persistence":"saved"}
```

`status` is `starting` until the first connection, then `ready` or `degraded`. The ages are in
seconds. `lastExchangeAgeSeconds` is the time since the modem last answered the service or sent
it something, `null` before the first connection; in a quiet house it keeps growing while the
status stays `ready`. `lastPollAgeSeconds` is the time since the Hub last answered a poll of its
buffer. The service polls about twice a second, so while the Hub is reachable it stays small even
when nothing happens, and it grows once the Hub stops answering. It is `null` before the first
answered poll, and always `null` for a serial modem, which isn't polled. Use it, not
`lastExchangeAgeSeconds`, to tell a quiet house from a dead link. `snapshotAgeSeconds` is the
time since the cached device information was last confirmed against the modem's ALL-Link
database; before the first connection it is the age of the saved state file.

`status` speaks for the modem or Hub only, so it can be `ready` while no device answers. `unansweredDevices` is how
many devices are counted as silent: the last command or setting write to them timed out, or the last settings read got
no value (a device that refused every request included), and they haven't answered or been heard from since. A write
refused because the read before it got nothing doesn't count. `lastDeviceAnswerAgeSeconds` is the time since any device last answered one of those or a
scene run, or was heard (a modem also hears a device's replies during a scene refresh or while a plan is applied),
`null` if none has since the service started. A device that never said what it is counts only when a status or identify command
to it goes unanswered. On a Hub Pro, its own records don't count as an answer, and a command that never reaches the unit
counts the device as unanswered. Both start over with the service, and a device nothing has asked is not
counted. The report names no device, address or Hub
detail. The endpoint answers 200 whatever the status, so a monitor reads the body.

Wrong Hub credentials are reported as `credentialsRejected`. The service retries every 15
minutes, in case the Hub's password was restored; changing the credentials in the environment
file needs a restart. The log (standard error) says each change, without credentials.

## Run under a supervisor

The server stays up for connection problems, so a restart means a crash or a configuration
error. Let the operating system restart it. `Deployment/insteon-server.plist` (macOS launchd) and
`Deployment/insteon-server.service` (Linux systemd user unit) restart it on failure. They hold
no secrets: the server reads the Hub's and gateway passwords from the protected environment file
(`~/.config/insteon/env`, mode 600), never from the unit file or its command line. Build a release
binary and install it where the unit expects:

```sh
swift build -c release --package-path Packages/InsteonServer
install -m 755 Packages/InsteonServer/.build/release/insteon-server ~/.local/bin/insteon-server
```

For launchd, copy the plist to `~/Library/LaunchAgents/`, replace `YOU`, then
`launchctl bootstrap gui/$(id -u) ~/Library/LaunchAgents/insteon-server.plist`. For systemd, follow
the steps at the top of the unit file. The server reads its device catalog from the resource bundle
the build puts beside the binary, so copy that directory (`*InsteonDeviceCatalog.bundle` on macOS,
`*InsteonDeviceCatalog.resources` on Linux) into `~/.local/bin` too.

macOS may keep a server started by launchd off the local network until you allow it. If the log
says the Hub didn't answer while other programs on the computer reach it, turn `insteon-server` on
under System Settings > Privacy & Security > Local Network.

### The notifier and the health ping

`Deployment` also has a launchd plist and a systemd unit for `insteon-notifier` and
`insteon-health-ping`. Install their binaries the same way. Each reads its settings, described in
Getting notifications on your phone and When the service itself is down, from a file of its own,
`~/.config/insteon/notifier.env` or `health-ping.env`, mode 600. A launchd job reads that file with
`sh`, so quote a value that holds a space or a character the shell treats specially. A launchd user
agent runs only while you are logged in: after a restart, nothing runs until someone logs in.

### Keep the computer awake

A sleeping computer runs no schedule, sends no alert or ping, and no client can reach it. On a Mac,
run `sudo pmset -a sleep 0`, and `sudo pmset -a autorestart 1` to start again after a power cut. On
Linux, `sudo systemctl mask sleep.target suspend.target hibernate.target`.

## Failures and logs

The server writes its log to standard error through swift-log, one line per record. A failure
that stops the server is one critical record: its message names the cause and the setting,
file or device to check, and its metadata carries a stable `code` and the `exit_status`. The
message never contains the Hub's or the gateway's password.

| Exit status | Meaning |
| --- | --- |
| 78 | A setting, option or file to change: options, the environment file, credentials the Hub rejects, a missing serial path, the state file, the client file. |
| 69 | A port that isn't available, a modem another program on this computer holds (`modem_in_use`), or a serial modem path that can't be opened for another reason. |
| 1 | An error the server doesn't recognize. The message names its type only. |

A Hub or modem that doesn't answer never stops the server, so it never has an exit status. The
log says each change instead, with the same codes and wording: one record at warning level when
the Hub or modem goes away or its cause changes (`hub_unreachable`, `hub_answered_with_error`,
`modem_unreachable`, `modem_connection_ended`), one at error level for rejected credentials
(`hub_credentials_rejected`), and one at info level with `code=modem_connected` when it
returns. A retry that fails the same way logs nothing; an outage that lasts is repeated every 15
minutes with `reminder=true`. A setting, option, file or port that can't work, a refused Hub
address and a serial path that doesn't exist at start still end the server with their message
and exit status.

Each HTTP request writes one record with its `method`, `route`, `status`, `duration_ms`,
`request_id` and a stable `code`, plus a `cause` when a command fails in the Hub or modem.
The `route` is the matched template, such as `/api/v1/devices/{address}/commands`, or
`unmatched`; the path, query, headers, body and Authorization value are never logged, so a
mistyped password and a client's own text can't reach the log. A `duration_ms` covers the time
until the response starts, so an event stream records its connection, not its length. A request
without credentials logs `authenticationRequired` at info level, a wrong password or token logs
`authenticationFailed` at warning level, a credential whose scope is too low logs `forbidden`, and
a refused command logs a warning. The log doesn't
summarize or rate-limit failed authentication.

Each run of a schedule or a timer writes one `scheduled run` record with its identifier as
`schedule` (a run of hex digits in it long enough to be a device's address is shown as `@`), `source` (`schedule` or
`timer`) and `code`: `acknowledged` at info level, or `missed`, `unavailable`, `refused` or `unknown`
at warning level, with a `cause` for `unavailable` and `refused`. The record never names the device.
A request that fails but is answered with a redirect or a card on the browser's pages logs the
failure's `code`, not `ok`.

### Log level

`--log-level LEVEL` sets how much the server logs: `trace`, `debug`, `info`, `notice`, `warning`, `error` or `critical`, `info` by default. Without the option, the `INSTEON_LOG_LEVEL` variable in the process's environment is used, and the option wins when both are given. The environment file does not set it: it is read after logging starts. A value that is not one of the levels, in either place, stops the server with `log_level_invalid` and exit status 78, even when the other one is good; the level is read case-insensitively. `insteon-server pair` takes the option too.

```sh
insteon-server --hub 192.168.1.20 --log-level debug
INSTEON_LOG_LEVEL=debug insteon-server --hub 192.168.1.20
```

The debug lines are the scene run's, `scene run finished` and `scene run failed`. They carry the scene number, the action, the seconds the run took, whether the cleanups completed, how many members acknowledged them and, for a failure, its code. Debug lines carry no device addresses, no credentials and nothing a client sent. This holds unless a later change says otherwise in its pull request and here.

### Tracing

At `--log-level trace`, and only then, the server logs the raw traffic to its modem, one line each, to standard error. For a Hub, a line for every request it sends (the path and, for a command, its bytes) and for every read of the Hub's buffer: the bytes new since the previous read, the buffer's end position, whether the cursor treated the buffer as `advanced`, `wrapped`, `cleared` (all zeros), `refilled` (cleared, then written again) or `unchanged`, and `gap=` the time since the previous read. For a serial modem, every frame written and every chunk read. Each line starts with the time since the previous line. Reads that bring nothing new are not logged one by one: the first after a change is, and the quiet reads after it are counted into one line, `hub read unchanged x59 for 29.500s`, written when the next change or request comes, and at least every 30 seconds, so the gaps stay known. Above the trace level nothing is built, so a server that isn't tracing does no work for it.

```
+0.000s hub request /3 02 62 @A1 0F 11 FF
+0.512s hub read end=11 cursor=advanced gap=0.512s 02 62 @A1 0F 11 FF 06
```

Insteon addresses are masked: each 3-byte address in a frame the trace recognizes shows as a short tag such as `@A1`. The same address has the same tag for one run of the server, a different address another tag, and a new run uses a new salt, so a tag means nothing outside its trace. Masking is best effort. It knows the frames numbered `0x50`, `0x51`, `0x53`, `0x56`, `0x57`, `0x5C`, `0x60`, `0x62` and `0x6F`; the layouts of `0x56` (six bytes, a group then an address) and `0x5C` (like `0x50`) are inferred from a Hub 2's bench trace. In a frame it doesn't know, a three-byte run that is an address seen earlier in the same read is masked too; other bytes outside a recognized frame show as they are. The trace never holds the Hub's user name or password or the `Authorization` header.

`--trace-addresses`, or `INSTEON_TRACE_ADDRESSES=1` in the process's environment, turns masking off; the option wins. An unmasked trace names your devices, so treat it as sensitive and don't post it.

To send a trace, run with `--log-level trace`, do one thing (such as run a scene), copy the lines around it from standard error, and paste them in the report as they are, masked.

The server is a prototype for local and private VPN testing. Tests cover a real local HTTP
listener and an in-memory modem. macOS and physical hardware validation are still required
before relying on it unattended.

## Validation

```sh
swift build --package-path Packages/InsteonServer --build-tests --explicit-target-dependency-import-check error -Xswiftc -warnings-as-errors
swift test --package-path Packages/InsteonServer --skip-build
```

## Architecture

- `InsteonService` (root library): typed device queries, commands, events, lifecycle and one
  admission gate shared by all callers. It depends on InsteonCore and knows no HTTP or HTML.
- `SnapshotPersisting`: replaceable persistence policy. The file-store adapter reports storage
  outcomes independently of hardware outcomes.
- `InsteonHTTP` (optional target): HTTP authentication and middleware, versioned JSON DTOs,
  API routing, browser form handling and a separate HTML renderer. Clients, scopes and
  pairing documents live here too: the route table gives each operation its scope. Both commands and event
  streams use the same injected service. Authentication can be replaced independently.
- `InsteonServerSupport`: composition and configuration. Reads the environment file and picks
  the modem with InsteonConfiguration, which the `insteon` command shares, opens the hardware
  session, restores state, creates the service and adapters, and hosts HTTP during the service
  runtime. It doesn't import the command's InsteonCLISupport.
- `insteon-server`: executable entry point and safe error reporting.
- `InsteonPluginKit` (root library), `insteon-notifier`, `insteon-health-ping`, `InsteonMCP` and
  `insteon-mcp`: the plugin library and the plugins. They speak the HTTP
  contract and depend on nothing above, and nothing above depends on them, so the service builds and ships without them.

Transport models are separate from domain models. The query, command and event protocols let
adapters depend on the roles they use. A different host can use the service without the HTTP
package. Existing environment keys and state paths retain their names for compatibility.

## Remote test from a phone

Keep that computer awake and the service running on its private VPN IPv4 address. Connect
the phone to the same VPN, turn off the phone's Wi-Fi, and open the service's printed HTTP URL
in the phone's browser. Authenticate with the separate server credential, then use Read status
and a chosen test device's controls. Restore the device's original state after testing.

The phone connects to the service, and the service connects locally to the Hub. No Hub
subnet route, router port forwarding or public tunnel is required. The VPN encrypts the remote
path. The browser page subscribes to the event API and updates cards when other clients complete
commands. Native clients can consume the same events.
