"""Builds the AuctionX logo: a gold coin with a polished rim and raised polished "AX" on a dark bronze field.

    python tools/gen_logo.py <flat AX coin PNG, 1024x1024>

Writes AuctionX/Media/Logo.tga (the terminal portrait and minimap icon, 128x128 RGBA) and
docs/logo.png (1024x1024, for the README and the release page).

The "AX" lettering comes from the flat coin PNG (dark ink inside the rim), re-centered on the coin: its
bounding box sits on the coin's center, nudged up by half the gap between its ink centroid and its box
center (the A's heavy foot makes a box-centered "AX" look low). The metal is rendered from a height map
(domed gold rim with a reeded edge, a groove, a dark brushed bronze field, the letters raised from it), lit
from the top left like WoW's own gold: diffuse + a sky/ground reflection + a tight specular highlight.
"""
import os
import sys

import numpy as np
from PIL import Image

ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..")
OUT_TGA = os.path.join(ROOT, "AuctionX", "Media", "Logo.tga")
OUT_PNG = os.path.join(ROOT, "docs", "logo.png")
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


def letters(path):
    """The AX ink mask (0..1) at S x S, centered on the coin."""
    src = np.array(Image.open(path).convert("RGBA").resize((S, S), Image.LANCZOS)).astype(float)
    yy, xx = np.mgrid[0:S, 0:S]
    ys, xs = np.nonzero(src[..., 3] > 128)
    cx, cy = (xs.min() + xs.max()) / 2, (ys.min() + ys.max()) / 2
    radius = (xs.max() - xs.min()) / 2
    inner = np.hypot(xx - cx, yy - cy) < radius * 0.84
    lum = src[..., 0] * 0.3 + src[..., 1] * 0.59 + src[..., 2] * 0.11
    face, ink = 255 * 0.3 + 199 * 0.59 + 51 * 0.11, 20 * 0.3 + 20 * 0.59 + 24 * 0.11
    mask = np.clip((face - lum) / (face - ink), 0, 1) * inner
    ys, xs = np.nonzero(mask > 0.5)
    bx, by = (xs.min() + xs.max()) / 2, (ys.min() + ys.max()) / 2
    iy = (mask * yy).sum() / mask.sum()
    dx = int(round(S / 2 - bx))
    dy = int(round(S / 2 - max(0.0, iy - by) / 2 - by))
    # Shrink the lettering a touch toward the center so the rim gets room to read as metal.
    m = np.roll(np.roll(mask, dy, 0), dx, 1)
    img = Image.fromarray((m * 255).astype(np.uint8))
    k = 0.92
    small = img.resize((int(S * k), int(S * k)), Image.LANCZOS)
    canvas = Image.new("L", (S, S), 0)
    off = (S - small.width) // 2
    canvas.paste(small, (off, off))
    return np.array(canvas) / 255


