#!/usr/bin/env python3
"""Builds close-up 3D models for every retail cut (cuts/cutmodels.json) and links each retail cut to one.

A "section" model is a 2D cross-section (what you see on the face of a steak) made of layers —
fat cap, muscles, seam fat, silverskin, bone — which the app extrudes into a steak or a roast.
A "top" model is a whole muscle seen from above (chicken breast, flank steak), extruded with a domed top.
A "lathe" model is revolved around an axis (drumstick, tenderloin, leg of lamb) and shown with a cut-away.
A "pile" model is a heap of pieces (ground meat, stew cubes, stir-fry strips, bones).

usage: python3 tools/cutmodels.py
"""
import json, math, os, sys
import numpy as np
import mapbox_earcut as earcut
from shapely.geometry import Polygon, Point, box, LineString, MultiPolygon, MultiPoint, GeometryCollection
from shapely.ops import unary_union, voronoi_diagram
from shapely import affinity
from shapely.geometry.polygon import orient

ROOT = os.path.join(os.path.dirname(__file__), "..", "ButcherBoard", "Resources", "Data")
BIG = 500


# ------------------------------------------------------------------ shape helpers (cm)

def ell(cx, cy, rx, ry, rot=0):
    g = affinity.scale(Point(0, 0).buffer(1, quad_segs=24), rx, ry)
    g = affinity.rotate(g, rot, origin=(0, 0))
    return affinity.translate(g, cx, cy)


def supe(rx, ry, p=2.6, n=96, cx=0, cy=0):
    pts = []
    for i in range(n):
        a = 2 * math.pi * i / n
        c, s = math.cos(a), math.sin(a)
        pts.append((cx + rx * math.copysign(abs(c) ** (2 / p), c), cy + ry * math.copysign(abs(s) ** (2 / p), s)))
    return Polygon(pts)


def rpoly(pts, r=0.8):
    return Polygon(pts).buffer(r, quad_segs=10).buffer(-r * 0.4, quad_segs=10)


def above(y):
    return box(-BIG, y, BIG, BIG)


def below(y):
    return box(-BIG, -BIG, BIG, y)


def left(x):
    return box(-BIG, -BIG, x, BIG)


def right(x):
    return box(x, -BIG, BIG, BIG)


def band(shape, t, region=None):
    """Outer band of thickness t (optionally only inside `region`)."""
    b = shape.difference(shape.buffer(-t, quad_segs=10))
    return b.intersection(region) if region is not None else b


def seams(shape, seeds, width=0.22):
    """Split a shape into muscle cells around seed points; returns (cells, seam band)."""
    vor = voronoi_diagram(MultiPoint(seeds), envelope=shape.envelope.buffer(10))
    cells = []
    for s in seeds:
        for c in vor.geoms:
            if c.contains(Point(s)):
                cells.append(c.intersection(shape))
                break
    lines = unary_union([c.boundary for c in vor.geoms]).intersection(shape.buffer(-0.05))
    seam = lines.buffer(width / 2, quad_segs=4).intersection(shape)
    return cells, seam


class Model:
    def __init__(self, mid, kind="section", steakT=2.8, roastL=18, taper=1.0, dome=0.0, title=""):
        self.id = mid
        self.kind = kind
        self.steakT = steakT
        self.roastL = roastL
        self.taper = taper
        self.dome = dome
        self.title = title
        self.layers = []      # (name, mat, grade, geom, note)
        self.extra = {}

    def stack(self, outline, layers):
        """Layers are clipped to the outline and to each other in order; None geometry = the rest."""
        used = Polygon()
        for name, mat, grade, geom, note in layers:
            g = outline.difference(used) if geom is None else geom.intersection(outline).difference(used)
            g = clean(g)
            if g.is_empty:
                continue
            used = unary_union([used, g])
            self.layers.append((name, mat, grade, g, note))
        return self


def clean(g):
    if g.is_empty:
        return g
    g = g.buffer(0)
    if isinstance(g, (MultiPolygon, GeometryCollection)):
        parts = [p for p in getattr(g, "geoms", []) if isinstance(p, Polygon) and p.area > 0.06]
        g = unary_union(parts) if parts else Polygon()
    elif isinstance(g, Polygon) and g.area < 0.06:
        g = Polygon()
    return g.simplify(0.04) if not g.is_empty else g


def polys(g):
    if isinstance(g, Polygon):
        return [g]
    return [p for p in getattr(g, "geoms", []) if isinstance(p, Polygon)]


def _tri(p, verts, tris, outline_boundary, maxd, dist):
    p = orient(p, 1.0)
    rings = [list(p.exterior.coords)[:-1]] + [list(r.coords)[:-1] for r in p.interiors]
    rings = [r for r in rings if len(r) >= 3]
    flat, ends = [], []
    base = len(verts)
    for r in rings:
        for (x, y) in r:
            verts.append([round(x, 2), round(y, 2)])
            flat.append((x, y))
            if outline_boundary is not None:
                dist.append(round(min(1.0, outline_boundary.distance(Point(x, y)) / maxd), 3))
        ends.append(len(flat))
    arr = np.array(flat, dtype=np.float32).reshape(-1, 2)
    t = earcut.triangulate_float32(arr, np.array(ends, dtype=np.uint32))
    tris += [int(i) + base for i in t]


def export_layer(name, mat, grade, g, note, outline_boundary=None, maxd=1, grid=0.0):
    verts, tris, rings, dist = [], [], [], []
    for p in polys(g):
        p = p.buffer(0)
        if p.is_empty or p.area < 0.06 or not isinstance(p, Polygon):
            continue
        p = orient(p, 1.0)  # exterior CCW, holes CW: material is always on the left of each ring
        # top surface triangles (cut into a grid so a domed top has interior points)
        if grid > 0:
            minx, miny, maxx, maxy = p.bounds
            for gx in np.arange(minx - 0.01, maxx, grid):
                for gy in np.arange(miny - 0.01, maxy, grid):
                    cell = p.intersection(box(gx, gy, gx + grid, gy + grid))
                    for q in polys(cell):
                        if q.area > 1e-4:
                            _tri(q, verts, tris, outline_boundary, maxd, dist)
        else:
            _tri(p, verts, tris, outline_boundary, maxd, dist)
        # rings for the side walls
        for r in [p.exterior] + list(p.interiors):
            idx = []
            for (x, y) in list(r.coords)[:-1]:
                idx.append(len(verts))
                verts.append([round(x, 2), round(y, 2)])
                if outline_boundary is not None:
                    dist.append(round(min(1.0, outline_boundary.distance(Point(x, y)) / maxd), 3))
            if len(idx) >= 3:
                rings.append(idx)
    out = {"name": name, "mat": mat, "v": verts, "t": tris, "rings": rings}
    if grade:
        out["grade"] = grade
    if note:
        out["note"] = note
    if dist:
        out["d"] = dist
    return out


MODELS = {}


def add(m):
    MODELS[m.id] = m
    return m


# ------------------------------------------------------------------ BEEF

