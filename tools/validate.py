#!/usr/bin/env python3
"""Validate Butcher Board content JSON and optionally render previews.

usage: python3 tools/validate.py [animal ...] [--preview OUTDIR]
"""
import json, math, os, sys

ROOT = os.path.join(os.path.dirname(__file__), "..", "ButcherBoard", "Resources", "Data")
ANIMALS = ["beef", "pork", "lamb", "deer", "chicken", "veal", "bison", "goat", "turkey"]
STANDARDS = {"CA", "US", "UK"}
METHODS = {"Grill", "Pan-sear", "Roast", "Braise", "Stew", "Smoke", "Slow cook", "Grind",
           "Stir-fry", "Cure", "Sous vide", "Fry", "Marinate", "Poach"}
KINDS = {"meat", "bone", "fat", "trim"}

errors = []
_cm_path = os.path.join(ROOT, "cutmodels.json")
CUT_MODELS = json.load(open(_cm_path))["models"] if os.path.exists(_cm_path) else {}


def err(msg):
    errors.append(msg)


def inside(poly, t, a):
    sign = 0
    n = len(poly)
    for i in range(n):
        ax, ay = poly[i - 1]
        bx, by = poly[i]
        cr = (bx - ax) * (a - ay) - (by - ay) * (t - ax)
        if abs(cr) < 1e-12:
            continue
        s = 1 if cr > 0 else -1
        if sign and s != sign:
            return False
        sign = s
    return True


def covers(item, t, a, r):
    rr = item.get("r", [0, 1])
    if not (rr[0] <= r < rr[1] or (r == 1 and rr[1] == 1)):
        return False
    return any(inside(p, t, a) for p in item["polys"])


def check_animal(a):
    aid = a["id"]
    for k in ["name", "icon", "summary", "body", "shapes", "maps", "yieldInfo", "bones", "safeTempC", "lofts"]:
        if k not in a:
            err(f"{aid}: missing {k}")
    lofts = ["torso"] + list(a.get("lofts", {}).keys())
    slots = {s["slot"] for s in a["shapes"]}
    covered = set()
    N = 48
    for m in a["maps"]:
        mid = f"{aid}/{m['id']}"
        for s in m["standards"]:
            if s not in STANDARDS:
                err(f"{mid}: bad standard {s}")
            if s in covered:
                err(f"{aid}: standard {s} in two maps")
            covered.add(s)
        pids = [p["id"] for p in m["parts"]]
        if len(set(pids)) != len(pids):
            err(f"{mid}: duplicate part ids")
        pset = set(pids)
        used = set()
        for rg in m["regions"]:
            if rg["part"] not in pset:
                err(f"{mid}: region refs unknown part {rg['part']}")
            if rg["loft"] not in lofts:
                err(f"{mid}: region on unknown loft {rg['loft']}")
            used.add(rg["part"])
        for slot, pid in m["slots"].items():
            if slot not in slots:
                err(f"{mid}: slot {slot} has no shapes")
            if pid not in pset:
                err(f"{mid}: slot {slot} -> unknown part {pid}")
            used.add(pid)
        for p in m["parts"]:
            if p["id"] not in used:
                err(f"{mid}: part {p['id']} not placed on the model")
            for k in ["group", "location", "separation", "bones", "uses", "tenderness", "methods", "retail"]:
                if k not in p:
                    err(f"{mid}: part {p['id']} missing {k}")
            for meth in p.get("methods", []):
                if meth not in METHODS:
                    err(f"{mid}: part {p['id']} unknown method {meth}")
            for r in p.get("retail", []):
                if r.get("method") and r["method"] not in METHODS:
                    err(f"{mid}: retail {r['name']} unknown method {r['method']}")
                if not r.get("model"):
                    err(f"{mid}: retail {r['name']} has no close-up model")
                elif r["model"] not in CUT_MODELS:
                    err(f"{mid}: retail {r['name']} close-up model {r['model']} missing from cutmodels.json")
        # every loft fully covered by exactly one region
        for lf in lofts:
            regs = [r for r in m["regions"] if r["loft"] == lf]
            bad = 0
            for i in range(N):
                for j in range(N):
                    for k in range(8):
                        t, aa, r = (i + 0.5) / N + 1.7e-4, (j + 0.5) / N + 1.3e-4, (k + 0.5) / 8
                        hits = [x["part"] for x in regs if covers(x, t, aa, r)]
                        if len(hits) != 1:
                            bad += 1
                            if bad <= 3:
                                err(f"{mid}: loft {lf} t={t:.3f} a={aa:.3f} r={r:.2f} covered by {hits}")
        # pieces tile their primal
        retail = {r["name"] for p in m["parts"] for r in p["retail"]}
        for p in m["parts"]:
            pcs = p.get("pieces")
            if not pcs:
                continue
            for pc in pcs:
                if pc.get("kind", "meat") not in KINDS:
                    err(f"{mid}/{p['id']}: bad kind {pc.get('kind')}")
                if "cut" in pc and pc["cut"] not in retail:
                    err(f"{mid}/{p['id']}: piece cut {pc['cut']} not in retail lists")
                if "cut" not in pc and "label" not in pc:
                    err(f"{mid}/{p['id']}: piece without name")
            regs = [r for r in m["regions"] if r["part"] == p["id"]]
            holes = overlaps = 0
            for rg in regs:
                mine = [pc for pc in pcs if pc["loft"] == rg["loft"]]
                for i in range(N):
                    for j in range(N):
                        for k in range(8):
                            t, aa = (i + 0.5) / N + 1.7e-4, (j + 0.5) / N + 1.3e-4
                            r0, r1 = rg.get("r", [0, 1])
                            r = r0 + (r1 - r0) * (k + 0.5) / 8
                            if not covers(rg, t, aa, r):
                                continue
                            n = sum(1 for pc in mine if covers(pc, t, aa, r))
                            if n == 0:
                                holes += 1
                            elif n > 1:
                                overlaps += 1
            if holes or overlaps:
                err(f"{mid}/{p['id']}: pieces leave {holes} holes, {overlaps} overlaps")
        for step in m["breakdown"]:
            for pid in step.get("remove", []) + step.get("highlight", []):
                if pid not in pset:
                    err(f"{mid}: breakdown '{step['title']}' refs unknown part {pid}")
    if covered != STANDARDS:
        err(f"{aid}: standards covered {covered}")


