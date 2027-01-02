# Decision records

One record for each decision that outlives its pull request. A record says what holds, why, what follows and where that comes from. A decision that changes gets its record rewritten, and the history keeps the old one. What isn't known is said to be unknown.

- [Schedules and timers run in the service, not in the Hub](0001-schedules-run-in-the-service.md)
- [Reach a Hub only through something at home](0002-never-expose-the-hub.md)
- [One service owns the hardware, and interfaces stay thin](0003-one-service-owns-the-hardware.md)
- [Device writes are planned, consented to, then applied, and never resent blind](0004-plan-then-apply.md)
- [Each client has its own revocable, scoped token](0005-scoped-client-tokens.md)
- [Transports and notifiers are plugins outside the service](0006-plugins-outside-the-service.md)
- [The catalog describes devices, and the code names none](0007-catalog-decides-device-behavior.md)
- [The first interface is the web pages the server serves](0008-web-pages-first.md)
- [A change that reaches a device needs a bench run](0009-hardware-gate.md)
- [Agent rules live in the repository and are checked](0010-agent-rules-live-in-the-repository.md)
- [The server is offered ready-built](0011-ready-built-server-packages.md)
- [No AI tool authors a commit](0012-no-ai-commits.md)
- [Docs are true at any time](0013-docs-are-true-at-any-time.md)
- [A device test covers every command, for one firmware version](0014-device-tests-cover-every-command.md)
- [The server downloads a catalog only when told to](0015-server-catalog-downloads-are-opt-in.md)
- [The core defines commands, by the Insteon Developer's Guide's taxonomy](0016-core-defines-commands.md)
- [One step says a device may be unplugged](0017-one-step-releases-a-device.md)
- [A person is asked once, by label and button](0018-one-list-of-presses.md)
- [The service restores a lost link without a plan](0019-lost-links-are-restored-without-a-plan.md)
- [The service asks a new device what it is](0020-the-service-asks-a-new-device-what-it-is.md)
