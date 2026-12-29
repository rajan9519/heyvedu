# speech-compare

Compares speech models on your own recordings: HeyVedu's current model (`v3`, Parakeet TDT
0.6B v3), Parakeet Ultra (`ultra`) and Cohere Transcribe 2 Nano (`nano`). The Parakeet
models also run with the dictionary boosted during recognition, at two strengths. Nano has
no such option in FluidAudio.

Recordings and results stay in `recordings/`, which git ignores. Models download from
Hugging Face into `~/Library/Caches/heyvedu-speech-compare` (about 1.6 GB in all), apart from
the installed app's models. Delete that folder when you're done.

```bash
cd tools/speech-compare
swift run -c release speech-compare record   # reads you each sentence; about 5 minutes
swift run -c release speech-compare run      # prints the table, writes recordings/results.tsv
```

Record from Terminal, which will ask for the microphone. Speak at your normal pace, with
your usual microphone. To record again under other conditions, use another folder:
`record noisy`, then `run noisy`. You can also drop in audio files named after a sentence's
id, such as `t01.m4a` or `t01-phone.m4a`.

- `sentences.tsv`: what to read. `term` sentences contain dictionary terms; `control`
  sentences contain ordinary words that sound like them, to catch false matches.
- `terms.txt`: the dictionary to test with. Your real HeyVedu dictionary isn't read.
- `make-synthetic.sh`: speaks the sentences with macOS voices, to check the tool itself.
  Don't choose a model from those results.

The app's own dictionary replacement is applied to every result. Silence trimming and Vedu
Scribe cleanup are not. To score the text after cleanup, which is what users see, build the
Debug app and run its cleanup on `raw.tsv` (use `dictationModelPro` for Pro):

```bash
"<DerivedData>/Build/Products/Debug/HeyVedu Dev.app/Contents/MacOS/HeyVedu Dev" \
  --cleanup-selftest dictationModel --transcripts "$PWD/recordings/raw.tsv" "$PWD/terms.txt"
swift run -c release speech-compare score recordings/cleaned-dictationModel.tsv
```
