#!/usr/bin/env python3
"""Anatomical cross-sections for the primals shown in the spread (breakdown) view.

Each section is drawn in real centimetres on one side of the carcass, looking along the spine:
x runs out from the midline, y runs up from the centre of the body ellipse, and the body outline is
the same half-ellipse the app lofts for the torso (half-width W, half-height H at that primal).
Every layer belongs to one retail piece of the primal and has "spans": the stretches along the
body (in the torso's t parameter) where it exists. Ribs, feather bones and transverse processes are
separate bones at each rib or vertebra, with intercostal meat between the ribs; muscles and fat run
the whole length of their piece. The app extrudes the layers along the torso and slices steaks
and chops where a piece has a slice thickness.

Anatomy follows the standard muscle maps for retail cuts (Texas A&M ANSC 307 retail cut muscle IDs;
University of Kentucky retail cut identification): the rib eye (longissimus) sits dorsal to the ribs
and lateral to the feather bones, the cap (spinalis) is a crescent over its dorsal-medial side with a
fat seam between them, the multifidus lies against the spine, the complexus appears at the large
(chuck) end, the iliocostalis is the small muscle at the lateral tail, and the lifter (latissimus /
trapezius / serratus) covers the ribs further out. In the loin the strip (longissimus lumborum) sits on
the long, flat transverse processes and the tenderloin (psoas) lies under them, so it is left to its
own part here.

usage: python3 tools/primals.py   (writes ButcherBoard/Resources/Data/primalsections.json)
"""
import json, math, os, sys

sys.path.insert(0, os.path.dirname(__file__))
import cutmodels as CM  # noqa: E402  (shape helpers and layer export)
from shapely.geometry import Polygon, LineString, Point, box  # noqa: E402
from shapely.ops import unary_union  # noqa: E402
from shapely import affinity  # noqa: E402

ROOT = CM.ROOT
ell, band, clean, polys = CM.ell, CM.band, CM.clean, CM.polys


def load(aid):
    return json.load(open(os.path.join(ROOT, f"{aid}.json")))


def part(d, mp, pid):
    m = [m for m in d["maps"] if m["id"] == mp][0]
    return [p for p in m["parts"] if p["id"] == pid][0]


def t_range(p, name):
    ts = [q[0] for pc in p["pieces"] if (pc.get("cut") or pc.get("label")) == name and pc["loft"] == "torso"
          for poly in pc["polys"] for q in poly]
    if not ts:
        raise SystemExit(f"no torso piece '{name}' in {p['id']}")
    return min(ts), max(ts)


def body_shape(W, H):
    return ell(0, 0, W, H).intersection(box(0, -H * 2, W * 2, H * 2))


def sector(W, H, a1, a0=0.0):
    pts = [(0, 0)]
    for i in range(61):
        a = a0 + (a1 - a0) * i / 60
        pts.append((math.sin(math.pi * a) * W * 1.6, math.cos(math.pi * a) * H * 1.6))
    return Polygon(pts)


def surface_y(W, H, x):
    return H * math.sqrt(max(0.0, 1 - (x / W) ** 2))


def bar(path, th):
    return LineString(path).buffer(th / 2, quad_segs=8)


def spans_at(centres, half):
    return [[round(c - half, 4), round(c + half, 4)] for c in centres]


def gaps_between(centres, half, t0, t1):
    edges = [t0] + [x for c in centres for x in (c - half, c + half)] + [t1]
    out = []
    for i in range(0, len(edges), 2):
        a, b = max(t0, edges[i]), min(t1, edges[i + 1])
        if b - a > 0.002:
            out.append([round(a, 4), round(b, 4)])
    return out


