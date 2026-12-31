#!/usr/bin/env bash
# Runs clips through the app: run.sh <parakeet|cohereNano> <engine> <condition>... > results.txt
# Library logs (stderr) are dropped, because they land in the middle of results. The app prints bare file names, so the condition is put back in front.
set -euo pipefail
cd "$(dirname "$0")"
# HEYVEDU_BUILD picks another build folder, to compare two versions.
app="$PWD/../../build/${HEYVEDU_BUILD:-dd-fast}/Build/Products/Debug/HeyVedu Dev.app/Contents/MacOS/HeyVedu Dev"
speech=$1 engine=$2; shift 2
links=$(mktemp -d); trap 'rm -rf "$links"' EXIT
for condition in "$@"; do
  for clip in audio/clips/"$condition"/*.wav; do ln -s "$PWD/$clip" "$links/$condition@$(basename "$clip")"; done
done
"$app" --pipeline-benchmark "$speech" "$engine" "$links"/*.wav 2>/dev/null | sed -E 's/^([^ @]+)@([^ ]+\.wav: )/\1\/\2/'
