# The service restores a lost link without a plan

## Context

A device can lose its record of the modem while the modem still holds records for it. An i2CS device then refuses every command as not linked, and a person who added it has to link it again by hand.

## Decision

When a device refuses a command as not linked and the modem's ALL-Link database holds records for it, the service makes those links again with Enter Linking Mode, writes the catalog's link data into the device, asks the command once more and reports the repair. It asks no consent. The records on the modem are the consent: they say a person added the device, and removing a device deletes them.

## Consequences

- A device the modem holds no record for, or whose identity the service does not hold, is never linked.
- The command is asked a second time only after a refusal, which says the device did nothing, so nothing is repeated.
- A repair that comes to nothing is not tried again for ten minutes, or until a command to that device succeeds.
- Any client that may send a command, and any schedule, can cause these writes, without the `admin` scope.
- A device that was factory reset while the modem kept its records is linked again at the next command.
- Scene links are not restored, and a Hub Pro is never written.
- An i2CS on/off module running firmware 0x48 took a remote link from a modem it had forgotten. Other devices are unverified.
- That module answered a status request without a link, so a status request does not always show the loss.

## Sources

- Issue raised by the project owner: link repair should be automatic.
