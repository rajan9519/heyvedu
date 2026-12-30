# voice-check

Tests the whole pipeline (speech model, then cleanup) on 150 short dictations by 21 ElevenLabs
voices with different accents, ages and moods, each repeated under 16 more conditions: quiet,
clipping, echo, phone band, fast, slow, higher and lower pitch, another person talking, and
cafe, typing, street, train, fan, kitchen and music sounds.

These are computer voices. Use them to find problems and compare versions, not to claim how
accurate HeyVedu is for real people.

- `speakers.tsv`: voice IDs. `sentences.tsv`: every speaker reads the `all` lines plus their own.
- `expressive.tsv`: whispering, shouting, crying and so on, made with Eleven v4 audio tags.
- Audio and results stay in `audio/`, which git ignores. `./backup.sh` copies the recordings and
  results to `~/dev/heyvedu-voice-recordings`; run it after adding any. If `audio/` is ever lost,
  `./backup.sh restore` then `uv run build.py` gives back exactly the same clips, at no cost.
- `audio/mac-voices/`: clips from earlier tests, made with macOS voices.

```bash
python3 prompts.py                 # one script per speaker; generate each with eleven_flash_v2_5
                                   # and save it as audio/scripts/<speaker>.mp3
uv run build.py                    # splits the recordings and makes the noisy copies
../../scripts/run.sh --fast        # builds the app
./run.sh parakeet dictationModel clean talker-3dB > audio/results/try.txt
python3 score.py audio/results/try.txt
python3 score.py --failures talker-3dB audio/results/try.txt
```

`audio/expressive/<clip>.mp3` and `audio/noise/<sound>.mp3` (20 seconds each, from ElevenLabs
sound effects) are needed too. "10dB" means the noise is clearly quieter than the speaker,
"3dB" that it is nearly as loud.

"Words wrong" ignores figures, because models write them differently. "Fact wrong" checks names,
figures, negations and corrections in the final text. Read the failures before trusting a count.
