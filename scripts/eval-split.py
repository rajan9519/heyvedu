#!/usr/bin/env python3
"""Compare ways of choosing where to cut a long dictation, using the released Scribe models.

  current  fill each chunk up to the token budget, then cut (what SentenceChunker does)
  phrase   like current, but never start a chunk with a correction phrase ("sorry", "actually", ...)
  scribe   clean a few sentences around the cut together and separately; if the words differ,
           the cut breaks something, so try one sentence earlier

Two stages:
  window  is a cut between sentences A and B flagged? Corrections should be, ordinary text shouldn't.
  notes   ~400-token notes built so the current splitter cuts right before the correction.

Model output only: the app's NameGuard, LostWords and SpokenAmounts steps are not applied, and
sentences are given rather than found by NLTokenizer. Decoding is greedy, so runs repeat exactly.

Run with the training repo's environment (needs mlx_lm):
  ../local-dictation-cleanup-training/.venv-train/bin/python scripts/eval-split.py --model swift --out swift.json
"""
import argparse
import json
import random
import re
import statistics
import time
from pathlib import Path

from mlx_lm import generate, load

MODELS = Path.home() / "Library/Application Support/HeyVedu/Models"
FOLDERS = {"swift": "vedu-scribe", "pro": "vedu-scribe-2b"}
SYSTEM = "Clean up this dictation."
BUDGET = 400
SIDE = 2       # sentences checked on each side of a cut
MAX_TRIES = 4  # cuts tried before falling back to the original one

