"""Procedural sound synthesis for Brood Delve (no samples, no third-party audio: original work).

  build [--only id1,id2] [--mod-root DIR] [--keep-wav DIR]  -> writes the 14 .ogg files of the manifest
  measure [--mod-root DIR]                                    -> loudness / peak / duration / loop seam of each file

Every sound is generated from numpy oscillators, shaped noise and a synthetic reverb, with a fixed seed
(deterministic). Ambient loops are built to be exactly periodic (FFT-shaped noise, partials on multiples
of 1/T, events and reverb wrapped around), so they loop without a click.
Loudness targets (EBU R128 integrated, measured on vanilla Factorio 2.1 sounds with ffmpeg ebur128):
world ambience (wind -32.5, night birds -25..-32) -> loops -30 LUFS; reward stingers (achievement -21.6,
research -20.7) -> -20; creature call (behemoth -21.9) -> -20; explosions (-17) -> rumble/boss -17.
Needs numpy + ffmpeg (FFMPEG env var or on PATH) with libvorbis.
Usage: .dev/venv/Scripts/python -I tools/assets/synth_sounds.py build
"""
from __future__ import annotations

import argparse
import os
import re
import shutil
import subprocess
import sys
import tempfile
import wave
from pathlib import Path

import numpy as np

ROOT = Path(__file__).resolve().parents[2]
SR = 44100
CEILING_DB = -1.0


# --------------------------------------------------------------------------- DSP helpers

def t_axis(n: int) -> np.ndarray:
    return np.arange(n) / SR


def spectral(x: np.ndarray, gain_fn) -> np.ndarray:
    """Zero-phase filter by multiplying the spectrum (circular: periodic signals stay periodic)."""
    f = np.fft.rfftfreq(x.shape[-1], 1 / SR)
    return np.fft.irfft(np.fft.rfft(x, axis=-1) * gain_fn(np.maximum(f, 1e-3)), n=x.shape[-1], axis=-1)


def lowpass(f, fc, order=2):
    return 1 / np.sqrt(1 + (f / fc) ** (2 * order))


def highpass(f, fc, order=2):
    return 1 / np.sqrt(1 + (fc / f) ** (2 * order))


def bandpass(f, fc, q=1.0):
    return 1 / np.sqrt(1 + q * q * (f / fc - fc / f) ** 2)


def colored_noise(n: int, rng, slope: float = -1.0, channels: int = 1) -> np.ndarray:
    """Periodic noise with power ~ f^slope (0 white, -1 pink, -2 brown)."""
    f = np.fft.rfftfreq(n, 1 / SR)
    mag = np.where(f > 0, np.maximum(f, 20) ** (slope / 2), 0)
    ph = rng.uniform(0, 2 * np.pi, (channels, f.size))
    x = np.fft.irfft(mag * np.exp(1j * ph), n=n, axis=-1)
    return x / (np.abs(x).max() + 1e-9)


def osc(freq, n: int, shape: str = "sine", phase: float = 0.0) -> np.ndarray:
    fr = np.broadcast_to(np.asarray(freq, dtype=np.float64), (n,))
    ph = 2 * np.pi * np.cumsum(fr) / SR + phase
    if shape == "sine":
        return np.sin(ph)
    if shape == "saw":  # band-limited enough for low notes: sum of 24 harmonics
        out = np.zeros(n)
        for k in range(1, 25):
            out += np.where(fr * k < SR / 2.2, np.sin(k * ph) / k, 0)
        return out * 0.6
    raise ValueError(shape)


def env_exp(n: int, attack: float, decay: float) -> np.ndarray:
    t = t_axis(n)
    a = np.clip(t / max(attack, 1e-4), 0, 1)
    return a * np.exp(-np.maximum(t - attack, 0) / max(decay, 1e-4))


def bell(freq: float, dur: float, decay: float, ratios=(1, 2.76, 5.40, 8.93), amps=(1, .5, .25, .12)) -> np.ndarray:
    n = int(dur * SR)
    out = np.zeros(n)
    for r, a in zip(ratios, amps):
        out += a * osc(freq * r, n) * env_exp(n, 0.002, decay / (1 + 0.6 * r))
    return out


def place(dst: np.ndarray, src: np.ndarray, start: int, gain: float = 1.0, pan: float = 0.0, wrap: bool = False):
    """Add mono src into dst (mono or stereo) at start; equal-power pan; wrap for periodic loops."""
    n = dst.shape[-1]
    idx = np.arange(src.size) + start
    if wrap:
        idx %= n
    else:
        keep = idx < n
        idx, src = idx[keep], src[: keep.sum()]
    if dst.ndim == 1:
        np.add.at(dst, idx, src * gain)
    else:
        l, r = np.cos((pan + 1) * np.pi / 4), np.sin((pan + 1) * np.pi / 4)
        np.add.at(dst[0], idx, src * gain * l * 1.414)
        np.add.at(dst[1], idx, src * gain * r * 1.414)


