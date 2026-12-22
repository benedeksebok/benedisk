#!/bin/zsh
# Tests file operations, renaming, ZIP and search, on the same volume and on a temporary disk image.
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p build
swiftc -swift-version 5 Sources/{FileOperation,PermanentDelete,FileItem,BatchRename,Archive,FileSearch}.swift Tests/main.swift -o build/tests

work=$(mktemp -d)
mkdir "$work/mnt"
trap 'hdiutil detach -quiet "$work/mnt" || true; rm -rf "$work"' EXIT
hdiutil create -quiet -size 300m -fs ExFAT -volname BENEDISK "$work/test.dmg"
hdiutil attach -quiet -nobrowse -mountpoint "$work/mnt" "$work/test.dmg"
build/tests "$work/mnt"
