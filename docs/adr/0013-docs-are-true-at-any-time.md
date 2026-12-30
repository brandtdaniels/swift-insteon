# Docs are true at any time

## Context

Run reports and status notes in the repository went stale, and agent sessions then followed them as rules.

## Decision

A Markdown file says what the repository is now. `repo-check timeless-docs` refuses a file named as a report, results or status note or with a date, and a date in prose. A date inside a fenced code block is example data. The one date that is a fact of the protocol is allowed in the file that states it.

## Consequences

- What happened on a run goes in the pull request.
- Another protocol date is added to the check with the file that states it.

## Sources

- The check, in `Tools/RepoChecks`.