def ribeye(mid, bone=False, bone_len=0, scale=1.0):
    o = supe(7.6, 5.0, 2.3)
    if bone:
        b = rpoly([(-7.5, -6.6), (7.5 + bone_len, -6.6), (7.5 + bone_len, -5.0), (-7.5, -5.0)], 0.5)
        o = unary_union([o, b])
    eye = ell(-0.6, -0.9, 4.4, 3.1, 4)
    kernel = ell(-1.9, 0.9, 0.8, 0.45, 20)
    cap = above(0.6).difference(eye.buffer(0.35))
    m = add(Model(mid, steakT=3.0, roastL=22, title="Rib eye"))
    layers = [("Fat cap", "fat", None, band(o, 0.75, above(-1.8)), "The outside fat — trim to about 6 mm (¼ in)."),
              ("Rib bone", "bone", None, box(-BIG, -BIG, BIG, -5.0) if bone else Polygon(), "Rib bone — keeps it juicy and adds flavour."),
              ("Seam fat", "fat", None, unary_union([eye.buffer(0.35).difference(eye), kernel]), "Fat between the muscles and the 'kernel' pocket."),
              ("Rib cap (spinalis)", "meat", "hi", cap, "The richest, most tender part of the steer."),
              ("Rib eye (longissimus)", "meat", "hi", eye, "The main 'eye' muscle — well marbled."),
              ("Tail & lifter meat", "meat", "med", None, "Smaller muscles at the end of the steak.")]
    m.stack(o if scale == 1 else o, layers)
    return m


ribeye("beef_ribeye")
ribeye("beef_ribeye_bone", bone=True)
ribeye("beef_tomahawk", bone=True, bone_len=16)


def strip(mid):
    o = rpoly([(-6.8, -2.6), (4.8, -3.1), (7.2, -1.4), (7.2, 2.6), (-6.8, 3.2)], 0.9)
    m = add(Model(mid, steakT=3.0, roastL=25, title="Strip loin"))
    m.stack(o, [("Fat cap", "fat", None, band(o, 0.85, above(1.9)), "Fat cap along the top — leave about 6 mm (¼ in)."),
                ("Vein (connective tissue)", "silver", None, ell(-5.6, 0.0, 0.22, 2.2), "The 'vein end' — a strip of gristle near the sirloin end."),
                ("Strip loin (longissimus)", "meat", "med", None, "Tight-grained, beefy and tender.")])


strip("beef_strip")


def tbone(mid, tl_rx, tl_ry, scale=1.0, species="beef"):
    s = scale
    stripo = rpoly([(-9.0 * s, -3.0 * s), (-0.7 * s, -3.6 * s), (-0.7 * s, 3.6 * s), (-8.4 * s, 3.2 * s)], 0.9 * s)
    tender = ell(-0.1 * s + tl_rx, -0.6 * s, tl_rx, tl_ry)
    bone = unary_union([box(-0.7 * s, -4.4 * s, 0.7 * s, 3.9 * s), rpoly([(-3.2 * s, 3.6 * s), (3.2 * s, 3.6 * s), (2.4 * s, 5.0 * s), (-2.4 * s, 5.0 * s)], 0.3 * s)])
    o = unary_union([stripo, tender, bone])
    m = add(Model(mid, steakT=3.2 * min(1, s * 1.3), roastL=30 * s, title="T-bone"))
    m.stack(o, [("Bone (lumbar vertebra)", "bone", None, bone, "The T-shaped bone — the backbone and its side process."),
                ("Fat cap", "fat", None, band(stripo, 0.8 * s, left(-6.5 * s)), "Outside fat on the strip side."),
                ("Strip loin", "meat", "med", stripo, "The larger side: the strip loin (New York)."),
                ("Tenderloin (filet)", "meat", "med", tender, "The smaller side: the tenderloin — larger on a porterhouse.")])


tbone("beef_tbone", 2.2, 2.6)
tbone("beef_porterhouse", 3.4, 3.4)


def filet(mid, r=3.8):
    o = ell(0, 0, r, r * 0.92)
    m = add(Model(mid, steakT=4.5, roastL=22, title="Tenderloin"))
    m.stack(o, [("Silverskin", "silver", None, band(o, 0.18, above(0.8)), "Tough membrane — always trim it off."),
                ("Tenderloin (psoas major)", "meat", "med", None, "Very tender, mild and lean.")])


filet("beef_filet")


def lathe(mid, profile, layers, title, cut=0.25, bone_tip=None):
    """profile: [(z, r)] in cm; layers: [(name, mat, grade, r0frac, r1frac, note)]"""
    m = add(Model(mid, kind="lathe", title=title))
    m.extra = {"profile": profile, "lathe": [{"name": n, "mat": mt, "grade": g, "r": [a, b], "note": nt}
                                             for (n, mt, g, a, b, nt) in layers], "cutaway": cut}
    if bone_tip:
        m.extra["boneTip"] = bone_tip
    return m


lathe("beef_tenderloin_whole", [(0, 1.0), (6, 2.0), (14, 3.0), (26, 3.8), (36, 4.4), (42, 4.6), (46, 3.6), (48, 0.5)],
      [("Silverskin & side chain", "silver", None, 0.93, 1.0, "Trim the silverskin and pull off the side chain."),
       ("Tenderloin", "meat", "med", 0.0, 0.93, "Tail (left), centre (chateaubriand / filets), butt (right).")], "Whole tenderloin")
lathe("beef_petite_tender", [(0, 0.8), (4, 2.2), (10, 2.8), (16, 2.2), (19, 0.6)],
      [("Silverskin", "silver", None, 0.9, 1.0, "Trim before cooking."), ("Teres major", "meat", "med", 0.0, 0.9, "Tender like a small tenderloin.")], "Petite tender")
lathe("beef_mock_tender", [(0, 1.0), (5, 3.0), (14, 4.0), (22, 3.0), (26, 0.8)],
      [("Silverskin", "silver", None, 0.92, 1.0, None), ("Supraspinatus", "meat", "lean", 0.12, 0.92, "Looks tender — isn't."),
       ("Centre gristle", "silver", None, 0.0, 0.12, "A sinew runs through the middle; braise to soften it.")], "Mock tender")


def topsirloin(mid, cap=True, fat=1.0):
    o = supe(8.2, 4.6, 2.2, cy=0)
    m = add(Model(mid, steakT=3.2, roastL=20, title="Top sirloin"))
    inner = o.buffer(-fat)
    capm = inner.intersection(above(1.4)) if cap else Polygon()
    seam = capm.buffer(0.3).difference(capm).intersection(inner) if cap else Polygon()
    vein = LineString([(-5.5, -1.0), (-1.0, 0.2), (3.5, -0.6)]).buffer(0.14)
    layers = [("Fat cap", "fat", None, band(o, fat, above(-1.0)), "The thick outer fat cap. Score it before cooking.")]
    if cap:
        layers += [("Sirloin cap (coulotte / picanha)", "meat", "med", capm, "The cap muscle (biceps femoris). Sold separately as picanha."),
                   ("Seam fat", "fat", None, seam, "The natural seam where the cap separates.")]
    layers += [("Connective tissue", "silver", None, vein, "A thin line of gristle across the main muscle."),
               ("Top sirloin (gluteus medius)", "meat", "med", None, "The main muscle: beefy and fairly tender.")]
    m.stack(o, layers)


topsirloin("beef_top_sirloin")
topsirloin("beef_top_sirloin_capoff", cap=False, fat=0.35)