def reverb(x: np.ndarray, rng, seconds: float, mix: float, lp: float = 5000, circular: bool = False,
           predelay: float = 0.012) -> np.ndarray:
    """Synthetic room: exponentially decaying noise IR (decorrelated per channel), FFT convolution."""
    stereo = x.ndim == 2
    xs = x if stereo else x[None]
    n_ir = int(seconds * SR)
    t = t_axis(n_ir)
    out = np.empty_like(xs)
    for c in range(xs.shape[0]):
        ir = rng.normal(0, 1, n_ir) * np.exp(-6.9 * t / seconds)
        ir[: int(predelay * SR)] = 0
        ir = spectral(ir, lambda f: lowpass(f, lp, 1))
        ir /= np.sqrt((ir ** 2).sum()) + 1e-9
        if circular:
            n = xs.shape[-1]
            ir_full = np.zeros(n)
            ir_full[: min(n, n_ir)] = ir[:n]
            wet = np.fft.irfft(np.fft.rfft(xs[c]) * np.fft.rfft(ir_full), n=n)
        else:
            m = xs.shape[-1] + n_ir
            wet = np.fft.irfft(np.fft.rfft(xs[c], m) * np.fft.rfft(ir, m), n=m)[: xs.shape[-1]]
        out[c] = (1 - mix) * xs[c] + mix * wet * 3.0
    return out if stereo else out[0]


def pad_tail(x: np.ndarray, seconds: float) -> np.ndarray:
    z = np.zeros(x.shape[:-1] + (int(seconds * SR),))
    return np.concatenate([x, z], axis=-1)


def fade(x: np.ndarray, fin: float = 0.003, fout: float = 0.05) -> np.ndarray:
    n = x.shape[-1]
    e = np.ones(n)
    a, b = int(fin * SR), int(fout * SR)
    if a:
        e[:a] = np.linspace(0, 1, a)
    if b:
        e[-b:] *= np.linspace(1, 0, b) ** 2
    return x * e


# --------------------------------------------------------------------------- ambient loops (periodic)

LOOP_S = 30.0


def drone(n: int, base: float, rng, partials: int = 5, spread: float = 0.6) -> np.ndarray:
    """Stereo drone, every frequency a multiple of 1/T (periodic), slow periodic swells."""
    T = n / SR
    t = t_axis(n)
    out = np.zeros((2, n))
    for k in range(1, partials + 1):
        f = round(base * k * (1 + rng.uniform(-0.01, 0.01)) * T) / T
        m = rng.integers(1, 4)  # swell cycles per loop
        amp = (0.5 + 0.5 * np.sin(2 * np.pi * m * t / T + rng.uniform(0, 6.28))) / k ** 1.2
        for c, det in enumerate((0, 1 / T)):
            out[c] += amp * np.sin(2 * np.pi * (f + det * (c and spread > 0)) * t + rng.uniform(0, 6.28))
    return out / (np.abs(out).max() + 1e-9)


def room_tone(n: int, rng, fc: float = 350, slope: float = -1.5) -> np.ndarray:
    x = colored_noise(n, rng, slope, channels=2)
    return spectral(x, lambda f: lowpass(f, fc, 2) * highpass(f, 25, 2))


def chitter(rng, clicks: int = None) -> np.ndarray:
    """Insect chittering: a quick train of resonant clicks."""
    clicks = clicks or int(rng.integers(5, 14))
    rate = rng.uniform(28, 55)
    fc = rng.uniform(2200, 4200)
    n = int((clicks / rate + 0.05) * SR)
    out = np.zeros(n)
    for i in range(clicks):
        c = osc(fc * rng.uniform(0.9, 1.1), int(0.012 * SR)) * env_exp(int(0.012 * SR), 0.0005, 0.002)
        place(out, c * rng.uniform(0.5, 1.0) * np.sin(np.pi * (i + 0.5) / clicks), int(i / rate * SR))
    return out


def drip(rng) -> np.ndarray:
    n = int(0.12 * SR)
    f0 = rng.uniform(900, 1800)
    f = f0 * (1 + 1.6 * np.minimum(t_axis(n) / 0.03, 1))
    return osc(f, n) * env_exp(n, 0.001, 0.025)


def blip(rng, lo=150, hi=500, up=True) -> np.ndarray:
    n = int(rng.uniform(0.05, 0.12) * SR)
    f0 = rng.uniform(lo, hi)
    sweep = np.linspace(1, 1.8 if up else 0.6, n)
    return osc(f0 * sweep, n) * env_exp(n, 0.004, n / SR / 4)


def noise_burst(rng, dur, fc, q, attack, decay) -> np.ndarray:
    n = int(dur * SR)
    x = rng.normal(0, 1, n)
    x = spectral(x, lambda f: bandpass(f, fc, q))
    return x / (np.abs(x).max() + 1e-9) * env_exp(n, attack, decay)


