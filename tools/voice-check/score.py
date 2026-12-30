#!/usr/bin/env python3
"""Score --pipeline-benchmark output for the voice clips.

    score.py <results.txt>...            table per condition: words misheard, and dictations with a wrong fact after cleanup
    score.py --speakers <results.txt>... the same per speaker
    score.py --failures <condition> <results.txt>   every wrong fact in one condition ("clean", "cafe-3dB", …)

Results come from: HeyVedu Dev --pipeline-benchmark <parakeet|cohereNano> <engine> audio/clips/*/*.wav
Paths must be absolute or relative to where the app starts; keep the condition folder in the path.
"""
import re
import sys
from collections import defaultdict
from pathlib import Path

from prompts import rows, script

# Both models hear the same wrong time in the clean recording, so the recording is probably wrong.
SKIPPED = {"rahul-7", "chris-6"}
FILLERS = {"um", "uh", "hmm", "mm", "er", "ah"}
UNITS = "zero one two three four five six seven eight nine ten eleven twelve thirteen fourteen fifteen sixteen " \
        "seventeen eighteen nineteen".split()
TENS = "twenty thirty forty fifty sixty seventy eighty ninety".split()


def cases():
    found = {}
    for speaker, *_ in rows("speakers.tsv"):
        for number, row in enumerate(script(speaker), 1):
            found[f"{speaker}-{number}"] = (row + ["", ""])[1:4]
    for name, _, *rest in rows("expressive.tsv"):
        found[name] = (rest + ["", ""])[:3]
    return found


def words(text):
    """Lowercase words without fillers; figures are left out, since models write them differently (facts check them)."""
    number = set(UNITS + TENS + "hundred thousand million billion lakh percent dollars and oh p m pm first".split())
    split = re.findall(r"[a-z]+(?:'[a-z]+)?", text.lower().replace("’", "'"))
    return [w for w in split if w not in number and w not in FILLERS]


def distance(a, b):
    row = list(range(len(b) + 1))
    for i, x in enumerate(a, 1):
        previous, row[0] = row[0], i
        for j, y in enumerate(b, 1):
            previous, row[j] = row[j], min(row[j] + 1, row[j - 1] + 1, previous + (x != y))
    return row[-1]


def problems(text, keep, avoid):
    text = text.replace("’", "'")
    split = lambda patterns: [p for p in patterns.split(";;") if p]
    return ([f"missing {p}" for p in split(keep) if not re.search(p, text, re.I)]
            + [f"has {p}" for p in split(avoid) if re.search(p, text)])


def results(path):
    """(condition, clip, heard, output); the app prints file names only, so clips are matched by order per name."""
    text = Path(path).read_text()
    return re.findall(r"^(\S+)/(\S+)\.wav: .*\n  HEARD: (.*)\n  OUT: (.*)", text, re.M)


def main():
    args = sys.argv[1:]
    mode = args.pop(0) if args and args[0].startswith("--") else ""
    only = args.pop(0) if mode == "--failures" else None
    known = cases()
    for path in args:
        wrong, total, bad, count = (defaultdict(int) for _ in range(4))
        for condition, clip, heard, output in results(path):
            if clip in SKIPPED:
                continue
            spoken, keep, avoid = known[clip]
            found = problems(output, keep, avoid)
            if only and condition == only and found:
                print(f"{clip}: {spoken}\n   heard {heard}\n   out   {output}\n   {found}")
            key = clip.split("-")[0] if mode == "--speakers" else condition
            reference = words(spoken)
            wrong[key] += distance(reference, words(heard))
            total[key] += len(reference)
            bad[key] += bool(found)
            count[key] += 1
        if not only:
            print(f"\n== {path}\n{'':14}{'words wrong':>12}{'fact wrong':>14}")
            for key in sorted(count, key=lambda k: wrong[k] / total[k]):
                print(f"{key:14}{wrong[key] / total[key]:>11.1%}{bad[key]:>8} of {count[key]}")
            print(f"{'all':14}{sum(wrong.values()) / sum(total.values()):>11.1%}{sum(bad.values()):>8} of {sum(count.values())}")


main()
