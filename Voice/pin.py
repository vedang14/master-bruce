"""Writes Resources/Voice/model.txt: checksum, size and path of every file of the voice model in the cache.
Run it only after comparing the cache with the revision named in LiveVoice.swift."""
import hashlib, pathlib
root = pathlib.Path.home() / ".cache/fluidaudio/Models/pocket-tts"
files = sorted(p for p in root.rglob("*") if p.is_file() and p.suffix != ".safetensors" and not p.name.startswith("."))
out = pathlib.Path(__file__).parent.parent / "Resources/Voice/model.txt"
out.write_text("".join(f"{hashlib.sha256(p.read_bytes()).hexdigest()} {p.stat().st_size} {p.relative_to(root)}\n" for p in files))
print(len(files), "files")
