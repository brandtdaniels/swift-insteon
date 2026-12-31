# A device test covers every command, for one firmware version

## Context

Which commands a device supports can change between firmware versions. A test of some commands reads like a test of the device, and a result on one version gets read as a result for the next.

## Decision

A device test covers every command the catalog lists for the device, and its results belong to the one firmware version the device reported. `bench-record` refuses its unlink step, its report and the catalog's support record while any item is unmarked. Only a passed item is supported; an item the device was never sent is not tested.

## Consequences

- Nothing is carried from one firmware version to another.
- The catalog refuses a partial record too (its `commandSupport`).

## Sources

- `Tools/BenchRecord` and its tests.
- The maintainer's requirement that support is recorded per firmware version.