class Section:
    """Paints regions in priority order; later regions never overlap earlier ones."""

    def __init__(self, key, W, H, a1, part=None):
        self.key, self.W, self.H, self.part = key, W, H, part
        self.region = body_shape(W, H).intersection(sector(W, H, a1))
        self.used = Polygon()
        self.layers = []          # (piece, mat, grade, geom, spans, group)
        self.groups = {}          # group -> (geom, [(piece, spans)])

    def paint(self, geom, mat, grade, mapping, group=None, keep_used=True, gap=0.0):
        g = clean(geom.intersection(self.region).difference(self.used.buffer(gap) if gap else self.used))
        if g.is_empty:
            return g
        if keep_used:
            self.used = unary_union([self.used, g])
        mapping = [(pc, self.clip(pc, sp)) for pc, sp in mapping]
        for piece, spans in mapping:
            if spans:
                self.layers.append((piece, mat, grade, g, spans))
        if group:
            gg, mp = self.groups.get(group, (Polygon(), mapping))
            self.groups[group] = (unary_union([gg, g]), mp)
        return g

    def clip(self, piece, spans):
        if self.part is None:
            return spans
        a, b = t_range(self.part, piece)
        out = []
        for s0, s1 in spans:
            s0, s1 = max(a, s0), min(b, s1)
            if s1 - s0 > 0.002:
                out.append([round(s0, 4), round(s1, 4)])
        return out

    def reserve(self, geom):
        """Space that stays empty (body cavity, or another primal's muscle)."""
        self.used = unary_union([self.used, geom.intersection(self.region)])

    def fill_fat(self, mat="fat"):
        rest = clean(self.region.difference(self.used))
        for p in polys(rest):
            if p.area < 0.08:
                continue
            c = p.representative_point()
            best = min(self.groups.items(), key=lambda kv: kv[1][0].distance(c))
            for piece, spans in best[1][1]:
                self.layers.append((piece, mat, None, p, spans))
        self.used = unary_union([self.used, rest])

    def export(self):
        out = []
        merged = {}
        for piece, mat, grade, g, spans in self.layers:
            k = (piece, mat, grade, json.dumps(spans))
            merged.setdefault(k, []).append(g)
        for (piece, mat, grade, sp), gs in merged.items():
            g = clean(unary_union(gs))
            if g.is_empty:
                continue
            lay = CM.export_layer(piece, mat, grade, g, None)
            if not lay["t"]:
                continue
            lay["piece"] = lay.pop("name")
            lay["spans"] = json.loads(sp)
            out.append(lay)
        r = {"W": self.W, "H": self.H, "layers": out}
        if getattr(self, "tip", False):
            r["tip"] = True
        return r


# ------------------------------------------------------------------ bones along the spine

def rib_centres(d, t0, t1):
    b = d["bones"]
    lo, hi = b["ribT"]
    n = b["ribCount"]
    step = (hi - lo) / (n - 1)
    return [lo + i * step for i in range(n) if t0 + step * 0.2 <= lo + i * step <= t1 - step * 0.2], step


def lumbar_centres(d, t0, t1, count):
    b = d["bones"]
    lo = b["ribT"][1]
    hi = b["pelvisT"]
    step = (hi - lo) / count
    return [lo + (i + 0.5) * step for i in range(count) if t0 <= lo + (i + 0.5) * step <= t1], step


# ------------------------------------------------------------------ the dorsal section (rib / rack / loin)