# (sentence, correction, pattern that must be gone, pattern that must be there)
PHRASED = [
    ("Set the width to fifteen millimeters.", "Sorry, I meant fifty millimeters.", r"\b15\b|fifteen", r"\b50\b|fifty"),
    ("The demo is on Tuesday.", "Actually, it is on Thursday.", r"tuesday", r"thursday"),
    ("Send the contract to Maria.", "No, send it to Elena.", r"maria", r"elena"),
    ("We need twelve chairs for the event.", "Wait, we need twenty chairs.", r"\b12\b|twelve", r"\b20\b|twenty"),
    ("Book the flight to Denver.", "I mean Dallas.", r"denver", r"dallas"),
    ("Paint the door green.", "No wait, paint it blue.", r"green", r"blue"),
    ("The rent is due on the third.", "Sorry, the fifth.", r"\b3rd\b|third", r"\b5th\b|fifth"),
    ("Order the large pizza.", "Actually, make it a medium.", r"large", r"medium"),
    ("Call the plumber at nine.", "I meant ten.", r"\b9\b|nine", r"\b10\b|\bten\b"),
    ("The train leaves from platform six.", "Scratch that, platform eight.", r"\b6\b|\bsix\b", r"\b8\b|eight"),
]
UNPHRASED = [
    ("Put the meeting at two thirty.", "Make that three thirty.", r"2:30|two thirty", r"3:30|three thirty"),
    ("The parcel goes to Boston.", "Correction, it goes to Austin.", r"boston", r"austin"),
    ("Invite Priya to the review.", "Oops, not Priya, invite Anita.", r"priya", r"anita"),
    ("Use the red folder.", "Let me rephrase, use the yellow folder.", r"\bred\b", r"yellow"),
    ("The budget is forty dollars.", "Rather, sixty dollars.", r"\b40\b|forty", r"\b60\b|sixty"),
    ("We ship on Monday.", "Hmm, let's say Friday instead.", r"monday", r"friday"),
    ("Add two cups of sugar.", "Oh, it should be one cup of sugar.", r"\b2\b|\btwo\b", r"\b1\b|\bone\b"),
    ("The password hint is the cat.", "My mistake, the hint is the dog.", r"\bcat\b", r"\bdog\b"),
    ("Park on the left side.", "Or rather the right side.", r"\bleft\b", r"\bright\b"),
    ("The class starts in March.", "My bad, it starts in April.", r"march", r"april"),
]
# A sentence sits between the mistake and its correction.
DISTANT = [
    ("Set the oven to ninety degrees.", "The tray goes on the top shelf.", "Sorry, I meant set the oven to eighty degrees.", r"\b90\b|ninety", r"\b80\b|eighty"),
    ("The visit is in June.", "My sister is coming too.", "Actually, the visit is in July.", r"june", r"july"),
    ("Ask Victor for the keys.", "They are in the office.", "No wait, ask Martin for the keys.", r"victor", r"martin"),
    ("Buy the silver lamp.", "It goes in the hallway.", "I mean buy the golden lamp.", r"silver", r"golden"),
]
# Ordinary neighbours: a cut here does no harm. The first ten start like a correction.
ORDINARY = [
    ("I finally read your message.", "Sorry for the slow reply."),
    ("We tried the new cafe.", "Actually, the coffee was excellent."),
    ("I checked the whole building.", "No one was there."),
    ("The kettle is on.", "Wait for it to boil before you pour."),
    ("She did not enjoy the play.", "I mean the acting was poor and the seats were hard."),
    ("The shop was closed.", "No parking was allowed outside either."),
    ("He forgot the tickets.", "Sorry to say we missed the show."),
    ("The engine sounds rough.", "Actually fixing it will take a mechanic."),
    ("Did you see the garden?", "No flowers have opened yet."),
    ("The queue was long.", "Wait times are worse on weekends."),
    ("The report is finished.", "Please share it with the finance team."),
    ("Our landlord came by.", "He looked at the broken heater."),
    ("The kids are asleep.", "Keep the music down."),
    ("I spoke with the bank.", "They want a signed form."),
    ("The bridge is closed for repairs.", "Traffic goes through the old town."),
    ("We planted tomatoes.", "They need water every morning."),
    ("The printer is out of ink.", "Can you order more?"),
    ("Her train was late.", "She still made it to the wedding."),
    ("The software update failed.", "Restart the computer and try again."),
    ("The soup needs salt.", "The bread is perfect."),
]
# No numbers, names or colours used above, so the patterns only match the test sentences.
FILLER = [
    "The neighbours are having their roof repaired this week.",
    "Um, I think the kitchen sink is leaking again.",
    "We should bring snacks for the long drive.",
    "The museum has a new exhibit about ancient ships.",
    "My laptop battery drains really quickly these days.",
    "The weather looks fine for the whole weekend.",
    "I walked through the park after lunch.",
    "The library extended its opening hours for students.",
    "You know, the new chairs are surprisingly comfortable.",
    "Somebody forgot an umbrella near the front desk.",
    "The garden smells wonderful after the rain.",
    "Our team finished the survey ahead of schedule.",
    "The bakery around the corner sells fresh rolls.",
    "I need to clean the garage before winter.",
    "The fox chased a squirrel across the lawn.",
    "Uh, the lights in the corridor keep flickering.",
    "They replaced the carpet in the waiting room.",
    "The concert was louder than we expected.",
    "My uncle is learning to play the violin.",
    "The river was calm when we crossed it.",
    "There is a faint line near the edge of the drawing.",
    "The recipe calls for butter and a little cinnamon.",
    "We took the scenic route through the mountains.",
    "The students asked thoughtful questions after the talk.",
    "I watered the plants on the balcony.",
    "The elevator was out of service all afternoon.",
    "Our cousins are moving to a smaller house.",
    "The soup at that restaurant is always good.",
    "He wrote a long letter to his grandmother.",
    "The cinema is showing old films this month.",
    "I lost my gloves somewhere on the bus.",
    "The gym is quiet early in the day.",
    "She painted the fence with her brother.",
    "The phone kept ringing during dinner.",
    "We found a good spot near the lake.",
    "The window in the bedroom does not close properly.",
    "The teacher praised the class for their patience.",
    "I forgot to charge the camera.",
    "The market was crowded but cheerful.",
    "Our flight was smooth and the crew was kind.",
    "The blanket is warm.",
    "It rained.",
    "The tea is ready.",
    "Birds were singing.",
    "The road was empty and very dark.",
]
# Extra filler for the long notes only, so the window stage keeps its sentences.
NOTE_FILLER = FILLER + [
    "The hotel breakfast had plenty of fruit and pastries.",
    "My bicycle needs a new chain before the next trip.",
    "The meeting room was warmer than usual this afternoon.",
    "A friend recommended a podcast about deep sea animals.",
    "The ferry ride took longer because of the strong wind.",
    "They are planning a small party for the new manager.",
    "I found an old photograph inside a borrowed book.",
    "The shelves in the pantry are finally organised.",
    "The children built a huge castle out of sand.",
    "Um, the instructions for the tent were hard to follow.",
    "The local theatre is looking for volunteers.",
    "We listened to the radio while cooking dinner.",
    "The path behind the school is muddy after the storm.",
    "My grandfather tells wonderful stories about the sea.",
    "The coffee machine in the office is working again.",
    "She is writing an article about city gardens.",
]
PHRASE_RULE = re.compile(r"^(sorry|actually|no|wait|i mean|i meant|scratch that)\b", re.I)


