# A person is asked once, by label and button

## Context

A person on the bench can't find a unit described by its age or place, can't follow "press the button", and makes a trip for each message that asks for one more thing.

## Decision

What a person plugs in and presses is one list that `bench-record ask` prints. It names each unit by the model and ID on its label and each press by its button, tap or hold, and count or duration, and it refuses a step that leaves one out. It reads its file only from outside a git repository.

## Consequences

- The command can't stop anyone writing a request by hand. The `bench-run` skill holds that part.
- The list holds IDs, so it is never pull request text.

## Sources

- `Tools/BenchRecord` and its tests.
- The maintainer's requirement that every press is asked for at once and named exactly.