def picanha(mid, scale=1.0):
    s = scale
    o = rpoly([(-7 * s, -2.4 * s), (7 * s, -2.4 * s), (4.4 * s, 3.2 * s), (-4.4 * s, 3.2 * s)], 0.8 * s)
    m = add(Model(mid, steakT=3.5, roastL=22 * s, title="Picanha"))
    m.stack(o, [("Fat cap", "fat", None, band(o, 1.4 * s, above(1.0 * s)), "Thick fat cap — keep it on; it bastes the meat."),
                ("Sirloin cap (biceps femoris)", "meat", "med", None, "Grain runs one way: slice steaks with the grain, then eat across it.")])


picanha("beef_picanha")


def oval_muscles(mid, rx, ry, seeds_names, fat=0.0, fat_region=None, silver=0.0, seam_w=0.2, seam_mat="silver",
                 steakT=2.8, roastL=20, title="", p=2.2, rot=0, extra=None, grade="lean", fat_note=None, bone=None, bone_name=None):
    o = affinity.rotate(supe(rx, ry, p), rot, origin=(0, 0))
    if extra is not None:
        o = unary_union([o, extra])
    m = add(Model(mid, steakT=steakT, roastL=roastL, title=title))
    layers = []
    if fat > 0:
        layers.append(("Fat cap", "fat", None, band(o, fat, fat_region if fat_region is not None else above(0)), fat_note or "Outside fat."))
    if silver > 0:
        layers.append(("Silverskin", "silver", None, band(o, silver), "Thin, tough membrane — trim it."))
    if bone is not None:
        layers.append((bone_name or "Bone", "bone", None, bone, None))
    inner = o.buffer(-max(fat, silver, 0.01))
    seeds = [s for s, _, _ in seeds_names]
    if len(seeds) > 1:
        cells, seam = seams(inner, seeds, seam_w)
        layers.append(("Seams between muscles", seam_mat, None, seam, "Natural seams — cut along these to separate the muscles."))
        for (pt, name, g), c in zip(seeds_names, cells):
            layers.append((name, "meat", g or grade, c, None))
        layers.append((seeds_names[0][1], "meat", seeds_names[0][2] or grade, None, None))
    else:
        layers.append((seeds_names[0][1], "meat", seeds_names[0][2] or grade, None, None))
    m.stack(o, layers)
    return m


oval_muscles("beef_inside_round", 9, 6, [((-2, -1), "Top round (semimembranosus)", None), ((4, 3.5), "Cap (gracilis)", None)],
             fat=0.4, fat_region=above(2), title="Inside round")
oval_muscles("beef_outside_round", 8.5, 5.2, [((-2, 0), "Bottom round (biceps femoris)", None), ((5, -2), "Heel muscle", None)],
             fat=0.6, fat_region=above(1), silver=0.15, title="Outside round")
oval_muscles("beef_eye_round", 4.6, 4.0, [((0, 0), "Eye of round (semitendinosus)", None)], silver=0.2, steakT=2.5, roastL=25, title="Eye of round")
oval_muscles("beef_sirloin_tip", 7.5, 6.5, [((-3, 2), "Knuckle centre", None), ((3, 2), "Knuckle side", None), ((0, -3.5), "Knuckle cap", None)],
             silver=0.15, title="Sirloin tip (knuckle)")
oval_muscles("beef_rump", 8, 6, [((-3, -1), "Rump (gluteus)", "med"), ((3.5, 1), "Rump side", None)], fat=0.7, fat_region=above(0.5), title="Rump roast")
oval_muscles("beef_heel", 6.5, 5, [((-3, -1), "Heel muscle 1", None), ((2, 2), "Heel muscle 2", None), ((2, -2.5), "Heel muscle 3", None),
                                   ((-3.5, 2.5), "Heel muscle 4", None)], silver=0.2, seam_w=0.35, title="Heel of round")
oval_muscles("beef_ball_tip", 6, 4, [((0, 0), "Ball tip", None)], silver=0.15, title="Ball tip")
oval_muscles("beef_tritip", 7.5, 3.4, [((0, 0), "Tri-tip (tensor fasciae latae)", "med")], fat=0.5, fat_region=below(-1.5),
             title="Tri-tip", roastL=26, rot=6)
oval_muscles("beef_flap", 9.5, 1.6, [((0, 0), "Bottom sirloin flap", "med")], p=3, steakT=4, title="Sirloin flap")
oval_muscles("beef_denver", 7, 3.2, [((-2, 0), "Serratus ventralis", "hi"), ((3, 0), "Serratus (lower)", "hi")], seam_mat="fat", title="Denver steak")
oval_muscles("beef_ranch", 8, 3.4, [((0, 0), "Clod heart (triceps)", None)], silver=0.18, title="Ranch steak")
oval_muscles("beef_chuck_flap", 6.5, 3, [((0, 0), "Chuck flap (serratus dorsalis)", "hi")], fat=0.4, fat_region=above(0), title="Chuck flap")
oval_muscles("beef_cross_rib", 9, 6.5, [((-4, 1), "Cross rib muscle", "med"), ((2, 3), "Upper muscle", "med"), ((3, -3), "Lower muscle", None)],
             fat=0.5, fat_region=above(2), seam_mat="fat", seam_w=0.3, title="Cross rib")
oval_muscles("beef_clod", 10, 7, [((-5, 0), "Triceps (clod heart)", None), ((1, 3), "Deltoid", None), ((2, -3.5), "Clod tail", None),
                                  ((6, 1), "Shoulder muscle", None)], fat=0.4, fat_region=above(3), seam_w=0.3, title="Shoulder clod")


def chuck_blade(mid):
    o = rpoly([(-9, -5), (9, -5.5), (10, 3), (3, 6.5), (-8, 5.5)], 1.0)
    blade = unary_union([LineString([(-7, -1.0), (8, -2.2)]).buffer(0.35), LineString([(0, -1.6), (0.4, 3.8)]).buffer(0.3)])
    m = add(Model(mid, steakT=2.5, roastL=18, title="Chuck / blade"))
    inner = o.buffer(-0.6)
    cells, seam = seams(inner.difference(blade.buffer(0.2)), [(-5, 2.5), (4.5, 3), (-4, -3.5), (5, -3.8)], 0.3)
    names = ["Chuck eye (longissimus)", "Top blade (flat iron)", "Under blade (Denver)", "Chuck tender & shoulder"]
    grades = ["hi", "med", "hi", "lean"]
    layers = [("Fat cap", "fat", None, band(o, 0.6, above(1)), "Outside fat."),
              ("Blade bone", "bone", None, blade, "The shoulder blade and its ridge — cuts are named for it."),
              ("Seam fat & gristle", "fat", None, seam, "Lots of seams — why chuck needs slow cooking.")]
    for c, n, g in zip(cells, names, grades):
        layers.append((n, "meat", g, c, None))
    layers.append(("Gristle", "silver", None, None, None))
    m.stack(o, layers)


chuck_blade("beef_chuck_blade")
ribeye_small = ribeye("beef_chuck_eye")


def flat_top(mid, pts, T, mat_grade="med", name="Muscle", silver_line=None, title="", note=None, dome=0.35, layers_extra=None, smooth=1.2):
    o = rpoly(pts, smooth)
    m = add(Model(mid, kind="top", steakT=T, title=title, dome=dome))
    layers = []
    if layers_extra:
        layers += layers_extra
    if silver_line is not None:
        layers.append(("Sinew", "silver", None, silver_line, "Remove this before cooking."))
    layers.append((name, "meat", mat_grade, None, note))
    m.stack(o, layers)
    return m


