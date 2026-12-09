#!/usr/bin/env python3
"""Validate Butcher Board content JSON and optionally render previews.

usage: python3 tools/validate.py [--preview OUTDIR]
"""
import json, math, os, sys

ROOT = os.path.join(os.path.dirname(__file__), "..", "ButcherBoard", "Resources", "Data")
ANIMALS = ["beef", "pork", "lamb", "deer", "chicken"]
STANDARDS = {"CA", "US", "UK"}
METHODS = {"Grill", "Pan-sear", "Roast", "Braise", "Stew", "Smoke", "Slow cook", "Grind",
           "Stir-fry", "Cure", "Sous vide", "Fry", "Marinate", "Poach"}

errors = []

def err(msg):
    errors.append(msg)

def check_animal(a):
    aid = a["id"]
    for k in ["name", "icon", "summary", "body", "shapes", "maps", "yieldInfo", "bones", "safeTempC"]:
        if k not in a:
            err(f"{aid}: missing {k}")
    prof = a["body"]["profile"]
    ts = [p[0] for p in prof]
    if ts != sorted(ts) or ts[0] != 0 or ts[-1] != 1:
        err(f"{aid}: profile t must go 0..1 ascending")
    slots = {s["slot"] for s in a["shapes"]}
    covered = set()
    for m in a["maps"]:
        mid = f"{aid}/{m['id']}"
        for s in m["standards"]:
            if s not in STANDARDS:
                err(f"{mid}: bad standard {s}")
            if s in covered:
                err(f"{aid}: standard {s} in two maps")
            covered.add(s)
        part_ids = [p["id"] for p in m["parts"]]
        if len(set(part_ids)) != len(part_ids):
            err(f"{mid}: duplicate part ids")
        pids = set(part_ids)
        used = set()
        for r in m["torso"]:
            if r["part"] not in pids:
                err(f"{mid}: torso region refs unknown part {r['part']}")
            used.add(r["part"])
        for slot, pid in m["slots"].items():
            if slot not in slots:
                err(f"{mid}: slot {slot} has no shapes")
            if pid not in pids:
                err(f"{mid}: slot {slot} -> unknown part {pid}")
            used.add(pid)
        for p in m["parts"]:
            if p["id"] not in used:
                err(f"{mid}: part {p['id']} not placed on the model")
            for s in m["standards"]:
                if s not in p["names"] and len(p["names"]) == 0:
                    err(f"{mid}: part {p['id']} has no names")
            for k in ["group", "location", "separation", "bones", "uses", "tenderness", "methods", "retail"]:
                if k not in p:
                    err(f"{mid}: part {p['id']} missing {k}")
            if not 1 <= p.get("tenderness", 0) <= 5:
                err(f"{mid}: part {p['id']} tenderness out of range")
            for meth in p.get("methods", []):
                if meth not in METHODS:
                    err(f"{mid}: part {p['id']} unknown method {meth}")
            if not p.get("retail"):
                err(f"{mid}: part {p['id']} has no retail cuts")
            for r in p.get("retail", []):
                if r.get("method") and r["method"] not in METHODS:
                    err(f"{mid}: retail {r['name']} unknown method {r['method']}")
        # coverage: every (t,a) sample covered exactly once
        n = 60
        for i in range(n):
            for j in range(n):
                t = (i + 0.5) / n
                aa = (j + 0.5) / n
                hits = [r["part"] for r in m["torso"] if r["t"][0] <= t < r["t"][1] and r["a"][0] <= aa < r["a"][1]]
                if len(hits) != 1:
                    err(f"{mid}: torso t={t:.3f} a={aa:.3f} covered by {hits}")
                    break
        for step in m["breakdown"]:
            for pid in step.get("remove", []) + step.get("highlight", []):
                if pid not in pids:
                    err(f"{mid}: breakdown '{step['title']}' refs unknown part {pid}")
    if covered != STANDARDS:
        err(f"{aid}: standards covered {covered}")


def interp(prof, t):
    for k in range(len(prof) - 1):
        a, b = prof[k], prof[k + 1]
        if a[0] <= t <= b[0]:
            f = (t - a[0]) / (b[0] - a[0]) if b[0] > a[0] else 0
            return [a[i] + (b[i] - a[i]) * f for i in range(1, 4)]
    return prof[-1][1:]