def creak(rng) -> np.ndarray:
    """Chitin creak: resonant ping train with a slowly varying rate."""
    n = int(rng.uniform(0.3, 0.7) * SR)
    out = np.zeros(n)
    pos, fc = 0, rng.uniform(300, 900)
    while pos < n - 400:
        p = osc(fc * rng.uniform(0.95, 1.05), 400) * env_exp(400, 0.0003, 0.003)
        place(out, p * rng.uniform(0.4, 1), pos)
        pos += int(SR / rng.uniform(40, 120))
    return out * np.hanning(n)


def metal_groan(rng) -> np.ndarray:
    n = int(rng.uniform(1.5, 3.0) * SR)
    t = t_axis(n)
    base = rng.uniform(70, 140)
    glide = 1 + 0.08 * np.sin(np.pi * t / t[-1]) * rng.choice([-1, 1])
    out = np.zeros(n)
    for r, a in zip((1, 2.31, 3.67, 5.12, 6.9), (1, .6, .4, .25, .15)):
        out += a * osc(base * r * glide, n)
    out *= np.sin(np.pi * t / t[-1]) ** 2 * (0.7 + 0.3 * np.sin(2 * np.pi * 7 * t))
    return spectral(out, lambda f: lowpass(f, 1500, 1)) / 3


def spark(rng) -> np.ndarray:
    n = int(rng.uniform(0.08, 0.25) * SR)
    x = rng.normal(0, 1, n) * (rng.random(n) < 0.05)
    return spectral(x, lambda f: highpass(f, 2500, 2)) * env_exp(n, 0.001, n / SR / 3)


def crackle(rng) -> np.ndarray:
    n = int(0.03 * SR)
    x = rng.normal(0, 1, n)
    return spectral(x, lambda f: bandpass(f, rng.uniform(800, 3000), 1.2)) * env_exp(n, 0.0003, 0.004)


def scatter(dst, rng, maker, count, gain, spread=0.8, wrap=True, gain_jitter=0.5):
    n = dst.shape[-1]
    for _ in range(count):
        s = maker(rng)
        place(dst, s, int(rng.integers(0, n)), gain * rng.uniform(1 - gain_jitter, 1), rng.uniform(-spread, spread), wrap)


def ambient(theme: str, seed: int) -> np.ndarray:
    rng = np.random.default_rng(seed)
    n = int(LOOP_S * SR)
    T = LOOP_S
    t = t_axis(n)
    x = 0.35 * room_tone(n, rng)
    if theme == "fungal-warren":
        x += 0.30 * drone(n, 55, rng)
        scatter(x, rng, lambda r: noise_burst(r, r.uniform(0.6, 1.5), r.uniform(1200, 2500), 1.5, 0.3, 0.3), 10, 0.10)
        scatter(x, rng, lambda r: blip(r, 120, 260, up=False), 14, 0.12)
        scatter(x, rng, chitter, 9, 0.08)
        rev = (2.8, 0.35, 4000)
    elif theme == "acid-wastes":
        x += 0.22 * drone(n, 62, rng, partials=4)
        hiss = spectral(colored_noise(n, rng, 0, 2), lambda f: highpass(f, 3000, 2) * lowpass(f, 9000, 1))
        flutter = 0.55 + 0.45 * np.sin(2 * np.pi * 9 * t / T) * np.sin(2 * np.pi * 37 * t / T)
        x += 0.10 * hiss * flutter
        scatter(x, rng, lambda r: blip(r, 220, 700, up=True), 160, 0.07)
        scatter(x, rng, chitter, 5, 0.06)
        rev = (2.2, 0.30, 5000)
    elif theme == "chitin-depths":
        x += 0.40 * drone(n, 41, rng, partials=6)
        scatter(x, rng, creak, 16, 0.13)
        scatter(x, rng, chitter, 14, 0.10)
        rev = (3.5, 0.40, 3500)
    elif theme == "crashed-hulk":
        hum_f = round(50 * T) / T
        hum = sum(np.sin(2 * np.pi * hum_f * k * t) / k ** 1.5 for k in range(1, 8))
        x += 0.10 * np.stack([hum, hum]) * (0.8 + 0.2 * np.sin(2 * np.pi * 3 * t / T))
        x += 0.25 * drone(n, 48, rng, partials=4)
        scatter(x, rng, metal_groan, 6, 0.22)
        scatter(x, rng, spark, 20, 0.12)
        scatter(x, rng, chitter, 5, 0.06)
        rev = (3.0, 0.40, 4500)
    elif theme == "ember-rift":
        roar = spectral(colored_noise(n, rng, -2, 2), lambda f: lowpass(f, 220, 2) * highpass(f, 30, 2))
        x += 0.45 * roar * (0.75 + 0.25 * np.sin(2 * np.pi * 2 * t / T))
        x += 0.20 * drone(n, 36, rng, partials=4)
        scatter(x, rng, crackle, 900, 0.10, gain_jitter=0.9)
        scatter(x, rng, lambda r: blip(r, 60, 110, up=False), 12, 0.25)
        rev = (2.0, 0.25, 5000)
    elif theme == "flooded-burrows":
        lap = spectral(colored_noise(n, rng, -1, 2), lambda f: lowpass(f, 700, 2) * highpass(f, 60, 2))
        x += 0.40 * lap * (0.55 + 0.45 * np.sin(2 * np.pi * 5 * t / T) ** 2)
        x += 0.22 * drone(n, 49, rng, partials=4)
        scatter(x, rng, drip, 45, 0.18)
        scatter(x, rng, chitter, 4, 0.05)
        rev = (4.0, 0.45, 4500)
    else:
        raise ValueError(theme)
    x = spectral(x, lambda f: highpass(f, 28, 2))
    return reverb(x, rng, *rev, circular=True)


