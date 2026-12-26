#!/usr/bin/env bash
# Unpacks a server package and runs what's in it, on a machine that needs no Swift. The server is
# given a Hub address nothing answers and passwords made up here, so it reaches no real Hub.
#
# Usage: Scripts/test-server-package.sh ARCHIVE [PORT]
set -euo pipefail

fail() {
  echo "test-server-package: $1" >&2
  exit 1
}

archive="${1:?give the archive to test}"
port="${2:-8931}"
work="$(mktemp -d)"
server=""

cleanup() {
  # The server saves as it stops, so wait for it before removing where it saves.
  if [ -n "$server" ]; then
    kill "$server" 2> /dev/null || true
    wait "$server" 2> /dev/null || true
  fi

  rm -rf "$work"
}

trap cleanup EXIT

tar -xzf "$archive" -C "$work"
roots=("$work"/*)
[ "${#roots[@]}" -eq 1 ] || fail "the archive should hold one directory"
root="${roots[0]}"

for program in insteon insteon-server insteon-notifier insteon-health-ping insteon-mcp; do
  [ -x "$root/bin/$program" ] || fail "bin/$program is missing"
done

[ -f "$root/LICENSE" ] || fail "LICENSE is missing"
licenses=(hummingbird-LICENSE swift-nio-LICENSE swift-crypto-LICENSE)
[ "$(uname)" != Linux ] || licenses+=(swift-LICENSE ICU-LICENSE)

for license in "${licenses[@]}"; do
  found=("$root/licenses/$license"*)
  [ -f "${found[0]}" ] || fail "the license $license is missing"
done

for program in insteon insteon-server insteon-notifier insteon-health-ping insteon-mcp; do
  env -i HOME="$work" "$root/bin/$program" --help > /dev/null || fail "$program --help failed"

  # A Mac without Xcode has only the system's libraries and the ones the package brings.
  if [ "$(uname)" = Darwin ]; then
    while read -r library _; do
      case "$library" in
        /usr/lib/* | /System/*) ;;
        @rpath/*) [ -f "$root/bin/${library#@rpath/}" ] || fail "$program needs $library, which isn't in the package" ;;
        *) fail "$program needs a library from the machine that built it: $library" ;;
      esac
    done < <(otool -L "$root/bin/$program" | tail -n +2)
  fi
done

secret="$(head -c 32 /dev/urandom | od -An -tx1 | tr -d ' \n')"

(
  umask 077
  printf 'INSTEON_HUB_HOST=192.168.255.254\nINSTEON_HUB_USERNAME=user\nINSTEON_HUB_PASSWORD=unused\nINSTEON_GATEWAY_PASSWORD=%s\n' "$secret" > "$work/env"
)

mkfifo "$work/log"
# Nothing from the caller's environment goes in: a Hub set there would win over the made-up one.
env -i HOME="$work" XDG_CACHE_HOME="$work/cache" XDG_CONFIG_HOME="$work/config" XDG_STATE_HOME="$work/state" \
  "$root/bin/insteon-server" --env-file "$work/env" --port "$port" > "$work/log" 2>&1 &
server=$!

# Held open to the end, so the server can keep writing its log.
exec 4< "$work/log"

catalog=""
listening=""

# The time limit on each read is only a ceiling: it turns a server that hangs into a failure.
while IFS= read -r -t 60 line <&4; do
  echo "$line"

  case "$line" in
    *"bundled Insteon device catalog"*) catalog=yes ;;
    *"listening on"*)
      listening=yes
      break
      ;;
  esac
done

[ -n "$listening" ] || fail "the server didn't start listening"
[ -n "$catalog" ] || fail "the server didn't read the device catalog it was packaged with"

exec 3<> "/dev/tcp/127.0.0.1/$port"
printf 'GET /api/v1/health HTTP/1.1\r\nHost: 127.0.0.1\r\nConnection: close\r\n\r\n' >&3
IFS= read -r -t 30 status <&3

case "$status" in
  *" 401 "*) ;;
  *) fail "a request with no credential should be refused, but got: $status" ;;
esac

echo "test-server-package: the package runs"
