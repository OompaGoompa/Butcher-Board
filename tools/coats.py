#!/usr/bin/env python3
"""Live-animal coats: hair, wool, pig skin and feathers, each with a normal map.

Hair is drawn by pushing sparse noise along a gently wandering direction field (line-integral
convolution), so every root leaves a tapering strand. Everything is periodic so it tiles.

usage: python3 tools/coats.py   -> ButcherBoard/Resources/Textures/hide_*.jpg (+ _n normal maps)
"""
import os
import numpy as np
from PIL import Image

OUT = os.path.join(os.path.dirname(__file__), "..", "ButcherBoard", "Resources", "Textures")
N = 1024


def noise(lo, hi, seed, n=N, aniso=(1.0, 1.0)):
    rng = np.random.default_rng(seed)
    F = np.fft.fft2(rng.normal(size=(n, n)))
    fy = np.fft.fftfreq(n)[:, None] * n
    fx = np.fft.fftfreq(n)[None, :] * n
    r = np.sqrt((fx / aniso[0]) ** 2 + (fy / aniso[1]) ** 2)
    mask = np.exp(-((np.log(r + 1e-6) - np.log((lo + hi) / 2)) ** 2) / (2 * (np.log(hi / lo) / 2 + 0.2) ** 2))
    mask[0, 0] = 0
    out = np.real(np.fft.ifft2(F * mask))
    return (out - out.min()) / (out.max() - out.min())


def smooth(e0, e1, x):
    t = np.clip((x - e0) / (e1 - e0), 0, 1)
    return t * t * (3 - 2 * t)


def col(c):
    return np.array(c, float)[None, None, :]


def mix(a, b, t):
    return a * (1 - t[..., None]) + b * t[..., None]


def save(name, rgb, q=88):
    Image.fromarray(np.clip(rgb, 0, 255).astype(np.uint8)).save(os.path.join(OUT, name + ".jpg"), quality=q)


def normal_map(name, h, strength):
    gx = (np.roll(h, -1, axis=1) - np.roll(h, 1, axis=1)) * strength
    gy = (np.roll(h, -1, axis=0) - np.roll(h, 1, axis=0)) * strength
    n = np.stack([-gx, gy, np.ones_like(h)], axis=-1)
    n /= np.linalg.norm(n, axis=-1, keepdims=True)
    save(name, (n * 0.5 + 0.5) * 255, q=92)


def strands(seed, angle, wander, length, density, curl=0.0):
    """Tapering strands along a direction field. angle in degrees (0 = along u), wander in radians."""
    rng = np.random.default_rng(seed)
    roots = (rng.random((N, N)) < density) * rng.uniform(0.55, 1.0, (N, N))
    theta = np.radians(angle) + (noise(1.5, 5, seed + 1) - 0.5) * 2 * wander
    if curl:
        theta = theta + (noise(12, 30, seed + 2) - 0.5) * 2 * curl
    dx, dy = np.cos(theta), np.sin(theta)
    yy, xx = np.mgrid[0:N, 0:N].astype(float)
    acc = np.zeros((N, N))
    x, y = xx.copy(), yy.copy()
    for k in range(length):
        xi = np.round(x).astype(int) % N
        yi = np.round(y).astype(int) % N
        w = (1 - k / length) ** 0.7
        acc = np.maximum(acc, roots[yi, xi] * w)
        x += dx[yi, xi]
        y += dy[yi, xi]
    return acc


def hair_coat(name, dark, mid, light, seed, angle=8, wander=0.35, length=70, density=0.012, patch=(2, 6), sheen=0.35,
              strength=2.2):
    s1 = strands(seed, angle, wander, length, density)
    s2 = strands(seed + 10, angle + 4, wander, int(length * 0.6), density * 1.6)
    hair = np.clip(s1 * 0.65 + s2 * 0.45, 0, 1)
    base = noise(*patch, seed + 3)
    under = mix(col(dark), col(mid), smooth(0.2, 0.85, base))
    rgb = mix(under, col(light), np.clip(hair * sheen + (base - 0.5) * 0.12, 0, 1))
    rgb *= (0.82 + 0.3 * hair)[..., None]
    save(name, rgb)
    normal_map(name + "_n", hair * 0.8 + noise(20, 60, seed + 4) * 0.2, strength)