def render(mask):
    yy, xx = np.mgrid[0:S, 0:S].astype(float)
    c = S / 2 - 0.5
    R = S * 0.485
    d = np.hypot(xx - c, yy - c)
    r = d / R
    theta = np.arctan2(yy - c, xx - c)

    rim_in, groove = 0.80, 0.765
    # Height in pixels: domed reeded rim, a cut groove, a slightly domed face, raised letters.
    t = np.clip((r - rim_in) / (1 - rim_in), 0, 1)
    rim = np.sqrt(np.clip(1 - (2 * t - 1) ** 2, 0, 1)) * R * 0.07 + R * 0.03
    reed = (r > 0.955) * np.cos(theta * 180) * R * 0.004 * np.clip((r - 0.955) / 0.03, 0, 1)
    face = R * 0.02 * (1 - (r / rim_in) ** 2)
    g = np.exp(-(((r - groove) / 0.012) ** 2)) * R * 0.018
    h = np.where(r >= rim_in, rim + reed, face - g)
    soft = blur(mask, S * 0.004)
    raised = np.clip(soft * 1.6 - 0.3, 0, 1)  # rounded bevel, flat top
    inside = r < rim_in
    h = h + raised * R * 0.06 * inside
    h = blur(h / R, 1.2) * R

    gy, gx = np.gradient(h)
    n = np.stack([-gx, -gy, np.ones_like(h)], -1)
    n /= np.linalg.norm(n, axis=-1, keepdims=True)
    L = np.array([-0.55, -0.7, 0.9])
    L /= np.linalg.norm(L)
    V = np.array([0.0, 0.0, 1.0])
    H = (L + V) / np.linalg.norm(L + V)
    diff = np.clip(n @ L, 0, 1)
    spec = np.clip(n @ H, 0, 1)
    refl = 2 * n[..., 2:3] * n - V  # reflection of the view ray
    sky = np.clip(0.5 - 0.5 * refl[..., 1] - 0.25 * refl[..., 0], 0, 1)  # brighter up-left

    gold = np.array([255.0, 206.0, 72.0])  # letters and rim: polished gold
    face_c = np.array([112.0, 66.0, 20.0])  # the field: dark antique bronze
    letter = np.clip(soft * 2 - 0.5, 0, 1)[..., None]
    is_rim = np.clip((r - rim_in + 0.004) / 0.008, 0, 1)[..., None]
    metal = np.maximum(is_rim, letter * inside[..., None])
    base = face_c * (1 - metal) + gold * metal

    # Fine concentric brushing on the field.
    rng = np.random.default_rng(7)
    rings = rng.normal(0, 1, 4096)
    brush = np.interp(r * 2000, np.arange(4096), rings)
    brush = (1 + 0.06 * brush * np.clip(r / 0.35, 0, 1) * inside * (1 - metal[..., 0]))[..., None]

    light = 0.22 + 0.5 * diff[..., None] + 0.6 * sky[..., None] ** 1.5
    col = base * light * brush
    shine = (0.35 + 0.65 * metal)
    col += (spec**60)[..., None] * np.array([255.0, 248.0, 225.0]) * 0.9 * shine
    col += (spec**10)[..., None] * np.array([255.0, 220.0, 130.0]) * 0.22 * shine
    # A soft glint across the upper-left letters.
    glint = np.exp(-(((xx - c * 0.7) ** 2 + (yy - c * 0.62) ** 2) / (2 * (R * 0.4) ** 2)))
    col += glint[..., None] * np.array([255.0, 240.0, 190.0]) * 0.3 * letter * inside[..., None]
    # Polished-metal banding down the letters: bright top, a light streak, warmer foot.
    v = np.clip((yy - S * 0.33) / (S * 0.34), 0, 1)
    band = 1.18 - 0.38 * v + 0.22 * np.exp(-(((v - 0.42) / 0.06) ** 2))
    col *= (1 + (band - 1) * letter[..., 0] * inside)[..., None]
    # Drop shadow of the letters on the field (down-right), so they lift off it.
    sh = np.roll(np.roll(blur(mask, S * 0.008), int(S * 0.008), 0), int(S * 0.006), 1)
    col *= (1 - 0.6 * sh * (1 - letter[..., 0]) * inside)[..., None]
    # A dark hairline at the coin's outer edge keeps it crisp on any background.
    edge = np.clip((r - 0.985) / 0.015, 0, 1)[..., None]
    col = col * (1 - 0.6 * edge)

    alpha = np.clip((R - d) + 0.5, 0, 1)
    rgba = np.dstack([np.clip(col, 0, 255), alpha * 255])
    return Image.fromarray(rgba.round().astype(np.uint8), "RGBA")


def build(path):
    img = render(letters(path))
    os.makedirs(os.path.dirname(OUT_PNG), exist_ok=True)
    img.resize((1024, 1024), Image.LANCZOS).save(OUT_PNG)
    small = img.resize((128, 128), Image.LANCZOS)
    small.save(OUT_TGA)
    return img


if __name__ == "__main__":
    build(sys.argv[1])