# --------------------------------------------------------------------------- one-shots

def growl(rng, dur, f0, f1, rough=0.35) -> np.ndarray:
    n = int(dur * SR)
    t = t_axis(n)
    def smooth_noise(fc):
        v = spectral(rng.normal(0, 1, n), lambda q: lowpass(q, fc, 2))
        return v / (np.abs(v).max() + 1e-9)
    f = np.geomspace(f0, f1, n) * (1 + 0.04 * smooth_noise(6))          # slow pitch wander, +-4 %
    src = osc(f, n, "saw") * (1 + rough * smooth_noise(35))              # throat roughness (AM 0-35 Hz)
    vo = np.zeros(n)
    for fc, q, a in ((420, 4, 1.0), (850, 5, 0.6), (2300, 6, 0.25)):
        vo += a * spectral(src, lambda q_, fc=fc, q=q: bandpass(q_, fc, q))
    breath = spectral(rng.normal(0, 1, n), lambda q: bandpass(q, 700, 1.5)) * 0.15
    return (vo + breath) * np.sin(np.pi * np.minimum(t / dur, 1)) ** 0.6


def rumble(rng, dur, fc=110) -> np.ndarray:
    n = int(dur * SR)
    x = spectral(rng.normal(0, 1, n), lambda f: lowpass(f, fc, 3) * highpass(f, 25, 2))
    return x / (np.abs(x).max() + 1e-9)


def to_stereo(x: np.ndarray, width: float = 0.0, rng=None) -> np.ndarray:
    if width and rng is not None:
        d = int(0.011 * SR)
        r = np.concatenate([np.zeros(d), x[:-d]])
        return np.stack([x, (1 - width) * x + width * r])
    return np.stack([x, x])


def sfx_lair_awaken(rng) -> np.ndarray:
    n = int(2.2 * SR)
    x = 0.8 * growl(rng, 1.8, 75, 52)
    x = np.concatenate([x, np.zeros(n - x.size)])
    r = rumble(rng, 2.2, 90) * env_exp(n, 0.25, 0.9)
    x = x + 0.9 * r
    return fade(reverb(x, rng, 1.6, 0.30, 3000))


def chord_bells(rng, notes, dur, decay, spread=0.6, stagger=0.0) -> np.ndarray:
    n = int(dur * SR)
    out = np.zeros((2, n))
    for i, f in enumerate(notes):
        b = bell(f, dur - i * stagger, decay)
        place(out, b, int(i * stagger * SR), 0.6, spread * (2 * i / max(1, len(notes) - 1) - 1))
    return out


def sparkle(rng, dur, count, lo=3000, hi=8000, rise=True) -> np.ndarray:
    n = int(dur * SR)
    out = np.zeros((2, n))
    for i in range(count):
        frac = i / count
        f = lo + (hi - lo) * (frac if rise else rng.random()) * rng.uniform(0.8, 1.1)
        p = bell(f, 0.25, 0.08, ratios=(1, 2.1), amps=(1, .3))
        place(out, p, int(frac * 0.7 * n + rng.integers(0, int(0.05 * SR))), rng.uniform(0.2, 0.5), rng.uniform(-0.9, 0.9))
    return out


NOTE = lambda m: 440.0 * 2 ** ((m - 69) / 12)  # noqa: E731  midi -> Hz


def sfx_level_up(rng) -> np.ndarray:
    x = chord_bells(rng, [NOTE(m) for m in (72, 76, 79, 84)], 1.5, 1.1, stagger=0.09)
    x += 0.4 * chord_bells(rng, [NOTE(m) for m in (60, 67)], 1.5, 1.4)
    return fade(reverb(x, rng, 1.4, 0.25, 7000))


