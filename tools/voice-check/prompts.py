#!/usr/bin/env python3
"""Print each speaker's script for ElevenLabs Flash v2.5: 2.5 s gaps, so it can be split again."""
from pathlib import Path

HERE = Path(__file__).parent
rows = lambda n: [l.split("\t") for l in (HERE / n).read_text().splitlines() if l and l[0] != "#"]


def script(speaker):
    return [r for r in rows("sentences.tsv") if r[0] in ("all", speaker)]


if __name__ == "__main__":
    for name, voice, about in rows("speakers.tsv"):
        print(f"{name} {voice} ({about})\n" + ' <break time="2.5s" /> '.join(r[1] for r in script(name)) + "\n")
