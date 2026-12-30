#!/usr/bin/env bash
# Copies the recordings and results to a folder outside the repo, so `git clean` or deleting the checkout can't lose
# them. Never deletes from the backup. The noisy clips are left out: build.py makes the same ones again.
#   backup.sh            save
#   backup.sh restore    copy back whatever is missing here
set -euo pipefail
cd "$(dirname "$0")"
backup="${HEYVEDU_RECORDINGS:-$HOME/dev/heyvedu-voice-recordings}"
if [ "${1:-}" = restore ]; then
  mkdir -p audio
  rsync -a --ignore-existing "$backup/" audio/
  echo "Restored from $backup; now run: uv run build.py"
else
  mkdir -p "$backup"
  rsync -a --exclude /clips --exclude .DS_Store audio/ "$backup/"
  echo "Saved to $backup ($(find "$backup" -type f | wc -l | tr -d ' ') files, $(du -sh "$backup" | cut -f1 | tr -d ' '))"
fi