def words(text):
    return re.findall(r"[a-z0-9:.']*[a-z0-9]", text.lower().replace("’", "'"))


class Scribe:
    def __init__(self, name):
        revisions = [p for p in (MODELS / FOLDERS[name]).iterdir() if (p / "config.json").exists()]
        assert len(revisions) == 1, revisions
        self.path = revisions[0]
        self.model, self.tok = load(str(self.path))
        self.cache = {}

    def count(self, text):
        return len(self.tok.encode(text, add_special_tokens=False))

    def clean(self, text):
        text = text.lower()
        if text not in self.cache:
            chat = [{"role": "system", "content": SYSTEM}, {"role": "user", "content": text}]
            prompt = self.tok.apply_chat_template(
                chat, tokenize=False, add_generation_prompt=True, enable_thinking=False)
            out = generate(self.model, self.tok, prompt=self.tok.encode(prompt, add_special_tokens=False),
                           max_tokens=-(-self.count(text) * 14 // 10) + 48, verbose=False)
            self.cache[text] = out.replace("<think>", "").replace("</think>", "").strip()
        return self.cache[text]

    def check(self, sentences, cut):
        """(cut is unsafe, cleaned together, cleaned separately)"""
        left = " ".join(sentences[max(0, cut - SIDE):cut])
        right = " ".join(sentences[cut:cut + SIDE])
        together = self.clean(left + " " + right)
        separate = self.clean(left) + " " + self.clean(right)
        return words(together) != words(separate), together, separate


def split(sentences, scribe, unsafe):
    """Chunks as lists of sentences. `unsafe(sentences, cut)` rejects a cut before sentences[cut]."""
    chunks, start, tries = [], 0, []
    while scribe.count(" ".join(sentences[start:])) > BUDGET:
        end = start + 1
        while scribe.count(" ".join(sentences[start:end + 1])) <= BUDGET:
            end += 1
        cut, tried = end, 0
        while cut > start + 1 and tried < MAX_TRIES and unsafe(sentences, cut):
            cut, tried = cut - 1, tried + 1
        if tried == MAX_TRIES or (cut == start + 1 and tried):
            cut = end  # nothing nearby was safe
        tries.append(tried)
        chunks.append(sentences[start:cut])
        start = cut
    return chunks + [sentences[start:]], tries


def right(text, gone, there):
    text = text.lower()
    return not re.search(gone, text) and bool(re.search(there, text))


def window_stage(scribe):
    rng, results = random.Random(1), []
    cases = [("phrased", [a, b], 1, g, t) for a, b, g, t in PHRASED]
    cases += [("unphrased", [a, b], 1, g, t) for a, b, g, t in UNPHRASED]
    cases += [("distant", [a, m, b], 2, g, t) for a, m, b, g, t in DISTANT]
    cases += [("ordinary-tricky" if i < 10 else "ordinary", [a, b], 1, None, None)
              for i, (a, b) in enumerate(ORDINARY)]
    for kind, core, offset, gone, there in cases:
        before, after = rng.sample(FILLER, 2)
        sentences = [before] + core + [after]
        flagged, together, separate = scribe.check(sentences, 1 + offset)
        results.append({
            "kind": kind, "pair": core, "scribe_flags": flagged,
            "phrase_flags": bool(PHRASE_RULE.match(core[offset])),
            "together_right": right(together, gone, there) if gone else None,
            "separate_right": right(separate, gone, there) if gone else None,
            "together": together, "separate": separate})
    return results


def build_note(scribe, core, cut_at, rng):
    """Filler + core, so the budget runs out exactly before core[cut_at]."""
    for _ in range(5000):
        pool = rng.sample(NOTE_FILLER, len(NOTE_FILLER))
        head, tail = [], pool[-2:]
        for sentence in pool[:-2]:
            if scribe.count(" ".join(head + [sentence] + core[:cut_at])) <= BUDGET:
                head.append(sentence)
        if scribe.count(" ".join(head + core[:cut_at + 1])) > BUDGET:
            return head + core + tail
    raise RuntimeError(f"no note fits {core}")


def notes_stage(scribe, limit):
    rng, results = random.Random(2), []
    half = limit // 2
    cases = [("phrased", *c) for c in PHRASED[:half]] + [("unphrased", *c) for c in UNPHRASED[:half]]
    for kind, a, b, gone, there in cases:
        note = build_note(scribe, [a, b], 1, rng)
        row = {"kind": kind, "pair": [a, b]}
        methods = {
            "current": lambda s, c: False,
            "phrase": lambda s, c: bool(PHRASE_RULE.match(s[c])),
            "scribe": lambda s, c: scribe.check(s, c)[0],
        }
        for name, unsafe in methods.items():
            chunks, tries = split(note, scribe, unsafe)
            out = " ".join(scribe.clean(" ".join(c)) for c in chunks)
            row[name] = {"right": right(out, gone, there), "tries": tries,
                         "tokens": [scribe.count(" ".join(c)) for c in chunks],
                         "length_ratio": round(len(words(out)) / len(words(" ".join(note))), 2), "out": out}
        results.append(row)
    return results


def latency_stage(scribe):
    """Seconds per cut checked (three short cleanups), on text not cached by other stages."""
    scribe.clean("Warm up the model.")
    rng, times = random.Random(3), []
    for _ in range(12):
        sentences = rng.sample(FILLER, 4)
        scribe.cache.clear()
        started = time.perf_counter()
        scribe.check(sentences, 2)
        times.append(time.perf_counter() - started)
    return {"median": round(statistics.median(times), 2), "max": round(max(times), 2)}


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--model", choices=FOLDERS, required=True)
    parser.add_argument("--stage", choices=["window", "notes", "latency"], action="append")
    parser.add_argument("--notes", type=int, default=12, help="how many long notes (max 20)")
    parser.add_argument("--out", required=True)
    args = parser.parse_args()
    stages = args.stage or ["window", "notes", "latency"]
    for *_, gone, there in PHRASED + UNPHRASED + DISTANT:
        assert not re.search(f"{gone}|{there}", " ".join(NOTE_FILLER).lower()), (gone, there)

    scribe = Scribe(args.model)
    report = {"model": args.model, "revision": scribe.path.name}
    if "window" in stages:
        rows = report["window"] = window_stage(scribe)
        for kind in dict.fromkeys(r["kind"] for r in rows):
            group = [r for r in rows if r["kind"] == kind]
            line = f"{args.model} window {kind:16} n={len(group):2}"
            for key in ("scribe_flags", "phrase_flags", "together_right", "separate_right"):
                if group[0][key] is not None:
                    line += f"  {key}={sum(r[key] for r in group)}"
            print(line, flush=True)
    if "notes" in stages:
        rows = report["notes"] = notes_stage(scribe, args.notes)
        for kind in ("phrased", "unphrased"):
            group = [r for r in rows if r["kind"] == kind]
            print(f"{args.model} notes {kind:10} n={len(group)}  " + "  ".join(
                f"{m}={sum(r[m]['right'] for r in group)}" for m in ("current", "phrase", "scribe")), flush=True)
    if "latency" in stages:
        report["latency"] = latency_stage(scribe)
        print(f"{args.model} seconds per cut checked: {report['latency']}", flush=True)
    Path(args.out).write_text(json.dumps(report, indent=1, ensure_ascii=False))


if __name__ == "__main__":
    main()
