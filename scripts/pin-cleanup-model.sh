#!/usr/bin/env bash
# Pin a Vedu Scribe model to a Hugging Face commit. Downloads every file at that
# commit, hashes it, and rewrites that model's pinned block in DictationModelBackend.swift.
#   scripts/pin-cleanup-model.sh COMMIT [REPOSITORY]
# REPOSITORY is heyvedu/vedu-scribe-0.8b (Swift, the default) or heyvedu/vedu-scribe-2b (Pro).
# The next app release then downloads this revision and deletes the previous one.
set -euo pipefail

cd "$(dirname "$0")/.."
REVISION="${1:?Usage: scripts/pin-cleanup-model.sh COMMIT [REPOSITORY]}"
REPO="${2:-heyvedu/vedu-scribe-0.8b}"
SWIFT=HeyVedu/Pipeline/DictationModelBackend.swift
[[ "$REVISION" =~ ^[0-9a-f]{40}$ ]] || { echo "Use the full 40-character commit hash, not a branch or tag" >&2; exit 1; }
# Property, display name and download folder per repository. Never change a folder after
# shipping: installed apps would download the model again.
case "$REPO" in
  heyvedu/vedu-scribe-0.8b) PROPERTY=swiftModel; NAME="Vedu Scribe Swift"; FOLDER=vedu-scribe ;;
  heyvedu/vedu-scribe-2b) PROPERTY=proModel; NAME="Vedu Scribe Pro"; FOLDER=vedu-scribe-2b ;;
  *) echo "Unknown repository $REPO; add it to this script and to DictationModelBackend.Variant" >&2; exit 1 ;;
esac

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

curl -fsSL "https://huggingface.co/api/models/$REPO/tree/$REVISION" -o "$WORK/tree.json"
# The model card and git metadata aren't needed to load the model.
FILES=$(/usr/bin/python3 -c '
import json, sys
for entry in json.load(open(sys.argv[1])):
    if entry["type"] == "file" and entry["path"] not in ("README.md", ".gitattributes"):
        print(entry["path"])
' "$WORK/tree.json")
[[ -n "$FILES" ]] || { echo "No files found at $REPO@$REVISION" >&2; exit 1; }

ENTRIES=""
for name in $FILES; do
  echo "Downloading $name…"
  curl -fL --progress-bar "https://huggingface.co/$REPO/resolve/$REVISION/$name" -o "$WORK/file"
  size=$(stat -f %z "$WORK/file")
  sha=$(shasum -a 256 "$WORK/file" | cut -d' ' -f1)
  ENTRIES+="            .init(name: \"$name\", size: $size,
                  sha256: \"$sha\"),
"
done

BLOCK="    fileprivate nonisolated static let $PROPERTY = PinnedModel(
        displayName: \"$NAME\",
        folder: \"$FOLDER\",
        repository: \"$REPO\",
        revision: \"$REVISION\",
        files: [
${ENTRIES}        ]
    )" /usr/bin/python3 - "$SWIFT" "$REPO" <<'EOF'
import os, re, sys
path, repo = sys.argv[1], re.escape(sys.argv[2])
source = open(path).read()
pattern = rf"(// BEGIN PINNED MODEL {repo}\n).*?(\n\s*// END PINNED MODEL {repo}\n)"
updated, count = re.subn(pattern, lambda m: m.group(1) + os.environ["BLOCK"] + m.group(2), source, flags=re.S)
if count != 1:
    sys.exit(f"Pinned model markers for {sys.argv[2]} not found in {path}")
open(path, "w").write(updated)
EOF

echo "Pinned $REPO@$REVISION in $SWIFT. Build, test the download, then commit."