flat_top("beef_flat_iron", [(-11, -3.2), (11, -3.6), (11.5, 3.2), (-11, 3.6)], 2.4, "hi", "Top blade (infraspinatus)",
         title="Flat iron", note="Cut from either side of the centre sinew.")
flat_top("beef_flank", [(-14, -5), (10, -7), (15, 0), (10, 6), (-13, 5)], 2.2, "lean", "Flank (rectus abdominis)",
         title="Flank steak", note="Long, visible grain — slice thinly across it.", dome=0.2)
flat_top("beef_skirt", [(-20, -3), (20, -3.5), (21, 3), (-20, 3.5)], 1.4, "med", "Skirt (diaphragm)",
         title="Skirt steak", note="Coarse grain running across the width.", dome=0.15, smooth=1.5)
flat_top("beef_hanger", [(-12, -2.5), (0, -3.5), (12, -2.5), (12, 2.5), (0, 3.5), (-12, 2.5)], 4, "med", "Hanger (two lobes)",
         silver_line=LineString([(-12, 0), (12, 0)]).buffer(0.35), title="Hanger steak", dome=0.4)
flat_top("beef_cheek", [(-6, -4), (6, -4.5), (7, 3), (-6, 4)], 5, "lean", "Cheek (masseter)", title="Beef cheek", dome=0.5,
         silver_line=LineString([(-5, -1), (5, 1)]).buffer(0.2))


def brisket(mid, point=True):
    flat = rpoly([(-16, -3.0), (16, -3.2), (16, 0.8), (-16, 1.2)], 1.0)
    pt = rpoly([(-2, 0.6), (15, 0.6), (15.5, 5), (3, 5.5)], 1.2) if point else Polygon()
    o = unary_union([flat, pt]) if point else flat
    m = add(Model(mid, steakT=1.2, roastL=24, title="Brisket"))
    layers = [("Fat cap", "fat", None, band(o, 0.9, below(-1.5)), "Leave about 6 mm (¼ in) for smoking.")]
    if point:
        layers += [("Deckle fat (seam)", "fat", None, pt.buffer(0.5).difference(pt).intersection(flat).buffer(0.0), "The thick fat seam between the point and the flat."),
                   ("Point (deckle)", "meat", "hi", pt, "Fatty, juicy — burnt ends.")]
    layers.append(("Flat (deep pectoral)", "meat", "med", None, "Leaner and even — slice across the grain."))
    m.stack(o, layers)


brisket("beef_brisket_whole")
brisket("beef_brisket_flat", point=False)


def short_rib(mid, bones=1, w=7, h=6, flanken=False, species_scale=1.0):
    s = species_scale
    if flanken:
        o = rpoly([(-11 * s, -1.6 * s), (11 * s, -1.6 * s), (11 * s, 1.6 * s), (-11 * s, 1.6 * s)], 0.5 * s)
        bone = unary_union([ell(x * s, 0, 1.4 * s, 1.0 * s) for x in (-7, 0, 7)])
        m = add(Model(mid, steakT=1.2, roastL=12, title="Flanken"))
        m.stack(o, [("Rib bones", "bone", None, bone, "Three rib bones, cut across."),
                    ("Fat seams", "fat", None, unary_union([LineString([(-11 * s, y * s), (11 * s, y * s)]).buffer(0.18) for y in (-0.6, 0.7)]), None),
                    ("Short rib meat", "meat", "hi", None, "Marbled meat between the bones.")])
        return m
    o = rpoly([(-w / 2 * s, -h / 2 * s), (w / 2 * s, -h / 2 * s), (w / 2 * s, h / 2 * s), (-w / 2 * s, h / 2 * s)], 0.7 * s)
    bone = ell(0, -h / 2 * s + 1.0 * s, 2.6 * s, 1.1 * s)
    m = add(Model(mid, steakT=10 * s, roastL=10 * s * bones, title="Short rib"))
    m.stack(o, [("Rib bone", "bone", None, bone, "The rib bone runs along the bottom."),
                ("Fat cap", "fat", None, band(o, 0.6 * s, above(1.5 * s)), None),
                ("Fat layers", "fat", None, unary_union([LineString([(-w, y * s), (w, y * s)]).buffer(0.2 * s) for y in (-0.3, 1.2)]), "Layers of fat through the meat."),
                ("Short rib meat", "meat", "hi", None, "Rich, beefy, lots of connective tissue — braise or smoke.")])
    return m


short_rib("beef_short_rib")
short_rib("beef_flanken", flanken=True)
short_rib("beef_plate_rib", w=9, h=7)


def shank(mid, r=6.5, bone_r=2.2, marrow_r=1.4, n=5, skin=0.0, fat=0.0, title="Shank cross-cut", grade="lean"):
    o = ell(0, 0, r, r * 0.9)
    bone = ell(0.6, 0.3, bone_r, bone_r * 0.9).difference(ell(0.6, 0.3, marrow_r, marrow_r * 0.85))
    marrow = ell(0.6, 0.3, marrow_r, marrow_r * 0.85)
    m = add(Model(mid, steakT=4, roastL=20, title=title))
    meatzone = o.buffer(-(skin + fat + 0.01)).difference(ell(0.6, 0.3, bone_r + 0.1, bone_r * 0.9 + 0.1))
    seeds = [(math.cos(2 * math.pi * k / n) * r * 0.62, math.sin(2 * math.pi * k / n) * r * 0.55) for k in range(n)]
    cells, seam = seams(meatzone, seeds, 0.3)
    layers = []
    if skin:
        layers.append(("Skin (rind)", "skin", None, band(o, skin), "Pork skin — crisps up or turns gelatinous when braised."))
    if fat:
        layers.append(("Fat", "fat", None, band(o, skin + fat), None))
    layers += [("Marrow", "marrow", None, marrow, "Rich marrow — scoop it out."),
               ("Bone", "bone", None, bone, "The shank bone, cut across."),
               ("Connective tissue", "silver", None, seam, "Collagen that melts into gelatin when braised.")]
    for k, c in enumerate(cells):
        layers.append((f"Shank muscle {k + 1}", "meat", grade, c, None))
    layers.append(("Shank muscle", "meat", grade, None, None))
    m.stack(o, layers)


shank("beef_shank")
shank("beef_marrow_bone", r=3.0, bone_r=2.9, marrow_r=1.8, n=1, title="Marrow bone")
shank("beef_oxtail", r=3.6, bone_r=1.6, marrow_r=0.6, n=4, title="Oxtail")


def rib_section(mid, meat_h=2.5, scale=1.0, title="Ribs", grade="med", species_fat="fat"):
    s = scale
    bone = ell(0, 0, 1.3 * s, 0.75 * s)
    meat = rpoly([(-2.4 * s, -1.0 * s), (2.4 * s, -1.0 * s), (2.4 * s, meat_h * s), (-2.4 * s, meat_h * s)], 0.5 * s)
    o = unary_union([bone, meat])
    m = add(Model(mid, steakT=1.6 * s, roastL=30 * s, title=title))
    m.stack(o, [("Rib bone", "bone", None, bone, None),
                ("Fat", species_fat, None, band(o, 0.35 * s, above(meat_h * s - 1.2 * s)), None),
                ("Rib meat", "meat", grade, None, "Meat between and over the bones.")])