def pig_skin(name, seed):
    mott = noise(3, 10, seed)
    fine = noise(60, 160, seed + 1)
    rgb = mix(col((222, 156, 146)), col((244, 192, 180)), smooth(0.25, 0.8, mott))
    rgb = mix(rgb, col((208, 140, 132)), smooth(0.72, 0.8, fine) * 0.5)        # pores
    bristle = strands(seed + 2, 15, 0.5, 18, 0.0008)
    rgb = mix(rgb, col((250, 226, 214)), bristle * 0.3)
    save(name, rgb)
    creases = noise(5, 14, seed + 3, aniso=(0.35, 1.6))
    h = smooth(0.55, 0.62, creases) * 0.4 + fine * 0.35 + bristle * 0.4
    normal_map(name + "_n", h, 1.4)


def cells_f1(npts, seed, n=512):
    rng = np.random.default_rng(seed)
    pts = rng.random((npts, 2))
    yy, xx = np.mgrid[0:n, 0:n] / n
    f1 = np.empty((n, n)); f2 = np.empty((n, n))
    for r0 in range(0, n, 32):
        px = xx[r0:r0 + 32].reshape(-1, 1); py = yy[r0:r0 + 32].reshape(-1, 1)
        dx = np.abs(px - pts[None, :, 0]); dx = np.minimum(dx, 1 - dx)
        dy = np.abs(py - pts[None, :, 1]); dy = np.minimum(dy, 1 - dy)
        d = np.sqrt(dx * dx + dy * dy)
        part = np.partition(d, 1, axis=1)
        f1[r0:r0 + 32] = part[:, 0].reshape(-1, n); f2[r0:r0 + 32] = part[:, 1].reshape(-1, n)
    return f1, f2


def upsample(a):
    return np.array(Image.fromarray((a * 65535).astype(np.uint16)).resize((N, N), Image.BICUBIC), float) / 65535


def domes(npts, rmin, rmax, seed, n=512):
    """Height field of many overlapping round bumps (periodic)."""
    rng = np.random.default_rng(seed)
    pts = rng.random((npts, 2)); rad = rng.uniform(rmin, rmax, npts)
    yy, xx = np.mgrid[0:n, 0:n] / n
    out = np.zeros((n, n))
    for r0 in range(0, n, 16):
        px = xx[r0:r0 + 16].reshape(-1, 1); py = yy[r0:r0 + 16].reshape(-1, 1)
        dx = np.abs(px - pts[None, :, 0]); dx = np.minimum(dx, 1 - dx)
        dy = np.abs(py - pts[None, :, 1]); dy = np.minimum(dy, 1 - dy)
        q = 1 - (dx * dx + dy * dy) / (rad[None, :] ** 2)
        out[r0:r0 + 16] = np.sqrt(np.clip(q, 0, 1)).max(axis=1).reshape(-1, n)
    return out


def wool(name, seed):
    """Lots of small rounded locks of wool with shadowed gaps between them, crimped fibres on top."""
    lump = upsample(domes(2600, 0.016, 0.03, seed))
    crimp = strands(seed + 1, 30, 1.2, 16, 0.03, curl=1.6)
    h = lump * 0.8 + crimp * 0.25
    rgb = mix(col((180, 170, 148)), col((240, 233, 214)), np.clip(smooth(0.0, 0.95, lump) * 0.7 + 0.3, 0, 1))
    rgb = mix(rgb, col((248, 244, 232)), crimp * 0.3 * lump)
    rgb *= (0.93 + 0.1 * noise(2, 6, seed + 2))[..., None]
    save(name, rgb)
    normal_map(name + "_n", h, 2.4)


