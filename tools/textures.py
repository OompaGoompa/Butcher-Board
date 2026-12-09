#!/usr/bin/env python3
"""Generates seamless (tileable) textures for Butcher Board's realistic looks.

usage: python3 tools/textures.py   -> ButcherBoard/Resources/Textures/*.jpg
"""
import os
import numpy as np
from PIL import Image

OUT = os.path.join(os.path.dirname(__file__), "..", "ButcherBoard", "Resources", "Textures")
N = 512


def noise(lo, hi, seed, aniso=(1.0, 1.0)):
    """Band-limited periodic noise in 0..1 (periodic because it's built in the frequency domain)."""
    rng = np.random.default_rng(seed)
    white = rng.normal(size=(N, N))
    F = np.fft.fft2(white)
    fy = np.fft.fftfreq(N)[:, None] * N
    fx = np.fft.fftfreq(N)[None, :] * N
    r = np.sqrt((fx / aniso[0]) ** 2 + (fy / aniso[1]) ** 2)
    mask = np.exp(-((np.log(r + 1e-6) - np.log((lo + hi) / 2)) ** 2) / (2 * (np.log(hi / lo) / 2 + 0.2) ** 2))
    mask[0, 0] = 0
    out = np.real(np.fft.ifft2(F * mask))
    out = (out - out.min()) / (out.max() - out.min())
    return out


def warp(img, dx, dy, amount):
    """Periodic domain warp."""
    yy, xx = np.mgrid[0:N, 0:N]
    xs = (xx + (dx - 0.5) * amount).astype(int) % N
    ys = (yy + (dy - 0.5) * amount).astype(int) % N
    return img[ys, xs]


def smooth(edge0, edge1, x):
    t = np.clip((x - edge0) / (edge1 - edge0), 0, 1)
    return t * t * (3 - 2 * t)


def mix(a, b, t):
    t = t[..., None]
    return a * (1 - t) + b * t


def save(name, rgb, q=86):
    os.makedirs(OUT, exist_ok=True)
    Image.fromarray(np.clip(rgb, 0, 255).astype(np.uint8)).save(os.path.join(OUT, name + ".jpg"), quality=q)


def col(c):
    return np.array(c, float)[None, None, :]


def meat(name, dark, light, fat_col, marbling, seed, grain=True):
    base = noise(2, 10, seed)
    fibers = noise(20, 70, seed + 1, aniso=(0.25, 1.6)) if grain else noise(20, 60, seed + 1)
    rgb = mix(col(dark), col(light), np.clip(base * 0.8 + fibers * 0.35 - 0.1, 0, 1))
    # fine speckle
    rgb *= (0.92 + 0.12 * noise(80, 200, seed + 2))[..., None]
    if marbling > 0:
        n1 = noise(4, 13, seed + 3)
        w1 = noise(3, 9, seed + 4)
        w2 = noise(3, 9, seed + 5)
        n1 = warp(n1, w1, w2, 35)
        ridge = 1 - np.abs(2 * n1 - 1)
        thin = noise(30, 90, seed + 6)
        thin = 1 - np.abs(2 * thin - 1)
        veins = smooth(1 - marbling * 0.11, 1 - marbling * 0.11 + 0.035, ridge)
        flecks = smooth(1 - marbling * 0.05, 1 - marbling * 0.05 + 0.02, thin) * 0.8
        m = np.clip(veins + flecks * (marbling > 0.5), 0, 1)
        rgb = mix(rgb, col(fat_col), m * 0.92)
    save(name, rgb)


def belly(name, meat_dark, meat_light, fat_col, seed):
    yy = np.mgrid[0:N, 0:N][0] / N
    n = noise(2, 6, seed)
    w = noise(4, 12, seed + 1)
    bands = np.sin((yy * 5 + (w - 0.5) * 0.25 + (n - 0.5) * 0.2) * 2 * np.pi)
    fatmask = smooth(-0.15, 0.25, bands)
    m = mix(col(meat_dark), col(meat_light), noise(10, 40, seed + 2, aniso=(0.3, 1.5)))
    f = col(fat_col) * (0.95 + 0.06 * noise(20, 60, seed + 3))[..., None]
    save(name, mix(m, f, fatmask))


def flat(name, c1, c2, lo, hi, seed, pores=0.0, pore_col=None, aniso=(1, 1), contrast=1.0):
    n = noise(lo, hi, seed, aniso)
    rgb = mix(col(c1), col(c2), np.clip((n - 0.5) * contrast + 0.5, 0, 1))
    if pores > 0:
        p = noise(90, 220, seed + 9)
        mask = smooth(1 - pores, 1 - pores + 0.04, p)
        rgb = mix(rgb, col(pore_col or c1) * 0.85, mask * 0.7)
    save(name, rgb)


