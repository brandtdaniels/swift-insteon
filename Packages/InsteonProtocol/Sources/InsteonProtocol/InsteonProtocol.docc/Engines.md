# Insteon engines

What differs between the i1, i2 and i2CS engines, and how much of it has been seen on hardware.

## Overview

A device reports its ``InsteonEngine`` in the acknowledgment of
``StandardDirectCommand/getEngineVersion``. The three values are the only engines known. i3 is a
family of products, and nothing seen so far shows that it runs a fourth engine.

The table is what the code acts on: a test holds it to the engine traits in the source. **Seen**
means a bench run showed it, on the products tested and not on every product or firmware.
**Untested** means it rests on Insteon's documents, or, for a "No", that no run has looked.
Nothing about i1 has been tested on hardware.

| Trait | i1 | i2 | i2CS |
| --- | --- | --- | --- |
| Reports its own version (`0x00`, `0x01`, `0x02`) | Yes, untested | Yes, seen | Yes, seen |
| Takes Enter Linking Mode | No, untested | Yes, seen | Yes, seen |
| Database read and written by record | No, untested | Yes, seen | Yes, seen |
| Requires a checksum | No, untested | No, untested | Yes, seen |
| Rejects a modem it isn't linked to | No, untested | No, untested | Yes, seen |
| Set Operating Flags only as extended | No, untested | No, untested | Yes, seen |

### Where an engine isn't enough

One i2 product, on firmware `0x30`, acknowledges Enter Linking Mode and makes no link, while
another, on firmware `0x39`, links and unlinks that way. So the engine alone doesn't say that an
i2 device links without its SET button. A link back falls back to the SET button.

An i1 device's database is read and written one byte at a time, with peek and poke, which
hasn't been tested on hardware. The standard form of Set Operating Flags on an i2CS device is
acknowledged and changes nothing.
