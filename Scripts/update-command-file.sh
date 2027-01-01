#!/usr/bin/env bash
# Replaces InsteonProtocol's test copy of the command file with the Insteon device catalog's
# protocol/commands.json, which its definitions are tested against.
#
# Usage: Scripts/update-command-file.sh
set -euo pipefail

cd "$(dirname "$0")/.."

url="https://raw.githubusercontent.com/brandtdaniels/insteon-device-catalog/main/protocol/commands.json"
copy="Packages/InsteonProtocol/Tests/InsteonProtocolTests/Resources/commands.json"
download="$(mktemp)"
trap 'rm -f "$download"' EXIT

curl --fail --silent --show-error --output "$download" "$url"
chmod 644 "$download"
mv "$download" "$copy"
trap - EXIT
echo "Updated $copy"
