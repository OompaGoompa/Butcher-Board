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


def cells(npts, seed):
    """Periodic Voronoi edge distance (F2 - F1), 0 on cell borders. Looks like muscle fibre bundles."""
    rng = np.random.default_rng(seed)
    pts = rng.random((npts, 2))
    yy, xx = np.mgrid[0:N, 0:N] / N
    out = np.empty((N, N))
    for r0 in range(0, N, 32):
        px = xx[r0:r0 + 32].reshape(-1, 1)
        py = yy[r0:r0 + 32].reshape(-1, 1)
        dx = np.abs(px - pts[None, :, 0]); dx = np.minimum(dx, 1 - dx)
        dy = np.abs(py - pts[None, :, 1]); dy = np.minimum(dy, 1 - dy)
        d = np.sqrt(dx * dx + dy * dy)
        part = np.partition(d, 1, axis=1)
        out[r0:r0 + 32] = (part[:, 1] - part[:, 0]).reshape(-1, N)
    return out / out.max()


def cut_face(name, dark, light, fat_col, marbling, seed, bundles=900, fibres=False):
    """Close-up cut face: muscle bundles, thin connective lines and fine marbling flecks at steak scale."""
    base = noise(2, 8, seed)
    rgb = mix(col(dark), col(light), np.clip(base * 1.1 - 0.05, 0, 1))
    if fibres:
        f = noise(30, 120, seed + 1, aniso=(0.12, 2.8))
        rgb *= (0.86 + 0.2 * f)[..., None]
    else:
        e = cells(bundles, seed + 1)
        border = 1 - smooth(0.0, 0.06, e)
        rgb = mix(rgb, rgb * 1.18 + 8, border * 0.55)
        rgb *= (0.9 + 0.14 * smooth(0.05, 0.6, e))[..., None]
    rgb *= (0.94 + 0.1 * noise(90, 220, seed + 2))[..., None]
    if marbling > 0:
        n1 = noise(6, 20, seed + 3)
        n1 = warp(n1, noise(3, 9, seed + 4), noise(3, 9, seed + 5), 40)
        ridge = 1 - np.abs(2 * n1 - 1)
        veins = smooth(1 - marbling * 0.06, 1 - marbling * 0.06 + 0.012, ridge)
        gate = smooth(0.45, 0.6, noise(3, 8, seed + 7))      # marbling comes in patches
        fl = 1 - np.abs(2 * noise(40, 110, seed + 6) - 1)
        flecks = smooth(1 - marbling * 0.03, 1 - marbling * 0.03 + 0.01, fl)
        m = np.clip(veins * (0.35 + 0.65 * gate) + flecks * gate, 0, 1)
        rgb = mix(rgb, col(fat_col), m * 0.95)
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
    # Close-up cut faces (steak scale)
    cut_face("cu_beef_hi", (128, 18, 26), (176, 38, 42), (244, 232, 214), 1.0, 301)
    cut_face("cu_beef_med", (122, 16, 24), (168, 34, 38), (242, 230, 212), 0.55, 302)
    cut_face("cu_beef_lean", (112, 14, 22), (156, 30, 34), (238, 226, 208), 0.2, 303)
    cut_face("cu_pork_med", (196, 112, 108), (226, 150, 142), (246, 238, 226), 0.35, 304, bundles=700)
    cut_face("cu_pork_lean", (190, 104, 102), (222, 142, 136), (246, 238, 226), 0.12, 305, bundles=700)
    cut_face("cu_lamb_med", (138, 26, 34), (182, 54, 56), (246, 240, 228), 0.4, 306, bundles=800)
    cut_face("cu_lamb_lean", (128, 22, 30), (170, 46, 48), (246, 240, 228), 0.15, 307, bundles=800)
    cut_face("cu_venison_lean", (88, 12, 20), (122, 22, 28), (230, 220, 205), 0.05, 308, bundles=1100)
    cut_face("cu_chicken_white", (226, 176, 166), (244, 206, 194), (250, 240, 228), 0.0, 309, fibres=True)
    cut_face("cu_chicken_dark", (176, 92, 86), (208, 128, 116), (246, 226, 200), 0.15, 310, fibres=True)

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
