# ``InsteonClient``

Reach the service the same way from the couch and from across town.

## Overview

A ``ClientConnection`` gives the calls a service offers, listing its devices and running a command on one,
over whichever path reaches it. It tries its paths in order and keeps the first that opens: a
``LocalHubPath`` for a Hub found on the local network, then the routes a pairing document lists,
a ``ServicePath`` to the service on a local address, and a transport's route, which a
``RouteOpening`` turns into an address on this device. The calls are the service's own roles,
`DeviceQuerying` and `DeviceCommanding`, so code written against them works on a connection or on
the service itself.

```swift
let pairing = try ClientPairing(decoding: scannedDocument)
let connection = ClientConnection(pairing: pairing, local: localPath, routeOpeners: [transportOpener], http: URLSessionHTTPClient())

let devices = try await connection.devices()
let receipt = try await connection.execute(ServiceCommand(address: lamp, action: .on))
```

A ``PairingStore`` keeps what a device paired with, the credential in a ``SecretStore``; on Apple
platforms that is the Keychain.

A read that loses its path is asked again on a path found afresh. A command that may have reached a
device is never sent again: the connection says it was interrupted, and the caller reads the device's
status before deciding.

Events come from ``ClientConnection/events()`` and ``ClientConnection/sequencedEvents(after:)``. They
follow the service's server-sent events through a ``ServicePath``, and when the path is lost the
connection waits, reaches a path again and resumes after the last cursor it saw. A
``ClientEvent/refresh(_:)`` says the service can't replay what was missed, so the client reads
everything it shows afresh.

```swift
for try await event in connection.events() {
  switch event {
  case .event(let event): show(event)
  case .refresh: try await reload()
  }
}
```

Scenes come from ``ClientConnection/scenes()``, which lists them from the ALL-Link databases the
service holds, and ``ClientConnection/refreshScenes()``, which has the service read them from the
hardware. A ``SceneList`` is whole only when every database was read and every record has its other
half, and says which devices it could not read and why. ``ClientConnection/runScene(_:action:idempotencyKey:)``
sends a scene's group Light On or Light Off once. The call carries an idempotency key, so a caller
that lost the answer asks again with the same key and the service sends nothing twice.

```swift
let list = try await connection.refreshScenes()
if let scene = list.scenes.first(where: \.isWritable) {
  let receipt = try await connection.runScene(scene.number, action: .on)
}
```

A screen takes ``SceneManaging``, which a ``ClientConnection`` adopts and which ``ServiceScenes``
adopts for a service in the same process, so the same screen runs on a paired service and on a demo network.

A screen that adds a device to the network or removes it takes ``DeviceLinking``, which a ``ClientConnection``
and ``ServiceLinks`` adopt the same way. ``DeviceLinking/planLink(action:device:cascade:)`` answers a ``DeviceLinkPlan``
and writes nothing. A removal of a device that is in scenes is refused with
``DeviceLinkPlan/Finding/Code/deviceInScenes`` and the plan's ``DeviceLinkPlan/scenes`` lists them by number, so a person
sees what the device is part of. Asking again with `cascade` plans the same removal and marks the scenes the modem controls
as removed, under the one consent; the scenes another device controls stay, and the plan warns so. A cascade for an addition
is ``ConnectionError/invalidLinkRequest``. ``DeviceLinking/applyLink(planId:consent:idempotencyKey:)`` writes it once a person has
confirmed what the steps write, and answers a ``DeviceLinkOutcome``: applied, applied but unverified, or
incomplete, with each step, the records found other than expected and what reading the databases afterward found.
A plan that stopped partway is an outcome, not an error. The connection makes one idempotency key for an apply and
keeps it while the answer is lost, so asking again for the same plan never writes twice.

A screen that edits a device's settings takes ``DeviceSettingsEditing``, which a ``ClientConnection`` and
``ServiceSettings`` adopt the same way. ``DeviceSettingsEditing/deviceSettings(of:)`` answers a ``DeviceSettings``: each
setting the catalog describes, with its kind, its choices or range, and the value the device reported, which is `nil`
when the device did not answer. ``DeviceSettingsEditing/setDeviceSetting(of:key:value:button:idempotencyKey:)`` sends
one write and answers a ``DeviceSettingOutcome``: applied when the device reported the value afterward, or applied but
unverified when it did not report the setting. A device that reported another value is the error
``DeviceSettingNotChanged``, which carries what the device reported, so a caller that only checks that the call
returned never takes a change that did not take for one that did. The connection makes one idempotency key for a
device, setting, button and value and keeps it while the answer is lost, so asking again never writes twice. The
`settingChanged` event arrives as `ServiceEvent.settingChanged` with no value: read the settings again.
`ServiceEvent.labelChanged` says a person changed a device's name or room: read the list of devices again.

The connection holds no user interface and no device knowledge. Each interface parses input, calls it
and presents the answer.

## Topics

### Connecting

- ``ClientConnection``
- ``ClientPairing``
- ``PairingStore``
- ``SecretStore``
- ``InMemorySecretStore``

### Paths

- ``ConnectionPath``
- ``ConnectionCalls``
- ``LocalHubPath``
- ``ServicePath``
- ``RouteOpening``

### Scenes

- ``SceneList``
- ``SceneAction``
- ``SceneRunReceipt``
- ``SceneManaging``
- ``ServiceScenes``

### Linking

- ``DeviceLinking``
- ``ServiceLinks``
- ``DeviceLinkAction``
- ``DeviceLinkPlan``
- ``DeviceLinkPlan/Scene``
- ``DeviceLinkConsent``
- ``DeviceLinkOutcome``

### Settings

- ``DeviceSettingsEditing``
- ``ServiceSettings``
- ``DeviceSettings``
- ``DeviceSettingOutcome``
- ``DeviceSettingNotChanged``

### Events

- ``ConnectionEvents``
- ``ClientEvents``
- ``ClientEvent``

### Failures

- ``ConnectionError``
- ``ConnectionPathError``
- ``PathFailure``
