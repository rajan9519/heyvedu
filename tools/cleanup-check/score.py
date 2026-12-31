#!/usr/bin/env python3
"""Score cleaned transcripts against cases.tsv.

    score.py raw [output.tsv]        write the table that --cleanup-selftest --transcripts reads
    score.py check <cleaned.tsv>...  print failures by category, and words nobody said

Run the Debug app on the raw table in between, from the repo root (Pro: dictationModelPro):

    "HeyVedu Dev.app/Contents/MacOS/HeyVedu Dev" --cleanup-selftest dictationModel \\
        --transcripts raw.tsv tools/speech-compare/terms.txt [--context formal]

A failed pattern is a prompt to read the line, not a verdict: patterns can be too strict.
"""
import re
import sys
from collections import Counter
from pathlib import Path


def cases():
    lines = (Path(__file__).parent / "cases.tsv").read_text().splitlines()
    for number, line in enumerate((l for l in lines if l and not l.startswith("#")), 1):
        category, text, *patterns = line.split("\t")
        keep, avoid = ([p for p in f.split(";;") if p] for f in (patterns + ["", ""])[:2])
        yield f"{category}-{number}", category, text, keep, avoid


def failures(output, keep, avoid):
    output = output.replace("’", "'")
    missing = [p for p in keep if not re.search(p, output, re.I)]
    # Case matters here: "sparkle" is fine where "Sparkle" is a wrongly inserted dictionary term.
    return [f"missing {p}" for p in missing] + [f"has {p}" for p in avoid if re.search(p, output)]


def new_words(source, output):
    """Words without digits that the transcript doesn't have."""
    split = lambda t: re.findall(r"[^\W\d_]+(?:'[^\W\d_]+)?", t.lower().replace("’", "'"))
    return [w for w in split(output) if w not in set(split(source))]


def main():
    if sys.argv[1:2] == ["raw"]:
        rows = ["clip\tsaid\ttranscript"] + [f"{i}\t{t}\t{t}" for i, _, t, _, _ in cases()]
        Path(sys.argv[2] if len(sys.argv) > 2 else "raw.tsv").write_text("\n".join(rows))
    elif sys.argv[1:2] == ["check"] and len(sys.argv) > 2:
        for path in sys.argv[2:]:
            cleaned = {r[0]: r[-1] for r in (l.split("\t") for l in Path(path).read_text().splitlines()[1:])}
            total, failed = Counter(), Counter()
            print(f"\n== {path}")
            for id, category, text, keep, avoid in cases():
                output = cleaned[id]
                total[category] += 1
                problems, extra = failures(output, keep, avoid), new_words(text, output)
                failed[category] += bool(problems)
                if problems or extra:
                    print(f"{'FAIL' if problems else 'new '} {id}: {text}\n       → {output}   {problems or extra}")
            for category in total:
                print(f"{category:18} {failed[category]:3} of {total[category]} failed")
            print(f"{'total':18} {sum(failed.values()):3} of {sum(total.values())} failed")
    else:
        sys.exit(__doc__)


if __name__ == "__main__":
    main()