rib_section("beef_back_ribs", 2.0, 1.4, "Back ribs")
oval_muscles("beef_tongue_sec", 4, 3, [((0, 0), "Tongue", None)], silver=0.3, title="Tongue")


# ------------------------------------------------------------------ PORK

def chop(mid, eye_rx, eye_ry, fat, bone="rib", tl=0.0, tail=True, rind=0.0, scale=1.0, bone_len=0.0, grade="lean",
         title="Chop", eye_name="Loin eye (longissimus)", cap=False):
    s = scale
    eye = ell(0, 0, eye_rx * s, eye_ry * s)
    body = eye.buffer(0.6 * s)
    parts = [body]
    if tail:
        parts.append(rpoly([(eye_rx * 0.6 * s, -eye_ry * s), (eye_rx * 1.9 * s, -eye_ry * 1.15 * s), (eye_rx * 1.9 * s, -eye_ry * 0.45 * s),
                            (eye_rx * 0.7 * s, -eye_ry * 0.2 * s)], 0.5 * s))
    if tl > 0:
        parts.append(ell(-eye_rx * 0.25 * s, -eye_ry * s - tl * s * 1.05, tl * s * 1.25, tl * s))
    bone_g = Polygon()
    if bone == "rib":
        bone_g = rpoly([(-eye_rx * 1.3 * s - bone_len * s, -0.5 * s), (-eye_rx * 0.95 * s, -0.5 * s), (-eye_rx * 0.95 * s, 0.6 * s),
                        (-eye_rx * 1.3 * s - bone_len * s, 0.6 * s)], 0.3 * s)
    elif bone == "t":
        bone_g = unary_union([box(-0.45 * s, -eye_ry * s - 2 * tl * s, 0.45 * s, -eye_ry * 0.85 * s),
                              box(-eye_rx * 1.15 * s, -eye_ry * 1.1 * s, eye_rx * 0.9 * s, -eye_ry * 0.85 * s)])
    elif bone == "blade":
        bone_g = LineString([(-eye_rx * s, -eye_ry * 0.3 * s), (eye_rx * s, eye_ry * 0.2 * s)]).buffer(0.25 * s)
    parts.append(bone_g)
    core = unary_union([p for p in parts if not p.is_empty])
    o = core.buffer(fat * s * 0.5).union(core)
    fat_band = band(o.buffer(fat * s * 0.5), fat * s, above(eye_ry * 0.1 * s))
    o = unary_union([o, fat_band])
    if rind:
        o = unary_union([o, band(o.buffer(rind * s), rind * s, above(eye_ry * 0.5 * s))])
    m = add(Model(mid, steakT=2.5 * s, roastL=28 * s, title=title))
    layers = []
    if rind:
        layers.append(("Rind (skin)", "skin", None, band(o, rind * s, above(eye_ry * 0.5 * s)), "Pork skin — makes crackling."))
    layers.append(("Fat cap", "fat", None, band(o, (fat + rind) * s + 0.01, above(eye_ry * 0.1 * s)), "Outside fat — keeps the chop juicy."))
    if not bone_g.is_empty:
        layers.append(("Bone", "bone", None, bone_g, {"rib": "Rib bone.", "t": "Backbone (T-bone shape).", "blade": "Blade bone."}[bone]))
    if cap:
        capm = body.difference(eye).intersection(above(eye_ry * 0.2 * s))
        layers.append(("Cap muscle", "meat", grade, capm, None))
    layers.append((eye_name, "meat", grade, eye, "The main eye muscle."))
    if tl > 0:
        layers.append(("Tenderloin", "meat", "lean", ell(-eye_rx * 0.25 * s, -eye_ry * s - tl * s * 1.05, tl * s * 1.25, tl * s), "A small piece of tenderloin."))
    layers.append(("Tail & small muscles", "meat", grade, None, None))
    m.stack(o, layers)
    return m


chop("pork_rib_chop", 4.2, 3.0, 0.7, bone="rib", title="Pork rib chop")
chop("pork_loin_chop", 4.2, 3.0, 0.7, bone="t", tl=1.4, title="Pork loin chop")
chop("pork_loin_roast", 4.4, 3.2, 1.0, bone="none", tail=False, title="Pork loin roast")
chop("pork_sirloin_chop", 4.6, 3.6, 0.5, bone="blade", title="Pork sirloin chop", grade="med")
oval_muscles("pork_back_bacon", 4.6, 3.3, [((0, 0), "Loin eye (cured)", None)], fat=0.25, fat_region=above(0), title="Back bacon")
oval_muscles("pork_butt", 9, 7.5, [((-4, 2), "Coppa (neck muscle)", "med"), ((3, 3), "Shoulder muscle", "med"), ((-2, -3.5), "Lower shoulder", "med"),
                                   ((4.5, -3), "Blade muscle", "med")], fat=0.8, fat_region=above(2.5), seam_mat="fat", seam_w=0.35,
             bone=LineString([(-1, -1), (6, -0.2)]).buffer(0.35), bone_name="Blade bone", title="Pork butt")
oval_muscles("pork_coppa", 4.5, 4.2, [((0, 0), "Coppa", "med")], seam_mat="fat", title="Coppa",
             extra=None)
oval_muscles("pork_picnic", 8.5, 7, [((-3, 1), "Arm muscle", "med"), ((3, 3), "Shoulder muscle", None), ((2, -3.5), "Lower muscle", None)],
             fat=0.7, fat_region=above(-8), seam_mat="fat", bone=ell(0.5, -0.5, 1.6, 1.3), bone_name="Arm bone", title="Picnic")
oval_muscles("pork_country_ribs", 5.5, 3.2, [((0, 0), "Blade-end loin & shoulder", "med")], fat=0.4, fat_region=above(0),
             bone=ell(-3, -1.2, 1.0, 0.6), bone_name="Blade bone piece", title="Country-style ribs", steakT=4)


def belly(mid, layers_n=5, rind=0.35, cured=False, title="Pork belly", thick=4.8, length=14):
    o = rpoly([(-length, -thick / 2), (length, -thick / 2), (length, thick / 2), (-length, thick / 2)], 0.4)
    m = add(Model(mid, steakT=0.4 if "bacon" in mid else 8, roastL=20, title=title))
    ls = [("Rind (skin)", "skin", None, below(-thick / 2 + rind), "Leave on for crackling; remove for bacon.")]
    y = -thick / 2 + rind
    h = (thick - rind) / layers_n
    for k in range(layers_n):
        y0 = y + k * h
        wob = LineString([(-length - 1, y0 + h * 0.5), (-length / 2, y0 + h * 0.62), (0, y0 + h * 0.4), (length / 2, y0 + h * 0.6), (length + 1, y0 + h * 0.45)])
        if k % 2 == 0:
            ls.append(("Fat layer" if k else "Back fat", "fat", None, box(-BIG, y0, BIG, y0 + h).intersection(wob.buffer(h * 0.5)), None))
        else:
            ls.append(("Meat layer", "meat", "lean", box(-BIG, y0, BIG, y0 + h).intersection(wob.buffer(h * 0.55)), None))
    ls.append(("Meat layer", "meat", "lean", None, "Streaks of lean between the fat."))
    m.stack(o, ls)


belly("pork_belly")
belly("pork_bacon", title="Side bacon", thick=3.6)


