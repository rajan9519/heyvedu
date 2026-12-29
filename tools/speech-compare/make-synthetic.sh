#!/usr/bin/env bash
# Speaks every sentence with several macOS voices into synthetic/. Good for checking the
# tool; computer voices are much easier than people, so don't choose a model from them.
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p synthetic
for voice in Samantha Daniel Karen Moira Rishi Aman; do
  while IFS=$'\t' read -r id _ text; do
    [ -n "$id" ] && printf '%s\0%s\0%s\0' "$voice" "synthetic/$id-$voice.wav" "$text"
  done < sentences.tsv
done | xargs -0 -n 3 -P 4 sh -c '[ -s "$2" ] || say -v "$1" -o "$2" --data-format=LEI16@16000 "$3"' _
ls synthetic/*.wav | wc -l
