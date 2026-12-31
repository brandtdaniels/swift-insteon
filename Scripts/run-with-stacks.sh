#!/bin/sh
# Usage: Scripts/run-with-stacks.sh SECONDS COMMAND...
#
# Runs COMMAND and exits with its status. A command still running after SECONDS has stalled: the
# stacks of it and of every process it started are printed with lldb, then they are ended and the
# script exits 124. A job ended by its time limit leaves no trace of where it froze.
limit=$1
shift

# A process and everything it started, parents first.
tree() {
  echo "$1"
  for child in $(pgrep -P "$1"); do tree "$child"; done
}

"$@" &
command=$!
waited=0
while kill -0 "$command" 2>/dev/null; do
  if [ "$waited" -ge "$limit" ]; then
    echo "run-with-stacks: still running after $limit seconds: $*"
    processes=$(tree "$command")
    for process in $processes; do
      echo "run-with-stacks: process $process: $(tr '\0' ' ' < "/proc/$process/cmdline" 2>/dev/null)"
      timeout 60 lldb --batch -p "$process" -o 'thread backtrace all' -o detach 2>&1
    done
    # shellcheck disable=SC2086 # One argument for each process.
    kill -KILL $processes 2>/dev/null
    exit 124
  fi
  sleep 1
  waited=$((waited + 1))
done
wait "$command"
