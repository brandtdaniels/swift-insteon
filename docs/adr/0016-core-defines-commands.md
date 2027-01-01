# The core defines commands, by the Insteon Developer's Guide's taxonomy

## Context

A command, such as Ping, is the same whatever device it goes to, but its number isn't enough to name it. The Insteon Developer's Guide gives one number to several commands and tells them apart by the message's type and the device's category. It also planned two databases: one of commands, and one of products and what they can do.

Which commands a device takes depends on its product and its firmware.

## Decision

InsteonProtocol defines each command once, as a `CommandDefinition`. Names, message types, categories and required commands follow that document's command tables. A command missing there comes from a later product's document and says so. FX Commands, cmd1 `0xF0` and above, mean what each maker chooses, so the catalog holds them.

A command's definition belongs to the core, not to a product's record. So that a core in another language sends the same bytes, the device catalog's `protocol/commands.json` lists the commands apart from its products, and the definitions are tested against a copy of it, which `Scripts/update-command-file.sh` refreshes. The test holds what a definition states: names, message types, bytes, To addresses, categories, engines and sources. The user data, replies and effects the file also gives are held by no test yet. The catalog's profiles say which ones a product and a firmware version take and send, and what the values that differ by product mean, such as the flags of Set Operating Flags.

## Consequences

- A new command is a change to the file and to the package. A new product that uses existing commands is a catalog change.
- Software that reads the catalog needs a core of its own that defines the commands in the file.
- Code may name a command and its categories where it defines them. It still doesn't decide what a device does by its category.
- The catalog's command sets also hold command bytes, which names are to replace.

## Sources

- Insteon Developer's Guide (2009), chapter 8, Insteon Command Set Tables and Insteon Command Database.
- The maintainer's direction, December 2026.