def dorsal(key, d, p, *, W, H, a1, kind, s=1.0, fat=1.6, fat_lat=2.4, skin=0.0, silver=False,
           eye=(13.5, 34.2, 8.3, 4.0, -7), eye_pieces=None, cap_piece=None, cap_scale=1.0,
           chine_piece=None, rib_piece=None, lateral_piece=None, lateral_kind="lifter",
           lumbar_count=6, grade_eye="hi", grade_cap="hi", grade_lat="med", complexus=True,
           tp_piece=None, lateral_fat_piece=None, void_lateral=False, rim=1.0, trim=None, trim_lat=1.1,
           spine_piece=None):
    """A cross-section of the back for one side. Coordinates are written for a beef-sized body and scaled by s."""
    S = Section(key, W, H, a1, part=p)
    S.tip = True   # steaks and chops: turn their cut faces to the viewer in the spread view
    t_all = [t_range(p, n) for n in {pc.get("cut") or pc.get("label") for pc in p["pieces"] if pc["loft"] == "torso"}]
    T0, T1 = min(a for a, _ in t_all), max(b for _, b in t_all)

    def M(name):
        return [(name, [list(t_range(p, name))])] if name else []

    def X(x):
        return x * s

    sy = lambda x: surface_y(W, H, x)
    top = H
    # spine (vertebral body split down the middle by the saw)
    ex, ey, erx, ery, erot = eye
    ex, erx, ery = X(ex), X(erx), X(ery)
    # lay the eye along the curve of the back: tilt it to the surface's slope above its centre
    _yx = surface_y(W, H, ex)
    erot = math.degrees(math.atan(-(H / W) ** 2 * ex / max(_yx, 1e-3))) * 0.8 + erot * 0.2
    # raise the eye until it sits just under the fat cap (and the cap muscle, where there is one)
    _full = ell(0, 0, W, H)
    _outer = band(_full, fat).union(band(_full, fat_lat).intersection(box(X(21), -2 * H, 2 * W, 2 * H)))
    def blocked(y):
        e = ell(ex, y, erx, ery, erot)
        if e.buffer(X(0.5)).intersects(_outer):
            return True
        if cap_piece:
            medial = e.intersection(box(-W, -2 * H, ex + erx * 0.25, 2 * H))
            return affinity.translate(medial, 0, X(3.4) * cap_scale).buffer(X(0.4)).intersects(_outer)
        return False
    lo, hi = 0.0, H
    for _ in range(40):
        mid = (lo + hi) / 2
        if blocked(mid):
            hi = mid
        else:
            lo = mid
    ey = lo
    eye_bottom = ey - ery
    vb_c = eye_bottom - X(4.2 if kind == 'thoracic' else 2.4)   # vertebral body centre, below the eye
    vb_hw, vb_hh = X(3.4), X(2.9)
    sp_top = top - fat - X(0.6)

    # fat cap first, so muscles stop under it
    body = body_shape(W, H)
    full = ell(0, 0, W, H)
    half = box(0, -2 * H, 2 * W, 2 * H)
    outer = band(full, fat).intersection(half)
    if fat_lat > fat:
        outer = unary_union([outer, band(full, fat_lat).intersection(box(X(21), -2 * H, 2 * W, 2 * H))])
    skin_g = band(full, skin).intersection(half) if skin > 0 else Polygon()

    chine = M(chine_piece)
    if kind == "thoracic":
        centres, step = rib_centres(d, T0, T1)
    else:
        centres, step = lumbar_centres(d, T0, T1, lumbar_count)

    # bones -----------------------------------------------------------
    vbody = box(0, vb_c - vb_hh, vb_hw, vb_c + vb_hh).buffer(X(0.6), quad_segs=6).intersection(box(0, -2 * H, 2 * W, 2 * H))
    marrow = box(0, vb_c - vb_hh * 0.55, vb_hw * 0.62, vb_c + vb_hh * 0.55).buffer(X(0.3)).intersection(box(0, -2 * H, 2 * W, 2 * H))
    # spinous process (feather bone): a plate at each vertebra, leaning slightly
    sp = Polygon([(0, vb_c + vb_hh), (X(1.0), vb_c + vb_hh), (X(0.75), sp_top), (0, sp_top + X(0.3))]).buffer(X(0.15))
    sp = sp.intersection(box(0, -2 * H, 2 * W, 2 * H))
    tip = ell(0, sp_top, X(1.1), X(0.9)).intersection(box(0, -2 * H, 2 * W, 2 * H))   # cartilage cap of the feather bone
    vert_half = step * (0.2 if kind == "thoracic" else 0.28)
    if chine:
        S.paint(marrow, "marrow", None, chine)
        S.paint(vbody, "bone", None, chine)
        S.paint(tip, "silver", None, [(chine[0][0], spans_at(centres, vert_half))])
        S.paint(sp, "bone", None, [(chine[0][0], spans_at(centres, vert_half))])
    else:
        S.reserve(unary_union([vbody, sp, tip]))

    if kind == "thoracic":
        # rib: from the vertebral body, under the eye, then down the inside of the body wall
        wall = lambda y: W * math.sqrt(max(0.0, 1 - (y / H) ** 2))
        inset = X(6.8)
        yb = eye_bottom - X(0.9)
        path = [(vb_hw * 0.9, vb_c + X(0.4)), (X(5.6), yb - X(0.6)), (X(7.5), yb + X(0.2)), (ex, yb + X(0.6)), (ex + erx * 0.75, yb),
                (wall(yb - X(5)) - inset - X(1.5), yb - X(4.5))]
        y = yb - X(9)
        while y > -H * 0.55:
            path.append((wall(y) - inset, y))
            y -= X(6)
        rib = bar(path, X(1.6))
        rib_ext = bar(path, X(2.0))
        ribs_m = M(rib_piece)
        tp = Polygon([(vb_hw - X(0.3), vb_c + vb_hh * 0.4), (X(6.6), yb + X(0.9)), (X(7.4), yb - X(0.3)),
                      (vb_hw - X(0.3), vb_c - vb_hh * 0.2)]).buffer(X(0.35))
        if rib_piece:
            S.paint(rib, "bone", None, [(rib_piece, spans_at(centres, step * 0.27))], keep_used=False)
            S.paint(rib_ext, "meat", "lean", [(rib_piece, gaps_between(centres, step * 0.27, *t_range(p, rib_piece)))],
                    group="ribs")
            # thin meat left on top of the ribs between the eye and the bone (the "finger meat")
        if chine:
            S.paint(tp, "bone", None, [(chine[0][0], spans_at(centres, vert_half))])
        else:
            S.reserve(tp)
        # body cavity inside the ribs
        cav = Polygon([(0, vb_c - vb_hh)] + [(x - X(1.2), y - X(0.4)) for x, y in path[1:]] +
                      [(path[-1][0] - X(1.2), -2 * H), (0, -2 * H)])
        S.reserve(cav.difference(rib_ext))
    else:
        # lumbar: long flat transverse processes; the tenderloin (its own part) and the gut lie under them
        tp_len = ex + erx * 0.8
        tp = Polygon([(vb_hw, vb_c + X(0.3)), (tp_len, vb_c + X(1.6)), (tp_len + X(0.4), vb_c + X(0.6)),
                      (vb_hw, vb_c - X(0.9))]).buffer(X(0.25))
        S.paint(tp, "bone", None, [((tp_piece or chine[0][0]), spans_at(centres, step * 0.3))] if (tp_piece or chine) else [])
        S.reserve(tp)
        psoas = ell(ex * 0.75, vb_c - X(4.2), erx * 0.85, X(3.8))
        wall_in = full.buffer(-(fat + X(3.6)))
        cav = wall_in.intersection(box(0, -2 * H, 2 * W, vb_c + X(0.2))).union(
            box(0, -2 * H, tp_len + X(0.4), vb_c - X(0.6)).intersection(wall_in))
        S.reserve(unary_union([psoas, cav]))

    # surface -----------------------------------------------------------
    if skin > 0:
        S.paint(skin_g, "skin", None, M(lateral_piece or cap_piece or eye_pieces[0]), keep_used=True)
    S.reserve(outer.difference(S.used).buffer(0))   # fat cap: painted at the end with the other fat
    fatcap = outer

    # muscles -----------------------------------------------------------
    eye_m = [(n, [list(t_range(p, n))]) for n in eye_pieces]
    eye_g = ell(ex, ey, erx, ery, erot)
    S.paint(eye_g, "meat", grade_eye, eye_m, group="eye", gap=X(0.25))
    seam = X(0.32)
    # multifidus against the spine
    # spine_piece: the small muscles against the spine come off with the chine as trim (beef steaks),
    # so the steak shows just the eye and its cap and nothing reads as a second eye beside it
    spine_m = M(spine_piece) if spine_piece else eye_m
    spine_group = "spine" if spine_piece else "eye"
    mf = ell(X(3.4), ey - ery * 0.2, X(2.2), ery * 0.75)
    S.paint(mf, "meat", "med", spine_m, group=spine_group, gap=seam)
    if cap_piece:
        capm = M(cap_piece)
        capzone = box(X(1.1), ey - ery * 0.1, ex + erx * 0.45, 2 * H).difference(_outer.buffer(X(0.3)))
        cap = capzone.intersection(eye_g.buffer(X(3.6) * cap_scale)).difference(eye_g)
        cap = cap.union(ell(X(2.6), ey + ery * 0.7, X(2.0), X(3.0) * cap_scale)).buffer(X(0.6)).buffer(-X(0.6))
        S.paint(cap, "meat", grade_cap, capm, group="cap", gap=seam)
        if complexus:
            cx_len = (T1 - T0) * 0.4
            cplx = ell(X(2.2), ey + ery * 1.25, X(1.7), X(2.2))
            S.paint(cplx, "meat", "med", spine_m if spine_piece else [(eye_pieces[0], [[round(T0, 4), round(T0 + cx_len, 4)]])], gap=seam)
    else:
        # spinalis / multifidus over the spine where there is no separate cap (pork, lamb, deer, loin)
        medzone = box(X(1.1), ey - ery * 0.2, ex - erx * 0.15, 2 * H).difference(_outer.buffer(X(0.3)))
        med = medzone.intersection(eye_g.buffer(X(2.8))).difference(eye_g).buffer(X(0.5)).buffer(-X(0.5))
        S.paint(med, "meat", "med", spine_m, group=spine_group, gap=seam)
    # iliocostalis: the small muscle at the lateral tail of the eye
    il = ell(ex + erx * 1.08, ey - ery * 0.55, X(2.3), X(1.6), -30)
    S.paint(il, "meat", "med", eye_m, group="eye", gap=seam)

    # lateral part -------------------------------------------------------
    if lateral_piece:
        latm = M(lateral_piece)
        wall_band = body.difference(body.buffer(-X(9.5)))
        if kind == "thoracic":
            # serratus on the ribs, latissimus / trapezius over it (the "lifter")
            inner = rib_ext.buffer(X(2.6)).intersection(wall_band)
            S.paint(inner, "meat", "med", latm, group="lat", gap=seam)
            lat = wall_band.intersection(box(ex + erx * 0.2, -2 * H, 2 * W, ey + ery * 0.5))
            S.paint(lat, "meat", grade_lat, latm, group="lat", gap=seam)
        else:
            # flank side of the loin: obliques with seam fat
            wall2 = full.difference(full.buffer(-(fat + X(3.6)))).intersection(half)
            inner_ab = wall2.difference(full.buffer(-(fat + X(1.7))))
            ab = wall2.intersection(box(ex + erx * 0.5, -2 * H, 2 * W, ey + ery))
            S.paint(inner_ab.intersection(box(ex + erx * 0.5, -2 * H, 2 * W, ey + ery)), "meat", grade_lat, latm, group="lat", gap=seam)
            S.paint(ab, "meat", grade_lat, latm, group="lat", gap=seam)
    elif void_lateral:
        S.reserve(box(ex + erx * 1.3, -2 * H, 2 * W, 2 * H))

    # fat: cap over everything, and the seams between muscles
    S.used = S.used.difference(fatcap.difference(skin_g))
    if silver:
        S.paint(fatcap, "silver", None, [], keep_used=False)
    S.fill_fat()
    if silver:
        # deer: lean with silverskin instead of a fat cap; turn the outer fat into silverskin
        sk = band(full, fat * 1.6)
        new = []
        for pc, mt, gr, g, sp in S.layers:
            if mt == "fat":
                a, b = g.intersection(sk), g.difference(sk)
                if not a.is_empty:
                    new.append((pc, "silver", gr, a, sp))
                if not b.is_empty and b.area > 0.05:
                    new.append((pc, "fat", None, b, sp))
            else:
                new.append((pc, mt, gr, g, sp))
        S.layers = new
    # a retail steak or chop keeps the fat that hugs the eye, trimmed to a thin rim, so it reads as a steak
    eye_union = S.groups.get("eye", (Polygon(), []))[0]
    if not eye_union.is_empty:
        rim = eye_union.buffer(X(rim)).difference(eye_union)
        eye_names = set(eye_pieces)
        new = []
        for pc, mt, gr, g, sp in S.layers:
            if mt in ("fat", "silver") and pc not in eye_names:
                a = clean(g.intersection(rim))
                b = clean(g.difference(rim))
                if not a.is_empty and a.area > 0.02:
                    for en, esp in eye_m:
                        esp = S.clip(en, esp)
                        if esp:
                            new.append((en, mt, gr, a, esp))
                    if not b.is_empty and b.area > 0.02:
                        new.append((pc, mt, gr, b, sp))
                    continue
            new.append((pc, mt, gr, g, sp))
        S.layers = new
    if trim is not None:
        # trim like a butcher: a thin cap over the top, silverskin down the side of the ribs / flank,
        # and the thick pockets of fat turned into the muscle they belong to
        import primals_more as PM
        lat = box(ex + erx * trim_lat, -2 * H, 2 * W, ey + ery * 0.2)
        PM.trim_fat(S, full, X(trim), seam=X(0.35), silver=lat,
                    skip=tuple(n for n in (chine[0][0] if chine else None, rib_piece, lateral_fat_piece) if n))
    if lateral_fat_piece:
        S.layers = [((lateral_fat_piece if (mt == "fat" and g.representative_point().x > ex + erx * 0.9) else pc), mt, gr, g,
                     ([list(t_range(p, lateral_fat_piece))] if (mt == "fat" and g.representative_point().x > ex + erx * 0.9) else sp))
                    for pc, mt, gr, g, sp in S.layers]
    return S


