#!/bin/sh
# The speaking quality test: scripted meetings (Tests/Quality/*.txt) spoken with macOS's say
# voices, run through the real models, scored against the script. Fails when a score is past
# Tests/Quality/limits.json. Usage: scripts/quality.sh [report.json]   (default .build/quality-report.json)
# Downloads the speech models (about 2.5 GB) the first time; then takes under a minute.
set -e
cd "$(dirname "$0")/.."
swift build -c release --product overhear-probe
exec .build/release/overhear-probe quality --report "${1:-.build/quality-report.json}"
