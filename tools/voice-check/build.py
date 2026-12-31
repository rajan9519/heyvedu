# /// script
# dependencies = ["numpy"]
# ///
"""Split the ElevenLabs recordings into dictations and make a copy for each real-life condition.

    uv run build.py      reads audio/{scripts,expressive,noise}/*.mp3, writes audio/clips/<condition>/<clip>.wav

Loudness and noise levels are measured against the speech itself, so every voice gets the same treatment.
"""
import subprocess
import wave
from pathlib import Path

import numpy as np

from prompts import rows, script

AUDIO, RATE = Path(__file__).parent / "audio", 16000
NOISES = ["cafe", "typing", "street", "train", "fan", "kitchen", "music"]
random = np.random.default_rng(7)


def ffmpeg(args, data=None):
    out = subprocess.run(["ffmpeg", "-v", "error", *args, "-ac", "1", "-ar", str(RATE), "-f", "f32le", "-"],
                         input=data, capture_output=True, check=True).stdout
    return np.frombuffer(out, np.float32).copy()


def read(path):
    return ffmpeg(["-i", str(path)])


def change(x, chain):
    return ffmpeg(["-f", "f32le", "-ar", str(RATE), "-ac", "1", "-i", "-", "-af", chain], x.astype(np.float32).tobytes())


def loudness(x):
    """RMS of the parts that aren't pauses."""
    frames = x[: len(x) // 320 * 320].reshape(-1, 320)
    power = (frames ** 2).mean(1)
    return np.sqrt(power[power > power.max() / 1000].mean())


def level(x, db):
    return x * 10 ** (db / 20) / loudness(x)


def split(x, gap=1.6):
    """Cut where the speaker is silent for longer than `gap` seconds."""
    frames = np.abs(x[: len(x) // 160 * 160]).reshape(-1, 160).max(1)
    voiced = np.flatnonzero(frames > 0.012)
    parts = np.split(voiced, np.flatnonzero(np.diff(voiced) > gap * 100) + 1)
    return [x[max(0, p[0] - 25) * 160: (p[-1] + 30) * 160] for p in parts]


def loop(x, length):
    start = random.integers(len(x))
    return np.resize(np.roll(x, -start), length)


def echo(x):
    """A bare room: half a second of decaying reflections."""
    t = np.arange(int(0.5 * RATE)) / RATE
    room = random.normal(size=len(t)) * np.exp(-6.9 * t / 0.5)
    room *= 0.8 / np.sqrt((room ** 2).sum())
    room[0] = 1
    return np.convolve(x, room)


def save(name, x):
    path = AUDIO / "clips" / f"{name}.wav"
    path.parent.mkdir(parents=True, exist_ok=True)
    with wave.open(str(path), "wb") as file:
        file.setparams((1, 2, RATE, 0, "NONE", ""))
        file.writeframes((np.clip(x, -1, 1) * 32767).astype(np.int16).tobytes())


def main():
    clips = {}
    for speaker, *_ in rows("speakers.tsv"):
        parts = split(read(AUDIO / "scripts" / f"{speaker}.mp3"))
        if len(parts) != len(script(speaker)):
            print(f"{speaker}: {len(parts)} parts, expected {len(script(speaker))}, skipped")
            continue
        clips |= {f"{speaker}-{i}": part for i, part in enumerate(parts, 1)}
    for name, *_ in rows("expressive.tsv"):
        clips[name] = read(AUDIO / "expressive" / f"{name}.mp3")
    noise = {n: read(AUDIO / "noise" / f"{n}.mp3") for n in NOISES}
    names = list(clips)
    for index, name in enumerate(names):
        x = level(clips[name], -23)
        hiss = random.normal(size=len(x))
        save(f"clean/{name}", x)
        save(f"quiet/{name}", level(x, -50) + hiss * 10 ** (-70 / 20))
        save(f"clipping/{name}", level(x, -3))
        save(f"echo/{name}", level(echo(x), -23))
        save(f"phone/{name}", change(x, "highpass=300,lowpass=3400,aresample=8000,aresample=16000"))
        save(f"fast/{name}", change(x, "atempo=1.4"))
        save(f"slow/{name}", change(x, "atempo=0.75"))
        save(f"high-pitch/{name}", change(x, f"asetrate={int(RATE * 1.26)},aresample={RATE},atempo={1 / 1.26}"))
        save(f"low-pitch/{name}", change(x, f"asetrate={int(RATE / 1.26)},aresample={RATE},atempo=1.26"))
        other = clips[names[(index + 38) % len(names)]]
        for ratio in (10, 3):
            for step in range(3):
                kind = NOISES[(index + step * 2) % len(NOISES)]
                sound = loop(noise[kind], len(x))
                save(f"{kind}-{ratio}dB/{name}", x + sound * 10 ** ((-23 - ratio) / 20) / np.sqrt((sound ** 2).mean()))
            save(f"talker-{ratio}dB/{name}", x + level(loop(other, len(x)), -23 - ratio))
    print(f"{len(clips)} dictations, {len(list((AUDIO / 'clips').rglob('*.wav')))} clips")


main()