# ------------------------------------------------------------------ the body wall (plate, belly, spareribs, breast)

CM_PER_M = {"beef": 100.0, "pork": 55.0, "lamb": 47.0, "deer": 50.0}


def sample_body(d, t):
    prof = d["body"]["profile"]
    for i in range(len(prof) - 1):
        a, b = prof[i], prof[i + 1]
        if a[0] <= t <= b[0]:
            f = (t - a[0]) / (b[0] - a[0]) if b[0] > a[0] else 0
            return [a[k] + (b[k] - a[k]) * f for k in (1, 2)]
    return prof[-1][1:3]


def wall(key, aid, d, p, *, a0, a1, layers, assign, sternum=None):
    """layers: (tag, mat, grade, thickness cm) from the outside in. "ribs" is the rib layer: bone at each rib,
    intercostal meat between (cartilage near the breastbone). assign: (piece, a_lo, a_hi, tags, t_override)."""
    names = {pc.get("cut") or pc.get("label") for pc in p["pieces"] if pc["loft"] == "torso"}
    ts = [t_range(p, n) for n in names]
    T0, T1 = min(a for a, _ in ts), max(b for _, b in ts)
    w, h = sample_body(d, (T0 + T1) / 2)
    k = CM_PER_M[aid]
    W, H = round(w * k, 2), round(h * k, 2)
    S = Section(key, W, H, a1, part=p)
    S.region = S.region.intersection(sector(W, H, a1, a0)).buffer(0)
    full = ell(0, 0, W, H)
    half = box(0, -2 * H, 2 * W, 2 * H)
    depth = 0.0
    rings = {}
    for tag, mat, grade, th in layers:
        g = full.buffer(-depth).difference(full.buffer(-(depth + th))).intersection(half) if depth > 0 else \
            full.difference(full.buffer(-th)).intersection(half)
        rings[tag] = (g, mat, grade)
        depth += th
    centres, step = rib_centres(d, 0, 1)
    for piece, lo, hi, tags, tover in assign:
        zone = sector(W, H, hi, lo)
        tr = tover or t_range(p, piece)
        for tag in tags:
            g, mat, grade = rings[tag]
            g = g.intersection(zone)
            if g.is_empty:
                continue
            if tag == "ribs":
                inside = [c for c in centres if tr[0] - step * 0.3 <= c <= tr[1] + step * 0.3]
                last = max(centres) + step * 0.5
                bone_sp = spans_at(inside, step * 0.27)
                gaps = gaps_between(inside, step * 0.27, tr[0], min(tr[1], last))
                if tr[1] > last:
                    gaps.append([round(max(tr[0], last), 4), round(tr[1], 4)])
                cart = g.intersection(sector(W, H, 1.0, 0.86))
                bone = g.difference(cart)
                S.paint(bone, "bone", None, [(piece, bone_sp)], keep_used=False)
                S.paint(cart, "silver", None, [(piece, bone_sp)], keep_used=False)
                S.paint(g, "meat", "lean", [(piece, gaps)], keep_used=False)
            else:
                S.paint(g, mat, grade, [(piece, [list(tr)])], keep_used=False)
    if sternum:
        piece, th = sternum
        st = ell(0, -H + th * 0.9, th * 1.2, th * 0.9).intersection(half)
        S.paint(st, "bone", None, [(piece, [list(t_range(p, piece))])], keep_used=False)
    return S


