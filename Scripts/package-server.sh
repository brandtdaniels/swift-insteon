#!/usr/bin/env bash
# Builds the server and the programs that go with it for release, and packs them into
# OUTPUT/NAME.tar.gz, so the computer that runs them needs no Swift. On Linux the Swift runtime is
# linked into each program, which then needs only libcurl from the system.
#
# Usage: Scripts/package-server.sh NAME [OUTPUT]
set -euo pipefail

name="${1:?give the package a name, such as insteon-server-linux-x86_64}"
output="${2:-dist}"

mkdir -p "$output"
output="$(cd "$output" && pwd)"

cd "$(dirname "$0")/.."

# A release has the dependency versions the repository reviewed, never newly resolved ones.
flags=(-c release --force-resolved-versions)
[ "$(uname)" != Linux ] || flags+=(--static-swift-stdlib)

staging="$(mktemp -d)"
trap 'rm -rf "$staging"' EXIT
root="$staging/$name"
mkdir -p "$root/bin" "$root/service" "$root/licenses"

# Puts the Swift libraries a Mac program needs, and an older macOS doesn't have, beside it, such
# as the ones that bring newer language features back. Takes the program. The system's own copy
# is still found first where there is one.
bring_libraries() {
  local program="$1" toolchain library name found

  toolchain="$(dirname "$(dirname "$(xcrun --find swiftc)")")/lib"

  for library in $(otool -L "$program" | awk '$1 ~ /^@rpath\// { print $1 }'); do
    name="${library#@rpath/}"
    found="$(find "$toolchain" -path "*/macosx/$name" | sort | head -n 1)"

    if [ -z "$found" ]; then
      echo "package-server: $(basename "$program") needs $name, which isn't in $toolchain" >&2
      exit 1
    fi

    install -m 755 "$found" "$root/bin/$name"

    if [[ "$(otool -l "$program")" != *"path @executable_path "* ]]; then
      install_name_tool -add_rpath @executable_path "$program"
    fi
  done
}

# Copies the programs named after the package path, with the catalog's bundle beside them.
add() {
  local package="$1" build program bundle
  shift

  for program in "$@"; do
    swift build --package-path "$package" "${flags[@]}" --product "$program"
  done

  build="$(swift build --package-path "$package" "${flags[@]}" --show-bin-path)"

  for program in "$@"; do
    install -m 755 "$build/$program" "$root/bin/$program"
    strip "$root/bin/$program"

    if [ "$(uname)" = Darwin ]; then
      bring_libraries "$root/bin/$program"
      # Changing a program breaks the signature macOS on Apple silicon needs to run it at all.
      codesign --force --sign - "$root/bin/$program"
    fi
  done

  # The Swift Package Manager names the bundle .bundle on macOS and .resources on Linux.
  for bundle in "$build"/swift-insteon_InsteonDeviceCatalog.{bundle,resources}; do
    [ ! -d "$bundle" ] || cp -R "$bundle" "$root/bin/"
  done

  # The licenses of what was linked in have to travel with the programs.
  # Code copied into a dependency keeps its license further down, so every one is taken, named
  # for where it was.
  local checkouts="$package/.build/checkouts" file relative
  while IFS= read -r file; do
    relative="${file#"$checkouts"/}"
    # Not cp: some checkouts are read only, and the second package brings the same ones again.
    install -m 644 "$file" "$root/licenses/${relative//\//-}"
  done < <(find "$checkouts" -type f \( -iname 'LICENSE*' -o -iname 'NOTICE*' \))
}

add . insteon
add Packages/InsteonServer insteon-server insteon-notifier insteon-health-ping insteon-mcp

# On Linux the Swift runtime, Foundation and ICU are linked in too, not just the dependencies.
if [ "$(uname)" = Linux ]; then
  # A toolchain manager puts a link or a shim on the path, so ask Swift where its toolchain is.
  runtime="$(swift -print-target-info | sed -n 's/.*"runtimeResourcePath": "\(.*\)\/lib\/swift".*/\1/p')"
  cp "$runtime/share/swift/LICENSE.txt" "$root/licenses/swift-LICENSE.txt"
  cp Scripts/licenses/ICU-LICENSE "$root/licenses/"
fi

cp LICENSE "$root/"
cp Packages/InsteonServer/Deployment/* "$root/service/"

tar -czf "$output/$name.tar.gz" -C "$staging" "$name"
echo "$output/$name.tar.gz"