def feathers(name, seed, c_dark, c_light, rows=9, cols=7):
    """Overlapping contour feathers pointing back (towards -u), rounded tips, a shaft and barbs."""
    yy, xx = np.mgrid[0:N, 0:N] / N
    wob = (noise(2, 5, seed) - 0.5) * 0.06
    best = np.full((N, N), -1.0); shade = np.zeros((N, N)); vane = np.zeros((N, N))
    # feathers in columns along u; each one covers the tail of the one behind it
    for c in range(cols):
        for r in range(rows):
            cu = (c + 0.5) / cols
            cv = (r + 0.5 + (0.5 if c % 2 else 0)) / rows
            du = ((xx - cu + 0.5) % 1.0) - 0.5 + wob
            dv = ((yy - cv + 0.5) % 1.0) - 0.5
            L, Wd = 1.6 / cols, 0.62 / rows
            # tip is at du = -L/2 (rounded), root towards +u
            e = (du / L) ** 2 * 4 + (dv / Wd) ** 2
            inside = (e < 1) & (du < L * 0.5)
            order = -du                                   # the feather nearer the tip lies on top
            take = inside & (order > best)
            best = np.where(take, order, best)
            shade = np.where(take, 1 - e, shade)
            barbs = 0.5 + 0.5 * np.sin((dv / Wd * 18 + du / L * 6) * np.pi)
            shaft = np.exp(-(dv / (Wd * 0.05)) ** 2)
            vane = np.where(take, barbs * 0.5 + shaft * 0.8, vane)
    edge = smooth(0.0, 0.35, shade)
    rgb = mix(col(c_dark), col(c_light), np.clip(edge * 0.45 + vane * 0.15 + 0.4, 0, 1))
    save(name, rgb)
    normal_map(name + "_n", edge * 0.5 + vane * 0.2, 1.6)


def carcass_lean(name, fat, meat, seed):
    """Thin fat and membrane over lean muscle: cream patches with pink-red showing through."""
    n = noise(4, 16, seed)
    streak = noise(10, 40, seed + 1, aniso=(0.3, 2.0))
    t = smooth(0.2, 0.7, n * 0.6 + streak * 0.4) * 0.6 + 0.3
    rgb = mix(col(meat), col(fat), t)
    rgb *= (0.93 + 0.1 * noise(30, 90, seed + 2))[..., None]
    save(name, rgb)


def main():
    os.makedirs(OUT, exist_ok=True)
    hair_coat("hide_beef", (98, 46, 24), (122, 60, 32), (176, 104, 62), 71)
    hair_coat("hide_deer", (108, 80, 54), (130, 98, 66), (196, 164, 126), 74, angle=10, length=60, density=0.016)
    hair_coat("hide_lamb_face", (196, 178, 150), (226, 212, 186), (246, 238, 222), 76, length=34, density=0.02,
              sheen=0.25, strength=1.6)
    pig_skin("hide_pork", 72)
    wool("hide_lamb", 73)
    feathers("hide_chicken", 75, (192, 182, 166), (250, 247, 240), rows=12, cols=9)
    carcass_lean("carcass_lean_beef", (238, 222, 194), (198, 112, 102), 81)
    carcass_lean("carcass_lean_lamb", (244, 234, 216), (200, 120, 112), 82)
    print("coats written to", os.path.abspath(OUT))


def patched_hair(name, base_cols, patch_cols, seed, cover=0.45, **kw):
    """Two-colour coat (a Holstein calf's black and white): big soft-edged patches over the hair."""
    s1 = strands(seed, kw.get("angle", 8), 0.35, kw.get("length", 50), 0.014)
    s2 = strands(seed + 10, kw.get("angle", 8) + 4, 0.35, 30, 0.02)
    hair = np.clip(s1 * 0.65 + s2 * 0.45, 0, 1)
    blob = noise(1.2, 3.5, seed + 5)
    m = smooth(1 - cover - 0.03, 1 - cover + 0.03, blob)
    a = mix(col(base_cols[0]), col(base_cols[1]), np.clip(hair * 0.5 + 0.3, 0, 1))
    b = mix(col(patch_cols[0]), col(patch_cols[1]), np.clip(hair * 0.5 + 0.3, 0, 1))
    rgb = mix(a, b, m)
    rgb *= (0.86 + 0.22 * hair)[..., None]
    save(name, rgb)
    normal_map(name + "_n", hair * 0.8 + noise(20, 60, seed + 4) * 0.2, 2.0)


