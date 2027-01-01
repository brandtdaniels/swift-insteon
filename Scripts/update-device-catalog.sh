#!/usr/bin/env bash
# Replaces InsteonDeviceCatalog's copy of the Insteon device catalog and its manifest with the
# published ones, after checking the catalog against the SHA-256 in the manifest. Then it runs
# Scripts/update-command-file.sh, so each refresh also tests the core against the command file.
#
# The package reads only catalogs with the MAJOR.MINOR of the copy it ships with, so a new
# MAJOR.MINOR is a change of format: check the package's decoding against it before shipping.
#
# Usage: Scripts/update-device-catalog.sh
set -euo pipefail

cd "$(dirname "$0")/.."

base="https://brandtdaniels.github.io/insteon-device-catalog/v0"
resources="Packages/InsteonDeviceCatalog/Sources/InsteonDeviceCatalog/Resources"
download="$(mktemp)"
manifest="$(mktemp)"
trap 'rm -f "$download" "$manifest"' EXIT

# The repository's own tool reads the manifests. REPO_CHECK can name a built repo-check instead.
repo_check() {
  if [ -n "${REPO_CHECK:-}" ]; then
    "$REPO_CHECK" "$@"
  else
    swift run --quiet --package-path Tools/RepoChecks repo-check "$@"
  fi
}

curl --fail --silent --show-error --output "$manifest" "$base/manifest.json"
fields="$(repo_check catalog-manifest "$manifest")"
read -r expected version <<< "$fields"

curl --fail --silent --show-error --output "$download" "$base/catalog.json"

if command -v sha256sum > /dev/null; then
  actual="$(sha256sum "$download" | cut -d ' ' -f 1)"
else
  actual="$(shasum -a 256 "$download" | cut -d ' ' -f 1)"
fi

if [ "$actual" != "$expected" ]; then
  echo "catalog.json doesn't match the manifest's SHA-256" >&2
  exit 1
fi

# A copy that isn't there yet has no MAJOR.MINOR to compare with. Any other failure stops the script.
previous=""
if [ -f "$resources/manifest.json" ]; then
  previous="$(repo_check catalog-manifest "$resources/manifest.json" --field version)"
fi

chmod 644 "$download" "$manifest"
mv "$download" "$resources/catalog.json"
mv "$manifest" "$resources/manifest.json"
trap - EXIT
echo "Updated $resources/catalog.json and manifest.json to version $version"

if [ -n "$previous" ] && [ "${previous%.*}" != "${version%.*}" ]; then
  echo "The catalog's MAJOR.MINOR changed from ${previous%.*} to ${version%.*}: check that the package reads the new format." >&2
fi

Scripts/update-command-file.sh
