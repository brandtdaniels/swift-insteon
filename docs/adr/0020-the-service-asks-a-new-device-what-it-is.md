# The service asks a new device what it is

## Context

A device linked while the service was stopped, or by another tool, is in the modem's database and has
no identity. It showed as unidentified, and could not be used in a scene, until somebody pressed
Identify.

## Decision

After each connection the service sends an identify request, which writes nothing, to every listed
device that has no identity. It does not take the admission gate, so no operation is refused as busy
for it. An operation that starts while a request is on its way waits for the answer, so its messages
don't cross it, and the remaining devices are asked after the operation ends. Nothing is asked through
a network that gives out no databases.

## Consequences

The service sends a message to a device that nobody asked for. While the devices are being asked, an
operation that sends anything can wait as long as one silent device takes to be given up on. A device
that doesn't answer counts as silent and is asked again on the next connection. Trouble with the modem
ends the asking until then.