# ------------------------------------------------------------------ build

def build():
    out = {}
    beef, pork, lamb, deer = load("beef"), load("pork"), load("lamb"), load("deer")

    p = part(beef, "na", "rib")
    out["beef/na/rib"] = dorsal("beef/na/rib", beef, p, W=35, H=47, a1=0.58, kind="thoracic",
                                eye_pieces=["Rib eye steak"], cap_piece="Rib cap", chine_piece="Chine & feather bones",
                                rib_piece="Back ribs", lateral_piece="Lifter meat & rib trim", trim=1.0,
                                spine_piece="Chine & feather bones").export()

    p = part(beef, "uk", "fore_rib")
    out["beef/uk/fore_rib"] = dorsal("beef/uk/fore_rib", beef, p, W=35, H=47, a1=0.55, kind="thoracic",
                                     eye_pieces=["Rib-eye steak"], cap_piece="Rib-eye steak", chine_piece="Chine bones",
                                     rib_piece="Rib bones", lateral_piece="Fore rib joint", trim=1.0).export()

    p = part(beef, "na", "loin")
    out["beef/na/loin"] = dorsal("beef/na/loin", beef, p, W=37, H=47, a1=0.52, kind="lumbar",
                                 eye=(11.5, 0, 8.3, 3.5, -5), eye_pieces=["Wing steak", "Strip loin steak"],
                                 chine_piece="Lumbar vertebrae (the T in a T-bone)", lateral_piece="Loin tail (trim)",
                                 grade_eye="hi", grade_lat="lean", fat=1.4, fat_lat=1.8, trim=0.9,
                                 spine_piece="Lumbar vertebrae (the T in a T-bone)").export()

    p = part(beef, "uk", "sirloin")
    out["beef/uk/sirloin"] = dorsal("beef/uk/sirloin", beef, p, W=37, H=47, a1=0.55, kind="lumbar",
                                    eye=(11.5, 0, 8.3, 3.5, -5), eye_pieces=["Sirloin steak"], chine_piece="Backbone",
                                    lateral_piece="Sirloin joint", grade_eye="hi", grade_lat="med", fat=1.4, fat_lat=1.8, trim=0.9).export()

    # pork: back fat over a big lean eye, rind on the outside
    p = part(pork, "na", "loin")
    s = 0.55
    S = dorsal("pork/na/loin", pork, p, W=17.6, H=19.3, a1=0.45, kind="thoracic", s=s, fat=1.9, fat_lat=2.3, skin=0.0,
               eye=(13.0, 0, 9.6, 4.9, -12), eye_pieces=["Rib chops", "Loin chops", "Sirloin chops & roast"],
               chine_piece="Chine & feather bones", rib_piece="Back ribs", lateral_piece="Centre-cut loin roast",
               grade_eye="lean", grade_lat="med", complexus=False, trim=4.5)
    out["pork/na/loin"] = S.export()

    p = part(lamb, "na", "rack")
    s = 0.42
    out["lamb/na/rack"] = dorsal("lamb/na/rack", lamb, p, W=13.2, H=15.1, a1=0.6, kind="thoracic", s=s, fat=0.7, fat_lat=1.0,
                                 eye=(13.0, 0, 7.6, 4.0, -6), eye_pieces=["Rib chops"], chine_piece="Chine & feather bones",
                                 rib_piece="Rib bones", lateral_piece="Fat cap & rib-end trim", grade_lat="lean",
                                 grade_eye="med", complexus=False).export()

    p = part(lamb, "na", "loin")
    out["lamb/na/loin"] = dorsal("lamb/na/loin", lamb, p, W=13.2, H=15.1, a1=0.6, kind="lumbar", s=s, fat=0.7, fat_lat=0.9,
                                 eye=(11.5, 0, 7.6, 3.8, -5), eye_pieces=["Loin chops"], chine_piece="Backbone",
                                 lateral_piece="Boneless loin", grade_eye="med", grade_lat="lean", trim=1.3).export()

    p = part(deer, "na", "backstrap")
    s = 0.4
    S = dorsal("deer/na/backstrap", deer, p, W=10.5, H=14.0, a1=0.3, kind="thoracic", s=s, fat=0.2, fat_lat=0.2, silver=True,
               eye=(10.5, 0, 8.6, 5.4, 0), eye_pieces=["Backstrap medallions", "Butterfly steaks"],
               chine_piece="Spine", rib_piece="Rib tops & vertebrae", lateral_piece=None, void_lateral=True,
               grade_eye="lean", complexus=False)
    out["deer/na/backstrap"] = S.export()

    # ---- body wall cuts
    p = part(beef, "na", "plate")
    L = [("fat", "fat", None, 0.5), ("cut", "meat", "lean", 1.6), ("seam", "fat", None, 0.4), ("mus", "meat", "med", 3.0),
         ("seam2", "fat", None, 0.3), ("ribs", None, None, 1.8), ("pleura", "silver", None, 0.15), ("inner", "meat", "lean", 2.2)]
    out["beef/na/plate"] = wall("beef/na/plate", "beef", beef, p, a0=0.5, a1=1.0, layers=L, assign=[
        ("Short ribs", 0.52, 0.78, ["cut", "seam", "mus", "seam2"], None),
        ("Rib bones", 0.52, 0.78, ["ribs", "pleura"], None),
        ("Plate ribs", 0.51, 0.78, ["cut", "seam", "mus", "seam2", "ribs", "pleura"], None),
        ("Hanger steak", 0.56, 0.74, ["inner"], None),
        ("Plate trim (ground beef)", 0.78, 1.0, ["fat", "cut", "seam", "mus"], None),
        ("Inside skirt", 0.78, 1.0, ["seam2", "ribs", "pleura"], None),
        ("Outside skirt steak", 0.78, 1.0, ["seam2", "ribs", "pleura", "inner"], None)]).export()

    p = part(beef, "uk", "flat_rib")
    out["beef/uk/flat_rib"] = wall("beef/uk/flat_rib", "beef", beef, p, a0=0.55, a1=1.0, layers=L, assign=[
        ("Short ribs", 0.55, 1.0, ["cut", "seam", "mus", "seam2"], None),
        ("Rib ends", 0.55, 1.0, ["ribs", "pleura"], None)]).export()

    p = part(pork, "na", "belly")
    LB = [("skin", "skin", None, 0.25), ("f1", "fat", None, 1.3), ("m1", "meat", "lean", 0.45), ("f2", "fat", None, 0.8),
          ("m2", "meat", "med", 1.1), ("f3", "fat", None, 0.6), ("m3", "meat", "lean", 0.5)]
    out["pork/na/belly"] = wall("pork/na/belly", "pork", pork, p, a0=0.45, a1=1.0, layers=LB, assign=[
        ("Pork belly", 0.45, 1.0, ["skin", "f1", "m1", "f2", "m2", "f3", "m3"], None),
        ("Side bacon", 0.45, 1.0, ["skin", "f1", "m1", "f2", "m2", "f3", "m3"], None),
        ("Pancetta", 0.45, 1.0, ["f3", "m3"], (0.65, 0.777))]).export()

    p = part(pork, "na", "spareribs")
    depth0 = 0.25 + 1.3 + 0.45 + 0.8 + 1.1 + 0.6 + 0.5
    LS = [("outer", "void", None, depth0), ("top", "meat", "med", 0.35), ("ribs", None, None, 1.1), ("pl", "silver", None, 0.12)]
    out["pork/na/spareribs"] = wall("pork/na/spareribs", "pork", pork, p, a0=0.45, a1=1.0, layers=LS, assign=[
        ("St. Louis–style ribs", 0.45, 0.78, ["top", "ribs", "pl"], None),
        ("Rib tips", 0.78, 1.0, ["top", "ribs", "pl"], None)]).export()

    p = part(lamb, "na", "breast")
    LL = [("fat", "fat", None, 0.35), ("cut", "meat", "lean", 0.55), ("seam", "fat", None, 0.3), ("mus", "meat", "med", 1.2),
          ("seam2", "fat", None, 0.2), ("ribs", None, None, 0.8), ("pl", "silver", None, 0.1)]
    out["lamb/na/breast"] = wall("lamb/na/breast", "lamb", lamb, p, a0=0.6, a1=1.0, layers=LL, assign=[
        ("Breast of lamb", 0.6, 1.0, ["fat", "cut", "seam", "mus", "seam2"], None),
        ("Riblets", 0.6, 1.0, ["cut", "seam", "mus", "seam2", "ribs", "pl"], None),
        ("Rib ends & breastbone", 0.6, 1.0, ["ribs", "pl"], (0.12, 0.4))], sternum=("Rib ends & breastbone", 1.4)).export()

    p = part(deer, "na", "ribs")
    LD = [("sk", "silver", None, 0.15), ("cut", "meat", "lean", 0.4), ("f", "fat", None, 0.2), ("mus", "meat", "lean", 1.6),
          ("s2", "silver", None, 0.1), ("ribs", None, None, 0.9), ("pl", "silver", None, 0.1)]
    out["deer/na/ribs"] = wall("deer/na/ribs", "deer", deer, p, a0=0.3, a1=1.0, layers=LD, assign=[
        ("Venison ribs", 0.3, 1.0, ["s2", "ribs", "pl"], None),
        ("Rib meat", 0.3, 1.0, ["sk", "cut", "f", "mus"], None)]).export()

    import primals_more
    out.update(primals_more.build())
    return out


def main():
    data = build()
    with open(os.path.join(ROOT, "primalsections.json"), "w") as f:
        json.dump(data, f, separators=(",", ":"))
    for k, v in data.items():
        names = sorted({l["piece"] for l in v["layers"]})
        print(k, len(v["layers"]), "layers:", ", ".join(names))


if __name__ == "__main__":
    main()
    import species
    species.write_sections()