def preview(a, outdir):
    import numpy as np
    import matplotlib
    matplotlib.use("Agg")
    import matplotlib.pyplot as plt
    from mpl_toolkits.mplot3d.art3d import Poly3DCollection
    cmap = plt.get_cmap("tab20")
    for m in a["maps"]:
        colors = {p["id"]: cmap(i % 20) for i, p in enumerate(m["parts"])}
        polys, cols = [], []
        body = a["body"]
        xf, xr = body["xFront"], body["xRear"]
        for r in m["torso"]:
            nt, na = 8, 8
            for side in (1, -1):
                for i in range(nt):
                    for j in range(na):
                        quad = []
                        for (di, dj) in ((0, 0), (1, 0), (1, 1), (0, 1)):
                            t = r["t"][0] + (r["t"][1] - r["t"][0]) * (i + di) / nt
                            aa = r["a"][0] + (r["a"][1] - r["a"][0]) * (j + dj) / na
                            w, h, cy = interp(body["profile"], t)
                            phi = aa * math.pi
                            x = xf + (xr - xf) * t
                            quad.append((x, side * w * math.sin(phi), cy + h * math.cos(phi)))
                        polys.append(quad)
                        cols.append(colors[r["part"]])
        for s in a["shapes"]:
            if s.get("internal"):
                continue
            pid = m["slots"].get(s["slot"])
            col = colors[pid] if pid else (0.6, 0.6, 0.6, 1)
            sides = (1, -1) if s.get("mirror") else (1,)
            for side in sides:
                if s["kind"] == "ellipsoid":
                    c, rr = s["c"], s["r"]
                    for i in range(8):
                        for j in range(8):
                            quad = []
                            for (di, dj) in ((0, 0), (1, 0), (1, 1), (0, 1)):
                                u = math.pi * (i + di) / 8
                                v = 2 * math.pi * (j + dj) / 8
                                quad.append((c[0] + rr[0] * math.sin(u) * math.cos(v),
                                             side * (c[2] + rr[2] * math.sin(u) * math.sin(v)),
                                             c[1] + rr[1] * math.cos(u)))
                            polys.append(quad); cols.append(col)
                else:
                    A, B = np.array(s["a"], float), np.array(s["b"], float)
                    A[2] *= side; B[2] *= side
                    d = B - A
                    d /= np.linalg.norm(d)
                    ref = np.array([0, 0, 1.0]) if abs(d[2]) < 0.9 else np.array([1.0, 0, 0])
                    u = np.cross(d, ref); u /= np.linalg.norm(u)
                    v = np.cross(d, u)
                    for j in range(10):
                        q = []
                        for (end, k) in ((0, j), (1, j), (1, j + 1), (0, j + 1)):
                            ang = 2 * math.pi * k / 10
                            P = A if end == 0 else B
                            rad = s["ra"] if end == 0 else s["rb"]
                            p = P + rad * (math.cos(ang) * u + math.sin(ang) * v)
                            q.append((p[0], p[2], p[1]))
                        polys.append(q); cols.append(col)
        fig = plt.figure(figsize=(12, 5))
        for k, (elev, azim) in enumerate(((5, -90), (20, -55))):
            ax = fig.add_subplot(1, 2, k + 1, projection="3d")
            ax.add_collection3d(Poly3DCollection(polys, facecolors=cols, edgecolor=(0, 0, 0, 0.08), linewidths=0.2))
            ax.set_xlim(-1.3, 1.5); ax.set_ylim(-1.4, 1.4); ax.set_zlim(0, 1.8)
            ax.set_box_aspect((2.8, 2.8, 1.8))
            ax.view_init(elev=elev, azim=azim)
            ax.set_axis_off()
        handles = [plt.Rectangle((0, 0), 1, 1, color=colors[p["id"]]) for p in m["parts"]]
        labels = [list(p["names"].values())[0] for p in m["parts"]]
        fig.legend(handles, labels, loc="lower center", ncol=6, fontsize=7)
        fig.tight_layout()
        fig.savefig(os.path.join(outdir, f"{a['id']}_{m['id']}.png"), dpi=80)
        plt.close(fig)


def main():
    out = None
    if "--preview" in sys.argv:
        out = sys.argv[sys.argv.index("--preview") + 1]
        os.makedirs(out, exist_ok=True)
    only = [a for a in sys.argv[1:] if a in ANIMALS]
    for name in (only or ANIMALS):
        path = os.path.join(ROOT, f"{name}.json")
        if not os.path.exists(path):
            err(f"missing {path}")
            continue
        with open(path) as f:
            a = json.load(f)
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
