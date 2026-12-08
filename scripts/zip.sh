#!/bin/bash

set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."
export PATH="$PWD/node_modules/.bin:$PATH"

mkdir -p .output
rm -rf .output/*

echo "Zipping extension..."
wxt zip -b firefox

BUILD_DIR=".output/atbc"
SOURCES_ZIP=".output/atbc-sources.zip"
[ -d "$BUILD_DIR" ] || {
	echo "Error: Extension build not found at $BUILD_DIR" >&2
	exit 1
}
[ -f "$SOURCES_ZIP" ] || {
	echo "Error: Sources zip not found at $SOURCES_ZIP" >&2
	exit 1
}

echo "Validating sources zip..."
SOURCES_DIR=$(mktemp -d)
trap 'rm -rf "$SOURCES_DIR"' EXIT
unzip -q "$SOURCES_ZIP" -d "$SOURCES_DIR"

(
	cd "$SOURCES_DIR"
	bun install --frozen-lockfile
	wxt build -b firefox
)

SOURCES_BUILD_DIR="$SOURCES_DIR/.output/atbc"
[ -d "$SOURCES_BUILD_DIR" ] || {
	echo "Error: No build output at $SOURCES_BUILD_DIR" >&2
	exit 1
}

diff -ur "$BUILD_DIR" "$SOURCES_BUILD_DIR"
echo "Success: Extension build and sources zip match."
