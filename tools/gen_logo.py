"""Builds the AuctionX logo: a polished gold "AX" in a classical serif, with no coin or border.

    python tools/gen_logo.py [font file]

Default font: Palatino Linotype Bold (C:/Windows/Fonts/palab.ttf); any bold serif works.
Writes AuctionX/Media/Logo.tga (the letters: terminal portrait and minimap icon, 128x128 RGBA),
AuctionX/Media/LogoBG*.tga (the portrait's backgrounds, 128x128, see BACKGROUNDS; the terminal puts one
on the frame's own round portrait so it fills the ring exactly, and clicking the logo cycles them) and docs/logo.png (1024x1024, letters on
that background as a disc, for the README and the release page).

The letters are shaded like polished gold: a bevel from a blurred height map, a reflection ramp with a
dark band across the middle (bright top, dark horizon, warm lower half), a white specular from the top
left, a short dark-gold extrusion down-right for depth and a soft black glow behind them so they read on
any background. Nothing has a hard outer edge, so the texture doesn't need to line up with a frame.
"""
import os
import sys

import numpy as np
from PIL import Image, ImageDraw, ImageFont

ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..")
OUT_TGA = os.path.join(ROOT, "AuctionX", "Media", "Logo.tga")
MEDIA = os.path.join(ROOT, "AuctionX", "Media")
# The portrait backgrounds, in click order (Terminal/Core.lua FI.LOGO_BGS): name, inner color, outer color,
# gold dust, top-down instead of radial. The first is the default and also the README logo's background.
BACKGROUNDS = [
    ("LogoBG", (46, 40, 34), (8, 7, 6), True, False),
    ("LogoBG_Gold", (120, 80, 24), (6, 5, 4), False, True),
    ("LogoBG_Blue", (30, 46, 92), (4, 6, 14), False, False),
    ("LogoBG_Red", (96, 20, 14), (10, 3, 2), False, False),
    ("LogoBG_Purple", (66, 30, 90), (8, 4, 12), False, False),
]
OUT_PNG = os.path.join(ROOT, "docs", "logo.png")
FONT = "C:/Windows/Fonts/palab.ttf"
S = 2048  # render size; downsampled for anti-aliasing


def blur(a, radius):
    """Separable Gaussian blur (edge-padded)."""
    n = max(1, int(np.ceil(radius * 3)))
    x = np.arange(-n, n + 1)
    k = np.exp(-(x**2) / (2 * radius**2))
    k /= k.sum()
    for axis in (0, 1):
        p = np.pad(a, [(n, n) if i == axis else (0, 0) for i in (0, 1)], mode="edge")
        out = np.zeros_like(a, dtype=float)
        for i, w in enumerate(k):
            out += w * (p[i : i + a.shape[0]] if axis == 0 else p[:, i : i + a.shape[1]])
        a = out
    return a


def shift(a, dy, dx):
    out = np.zeros_like(a)
    h, w = a.shape
    out[max(dy, 0) : h + min(dy, 0), max(dx, 0) : w + min(dx, 0)] = a[
        max(-dy, 0) : h + min(-dy, 0), max(-dx, 0) : w + min(-dx, 0)
    ]
    return out


def letters(font_path, width=0.86):
    """The "AX" mask (0..1) at S x S: its box is `width` of the texture wide, centered."""
    size = 1000
    for _ in range(3):
        font = ImageFont.truetype(font_path, size)
        x0, y0, x1, y1 = font.getbbox("AX")
        size = int(size * width * S / (x1 - x0))
    font = ImageFont.truetype(font_path, size)
    x0, y0, x1, y1 = font.getbbox("AX")
    img = Image.new("L", (S, S), 0)
    # Box-centered, nudged a little up (the eye reads a box-centered word as low).
    ImageDraw.Draw(img).text(((S - (x1 - x0)) / 2 - x0, (S - (y1 - y0)) / 2 - y0 - S * 0.02), "AX", 255, font=font)
    return np.array(img) / 255.0


def ramp(t):
    """Polished gold: pale top, rich gold, a dark band, then warm gold again."""
    stops = [
        (0.00, (255, 246, 205)),
        (0.22, (250, 204, 96)),
        (0.44, (178, 112, 30)),
        (0.53, (82, 44, 10)),
        (0.62, (196, 128, 40)),
        (0.80, (255, 214, 118)),
        (1.00, (214, 150, 58)),
    ]
    xs = [s[0] for s in stops]
    return np.stack([np.interp(t, xs, [s[1][i] for s in stops]) for i in range(3)], -1)


def over(dst_rgb, dst_a, rgb, a):
    a3 = a[..., None]
    out_a = a + dst_a * (1 - a)
    out_rgb = (rgb * a3 + dst_rgb * dst_a[..., None] * (1 - a3)) / np.maximum(out_a, 1e-6)[..., None]
    return out_rgb, out_a