def ham(mid, slice_only=False, scale=1.0, title="Ham"):
    s = scale
    o = supe(11 * s, 9 * s, 2.2)
    bone = ell(1.5 * s, -1 * s, 2.0 * s, 1.7 * s)
    m = add(Model(mid, steakT=1.8, roastL=26 * s, title=title, taper=0.6))
    inner = o.buffer(-1.4 * s)
    cells, seam = seams(inner.difference(bone.buffer(0.2)), [(-5 * s, 3 * s), (5 * s, 4 * s), (-4 * s, -4 * s), (5 * s, -4.5 * s)], 0.3)
    names = ["Inside round (top)", "Outside round", "Knuckle", "Eye & heel"]
    layers = [("Rind (skin)", "skin", None, band(o, 0.35 * s), None),
              ("Fat cover", "fat", None, band(o, 1.4 * s), "The fat layer under the skin."),
              ("Leg bone (femur)", "bone", None, bone, None),
              ("Seams", "fat", None, seam, "Separate the muscles here for boneless cuts.")]
    for c, n in zip(cells, names):
        layers.append((n, "meat", "lean", c, None))
    m.stack(o, layers)


ham("pork_ham")
ham("pork_ham_steak", title="Ham steak")
lathe("pork_tenderloin", [(0, 0.6), (5, 1.8), (14, 2.6), (24, 2.8), (30, 2.2), (32, 0.6)],
      [("Silverskin", "silver", None, 0.9, 1.0, "Trim it off."), ("Pork tenderloin", "meat", "lean", 0.0, 0.9, "Very lean and tender.")], "Pork tenderloin")
rib_section("pork_ribs", 1.6, 1.0, "Pork ribs", grade="med")
shank("pork_hock", r=4.5, bone_r=1.5, marrow_r=0.8, n=4, skin=0.35, fat=0.5, title="Pork hock", grade="med")
belly("pork_jowl", layers_n=3, title="Jowl", thick=4, length=7)


# ------------------------------------------------------------------ LAMB

chop("lamb_rib_chop", 3.0, 2.0, 0.5, bone="rib", bone_len=6.5, scale=1.0, title="Lamb rib chop (cutlet)", cap=True, tail=False, grade="med")
chop("lamb_rack", 3.0, 2.0, 0.6, bone="rib", bone_len=6.5, title="Rack of lamb", cap=True, tail=False, grade="med")
chop("lamb_loin_chop", 3.0, 2.1, 0.5, bone="t", tl=1.0, title="Lamb loin chop", grade="med")
chop("lamb_loin_boneless", 3.1, 2.2, 0.4, bone="none", tail=False, title="Boneless lamb loin", grade="med")
oval_muscles("lamb_shoulder", 6.5, 5, [((-3, 1.5), "Shoulder eye", "med"), ((3, 2), "Blade muscle", "med"), ((0, -2.5), "Lower shoulder", "med")],
             fat=0.5, fat_region=above(0), seam_mat="fat", bone=LineString([(-5, -0.5), (5, 0.6)]).buffer(0.25), bone_name="Blade bone",
             title="Lamb shoulder", steakT=2.0)
shank("lamb_leg_steak", r=6, bone_r=1.3, marrow_r=0.7, n=4, fat=0.4, title="Lamb leg steak", grade="lean")
shank("lamb_neck_slice", r=3.6, bone_r=1.4, marrow_r=0.5, n=4, fat=0.3, title="Lamb neck slice", grade="med")
belly("lamb_breast", layers_n=3, rind=0.0, title="Breast of lamb", thick=3.2, length=12)
lathe("lamb_leg", [(0, 1.4), (6, 2.6), (14, 5.0), (24, 7.0), (30, 7.4), (34, 6.4), (36, 3.0)],
      [("Fat cover", "fat", None, 0.93, 1.0, "A thin layer of fat and fell (membrane)."), ("Leg muscles", "meat", "lean", 0.18, 0.93, None),
       ("Leg bone", "bone", None, 0.0, 0.18, "Shank bone sticks out at the narrow end.")], "Leg of lamb", bone_tip=6)
lathe("lamb_shank", [(0, 1.2), (4, 2.6), (12, 3.6), (18, 3.0), (21, 1.0)],
      [("Fell & connective tissue", "silver", None, 0.9, 1.0, None), ("Shank meat", "meat", "lean", 0.22, 0.9, "Braise until it falls off the bone."),
       ("Shank bone", "bone", None, 0.0, 0.22, None)], "Lamb shank", bone_tip=4)


# ------------------------------------------------------------------ VENISON

oval_muscles("ven_medallion", 3.6, 3.0, [((0, 0), "Backstrap (longissimus)", "lean")], silver=0.15, steakT=2.5, roastL=40, title="Backstrap")
oval_muscles("ven_roast", 7, 5, [((-3, 1), "Round muscle", None), ((3, 1.5), "Second muscle", None), ((0, -3), "Third muscle", None)],
             silver=0.15, title="Venison roast")
rib_section("ven_ribs", 1.2, 0.9, "Venison ribs", grade="lean")
shank("ven_shank", r=4, bone_r=1.3, marrow_r=0.7, n=4, title="Venison shank (osso buco)")
lathe("ven_tenderloin", [(0, 0.5), (4, 1.4), (12, 2.0), (18, 1.8), (20, 0.5)],
      [("Silverskin", "silver", None, 0.9, 1.0, None), ("Tenderloin", "meat", "lean", 0.0, 0.9, None)], "Venison tenderloin")


# ------------------------------------------------------------------ CHICKEN

def chicken_breast(mid, skin=False, bone=False):
    pts = [(-9, 0), (-6, -5), (2, -6), (8, -3.5), (9.5, 0), (8, 3.5), (2, 6), (-6, 5)]
    layers = []
    if skin:
        layers.append(("Skin", "skin", None, right(-1), "Skin-on: crisp it skin side down."))
    if bone:
        layers.append(("Rib cage & keel bone", "bone", None, below(-4.5), "Bone-in: more flavour, longer cooking."))
    return flat_top(mid, pts, 3.6, "white", "Breast meat (pectoralis major)", title="Chicken breast", dome=0.6, layers_extra=layers, smooth=2.5)


chicken_breast("chk_breast")
chicken_breast("chk_breast_skin", skin=True)
chicken_breast("chk_breast_bone", skin=True, bone=True)
flat_top("chk_tender", [(-7, 0), (-4, -1.6), (5, -1.4), (7, 0), (5, 1.4), (-4, 1.6)], 1.6, "white", "Tender (pectoralis minor)",
         silver_line=LineString([(-6, 0), (-1, 0.1)]).buffer(0.15), title="Chicken tender", dome=0.5, smooth=0.8)
flat_top("chk_thigh", [(-6, -4), (5, -4.5), (6.5, 0), (5, 4.5), (-6, 4)], 2.6, "dark", "Thigh meat", title="Chicken thigh", dome=0.5,
         layers_extra=[("Skin", "skin", None, above(0.5), "Skin-on side.")], smooth=1.8)
flat_top("chk_thigh_bone", [(-6, -4), (5, -4.5), (6.5, 0), (5, 4.5), (-6, 4)], 2.8, "dark", "Thigh meat", title="Bone-in thigh", dome=0.5,
         layers_extra=[("Thigh bone (femur)", "bone", None, LineString([(-7, -0.3), (7, 0.3)]).buffer(0.55), "Bone runs through the middle."),
                       ("Skin", "skin", None, above(1.2), None)], smooth=1.8)
