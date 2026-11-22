#!/usr/bin/env python3
"""Generates recipe-gesture/Resources/timer-chime.wav (stdlib only).

Three soft bell tones (E6, C6, G6) with exponential decay, mono 16-bit 44.1 kHz.
Run from the repository root: python3 scripts/generate_chime.py
"""
import math
import struct
import wave
from pathlib import Path

RATE = 44_100
NOTES = [(1318.51, 0.0), (1046.50, 0.35), (1567.98, 0.70)]  # (frequency Hz, start s)
NOTE_LENGTH = 0.9
TOTAL = 1.7
VOLUME = 0.45

samples = [0.0] * int(RATE * TOTAL)
for frequency, start in NOTES:
    offset = int(start * RATE)
    for i in range(int(NOTE_LENGTH * RATE)):
        t = i / RATE
        envelope = math.exp(-4.5 * t) * min(1.0, t / 0.005)  # 5 ms attack, bell-like decay
        tone = math.sin(2 * math.pi * frequency * t) + 0.3 * math.sin(2 * math.pi * 2 * frequency * t)
        if offset + i < len(samples):
            samples[offset + i] += VOLUME * envelope * tone / 1.3

out = Path(__file__).resolve().parent.parent / "recipe-gesture" / "Resources" / "timer-chime.wav"
with wave.open(str(out), "wb") as wav:
    wav.setnchannels(1)
    wav.setsampwidth(2)
    wav.setframerate(RATE)
    wav.writeframes(b"".join(struct.pack("<h", int(max(-1.0, min(1.0, s)) * 32767)) for s in samples))
print(f"Wrote {out}")
