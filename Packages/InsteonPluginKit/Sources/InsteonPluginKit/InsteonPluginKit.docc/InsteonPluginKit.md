# ``InsteonPluginKit``

Build a plugin for an Insteon service: a transport that carries clients to it, or a notifier that delivers what its rules report.

## Overview

A plugin is a separate process that speaks the service's HTTP API with a token of its own, so it can't crash or stall the service, and it can be written in any language. This library is that API as a plugin written in Swift sees it. It depends only on Foundation.

A ``ServiceClient`` sends requests with the plugin's token. A transport registers how clients reach it with a ``RouteRegistrar``:

```swift
let service = ServiceClient(baseURL: URL(string: "http://127.0.0.1:8080")!, token: token)
let routes = RouteRegistrar(service: service)

try await routes.register(kind: "example", ticket: "where-to-reach-it")
```

A ``Notifier`` follows the service's events and hands each notification to a ``Deliverer`` once, keeping its place in a ``FileNotifierState`` so a restart delivers nothing twice:

```swift
let notifier = Notifier(
  source: ServiceEventSource(service: service),
  deliverer: NtfyDeliverer(server: URL(string: "https://ntfy.sh")!, topic: topic),
  state: FileNotifierState(url: stateFile)
)

try await notifier.run()
```

On macOS and Linux, the library also sends email with `curl` and reads the delivery channels from the environment. The other platforms can't run a program, so it leaves both out there.

## Topics

### Requests

- ``ServiceClient``
- ``PluginError``

### Routes

- ``RouteRegistrar``

### Notifications

- ``Notifier``
- ``NotifierReport``
- ``RetryPolicy``
- ``NotifierStateStoring``
- ``FileNotifierState``
- ``NotifierStateError``

### Delivery

- ``Deliverer``
- ``DeliveryPayload``
- ``DeliveryError``
- ``NotificationText``
- ``LineDeliverer``
- ``NtfyDeliverer``
- ``HTTPSending``
- ``URLSessionSender``

### Events

- ``NotificationStreaming``
- ``ServiceEventSource``
- ``StreamItem``
- ``NotificationEvent``
- ``ServerSentEvent``
- ``ServerSentEventParser``

### Health

- ``HealthPing``
- ``HealthPingReport``
- ``HealthReading``
- ``HealthReport``
- ``ServiceHealthSource``
- ``PingSending``
- ``HTTPPinger``
- ``PingError``

### Running

- ``TerminationSignal``