# ---------------------------------------------------------------- preview

def interp(prof, t):
    for k in range(len(prof) - 1):
        a, b = prof[k], prof[k + 1]
        if a[0] <= t <= b[0]:
            f = (t - a[0]) / (b[0] - a[0]) if b[0] > a[0] else 0
            return [a[i] + (b[i] - a[i]) * f for i in range(1, 4)]
    return prof[-1][1:]


def limb_point(knots, t, a, r, side):
    import numpy as np
    pts = np.array([k[:3] for k in knots], float)
    seg = np.linalg.norm(np.diff(pts, axis=0), axis=1)
    cum = np.concatenate([[0], np.cumsum(seg)]) / seg.sum()
    i = int(min(max(np.searchsorted(cum, t) - 1, 0), len(knots) - 2))
    f = (t - cum[i]) / (cum[i + 1] - cum[i])
    k0, k1 = np.array(knots[i], float), np.array(knots[i + 1], float)
    k = k0 + (k1 - k0) * f
    T = pts[i + 1] - pts[i]
    T /= np.linalg.norm(T)
    L = np.array([0, 0, 1.0]) - T * T[2]
    L /= np.linalg.norm(L)
    F = np.cross(L, T)
    p = k[:3] + r * (k[4] * math.cos(2 * math.pi * a) * F + k[3] * math.sin(2 * math.pi * a) * L)
    return (p[0], p[2] * side, p[1])