lathe("chk_drumstick", [(0, 0.5), (2, 0.8), (5, 1.6), (9, 2.6), (11.5, 2.6), (12.5, 1.4)],
      [("Skin", "skin", None, 0.9, 1.0, None), ("Dark meat", "meat", "dark", 0.25, 0.9, None),
       ("Drumstick bone", "bone", None, 0.0, 0.25, "The knuckle end sticks out — the 'handle'.")], "Drumstick", bone_tip=2)
lathe("chk_drumette", [(0, 0.5), (1.5, 0.9), (4, 1.6), (6, 1.6), (6.8, 0.8)],
      [("Skin", "skin", None, 0.88, 1.0, None), ("Wing meat", "meat", "dark", 0.25, 0.88, None), ("Bone", "bone", None, 0.0, 0.25, None)], "Drumette", bone_tip=1)
flat_top("chk_flat", [(-4, -1.4), (4, -1.6), (4.5, 1.4), (-4, 1.5)], 1.8, "dark", "Wing meat", title="Wing flat", dome=0.5,
         layers_extra=[("Two wing bones", "bone", None, unary_union([LineString([(-4, -0.5), (4, -0.4)]).buffer(0.22), LineString([(-4, 0.5), (4, 0.6)]).buffer(0.18)]), None),
                       ("Skin", "skin", None, above(-BIG), "Wings are almost all skin and bone.")], smooth=0.6)
flat_top("chk_wingtip", [(-3, -1), (3, -0.4), (3, 0.4), (-3, 1)], 1.0, "dark", "Wing tip", title="Wing tip", dome=0.4,
         layers_extra=[("Skin", "skin", None, above(-BIG), None)], smooth=0.4)


# ------------------------------------------------------------------ piles

def pile(mid, kind, count, size, title, grade="med", mat="meat"):
    m = add(Model(mid, kind="pile", title=title))
    m.extra = {"pile": kind, "count": count, "pieceSize": size, "grade": grade, "mat": mat}


pile("ground", "ground", 140, 1.2, "Ground meat")
pile("ground_lean", "ground", 140, 1.2, "Lean ground", grade="lean")
pile("cubes", "cubes", 18, 3.0, "Stew cubes", grade="lean")
pile("cubes_med", "cubes", 18, 3.0, "Cubes", grade="med")
pile("strips", "strips", 24, 1.0, "Strips", grade="lean")
pile("bones", "bones", 10, 4.0, "Bones", mat="bone")
pile("trim", "cubes", 22, 2.2, "Trim", grade="med")


# ------------------------------------------------------------------ mapping retail cuts -> models

