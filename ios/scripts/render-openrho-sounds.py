#!/usr/bin/env python3
"""Renders OpenRho's bundled sounds — original synthesis, no sampled source:

- `Voice/Sounds/call_<pack>_<cue>.wav` — the call cues, 24 kHz mono 16-bit,
  three house packs (Midnight, Ember, Tide) over one recipe each: a breathy
  rise into the call, a 1.5 s seamless connecting bed, a struck root on
  connect, a settling tone on hang-up, and four whisper tool cues.
- `Core/Sounds/<effect>.wav` — the Sound Effects vocabulary (D-142): soft
  sines with a breath of air in D minor, beside their haptics.

Every cue starts and ends at rest and is peak-normalized to its spec, so
`VoiceCallCueTests` pins the render exactly. Deterministic: fixed-seed
noise, no clock, no input files.

Usage: python3 scripts/render-openrho-sounds.py [--check]
"""

import math
import os
import struct
import sys

import numpy as np

IOS_ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
VOICE_SOUNDS = os.path.join(IOS_ROOT, "OpenCode", "Voice", "Sounds")
CORE_SOUNDS = os.path.join(IOS_ROOT, "OpenCode", "Core", "Sounds")

SR = 24000
TAU = 2 * math.pi


def frames(seconds):
    return max(1, round(seconds * SR))


def sine(freq, n, phase=0.0):
    t = np.arange(n) / SR
    return np.sin(TAU * freq * t + phase)


def glide(f0, f1, n):
    """A sine whose pitch slides f0 -> f1 (log) across the cue."""
    t = np.arange(n) / SR
    k = math.log(f1 / f0)
    phase = TAU * f0 * (np.exp(k * t / (n / SR)) - 1) * (n / SR) / k
    return np.sin(phase)


def noise(n, seed=0x5EED):
    """Fixed-seed white noise (the shutter's LCG), in [-1, 1)."""
    out = np.empty(n)
    a = seed
    for i in range(n):
        a = (a * 1664525 + 1013904223) & 0xFFFFFFFF
        out[i] = (a >> 8) / float(1 << 23) - 1
    return out


def one_pole_lowpass(x, cutoff):
    alpha = 1 - math.exp(-TAU * min(cutoff, SR * 0.45) / SR)
    out = np.empty_like(x)
    y = 0.0
    for i in range(len(x)):
        y += alpha * (x[i] - y)
        out[i] = y
    return out


def swell(n, attack, release):
    """Raised-cosine in, raised-cosine out; zero at both ends."""
    w = np.ones(n)
    a = max(1, frames(attack))
    r = max(1, frames(release))
    w[:a] = 0.5 - 0.5 * np.cos(math.pi * np.arange(a) / a)
    w[-r:] = 0.5 + 0.5 * np.cos(math.pi * np.arange(r) / r)
    return w


def decay(n, attack, tau):
    """A struck note: fast raised attack, exponential fall to rest."""
    t = np.arange(n) / SR
    env = np.exp(-t / tau)
    a = max(1, frames(attack))
    env[:a] *= 0.5 - 0.5 * np.cos(math.pi * np.arange(a) / a)
    tail = env[-1]
    env -= np.linspace(0, tail, n)  # land exactly on zero
    return np.clip(env, 0, None)


def finish(x, peak):
    """Peak-normalize to the spec; the edges already rest at zero."""
    loudest = float(np.max(np.abs(x))) or 1.0
    return (x / loudest * peak).astype(np.float32)


def write_wav(path, samples):
    pcm = np.clip(samples, -1, 1)
    pcm = (pcm * 32767).astype("<i2")
    with open(path, "wb") as f:
        f.write(b"RIFF")
        f.write(struct.pack("<I", 36 + pcm.nbytes))
        f.write(b"WAVEfmt ")
        f.write(struct.pack("<IHHIIHH", 16, 1, 1, SR, SR * 2, 2, 16))
        f.write(b"data")
        f.write(struct.pack("<I", pcm.nbytes))
        f.write(pcm.tobytes())


# --- The call cues ---------------------------------------------------------

# The house packs: a root note and each pack's character — how much air and
# upper partial it carries, and how quickly it speaks. Midnight is the
# default: the darkest, slowest breath.
PACKS = {
    #           root     air    partial  attack  brightness
    "midnight": (293.66, 0.25,  0.20,    1.0,    900),
    "ember":    (246.94, 0.35,  0.35,    0.8,    1400),
    "tide":     (369.99, 0.20,  0.45,    0.6,    2200),
}

# Cue spec: file stem, length, peak, and the recipe's name.
CUES = [
    ("call_start",       0.600, 0.140, "call_start"),
    ("connecting_loop",  1.500, 0.040, "connecting_loop"),
    ("connect",          0.960, 0.180, "connect"),
    ("hang_up",          0.600, 0.140, "hang_up"),
    ("tool_look",        0.100, 0.050, "tool_look"),
    ("tool_open",        0.090, 0.055, "tool_open"),
    ("tool_steer",       0.120, 0.050, "tool_steer"),
    ("tool_step",        0.045, 0.030, "tool_step"),
]


