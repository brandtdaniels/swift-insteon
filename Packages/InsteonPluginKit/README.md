# InsteonPluginKit

What a Swift plugin for an Insteon service builds on.

A plugin is a separate process that speaks the service's HTTP API with a token of its own: a transport that gives clients another way to reach the service, or a notifier that delivers what its rules report. This library is the client's side of that API. It depends only on Foundation and on no other library here, so a plugin in any repository can use it:

```swift
.package(url: "https://github.com/brandtdaniels/swift-insteon", branch: "main")
```

- `ServiceClient`: sends requests to the service with a client's token
- `RouteRegistrar`: registers a transport's route, and removes it
- `Notifier`, `ServiceEventSource` and `FileNotifierState`: follow the service's events, deliver each notification once, and keep the place between runs
- `Deliverer`: a delivery channel, with `NtfyDeliverer` for ntfy and, on macOS and Linux, `EmailDeliverer`, which sends with `curl`
- `DeliveryChannels`: the channels the environment configures, on macOS and Linux
- `HealthPing`: pings an outside check-in monitor while the service is up and connected to its modem

The [InsteonServer](../InsteonServer/README.md) README's Writing a plugin section describes the API a plugin speaks and the plugins that come with the server.

See the DocC catalog in `Sources/InsteonPluginKit/InsteonPluginKit.docc` for the full documentation.
