#!/bin/sh
# Shows that run-with-stacks.sh passes a command's status on, and that it prints the stacks of a
# stalled command's processes and ends them. Needs lldb and pgrep, so it runs on Linux.
run="$(dirname "$0")/run-with-stacks.sh"
fail() {
  echo "test-run-with-stacks: $1"
  echo "$output"
  exit 1
}

output=$("$run" 600 sh -c 'exit 7' 2>&1)
status=$?
[ "$status" -eq 7 ] || fail "a command that ends gave status $status, not its own 7"

# The stalled command is a shell with a child, which never ends by itself.
output=$("$run" 2 sh -c 'sleep 100000; true' 2>&1)
status=$?
[ "$status" -eq 124 ] || fail "a stalled command gave status $status, not 124"
[ "$(echo "$output" | grep -c 'frame #0')" -ge 2 ] || fail "the stacks of the command and its child were not both printed"
echo "test-run-with-stacks: passed"
