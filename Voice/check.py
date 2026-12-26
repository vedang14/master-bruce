"""Listens to the recordings made by `Alfred --voice`, keeps the clearest take of each, and writes Resources/Replies.

<venv with faster-whisper and "av<14">/bin/python Voice/check.py CLIPS [--install Resources/Replies]
Writes CLIPS/checked.json; "unclear" lists the clips to record again: `Alfred --voice CLIPS 42`.
"""
import argparse, difflib, json, re, subprocess, wave
from pathlib import Path

import numpy as np
from faster_whisper import WhisperModel
from lines import SAME

ap = argparse.ArgumentParser()
ap.add_argument("clips", type=Path)
ap.add_argument("--install", type=Path)
a = ap.parse_args()
clips = json.loads((a.clips / "clips.json").read_text())
store = a.clips / "heard.json"
heard = json.loads(store.read_text()) if store.exists() else {}
model = WhisperModel("small.en", compute_type="int8", cpu_threads=4)


def load(f):
    with wave.open(str(f)) as w:
        assert w.getsampwidth() == 2 and w.getnchannels() == 1, f
        return np.frombuffer(w.readframes(w.getnframes()), np.int16).astype(np.float32) / 32768, w.getframerate()


def trim(x, rate):
    """Without the silence around it, and at an even loudness."""
    n = rate // 100
    level = np.sqrt(np.convolve(x ** 2, np.ones(n) / n, "same"))
    loud = np.flatnonzero(level > 0.01)
    if not len(loud):
        return x[:0]
    x = x[max(0, loud[0] - 3 * n): loud[-1] + 10 * n].copy()
    voiced = x[np.abs(x) > 0.02]
    x *= min(0.09 / np.sqrt(np.mean(voiced ** 2)), 0.9 / np.abs(x).max())
    fade = 2 * n
    x[:fade // 2] *= np.linspace(0, 1, fade // 2)
    x[-fade:] *= np.linspace(1, 0, fade)
    return x


plain = lambda s: re.sub(r"[^a-z0-9]", "", s.lower())
# Optional: how natural each take sounds, 1 to 5 ({"000-1.wav": 4.2}), from any scorer. Decides between takes that are all clear.
natural = json.loads((a.clips / "natural.json").read_text()) if (a.clips / "natural.json").exists() else {}
best, unclear = {}, []
for c in clips:
    for f in sorted(a.clips.glob(f"{c['id']:03d}-*.wav")):
        x, rate = load(f)
        x = trim(x, rate)
        mark = f"{f.name} {f.stat().st_mtime_ns}"
        if mark not in heard:
            heard[mark] = " ".join(s.text.strip() for s in model.transcribe(str(f), beam_size=5)[0])
        like = difflib.SequenceMatcher(None, plain(c["words"]), plain(heard[mark])).ratio()
        pace = len(c["words"]) / max(len(x) / rate, 0.01)
        ok = like >= 0.85 and 7 <= pace <= 28
        rank = (ok, round(like, 1), natural.get(f.name, 0))
        if c["id"] not in best or rank > best[c["id"]][5]:
            best[c["id"]] = (ok, like, f, heard[mark], pace, rank)
    if c["id"] not in best or not best[c["id"]][0]:
        unclear.append(c["id"])
        print("unclear:", c["words"], "| heard:", best.get(c["id"], [None] * 6)[3], "| letters a second:", round(best.get(c["id"], [0] * 6)[4], 1))
store.write_text(json.dumps(heard))
(a.clips / "checked.json").write_text(json.dumps({"unclear": unclear}))
print(len(clips) - len(unclear), "of", len(clips), "clear")

if a.install:
    a.install.mkdir(parents=True, exist_ok=True)
    for f in a.install.glob("*.m4a"):
        f.unlink()
    index = {}
    for c in clips:
        if c["id"] in unclear:
            continue
        x, rate = load(best[c["id"]][2])
        x = trim(x, rate)
        tmp, name = a.clips / "tmp.wave", f"{c['id']:03d}.m4a"
        with wave.open(str(tmp), "wb") as w:
            w.setnchannels(1); w.setsampwidth(2); w.setframerate(rate)
            w.writeframes((x * 32767).astype(np.int16).tobytes())
        subprocess.run(["afconvert", "-f", "m4af", "-d", "aac", "-b", "64000", str(tmp), str(a.install / name)], check=True)
        index.setdefault(c["key"], []).append({"file": name, "words": c["words"]})
    for other, key in SAME.items():
        if "open " + key in index:
            index["open " + other] = index["open " + key]
    (a.install / "replies.json").write_text(json.dumps(index, indent=1))
