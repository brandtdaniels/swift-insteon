# Insteon engines

What differs between the i1, i2 and i2CS engines, and how much of it has been seen on hardware.

## Overview

A device reports its ``InsteonEngine`` in the acknowledgment of
``StandardDirectCommand/getEngineVersion``. The three values are the only engines known. i3 is a
family of products, and nothing seen so far shows that it runs a fourth engine.

Each point below says how sure it is. **Seen on hardware** means a bench test showed it, on the
devices tested and not on every product or firmware. **Not tested on hardware** means it rests on
Insteon's documents. Nothing about i1 has been tested on hardware.

### Version reply

| Engine | cmd2 | Sureness |
| --- | --- | --- |
| i1 | `0x00` | Not tested on hardware |
| i2 | `0x01` | Seen on hardware |
| i2CS | `0x02` | Seen on hardware |

### Linking without the SET button

| Engine | Enter Linking Mode | Sureness |
| --- | --- | --- |
| i1 | Not accepted; the device is linked with its SET button | Not tested on hardware |
| i2 | Standard message; one product on firmware `0x39` links and unlinks this way | Seen on hardware |
| i2 | One product on firmware `0x30` reports i2 and makes no link | Seen on hardware |
| i2CS | Extended message with a checksum | Seen on hardware |

An engine alone therefore doesn't say whether an i2 device links this way.

### ALL-Link database

| Engine | Access | Sureness |
| --- | --- | --- |
| i1 | One byte at a time, with peek and poke | Not tested on hardware |
| i2 | Extended read and write | Seen on hardware |
| i2CS | Extended read and write with checksums | Seen on hardware |

### i2CS only

| Behavior | Sureness |
| --- | --- |
| A device the modem isn't linked to rejects most requests | Seen on hardware |
| Set Operating Flags takes the extended form only: the standard form is acknowledged and changes nothing | Seen on hardware |