def preview(a, outdir):
    import matplotlib
    matplotlib.use("Agg")
    import matplotlib.pyplot as plt
    from mpl_toolkits.mplot3d.art3d import Poly3DCollection
    cmap = plt.get_cmap("tab20")
    body = a["body"]
    xf, xr = body["xFront"], body["xRear"]

    def torso(t, aa, side):
        w, h, cy = interp(body["profile"], t)
        phi = aa * math.pi
        return (xf + (xr - xf) * t, side * w * math.sin(phi), cy + h * math.cos(phi))

    for m in a["maps"]:
        colors = {p["id"]: cmap(i % 20) for i, p in enumerate(m["parts"])}
        polys, cols = [], []
        lofts = {"torso": None, **{k: v for k, v in a["lofts"].items() if not v.get("internal")}}
        for lf, spec in lofts.items():
            regs = [r for r in m["regions"] if r["loft"] == lf and r.get("r", [0, 1])[1] == 1]
            nt, na = (60, 30) if lf == "torso" else (14, 16)
            for side in (1, -1):
                for i in range(nt):
                    for j in range(na):
                        tc, ac = (i + 0.5) / nt, (j + 0.5) / na
                        part = next((r["part"] for r in regs if any(inside(p, tc, ac) for p in r["polys"])), None)
                        quad = []
                        for (di, dj) in ((0, 0), (1, 0), (1, 1), (0, 1)):
                            t, aa = (i + di) / nt, (j + dj) / na
                            quad.append(torso(t, aa, side) if lf == "torso" else limb_point(spec["knots"], t, aa, 1, side))
                        polys.append(quad)
                        cols.append(colors.get(part, (0.6, 0.6, 0.6, 1)))
        for s in a["shapes"]:
            if s.get("internal"):
                continue
            pid = m["slots"].get(s["slot"])
            col = colors[pid] if pid else (0.6, 0.6, 0.6, 1)
            for side in ((1, -1) if s.get("mirror") else (1,)):
                if s["kind"] == "ellipsoid":
                    c, rr = s["c"], s["r"]
                    for i in range(6):
                        for j in range(8):
                            quad = []
                            for (di, dj) in ((0, 0), (1, 0), (1, 1), (0, 1)):
                                u, v = math.pi * (i + di) / 6, 2 * math.pi * (j + dj) / 8
                                quad.append((c[0] + rr[0] * math.sin(u) * math.cos(v),
                                             side * (c[2] + rr[2] * math.sin(u) * math.sin(v)),
                                             c[1] + rr[1] * math.cos(u)))
                            polys.append(quad); cols.append(col)
                else:
                    knots = [list(s["a"]) + [s["ra"], s["ra"]], list(s["b"]) + [s["rb"], s["rb"]]]
                    for j in range(8):
                        quad = [limb_point(knots, t, aa, 1, side) for (t, aa) in ((0, j / 8), (1, j / 8), (1, (j + 1) / 8), (0, (j + 1) / 8))]
                        polys.append(quad); cols.append(col)
        fig = plt.figure(figsize=(12, 5))
        for k, (elev, azim) in enumerate(((5, -90), (20, -55))):
            ax = fig.add_subplot(1, 2, k + 1, projection="3d")
            ax.add_collection3d(Poly3DCollection(polys, facecolors=cols, edgecolor=(0, 0, 0, 0.05), linewidths=0.2))
            ax.set_xlim(-1.3, 1.5); ax.set_ylim(-1.4, 1.4); ax.set_zlim(0, 1.8)
            ax.set_box_aspect((2.8, 2.8, 1.8))
            ax.view_init(elev=elev, azim=azim)
            ax.set_axis_off()
        handles = [plt.Rectangle((0, 0), 1, 1, color=colors[p["id"]]) for p in m["parts"]]
        labels = [list(p["names"].values())[0] for p in m["parts"]]
        fig.legend(handles, labels, loc="lower center", ncol=7, fontsize=7)
        fig.tight_layout()
        fig.savefig(os.path.join(outdir, f"{a['id']}_{m['id']}.png"), dpi=80)
        plt.close(fig)


def main():
    out = None
    if "--preview" in sys.argv:
        out = sys.argv[sys.argv.index("--preview") + 1]
        os.makedirs(out, exist_ok=True)
    only = [x for x in sys.argv[1:] if x in ANIMALS]
    for name in (only or ANIMALS):
        path = os.path.join(ROOT, f"{name}.json")
        if not os.path.exists(path):
            err(f"missing {path}")
            continue
        a = json.load(open(path))
        check_animal(a)
        if out:
            preview(a, out)
    for name in ["safety", "tools"]:
        path = os.path.join(ROOT, f"{name}.json")
        if os.path.exists(path):
            json.load(open(path))
        else:
            err(f"missing {path}")
    if errors:
        print("\n".join(errors[:80]))
        print(f"{len(errors)} problem(s)")
        sys.exit(1)
    print("OK")


if __name__ == "__main__":
    main()