def bare_skin(name, c0, c1, seed):
    """Bare, warty head skin (a turkey's head and neck)."""
    mott = noise(3, 10, seed)
    bumps = upsample(domes(1600, 0.008, 0.02, seed + 1))
    rgb = mix(col(c0), col(c1), np.clip(smooth(0.2, 0.8, mott) * 0.6 + bumps * 0.4, 0, 1))
    save(name, rgb)
    normal_map(name + "_n", bumps * 0.7 + mott * 0.2, 2.0)


def turkey_feathers(name, seed, rows=10, cols=8):
    """Bronze turkey: dark feathers with a copper sheen, a black band and a pale edge at each tip."""
    yy, xx = np.mgrid[0:N, 0:N] / N
    wob = (noise(2, 5, seed) - 0.5) * 0.06
    best = np.full((N, N), -1.0); shade = np.zeros((N, N)); vane = np.zeros((N, N)); pos = np.zeros((N, N))
    for c in range(cols):
        for r in range(rows):
            cu = (c + 0.5) / cols
            cv = (r + 0.5 + (0.5 if c % 2 else 0)) / rows
            du = ((xx - cu + 0.5) % 1.0) - 0.5 + wob
            dv = ((yy - cv + 0.5) % 1.0) - 0.5
            L, Wd = 1.6 / cols, 0.62 / rows
            e = (du / L) ** 2 * 4 + (dv / Wd) ** 2
            inside = (e < 1) & (du < L * 0.5)
            order = -du
            take = inside & (order > best)
            best = np.where(take, order, best)
            shade = np.where(take, 1 - e, shade)
            pos = np.where(take, np.sqrt(np.clip(e, 0, 1)), pos)     # 0 at the centre, 1 at the rim
            barbs = 0.5 + 0.5 * np.sin((dv / Wd * 18 + du / L * 6) * np.pi)
            shaft = np.exp(-(dv / (Wd * 0.05)) ** 2)
            vane = np.where(take, barbs * 0.5 + shaft * 0.8, vane)
    body = mix(col((30, 24, 20)), col((70, 52, 36)), np.clip(vane * 0.4 + 0.2, 0, 1))
    copper = mix(col((96, 62, 34)), col((150, 102, 56)), np.clip(vane * 0.5 + 0.2, 0, 1))
    rgb = mix(body, copper, smooth(0.45, 0.62, pos) * (1 - smooth(0.78, 0.84, pos)))
    rgb = mix(rgb, col((16, 13, 12)), smooth(0.8, 0.86, pos) * (1 - smooth(0.92, 0.96, pos)))
    rgb = mix(rgb, col((196, 180, 160)), smooth(0.93, 0.98, pos) * 0.7)
    save(name, rgb)
    normal_map(name + "_n", smooth(0.0, 0.35, shade) * 0.5 + vane * 0.2, 1.6)


def species():
    """Coats for the animals built from another one (tools/species.py)."""
    os.makedirs(OUT, exist_ok=True)
    hair_coat("hide_bison", (54, 34, 22), (74, 48, 30), (122, 86, 54), 91, angle=12, wander=0.6, length=80, density=0.014,
              patch=(2, 5), sheen=0.3)
    hair_coat("hide_bison_mane", (34, 22, 15), (52, 34, 22), (96, 66, 42), 92, angle=14, wander=1.0, length=110,
              density=0.012, sheen=0.28, strength=2.8)
    patched_hair("hide_veal", ((232, 228, 220), (250, 248, 244)), ((26, 24, 24), (52, 48, 46)), 93, cover=0.42)
    hair_coat("hide_goat", (196, 186, 170), (226, 220, 206), (248, 246, 240), 94, length=44, density=0.02, sheen=0.3,
              strength=1.7)
    hair_coat("hide_goat_head", (110, 52, 28), (142, 72, 40), (186, 112, 70), 95, length=34, density=0.02, sheen=0.3,
              strength=1.6)
    turkey_feathers("hide_turkey", 96)
    bare_skin("hide_turkey_head", (176, 44, 48), (214, 96, 104), 97)
    carcass_lean("carcass_lean_bison", (226, 206, 172), (150, 62, 52), 98)
    print("species coats written")


if __name__ == "__main__":
    import sys
    species() if "species" in sys.argv else main()