def render_cue(recipe, root, air, partial, attack_scale, brightness, n):
    if recipe == "call_start":
        # A breath rising to the root, arriving as the call opens.
        tone = glide(root * 0.94, root, n)
        breath = one_pole_lowpass(noise(n, seed=0xBEAD), brightness)
        env = swell(n, 0.30 * attack_scale, 0.18)
        return env * (tone + air * breath * 0.3)
    if recipe == "connecting_loop":
        # The quiet bed: the root's octave and fifth below it, breathing
        # slowly out of phase, swelling in and out so the wrap rests.
        low = sine(root * 0.5, n)
        fifth = sine(root * 0.751, n)
        fifth2 = sine(root * 0.749, n)
        t = np.arange(n) / SR
        tremolo = 1 + 0.3 * np.sin(TAU * 0.8 * t) + 0.2 * np.sin(TAU * 1.1 * t + 1.3)
        env = swell(n, 0.45, 0.45)
        return env * tremolo * (low + 0.6 * fifth + 0.4 * fifth2) / 2.6
    if recipe == "connect":
        # The root struck, with its octave and a glass of air at the onset.
        body = sine(root, n) + partial * sine(root * 2, n) + partial * 0.4 * sine(root * 2.997, n)
        tick = one_pole_lowpass(noise(n, seed=0xC0EC), brightness * 2) * decay(n, 0.002, 0.02)
        env = decay(n, 0.008 * attack_scale, 0.24 * attack_scale)
        return env * body / (1 + partial * 1.4) + air * 0.2 * tick
    if recipe == "hang_up":
        # Settling an octave under the root, slipping a semitone down.
        tone = glide(root * 0.5, root * 0.5 * 0.9439, n)
        env = decay(n, 0.02 * attack_scale, 0.20 * attack_scale)
        return env * tone
    if recipe == "tool_look":
        return decay(n, 0.004, 0.030) * sine(root * 3, n)
    if recipe == "tool_open":
        out = decay(n, 0.004, 0.028) * sine(root * 2, n)
        second = frames(0.030)
        if second < n:
            out[second:] += decay(n - second, 0.004, 0.028) * sine(root * 2.5, n - second) * 0.8
        return out
    if recipe == "tool_steer":
        return decay(n, 0.004, 0.036) * glide(root * 2, root * 1.5, n)
    if recipe == "tool_step":
        return decay(n, 0.003, 0.012) * sine(root * 4, n)
    raise ValueError(recipe)


def render_call_cues():
    for pack, (root, air, partial, attack_scale, brightness) in PACKS.items():
        for stem, seconds, peak, recipe in CUES:
            n = frames(seconds)
            samples = render_cue(recipe, root, air, partial, attack_scale, brightness, n)
            write_wav(os.path.join(VOICE_SOUNDS, f"call_{pack}_{stem}.wav"), finish(samples, peak))


# --- The Sound Effects vocabulary ------------------------------------------

def note(freq, n, at, into, level=1.0, tau=0.12):
    """A soft sine note with a breath of air, placed at `at` seconds."""
    start = frames(at)
    if start >= len(into):
        return
    n = min(n, len(into) - start)
    air = one_pole_lowpass(noise(n, seed=0xA1F0 + int(freq)), 3200)
    into[start:start + n] += level * decay(n, 0.010, tau) * (sine(freq, n) + 0.15 * air)


def render_effects():
    specs = {
        # A reply finished in another session: A4 then E5, a rising fifth.
        "replyDone": (0.55, 0.16, [(440.00, 0.24, 0.00, 1.0), (659.25, 0.34, 0.09, 0.8)]),
        # A pending request docked: F5 down to D5, the minor third that asks.
        "needsInput": (0.60, 0.16, [(698.46, 0.22, 0.00, 1.0), (587.33, 0.38, 0.10, 0.9)]),
        # Catch Up cleared: a D-minor arpeggio, D4 F4 A4 D5.
        "catchUpDone": (0.80, 0.16, [(293.66, 0.30, 0.00, 1.0), (349.23, 0.30, 0.08, 0.9),
                                     (440.00, 0.30, 0.16, 0.9), (587.33, 0.44, 0.24, 1.0)]),
        # A send failed: E-flat 4 down to C4, dulled.
        "error": (0.50, 0.16, [(311.13, 0.20, 0.00, 1.0), (261.63, 0.34, 0.10, 0.9)]),
        # A message went: one soft D5 blip.
        "send": (0.12, 0.14, [(587.33, 0.12, 0.00, 1.0)]),
    }
    for name, (seconds, peak, notes) in specs.items():
        n = frames(seconds)
        out = np.zeros(n)
        for freq, length, at, level in notes:
            note(freq, frames(length), at, out, level=level, tau=0.14)
        write_wav(os.path.join(CORE_SOUNDS, f"{name}.wav"), finish(out, peak))


def main():
    render_call_cues()
    render_effects()
    if "--check" in sys.argv:
        for folder in (VOICE_SOUNDS, CORE_SOUNDS):
            for name in sorted(os.listdir(folder)):
                if name.endswith(".wav"):
                    print(os.path.join(folder, name))
    print(f"Rendered {len(PACKS) * len(CUES)} call cues and 5 sound effects.")


if __name__ == "__main__":
    main()