def sfx_relic_rare(rng) -> np.ndarray:
    x = sparkle(rng, 0.8, 14, 2500, 7000) + 0.5 * chord_bells(rng, [NOTE(86)], 0.8, 0.5)
    return fade(reverb(x, rng, 0.9, 0.25, 9000))


def sfx_relic_epic(rng) -> np.ndarray:
    x = chord_bells(rng, [NOTE(m) for m in (69, 72, 76, 81)], 1.2, 0.9, stagger=0.03)
    x += 0.8 * sparkle(rng, 1.2, 22, 3000, 9000)
    return fade(reverb(x, rng, 1.5, 0.30, 8000))


def sfx_relic_legendary(rng) -> np.ndarray:
    dur = 2.0
    n = int(dur * SR)
    t = t_axis(n)
    pad = np.zeros((2, n))
    for m in (57, 64, 69, 73, 76):  # A major add9-ish voicing
        for c, det in enumerate((-0.12, 0.12)):
            v = osc(NOTE(m + det), n, "saw")
            vo = sum(a * spectral(v, lambda f, fc=fc: bandpass(f, fc, 5)) for fc, a in ((730, 1), (1090, .5), (2440, .2)))
            pad[c] += vo
    pad *= (np.minimum(t / 0.35, 1) * np.exp(-np.maximum(t - 1.2, 0) / 0.35))[None] * 0.5
    boom = osc(np.geomspace(90, 45, n), n) * env_exp(n, 0.003, 0.35)
    x = pad + to_stereo(0.9 * boom) + chord_bells(rng, [NOTE(m) for m in (81, 85, 88)], dur, 1.2, stagger=0.05)
    x += 0.6 * sparkle(rng, dur, 26, 3000, 10000)
    return fade(reverb(x, rng, 2.2, 0.35, 7000))


def sfx_puzzle_solved(rng) -> np.ndarray:
    n = int(1.5 * SR)
    x = np.zeros(n)
    for start, f0, g in ((0.0, 95, 1.0), (0.11, 140, 0.7)):
        m = int(0.25 * SR)
        thud = osc(np.geomspace(f0, f0 * 0.6, m), m) * env_exp(m, 0.001, 0.06)
        click = noise_burst(rng, 0.03, 2500, 1.0, 0.0003, 0.006)
        place(x, thud * g, int(start * SR))
        place(x, 0.5 * click, int(start * SR))
    m = int(1.1 * SR)
    hs = rng.normal(0, 1, m)
    hi_band = spectral(hs, lambda f: bandpass(f, 3500, 0.8))
    lo_band = spectral(hs, lambda f: bandpass(f, 900, 0.8))
    k = np.linspace(0, 1, m)
    hiss = hi_band * (1 - k) + lo_band * k  # the hiss darkens as it fades (pressure released)
    hiss *= np.sin(np.pi * np.linspace(0, 1, m)) ** 1.5
    place(x, 0.18 * hiss / (np.abs(hiss).max() + 1e-9), int(0.3 * SR))
    return fade(reverb(x, rng, 0.9, 0.2, 4000))


def sfx_collapse_rumble(rng) -> np.ndarray:
    dur = 4.0
    n = int(dur * SR)
    t = t_axis(n)
    x = rumble(rng, dur, 120) * (np.minimum(t / 0.4, 1) * np.exp(-np.maximum(t - 1.5, 0) / 0.9))
    for _ in range(70):
        when = rng.beta(1.3, 3.0) * 3.4
        rock = noise_burst(rng, 0.18, rng.uniform(180, 900), 2.5, 0.0005, rng.uniform(0.02, 0.06))
        place(x, rock, int(when * SR), rng.uniform(0.15, 0.6) * np.exp(-when / 2.0))
    return fade(reverb(x, rng, 2.2, 0.35, 2500), fout=0.3)


def sfx_boss_intro(rng) -> np.ndarray:
    dur = 3.0
    n = int(dur * SR)
    hit = osc(np.geomspace(130, 38, n), n) * env_exp(n, 0.002, 0.45)
    hit += 0.6 * np.concatenate([noise_burst(rng, 0.08, 1500, 0.6, 0.0005, 0.02), np.zeros(n - int(0.08 * SR))])
    stab = np.zeros(n)
    m = int(1.4 * SR)
    for midi in (38, 39, 45):  # dissonant low brass-like cluster
        v = osc(NOTE(midi), m, "saw")
        stab[:m] += spectral(v, lambda f: lowpass(f, 900, 2)) * env_exp(m, 0.01, 0.5)
    g = growl(rng, 2.0, 62, 40, rough=0.5)
    x = to_stereo(hit + 0.35 * stab, 0.3, rng)
    place(x, 0.7 * g, int(0.45 * SR), 1.0, -0.2)
    return fade(reverb(x, rng, 2.4, 0.35, 3500), fout=0.4)


# --------------------------------------------------------------------------- W1 weapons (short, mono)