RULES = [
    # (animal or "*", substring(s), model, form)
    ("beef", ["tomahawk"], "beef_tomahawk", "steak"),
    ("beef", ["bone-in rib", "côte de boeuf", "prime rib", "fore rib joint"], "beef_ribeye_bone", "roast"),
    ("beef", ["rib eye", "rib-eye"], "beef_ribeye", "steak"),
    ("beef", ["rib cap"], "beef_ribeye", "steak"),
    ("beef", ["chuck eye"], "beef_chuck_eye", "steak"),
    ("beef", ["top sirloin cap", "picanha"], "beef_picanha", "steak"),
    ("beef", ["top sirloin", "rump steak"], "beef_top_sirloin", "steak"),
    ("beef", ["wing steak", "strip loin", "sirloin steak", "sirloin joint", "striploin"], "beef_strip", "steak"),
    ("beef", ["porterhouse", "t-bone & porterhouse"], "beef_porterhouse", "steak"),
    ("beef", ["t-bone"], "beef_tbone", "steak"),
    ("beef", ["whole tenderloin", "tenderloin tips", "tenderloin butt", "fillet tail"], "beef_tenderloin_whole", "whole"),
    ("beef", ["filet", "fillet steak", "chateaubriand"], "beef_filet", "steak"),
    ("beef", ["top sirloin cap", "picanha"], "beef_picanha", "steak"),
    ("beef", ["top sirloin", "rump steak"], "beef_top_sirloin", "steak"),
    ("beef", ["tri-tip"], "beef_tritip", "roast"),
    ("beef", ["ball tip"], "beef_ball_tip", "roast"),
    ("beef", ["sirloin flap", "bottom sirloin flap"], "beef_flap", "steak"),
    ("beef", ["sirloin kebab"], "cubes_med", "pile"),
    ("beef", ["inside round", "topside"], "beef_inside_round", "roast"),
    ("beef", ["outside round", "silverside"], "beef_outside_round", "roast"),
    ("beef", ["eye of round"], "beef_eye_round", "roast"),
    ("beef", ["sirloin tip", "thick flank"], "beef_sirloin_tip", "roast"),
    ("beef", ["heel"], "beef_heel", "roast"),
    ("beef", ["rump roast"], "beef_rump", "roast"),
    ("beef", ["marinating", "minute steak"], "beef_inside_round", "steak"),
    ("beef", ["flat iron", "feather blade"], "beef_flat_iron", "whole"),
    ("beef", ["denver"], "beef_denver", "steak"),
    ("beef", ["mock tender"], "beef_mock_tender", "whole"),
    ("beef", ["petite tender"], "beef_petite_tender", "whole"),
    ("beef", ["ranch"], "beef_ranch", "steak"),
    ("beef", ["chuck flap"], "beef_chuck_flap", "steak"),
    ("beef", ["cross rib", "thick rib"], "beef_cross_rib", "roast"),
    ("beef", ["shoulder pot", "clod"], "beef_clod", "roast"),
    ("beef", ["blade", "chuck steak", "chuck roast"], "beef_chuck_blade", "steak"),
    ("beef", ["chuck short", "short ribs", "english"], "beef_short_rib", "roast"),
    ("beef", ["flanken"], "beef_flanken", "steak"),
    ("beef", ["plate ribs"], "beef_plate_rib", "roast"),
    ("beef", ["back ribs"], "beef_back_ribs", "rack"),
    ("beef", ["tomahawk", "cowboy"], "beef_tomahawk", "steak"),
    ("beef", ["whole brisket", "brisket point", "rolled brisket"], "beef_brisket_whole", "roast"),
    ("beef", ["brisket flat", "corned", "salt beef", "brisket"], "beef_brisket_flat", "roast"),
    ("beef", ["skirt"], "beef_skirt", "whole"),
    ("beef", ["hanger"], "beef_hanger", "whole"),
    ("beef", ["flank steak", "bavette"], "beef_flank", "whole"),
    ("beef", ["marrow"], "beef_marrow_bone", "steak"),
    ("beef", ["shank", "shin", "leg of beef"], "beef_shank", "steak"),
    ("beef", ["oxtail"], "beef_oxtail", "steak"),
    ("beef", ["cheek"], "beef_cheek", "whole"),
    ("beef", ["tongue"], "beef_tongue_sec", "roast"),
    ("beef", ["lean ground", "mince", "ground"], "ground_lean", "pile"),
    ("beef", ["stir-fry"], "strips", "pile"),
    ("beef", ["stew", "diced", "lifter", "trim"], "cubes", "pile"),
    # pork
    ("pork", ["rib chop", "rack chop", "rack of pork"], "pork_rib_chop", "steak"),
    ("pork", ["sirloin chop", "chump chop"], "pork_sirloin_chop", "steak"),
    ("pork", ["loin chop"], "pork_loin_chop", "steak"),
    ("pork", ["centre-cut", "loin roast"], "pork_loin_roast", "roast"),
    ("pork", ["back bacon", "peameal"], "pork_back_bacon", "steak"),
    ("pork", ["back ribs", "side ribs", "spareribs", "st. louis", "rib tips", "belly ribs"], "pork_ribs", "rack"),
    ("pork", ["country-style"], "pork_country_ribs", "steak"),
    ("pork", ["coppa", "collar"], "pork_coppa", "roast"),
    ("pork", ["blade steak", "shoulder steak"], "pork_butt", "steak"),
    ("pork", ["butt", "spare rib joint"], "pork_butt", "roast"),
    ("pork", ["picnic", "hand of pork"], "pork_picnic", "roast"),
    ("pork", ["side bacon", "streaky", "pancetta"], "pork_bacon", "steak"),
    ("pork", ["belly"], "pork_belly", "roast"),
    ("pork", ["hock", "knuckle"], "pork_hock", "steak"),
    ("pork", ["ham steak", "escalope", "schnitzel"], "pork_ham_steak", "steak"),
    ("pork", ["ham", "leg", "gammon", "prosciutto", "inside round"], "pork_ham", "roast"),
    ("pork", ["hock", "knuckle"], "pork_hock", "steak"),
    ("pork", ["tenderloin", "fillet", "medallion"], "pork_tenderloin", "whole"),
    ("pork", ["jowl", "guanciale"], "pork_jowl", "roast"),
    ("pork", ["feet", "trotter", "cheek", "head cheese", "brawn"], "bones", "pile"),
    ("pork", ["ground", "sausage", "cubes"], "ground", "pile"),
    # lamb
    ("lamb", ["neck"], "lamb_neck_slice", "steak"),
    ("lamb", ["frenched rack", "rack of lamb", "crown"], "lamb_rack", "rack"),
    ("lamb", ["rib chop", "cutlet", "lollipop"], "lamb_rib_chop", "steak"),
    ("lamb", ["sirloin chop", "chump chop"], "lamb_loin_chop", "steak"),
    ("lamb", ["loin chop", "saddle"], "lamb_loin_chop", "steak"),
    ("lamb", ["boneless loin", "noisette", "tenderloin", "fillet"], "lamb_loin_boneless", "roast"),
    ("lamb", ["sirloin chop", "chump chop"], "lamb_loin_chop", "steak"),
    ("lamb", ["leg steak", "kebab"], "lamb_leg_steak", "steak"),
    ("lamb", ["leg"], "lamb_leg", "whole"),
    ("lamb", ["blade chop", "shoulder"], "lamb_shoulder", "steak"),
    ("lamb", ["neck"], "lamb_neck_slice", "steak"),
    ("lamb", ["breast", "riblet"], "lamb_breast", "roast"),
    ("lamb", ["shank"], "lamb_shank", "whole"),
    ("lamb", ["ground", "mince", "flank"], "ground", "pile"),
    # venison
    ("deer", ["backstrap", "loin", "medallion", "butterfly", "rack of venison"], "ven_medallion", "steak"),
    ("deer", ["tenderloin", "fillet"], "ven_tenderloin", "whole"),
    ("deer", ["ribs"], "ven_ribs", "rack"),
    ("deer", ["osso", "shank"], "ven_shank", "steak"),
    ("deer", ["round", "rump", "sirloin tip", "haunch", "shoulder roast", "flat iron"], "ven_roast", "roast"),
    ("deer", ["stew", "diced"], "cubes", "pile"),
    ("deer", ["ground", "grind", "mince", "trim", "belly", "rib meat", "neck"], "ground_lean", "pile"),
    # chicken
    ("chicken", ["bone-in split"], "chk_breast_bone", "whole"),
    ("chicken", ["supreme"], "chk_breast_skin", "whole"),
    ("chicken", ["cutlet", "boneless skinless breast", "breast fillet"], "chk_breast", "whole"),
    ("chicken", ["tender", "mini fillet"], "chk_tender", "whole"),
    ("chicken", ["bone-in thigh", "leg quarter"], "chk_thigh_bone", "whole"),
    ("chicken", ["thigh"], "chk_thigh", "whole"),
    ("chicken", ["drumstick"], "chk_drumstick", "whole"),
    ("chicken", ["drumette"], "chk_drumette", "whole"),
    ("chicken", ["flat"], "chk_flat", "whole"),
    ("chicken", ["wing tip"], "chk_wingtip", "whole"),
    ("chicken", ["back", "spatchcock", "parson", "neck", "feet"], "bones", "pile"),
]


def choose(animal, name):
    n = name.lower()
    for a, keys, model, form in RULES:
        if a != animal:
            continue
        if any(k in n for k in keys):
            return model, form
    return None, None


def to_json(m):
    out = {"title": m.title, "kind": m.kind}
    if m.kind in ("section", "top"):
        outline = unary_union([g for _, _, _, g, _ in m.layers])
        minx, miny, maxx, maxy = outline.bounds
        cx, cy = (minx + maxx) / 2, (miny + maxy) / 2
        boundary = outline.boundary
        maxd = max(0.5, max((outline.boundary.distance(Point(x, y)) for x in np.linspace(minx, maxx, 25) for y in np.linspace(miny, maxy, 25)
                             if outline.contains(Point(x, y))), default=1))
        out.update({"steakT": m.steakT, "roastL": m.roastL, "taper": m.taper, "dome": m.dome,
                    "size": [round(maxx - minx, 1), round(maxy - miny, 1)], "centre": [round(cx, 2), round(cy, 2)]})
        top = m.kind == "top"
        grid = max(0.8, min(2.0, max(maxx - minx, maxy - miny) / 14)) if top else 0
        out["layers"] = [export_layer(n, mt, g, geo, nt, boundary if top else None, maxd, grid) for (n, mt, g, geo, nt) in m.layers]
        out["layers"] = [l for l in out["layers"] if l["t"]]
    else:
        out.update(m.extra)
    return out


def main():
    problems = []
    data = {"models": {k: to_json(m) for k, m in MODELS.items()}}
    used = set()
    for aid in ["beef", "pork", "lamb", "deer", "chicken"]:
        path = os.path.join(ROOT, f"{aid}.json")
        d = json.load(open(path))
        for mp in d["maps"]:
            for p in mp["parts"]:
                for r in p["retail"]:
                    model, form = choose(aid, r["name"])
                    if not model:
                        problems.append(f"{aid}/{mp['id']}/{p['id']}: no close-up model for '{r['name']}'")
                        r.pop("model", None)
                        continue
                    r["model"] = model
                    r["form"] = form
                    used.add(model)
        with open(path, "w") as f:
            json.dump(d, f, indent=1, ensure_ascii=False)
            f.write("\n")
    with open(os.path.join(ROOT, "cutmodels.json"), "w") as f:
        json.dump(data, f, separators=(",", ":"))
    unused = set(MODELS) - used
    print(f"{len(MODELS)} models, {len(used)} used; unused: {sorted(unused)}")
    if problems:
        print("\n".join(problems))
        sys.exit(1)


if __name__ == "__main__":
    main()
