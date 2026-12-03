"""Builds AuctionX/Media/Logo.tga (the terminal portrait and minimap icon): the AX coin, 128x128 RGBA.

    python tools/gen_logo.py <AX coin PNG, 1024x1024>

The coin is centered in the texture, and the "AX" lettering is re-centered on the coin: its bounding box
sits on the coin's center, nudged up by half the gap between its ink centroid and its box center (the A's
heavy foot makes a box-centered "AX" look low).
"""
import os
import sys

import numpy as np
from PIL import Image

OUT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "AuctionX", "Media", "Logo.tga")


def build(path):
    src = np.array(Image.open(path).convert("RGBA")).astype(float)
    h, w = src.shape[:2]
    yy, xx = np.mgrid[0:h, 0:w]
    ys, xs = np.nonzero(src[..., 3] > 128)
    cx, cy = (xs.min() + xs.max()) / 2, (ys.min() + ys.max()) / 2
    radius = (xs.max() - xs.min()) / 2
    inner = np.hypot(xx - cx, yy - cy) < radius * 0.84  # the coin face, inside the rim
    face, ink = np.array([255.0, 199.0, 51.0]), np.array([20.0, 20.0, 24.0])

    def lum(c):
        return c[..., 0] * 0.3 + c[..., 1] * 0.59 + c[..., 2] * 0.11

    mask = np.clip((lum(face) - lum(src[..., :3])) / (lum(face) - lum(ink)), 0, 1) * inner
    ys, xs = np.nonzero(mask > 0.5)
    bx, by = (xs.min() + xs.max()) / 2, (ys.min() + ys.max()) / 2
    iy = (mask * yy).sum() / mask.sum()
    dx = int(round(cx - bx))
    dy = int(round(cy - max(0.0, iy - by) / 2 - by))
    mask = np.roll(np.roll(mask, dy, 0), dx, 1)
    out = src.copy()
    out[inner, :3] = face
    out[..., :3] = out[..., :3] * (1 - mask[..., None]) + ink * mask[..., None]
    img = Image.fromarray(out.round().astype(np.uint8), "RGBA")
    img.resize((128, 128), Image.LANCZOS).save(OUT)


if __name__ == "__main__":
    build(sys.argv[1])