def _tail(x: np.ndarray, rng, seconds: float, mix: float, lp: float = 6000) -> np.ndarray:
    return fade(reverb(pad_tail(x, seconds), rng, seconds, mix, lp), fout=0.08)


def sfx_chimera_shot(rng) -> np.ndarray:
    n = int(0.12 * SR)
    crack = noise_burst(rng, 0.12, 1400, 0.6, 0.0003, 0.016)
    body = osc(np.geomspace(180, 70, n), n) * env_exp(n, 0.0005, 0.03)
    x = 0.7 * crack + 1.0 * body
    ring = sum(a * osc(f, int(0.4 * SR)) for f, a in ((1320, .5), (1980, .35), (2640, .2))) * env_exp(int(0.4 * SR), 0.002, 0.09)
    out = np.zeros(int(0.5 * SR)); place(out, x, 0); place(out, 0.12 * ring, int(0.01 * SR))
    return _tail(out, rng, 0.3, 0.15)


def _arc(rng, dur, density, fc) -> np.ndarray:
    n = int(dur * SR)
    x = rng.normal(0, 1, n) * (rng.random(n) < density)
    x = spectral(x, lambda f: bandpass(f, fc, 0.7))
    buzz = osc(120, n, "saw") * (0.5 + 0.5 * osc(31, n))
    buzz = spectral(buzz, lambda f: bandpass(f, 1800, 1.2))
    return x / (np.abs(x).max() + 1e-9) + 0.25 * buzz / (np.abs(buzz).max() + 1e-9)


def sfx_arc_zap(rng) -> np.ndarray:
    x = _arc(rng, 0.45, 0.08, 3200) * env_exp(int(0.45 * SR), 0.001, 0.14)
    snap = noise_burst(rng, 0.02, 5000, 0.8, 0.0002, 0.004)
    place(x, 1.2 * snap, 0)
    return _tail(x, rng, 0.2, 0.12)


def sfx_arc_jump(rng) -> np.ndarray:
    x = _arc(rng, 0.18, 0.05, 4200) * env_exp(int(0.18 * SR), 0.0005, 0.05)
    return _tail(x, rng, 0.25, 0.1)


def sfx_shard_shot(rng) -> np.ndarray:
    n = int(0.08 * SR)
    pop = noise_burst(rng, 0.08, 3000, 0.6, 0.0002, 0.012) + 0.5 * osc(np.geomspace(300, 120, n), n) * env_exp(n, 0.0005, 0.015)
    clink = bell(rng.uniform(2400, 2800), 0.25, 0.05, ratios=(1, 2.76, 5.40), amps=(1, .5, .25))  # partials < Nyquist
    out = np.zeros(int(0.3 * SR)); place(out, pop, 0); place(out, 0.15 * clink, int(0.006 * SR))
    return _tail(out, rng, 0.15, 0.1)


def sfx_shard_shatter(rng) -> np.ndarray:
    out = np.zeros(int(0.7 * SR))
    place(out, noise_burst(rng, 0.06, 4000, 0.7, 0.0002, 0.015), 0, 0.8)
    for _ in range(26):
        when = rng.beta(1.2, 4) * 0.5
        place(out, bell(rng.uniform(2500, 7000), 0.2, rng.uniform(0.02, 0.06), ratios=(1, 2.76), amps=(1, .4)), int(when * SR), rng.uniform(0.1, 0.35) * np.exp(-when / 0.3))
    return _tail(out, rng, 0.3, 0.2, 9000)


def sfx_glaive_throw(rng) -> np.ndarray:
    n = int(0.65 * SR)
    t = t_axis(n)
    x = rng.normal(0, 1, n)
    rate = 9 + 6 * t / t[-1]  # spins faster as it leaves
    am = 0.5 + 0.5 * np.sin(2 * np.pi * np.cumsum(rate) / SR)
    fc = 1200 + 1500 * t / t[-1]
    lo = spectral(x, lambda f: bandpass(f, 1200, 1.5)); hi = spectral(x, lambda f: bandpass(f, 2700, 1.5))
    k = t / t[-1]
    w = (lo * (1 - k) + hi * k) * am * np.sin(np.pi * k) ** 1.2
    whistle = osc(fc * 2, n) * am * np.sin(np.pi * k) ** 2
    return _tail(w / (np.abs(w).max() + 1e-9) + 0.08 * whistle, rng, 0.15, 0.08)


def sfx_glaive_catch(rng) -> np.ndarray:
    clack = noise_burst(rng, 0.05, 1800, 1.5, 0.0002, 0.008)
    ring = bell(rng.uniform(900, 1100), 0.3, 0.06, ratios=(1, 2.4, 3.9), amps=(1, .5, .3))
    out = np.zeros(int(0.35 * SR)); place(out, clack, 0); place(out, 0.4 * ring, int(0.003 * SR))
    return _tail(out, rng, 0.15, 0.1)


