# The core defines commands, by the Insteon Developer's Guide's taxonomy

## Context

A command, such as Ping, is the same whatever device it goes to, but its number isn't enough to name it. The Insteon Developer's Guide gives one number to several commands and tells them apart by the message's type and the device's category. It also planned two databases: one of commands, and one of products and what they can do.

Which commands a device takes depends on its product and its firmware.

## Decision

InsteonProtocol defines each command once, as a `CommandDefinition`. Names, message types, categories and required commands follow that document's command tables. A command missing there comes from a later Insteon document and says so.

The device catalog defines no command. It says which ones a product and a firmware version take and send, and what the values that differ by product mean, such as the flags of Set Operating Flags.

## Consequences

- A new command is a package change. A new product that uses existing commands is a catalog change.
- Software that reads only the catalog learns a command's name, and needs a core of its own for the bytes.
- Code may name a command and its categories where it defines them. It still doesn't decide what a device does by its category.
- Not there yet: the catalog still holds command bytes, in its messages list and its command sets. Commands that later product documents add, such as the i3 ones, aren't all defined in the core.

## Sources

- Insteon Developer's Guide (2009), chapter 8, Insteon Command Set Tables and Insteon Command Database.
- The maintainer's direction, December 2026.
