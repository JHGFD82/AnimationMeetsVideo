#!/usr/bin/env python3
"""Makes a 24-minute episode of made-up animation, for EpisodeBenchmark.

    scripts/make-episode.py <folder> [--seconds 1440]

Needs ffmpeg (with libx264 and libx265) and numpy, neither of which the app
or its tests use. Takes about 11 minutes, and writes 1.3 GB in all:

    episode-h264.mkv     1080p, 24000/1001 fps, H.264, AAC stereo
    episode-hevc10.mkv   the same pictures as 10-bit HEVC
    episode-h264.mp4     the first one's streams in an MP4
    episode.json         the frame each shot starts on, and where the
                         songs' beats are

The pictures are drawn as animation is: a painted background, held or
panning, and a figure redrawn every second or third frame, or held still,
with fine grain over it all. Shots last 1.5 to 8 s, 0.7 to 2 s in the
opening and ending. Some begin with a fade up from black, whose first
frame is a cut to black, and some have a white flash of one or two frames,
which isn't a cut. The same
seed makes the same pictures each time.
"""
import argparse, json, pathlib, subprocess
import numpy as np

W, H = 1920, 1080
FPS = 24000 / 1001
SONG = 90.0
RATE = 48000


def background(rng):
    """A painted backdrop larger than the frame, to pan over: Y, U, V."""
    w, h = W + 480, H + 120
    planes = []
    for (pw, ph, low, high) in ((w, h, 30, 205), (w // 2, h // 2, 95, 160), (w // 2, h // 2, 95, 160)):
        coarse = rng.uniform(low, high, (6, 9))
        y, x = np.linspace(0, 5, ph), np.linspace(0, 8, pw)
        yi, xi = np.minimum(y.astype(int), 4), np.minimum(x.astype(int), 7)
        yf, xf = (y - yi)[:, None], (x - xi)[None, :]
        c = coarse
        planes.append((c[yi][:, xi] * (1 - yf) * (1 - xf) + c[yi + 1][:, xi] * yf * (1 - xf)
                       + c[yi][:, xi + 1] * (1 - yf) * xf + c[yi + 1][:, xi + 1] * yf * xf))
    # Hard edges, as buildings and furniture have.
    for _ in range(14):
        x0, y0 = int(rng.integers(0, w - 200)) & ~1, int(rng.integers(0, h - 120)) & ~1
        bw, bh = int(rng.integers(80, 600)) & ~1, int(rng.integers(60, 500)) & ~1
        planes[0][y0:y0 + bh, x0:x0 + bw] = np.clip(planes[0][y0:y0 + bh, x0:x0 + bw] + rng.uniform(-60, 60), 25, 215)
        for p in planes[1:]:
            p[y0 // 2:(y0 + bh) // 2, x0 // 2:(x0 + bw) // 2] = rng.uniform(95, 160)
    return [p.astype(np.uint8) for p in planes]


def shots(rng, frames):
    """(first frame, length, kind) of every shot."""
    plan, at = [], 0
    while at < frames:
        t = at / FPS
        song = t < SONG or t > frames / FPS - SONG
        length = int(round((rng.uniform(0.7, 2.0) if song else rng.uniform(1.5, 8.0)) * FPS))
        if frames - at - length < 20:
            length = frames - at
        plan.append((at, length))
        at += length
    return plan


def video(rng, frames, sink):
    yy, xx = np.mgrid[0:H, 0:W]
    grain = [rng.integers(0, 5, (H, W), dtype=np.uint8) for _ in range(7)]
    backs = [background(rng) for _ in range(48)]
    plan, starts, fades, flashes = shots(rng, frames), [], [], []
    last = -1
    for number, (first, length) in enumerate(plan):
        pick = int(rng.integers(0, len(backs)))
        while pick == last:
            pick = int(rng.integers(0, len(backs)))
        last = pick
        back = backs[pick]
        pan = rng.choice([0, 0, 0, 1, 2, 3]) * rng.choice([-1, 1]) * 2
        hold = int(rng.choice([0, 2, 2, 3, 3, 3]))
        cx, cy = rng.uniform(0.25, 0.75) * W, rng.uniform(0.45, 0.7) * H
        rx, ry = rng.uniform(120, 360), rng.uniform(200, 480)
        tone, u, v = rng.integers(60, 235), rng.integers(80, 176), rng.integers(80, 176)
        fade = number > 0 and length > 60 and rng.random() < 0.04
        flash = int(rng.integers(20, length - 20)) if length > 60 and rng.random() < 0.08 else None
        flash_length = int(rng.integers(1, 3))
        starts.append(first)
        if fade:
            fades.append(first)
        if flash is not None:
            flashes.append([first + flash, flash_length])
        drawn = None
        for i in range(length):
            pose = i // hold if hold else 0
            dx = 240 + int(np.clip(pan * i, -238, 238)) // 2 * 2
            if drawn is None or drawn[0] != (pose, dx):
                Y = back[0][60:60 + H, dx:dx + W].copy()
                U, V = (p[30:30 + H // 2, dx // 2:dx // 2 + W // 2].copy() for p in back[1:])
                x = cx + 60 * np.sin(pose * 0.7) + 5 * pose
                y = cy + 25 * np.cos(pose * 0.9)
                x0, x1 = int(max(0, x - rx)) & ~1, int(min(W, x + rx)) & ~1
                y0, y1 = int(max(0, y - ry)) & ~1, int(min(H, y + ry)) & ~1
                if x1 > x0 and y1 > y0:
                    r = ((xx[y0:y1, x0:x1] - x) / rx) ** 2 + ((yy[y0:y1, x0:x1] - y) / ry) ** 2
                    Y[y0:y1, x0:x1][r < 1] = tone
                    Y[y0:y1, x0:x1][(r < 1) & (r > 0.95)] = 22
                    half = r[::2, ::2] < 1
                    U[y0 // 2:y1 // 2, x0 // 2:x1 // 2][half] = u
                    V[y0 // 2:y1 // 2, x0 // 2:x1 // 2][half] = v
                drawn = ((pose, dx), Y, U, V)
            _, Y, U, V = drawn
            if flash is not None and flash <= i < flash + flash_length:
                sink.write(np.full((H, W), 233, np.uint8).data)
                sink.write(np.full((H, W // 2), 128, np.uint8).data)
                continue
            out = Y + grain[(first + i) % 7]
            # A fade rises out of black, a second long.
            level = min(1.0, i / 24) if fade else 1.0
            if level < 1:
                out = (16 + (out.astype(np.float32) - 16) * level).astype(np.uint8)
                U = (128 + (U.astype(np.float32) - 128) * level).astype(np.uint8)
                V = (128 + (V.astype(np.float32) - 128) * level).astype(np.uint8)
            sink.write(np.ascontiguousarray(out).data)
            sink.write(np.ascontiguousarray(U).data)
            sink.write(np.ascontiguousarray(V).data)
    return starts, fades, flashes



def sound(rng, seconds, path):
    """Songs at 128 beats a minute at both ends, and between them bursts of
    speech-like noise over a quiet room."""
    n = int(seconds * RATE)
    t = np.arange(n) / RATE
    room = np.convolve(rng.normal(0, 1, n), np.ones(8) / 8, "same") * 0.004
    syllables = np.repeat(rng.random(int(seconds * 5) + 2) > 0.45, RATE // 5)[:n]
    voice = np.sin(2 * np.pi * 170 * t + 3 * np.sin(2 * np.pi * 4 * t)) * (0.5 + 0.5 * np.sin(2 * np.pi * 5 * t)) * syllables * 0.12
    mono = room + voice
    beats = []
    beat = 60 / 128
    k = np.arange(int(0.2 * RATE)) / RATE
    kick = np.sin(2 * np.pi * (50 + 90 * np.exp(-k * 30)) * k) * np.exp(-k * 18) * 0.7
    hat = rng.normal(0, 1, int(0.04 * RATE)) * np.exp(-np.arange(int(0.04 * RATE)) / RATE * 90) * 0.15
    for start in (0.0, seconds - SONG):
        a, b = int(start * RATE), int((start + SONG) * RATE)
        s = t[a:b] - start
        root = np.array([220.0, 174.61, 261.63, 196.0])[(s // (beat * 4)).astype(int) % 4]
        mono[a:b] = sum(np.sin(2 * np.pi * root * m * s) for m in (1, 1.26, 1.5)) * 0.06
        for i in range(int((SONG - 0.5) / beat)):
            at = a + int((0.2 + i * beat) * RATE)
            beats.append(at / RATE)
            mono[at:at + len(kick)] += kick
            off = at + int(beat / 2 * RATE)
            mono[off:off + len(hat)] += hat
    stereo = np.stack([mono, np.roll(mono, 40)], 1)
    raw = (np.clip(stereo, -0.98, 0.98) * 32767).astype("<i2").tobytes()
    subprocess.run(
        ["ffmpeg", "-v", "error", "-y", "-f", "s16le", "-ar", str(RATE), "-ac", "2", "-i", "-", "-c:a", "aac", "-b:a", "192k", path],
        input=raw, check=True)
    return beats


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("folder", type=pathlib.Path)
    parser.add_argument("--seconds", type=float, default=1440)
    given = parser.parse_args()
    folder = given.folder
    folder.mkdir(parents=True, exist_ok=True)
    rng = np.random.default_rng(24)
    frames = int(given.seconds * FPS)
    beats = sound(rng, frames / FPS, folder / "sound.m4a")
    tags = ["-color_primaries", "bt709", "-color_trc", "bt709", "-colorspace", "bt709", "-color_range", "tv"]
    join = ["-map", "0:v", "-map", "1:a", "-c:a", "copy"]
    # One pass of pictures into both encoders.
    command = [
        "ffmpeg", "-v", "error", "-y", "-f", "rawvideo", "-pix_fmt", "yuv420p", "-s", f"{W}x{H}", "-r", "24000/1001", "-i", "-",
        "-i", folder / "sound.m4a",
        *join, "-c:v", "libx264", "-preset", "fast", "-tune", "animation", "-crf", "18", "-g", "250", "-bf", "8", *tags,
        folder / "episode-h264.mkv",
        *join, "-c:v", "libx265", "-preset", "veryfast", "-crf", "20", "-pix_fmt", "yuv420p10le", "-x265-params", "log-level=error:keyint=250",
        *tags, folder / "episode-hevc10.mkv",
    ]
    encoder = subprocess.Popen(command, stdin=subprocess.PIPE)
    starts, fades, flashes = video(rng, frames, encoder.stdin)
    encoder.stdin.close()
    if encoder.wait() != 0:
        raise SystemExit("ffmpeg failed")
    subprocess.run(["ffmpeg", "-v", "error", "-y", "-i", folder / "episode-h264.mkv", "-c", "copy", folder / "episode-h264.mp4"], check=True)
    (folder / "sound.m4a").unlink()
    (folder / "episode.json").write_text(json.dumps(
        {"frames": frames, "cuts": starts[1:], "fades": fades, "flashes": flashes, "beats": beats}))
    print(f"{frames} frames, {len(starts) - 1} cuts, {len(fades)} fades, {len(flashes)} flashes")


if __name__ == "__main__":
    main()
