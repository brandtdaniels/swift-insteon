# The server downloads a catalog only when told to

## Context

A catalog fix didn't reach a server that runs for months unless someone ran `insteon catalog update` and restarted it. A server that asks a site by default contacts something its owner didn't choose. A catalog swapped while the server runs would change what it writes to devices partway through, and no bench run has checked a newer copy.

## Decision

The server asks the catalog's site only when `--catalog-updates` or `INSTEON_CATALOG_UPDATES=1` turns it on. It asks at start and once a day. A downloaded copy passes the same checks as `insteon catalog update`, goes into the same cache, and is used by the server from its next start.

## Consequences

- With the setting off, the server downloads nothing.
- A restart for any reason, a crash or a reboot included, applies a downloaded copy.
- The `insteon` command of the same account uses a download at its next run.
- What a server writes from a cached copy stays unverified until a bench run checks it.

## Sources

- swift-insteon issue 261.
- `CatalogRefresher` and its tests.