def hair(name, c1, c2, seed, length=(0.15, 2.4), patch=None):
    base = noise(2, 8, seed)
    strands = noise(30, 120, seed + 1, aniso=length)
    rgb = mix(col(c1), col(c2), np.clip(base * 0.6 + strands * 0.6 - 0.1, 0, 1))
    rgb *= (0.85 + 0.25 * strands)[..., None]
    save(name, rgb)


def wool(name, seed):
    n = noise(14, 40, seed)
    w1, w2 = noise(4, 10, seed + 1), noise(4, 10, seed + 2)
    n = warp(n, w1, w2, 40)
    curls = 1 - np.abs(2 * n - 1)
    rgb = mix(col((176, 166, 146)), col((242, 236, 222)), smooth(0.2, 0.9, curls))
    save(name, rgb)


def feathers(name, seed):
    yy, xx = np.mgrid[0:N, 0:N] / N
    n = noise(3, 8, seed)
    rows = (yy * 14 + (n - 0.5) * 0.8) % 1.0
    shaft = noise(40, 140, seed + 1, aniso=(0.2, 2.5))
    v = smooth(0.0, 0.85, rows) * 0.25 + shaft * 0.35
    rgb = mix(col((205, 198, 186)), col((250, 248, 244)), np.clip(v + 0.45, 0, 1))
    save(name, rgb)


def main():
    # Beef — cherry red with creamy-white fat
    meat("beef_meat_hi", (120, 18, 22), (196, 52, 50), (244, 232, 214), 0.95, 11)
    meat("beef_meat_med", (118, 20, 24), (190, 50, 48), (244, 232, 214), 0.55, 12)
    meat("beef_meat_lean", (112, 18, 22), (180, 44, 44), (240, 226, 208), 0.18, 13)
    # Pork — pale pink with white fat
    meat("pork_meat_med", (190, 110, 110), (236, 166, 160), (250, 244, 236), 0.4, 21)
    meat("pork_meat_lean", (186, 104, 104), (230, 156, 150), (250, 244, 236), 0.12, 22)
    belly("pork_belly", (178, 92, 92), (226, 150, 144), (250, 243, 232), 23)
    # Lamb — brick red with firm white fat
    meat("lamb_meat_med", (128, 30, 34), (188, 68, 66), (246, 240, 226), 0.45, 31)
    meat("lamb_meat_lean", (120, 26, 30), (176, 58, 58), (246, 240, 226), 0.15, 32)
    # Venison — very dark, very lean
    meat("venison_meat_lean", (72, 12, 16), (132, 30, 34), (236, 228, 214), 0.05, 41)
    # Chicken — white & dark meat
    meat("chicken_meat_white", (226, 176, 160), (246, 214, 198), (252, 240, 210), 0.0, 51)
    meat("chicken_meat_dark", (176, 106, 96), (214, 146, 132), (252, 240, 210), 0.1, 52)
    # Fat, bone, rind, skin
    flat("fat_beef", (232, 218, 186), (250, 242, 222), 4, 30, 61, pores=0.08, pore_col=(220, 200, 170), contrast=1.2)
    flat("fat_white", (238, 232, 218), (252, 250, 244), 4, 30, 62, pores=0.06, pore_col=(226, 218, 204))
    flat("bone", (214, 202, 176), (242, 236, 220), 6, 40, 63, pores=0.12, pore_col=(160, 138, 110), contrast=1.4)
    flat("pork_rind", (232, 196, 180), (248, 224, 210), 5, 40, 64, pores=0.1, pore_col=(200, 160, 146))
    flat("chicken_skin", (234, 204, 160), (250, 228, 190), 6, 50, 65, pores=0.22, pore_col=(214, 178, 132), contrast=1.3)
    flat("silverskin", (150, 40, 44), (190, 120, 124), 3, 20, 66, aniso=(0.3, 2.0), contrast=1.5)
    # Live animal coats
    hair("hide_beef", (78, 38, 22), (150, 82, 48), 71)
    flat("hide_pork", (226, 164, 154), (246, 196, 186), 6, 60, 72, pores=0.06, pore_col=(210, 150, 140))
    wool("hide_lamb", 73)
    hair("hide_deer", (102, 70, 44), (170, 128, 88), 74, length=(0.12, 2.8))
    feathers("hide_chicken", 75)
    # Butcher block (end-grain-ish maple)
    yy, xx = np.mgrid[0:N, 0:N] / N
    rings = noise(2, 6, 81, aniso=(0.15, 3.0))
    grain = np.sin((xx * 3 + rings * 1.5) * 2 * np.pi * 6) * 0.5 + 0.5
    fine = noise(40, 160, 82, aniso=(0.1, 4.0))
    wood = mix(col((170, 120, 70)), col((222, 180, 128)), np.clip(grain * 0.5 + fine * 0.5, 0, 1))
    save("wood", wood)
    print("textures written to", os.path.abspath(OUT))


if __name__ == "__main__":
    main()