# --------------------------------------------------------------------------- catalogue

THEMES = ["fungal-warren", "acid-wastes", "chitin-depths", "crashed-hulk", "ember-rift", "flooded-burrows"]
SOUNDS: dict[str, dict] = {}
for i, th in enumerate(THEMES):
    SOUNDS[f"sound/ambient-{th}"] = {"fn": (lambda th=th, s=100 + i: ambient(th, s)), "lufs": -30.0, "loop": True}
SOUNDS.update({
    "sound/lair-awaken": {"fn": lambda: sfx_lair_awaken(np.random.default_rng(201)), "lufs": -20.0},
    "sound/level-up": {"fn": lambda: sfx_level_up(np.random.default_rng(202)), "lufs": -20.0},
    "sound/relic-rare": {"fn": lambda: sfx_relic_rare(np.random.default_rng(203)), "lufs": -21.0},
    "sound/relic-epic": {"fn": lambda: sfx_relic_epic(np.random.default_rng(204)), "lufs": -20.0},
    "sound/relic-legendary": {"fn": lambda: sfx_relic_legendary(np.random.default_rng(205)), "lufs": -19.0},
    "sound/puzzle-solved": {"fn": lambda: sfx_puzzle_solved(np.random.default_rng(206)), "lufs": -20.0},
    "sound/collapse-rumble": {"fn": lambda: sfx_collapse_rumble(np.random.default_rng(207)), "lufs": -17.0},
    "sound/boss-intro": {"fn": lambda: sfx_boss_intro(np.random.default_rng(208)), "lufs": -17.0},
    # W1 weapons: shots near vanilla gun loudness, secondary cues quieter (they repeat in fights)
    "sound/weapon-chimera-shot": {"fn": lambda: sfx_chimera_shot(np.random.default_rng(301)), "lufs": -18.0},
    "sound/weapon-arc-zap": {"fn": lambda: sfx_arc_zap(np.random.default_rng(302)), "lufs": -19.0},
    "sound/weapon-arc-jump": {"fn": lambda: sfx_arc_jump(np.random.default_rng(303)), "lufs": -24.0},
    "sound/weapon-shard-shot": {"fn": lambda: sfx_shard_shot(np.random.default_rng(304)), "lufs": -19.0},
    "sound/weapon-shard-shatter": {"fn": lambda: sfx_shard_shatter(np.random.default_rng(305)), "lufs": -20.0},
    "sound/weapon-glaive-throw": {"fn": lambda: sfx_glaive_throw(np.random.default_rng(306)), "lufs": -20.0},
    "sound/weapon-glaive-catch": {"fn": lambda: sfx_glaive_catch(np.random.default_rng(307)), "lufs": -20.0},
})


# --------------------------------------------------------------------------- io / loudness

def ffmpeg_bin() -> str:
    exe = os.environ.get("FFMPEG") or shutil.which("ffmpeg")
    if not exe:
        sys.exit("[synth_sounds] ffmpeg not found (set FFMPEG or add it to PATH)")
    return exe


def write_wav(path: Path, x: np.ndarray) -> None:
    data = x.T if x.ndim == 2 else x[:, None]
    pcm = (np.clip(data, -1, 1) * 32767).astype("<i2")
    with wave.open(str(path), "wb") as w:
        w.setnchannels(pcm.shape[1]); w.setsampwidth(2); w.setframerate(SR)
        w.writeframes(pcm.tobytes())


def loudness(path: Path) -> tuple[float, float]:
    """(integrated LUFS, true peak dBFS) with ffmpeg ebur128."""
    p = subprocess.run([ffmpeg_bin(), "-hide_banner", "-nostats", "-i", str(path), "-af", "ebur128=peak=true",
                        "-f", "null", "-"], capture_output=True, text=True)
    i = re.findall(r"I:\s+(-?[\d.]+|-inf) LUFS", p.stderr)
    pk = re.findall(r"Peak:\s+(-?[\d.]+|-inf) dBFS", p.stderr)
    return float(i[-1]) if i else float("-inf"), float(pk[-1]) if pk else float("-inf")


def load_manifest() -> dict:
    import json
    return json.loads((ROOT / "docs" / "prompts" / "2026-12-12-brood-delve" / "assets" / "manifest.json").read_text(encoding="utf-8"))