def render(mask):
    yy, xx = np.mgrid[0:S, 0:S].astype(float)
    ys = np.nonzero(mask.max(1) > 0.5)[0]
    top, bot = ys.min(), ys.max()

    # Bevel: a rounded edge rising to a flat top.
    soft = blur(mask, S * 0.006)
    h = np.clip(soft * 2 - 0.4, 0, 1) ** 0.8 * S * 0.012
    gy, gx = np.gradient(h)
    n = np.stack([-gx, -gy, np.ones_like(h)], -1)
    n /= np.linalg.norm(n, axis=-1, keepdims=True)

    v = np.clip((yy - top) / (bot - top), 0, 1)
    t = np.clip(v + 0.55 * n[..., 1] + 0.2 * n[..., 0], 0, 1)
    face = ramp(t)
    L = np.array([-0.5, -0.75, 0.9])
    L /= np.linalg.norm(L)
    H = (L + [0, 0, 1]) / np.linalg.norm(L + [0, 0, 1])
    spec = np.clip(n @ H, 0, 1)
    face += (spec**80)[..., None] * np.array([255.0, 250.0, 235.0]) * 1.2
    face *= (0.85 + 0.25 * np.clip(n @ L, 0, 1))[..., None]

    rgb = np.zeros((S, S, 3))
    a = np.zeros((S, S))
    # Soft black glow behind the letters.
    glow = np.clip(blur(mask, S * 0.03) * 1.8, 0, 1) * 0.85
    rgb, a = over(rgb, a, np.zeros((S, S, 3)), glow)
    shadow = blur(shift(mask, int(S * 0.02), int(S * 0.014)), S * 0.008) * 0.8
    rgb, a = over(rgb, a, np.zeros((S, S, 3)), shadow)
    # Extrusion: the letter's side, dark gold, stepping down-right.
    depth = int(S * 0.014)
    for k in range(depth, 0, -1):
        m = shift(mask, k, int(k * 0.7))
        shade = 0.55 - 0.3 * k / depth
        side = np.array([196.0, 126.0, 38.0]) * shade
        rgb, a = over(rgb, a, np.broadcast_to(side, (S, S, 3)), m)
    rgb, a = over(rgb, a, np.clip(face, 0, 255), mask)

    # A small four-point glint on the A's apex.
    row = mask[top + int(S * 0.01)] > 0.5
    first = np.argmax(row)
    end = first + np.argmin(row[first:])  # the apex's run of ink, not the X's
    gx0, gy0 = (first + end) / 2, top + S * 0.012
    dx, dy = np.abs(xx - gx0), np.abs(yy - gy0)
    star = np.exp(-dx / (S * 0.003)) * np.exp(-dy / (S * 0.035)) + np.exp(-dy / (S * 0.003)) * np.exp(-dx / (S * 0.035))
    star += np.exp(-(dx**2 + dy**2) / (2 * (S * 0.012) ** 2))
    star = np.clip(star, 0, 1) * 0.9
    rgb, a = over(rgb, a, np.broadcast_to(np.array([255.0, 248.0, 225.0]), (S, S, 3)), star)

    rgba = np.dstack([np.clip(rgb, 0, 255), np.clip(a, 0, 1) * 255])
    return Image.fromarray(rgba.round().astype(np.uint8), "RGBA")


def background(inner, outer, dust=False, linear=False):
    """Opaque, fills the square: inner color in the middle (or at the top) fading to outer."""
    yy, xx = np.mgrid[0:S, 0:S].astype(float)
    c = S / 2 - 0.5
    r = np.clip(np.hypot(xx - c, yy - c) / (S / 2), 0, 1)
    t = np.clip((yy / S - 0.08) / 0.84, 0, 1) if linear else r
    col = np.array(inner, float) * (1 - t[..., None]) + np.array(outer, float) * t[..., None]
    if dust:
        rng = np.random.default_rng(3)
        d = np.zeros((S, S))
        for _ in range(70):
            x, y = rng.uniform(0, S, 2)
            sz, b = rng.uniform(2, 7), rng.uniform(0.2, 0.9)
            x0, x1 = int(max(0, x - 4 * sz)), int(min(S, x + 4 * sz))
            y0, y1 = int(max(0, y - 4 * sz)), int(min(S, y + 4 * sz))
            d[y0:y1, x0:x1] += b * np.exp(-((xx[y0:y1, x0:x1] - x) ** 2 + (yy[y0:y1, x0:x1] - y) ** 2) / (2 * sz * sz))
        col = col + np.clip(d, 0, 1)[..., None] * np.array([255.0, 205.0, 110.0])
    return np.clip(col, 0, 255), r


def build(font_path=FONT):
    img = render(letters(font_path))
    for name, inner, outer, dust, linear in BACKGROUNDS:
        tex, _ = background(inner, outer, dust, linear)
        Image.fromarray(tex.round().astype(np.uint8), "RGB").convert("RGBA").resize((128, 128), Image.LANCZOS).save(
            os.path.join(MEDIA, name + ".tga")
        )
    bg, r = background(*BACKGROUNDS[0][1:])
    os.makedirs(os.path.dirname(OUT_PNG), exist_ok=True)
    img.resize((128, 128), Image.LANCZOS).save(OUT_TGA)
    la = np.array(img).astype(float) / 255
    a = la[..., 3:4]
    rgb = la[..., :3] * 255 * a + bg * (1 - a)
    disc = np.clip((1 - r) * S / 2 + 0.5, 0, 1)
    alpha = np.maximum(a[..., 0], disc)
    full = Image.fromarray(np.dstack([rgb, alpha * 255]).round().astype(np.uint8), "RGBA")
    full.resize((1024, 1024), Image.LANCZOS).save(OUT_PNG)
    return full


if __name__ == "__main__":
    build(*sys.argv[1:2])
