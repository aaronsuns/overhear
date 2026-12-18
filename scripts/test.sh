#!/bin/sh
# Runs the test suite. The extra paths let Swift Testing work with the
# Command Line Tools alone (no Xcode); they are harmless when Xcode is installed.
set -e
DEV=$(xcode-select -p)
F="$DEV/Library/Developer/Frameworks"
L="$DEV/Library/Developer/usr/lib"
exec swift test \
  -Xswiftc -F"$F" -Xlinker -F"$F" \
  -Xlinker -rpath -Xlinker "$F" -Xlinker -rpath -Xlinker "$L" "$@"