def render(aid: str, channels: int, tmp: Path) -> tuple[np.ndarray, Path]:
    spec = SOUNDS[aid]
    x = spec["fn"]()
    if x.ndim == 2 and channels == 1:
        x = x.mean(axis=0)
    elif x.ndim == 1 and channels == 2:
        x = np.stack([x, x])
    if spec.get("loop"):  # periodic signal: start the file at its quietest 50 ms so codec error at the seam stays tiny
        mono = x if x.ndim == 1 else x.mean(axis=0)
        w = int(0.05 * SR)
        e = np.convolve(np.concatenate([mono, mono[:w]]) ** 2, np.ones(w), "valid")[: mono.size]
        x = np.roll(x, -int(np.argmin(e) + w // 2), axis=-1)
    x = x / (np.abs(x).max() + 1e-9) * 0.5
    wav = tmp / (aid.split("/")[-1] + ".wav")
    write_wav(wav, x)
    lufs, _ = loudness(wav)
    gain = 10 ** ((spec["lufs"] - lufs) / 20)
    x = x * gain
    peak = np.abs(x).max()
    ceiling = 10 ** (CEILING_DB / 20)
    if peak > ceiling:  # soft limiter keeps the loudness target with a -1 dBFS ceiling
        x = np.tanh(x / ceiling) * ceiling
    write_wav(wav, x)
    return x, wav


def encode(wav: Path, out: Path, channels: int) -> None:
    out.parent.mkdir(parents=True, exist_ok=True)
    subprocess.run([ffmpeg_bin(), "-hide_banner", "-loglevel", "error", "-y", "-i", str(wav), "-ac", str(channels),
                    "-ar", str(SR), "-c:a", "libvorbis", "-q:a", "5", "-map_metadata", "-1",
                    "-metadata", "comment=Brood Delve - procedural synthesis (tools/assets/synth_sounds.py), original",
                    str(out)], check=True)


def cmd_build(a) -> int:
    man = load_manifest()
    mod_root = Path(a.mod_root)
    only = set(a.only.split(",")) if a.only else None
    tmp = Path(a.keep_wav) if a.keep_wav else Path(tempfile.mkdtemp(prefix="bd-synth-"))
    tmp.mkdir(parents=True, exist_ok=True)
    try:
        for asset in man["assets"]:
            if asset["id"] not in SOUNDS or (only and asset["id"] not in only):
                continue
            ch = man["profiles"][asset["profile"]]["channels"]
            _, wav = render(asset["id"], ch, tmp)
            out = mod_root / asset["path"]
            encode(wav, out, ch)
            print(f"written {out.relative_to(ROOT) if out.is_relative_to(ROOT) else out}")
    finally:
        if not a.keep_wav:
            shutil.rmtree(tmp, ignore_errors=True)
    return cmd_measure(a)


def seam_ratio(path: Path, channels: int) -> float:
    """Loop seam check: |last-first| jump vs the 99th percentile sample-to-sample step (< 1: no click)."""
    p = subprocess.run([ffmpeg_bin(), "-hide_banner", "-loglevel", "error", "-i", str(path), "-f", "s16le",
                        "-ac", str(channels), "-"], capture_output=True)
    x = np.frombuffer(p.stdout, "<i2").reshape(-1, channels).astype(np.float64)
    step = np.percentile(np.abs(np.diff(x, axis=0)), 99) + 1
    return float(np.abs(x[-1] - x[0]).max() / step)


def cmd_measure(a) -> int:
    man = load_manifest()
    mod_root = Path(a.mod_root)
    print(f"{'asset':<30} {'ch':>2} {'dur s':>6} {'LUFS':>6} {'target':>6} {'peak':>6} {'seam':>5}")
    bad = 0
    for asset in man["assets"]:
        if asset["id"] not in SOUNDS:
            continue
        f = mod_root / asset["path"]
        if not f.exists():
            print(f"{asset['id']:<30} missing"); bad += 1; continue
        ch = man["profiles"][asset["profile"]]["channels"]
        dur = float(subprocess.run([shutil.which("ffprobe") or "ffprobe", "-v", "error", "-show_entries",
                                    "format=duration", "-of", "csv=p=0", str(f)], capture_output=True, text=True).stdout or 0)
        lufs, peak = loudness(f)
        seam = seam_ratio(f, ch) if SOUNDS[asset["id"]].get("loop") else float("nan")
        tgt = SOUNDS[asset["id"]]["lufs"]
        ok = abs(lufs - tgt) <= 1.5 and peak <= -0.5 and not (seam >= 1)
        flag = "" if ok else "  <-- check"
        bad += bool(flag)
        print(f"{asset['id']:<30} {ch:>2} {dur:6.2f} {lufs:6.1f} {tgt:6.1f} {peak:6.1f} {seam:5.1f}{flag}")
    return 1 if bad else 0


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = ap.add_subparsers(dest="cmd", required=True)
    default_root = os.environ.get("BD_MOD_ROOT") or str(ROOT / "mod" / "brood-delve")
    b = sub.add_parser("build"); b.add_argument("--only"); b.add_argument("--mod-root", default=default_root)
    b.add_argument("--keep-wav")
    m = sub.add_parser("measure"); m.add_argument("--mod-root", default=default_root)
    a = ap.parse_args()
    return {"build": cmd_build, "measure": cmd_measure}[a.cmd](a)


if __name__ == "__main__":
    sys.exit(main())
