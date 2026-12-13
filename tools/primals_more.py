#!/usr/bin/env python3
"""More anatomical primal sections: beef chuck, brisket, flank, the round (hip) and the shanks.

Imported by primals.py, which writes them into primalsections.json with the back and body-wall sections.

Torso sections use the same frame as primals.py: centimetres on one side of the carcass, x out from the
midline, y up from the centre of the body ellipse. Limb sections (key "animal/map/part@loft") are drawn
across the whole leg: x runs to the outside of the leg (negative x is the inner side), y runs towards the
front of the animal, and the leg outline is the ellipse the app lofts for that leg (half-width W across,
half-depth H front to back).

Anatomy references (muscle identification of retail cuts):
- Chuck: the 7-bone / blade cut shows the scapula with its spine; the infraspinatus (top blade, flat iron,
  with its central seam of connective tissue) lies below the spine, the supraspinatus (mock tender) above
  it, the serratus ventralis (Denver steak, chuck flap) between the blade and the ribs, the chuck eye
  (longissimus) and complexus by the spine, the triceps (shoulder clod, ranch steak) and teres major
  (petite tender) behind the shoulder joint.
- Brisket: the flat is the deep pectoral, the point the superficial pectoral with the fat seam (deckle)
  between them, lying on the costal cartilages and breastbone.
- Flank: the flank steak is the rectus abdominis, under the cutaneous muscle and the obliques.
- Round: around the femur sit the sirloin tip / knuckle (quadriceps) at the front, the bottom round
  (biceps femoris) outside, the eye of round (semitendinosus) behind, and the top round (semimembranosus
  and adductor) on the inside; the rump (gluteals) sits over the aitch bone and tail bones.
- Shanks: a cross-cut shank is the radius and ulna (fore) or tibia (hind) with marrow, wrapped in muscle
  bundles separated by heavy connective tissue, with the tendons behind.
"""
import math

import primals as P
from primals import ell, band, clean, polys, bar, spans_at, gaps_between, rib_centres, sample_body, CM_PER_M
from shapely.geometry import Polygon, LineString, box
from shapely.ops import unary_union, split
from shapely import affinity
import cutmodels as CM


class Canvas:
    """Paints regions in priority order inside an outline; later regions never overlap earlier ones."""

    def __init__(self, outline):
        self.region = outline
        self.used = Polygon()
        self.layers = []   # (piece, mat, grade, geom, spans)
        self.groups = []   # (geom, mapping) for assigning leftover fat

    def paint(self, g, mat, grade, mapping, gap=0.0, group=True, keep=True):
        g = clean(g.intersection(self.region).difference(self.used.buffer(gap) if gap else self.used))
        if g.is_empty:
            return g
        if keep:
            self.used = unary_union([self.used, g])
        for piece, spans in mapping:
            if spans:
                self.layers.append((piece, mat, grade, g, spans))
        if group and mat == "meat":
            self.groups.append((g, mapping))
        return g

    def reserve(self, g):
        self.used = unary_union([self.used, g.intersection(self.region)])

    def fill(self, mat="fat", grade=None, mapping=None):
        rest = clean(self.region.difference(self.used))
        for p in polys(rest):
            if p.area < 0.08:
                continue
            if mapping is not None:
                mp = mapping
            elif self.groups:
                c = p.representative_point()
                mp = min(self.groups, key=lambda gm: gm[0].distance(c))[1]
            else:
                continue
            for piece, spans in mp:
                self.layers.append((piece, mat, grade, p, spans))
        self.used = unary_union([self.used, rest])


def export(W, H, canvases, **extra):
    merged = {}
    import json
    for cv in canvases:
        for piece, mat, grade, g, spans in cv.layers:
            k = (piece, mat, grade, json.dumps(spans))
            merged.setdefault(k, []).append(g)
    out = []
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
    r = {"W": round(W, 2), "H": round(H, 2), "layers": out}
    r.update(extra)
    return r


def trim_fat(C, full, cap, seam=0.35, silver=None, keep=None, skip=()):
    """Trim a canvas the way a butcher would: a thin fat cap on the outside, thin seams between
    muscles, and the thick pockets of leftover fat turned into the neighbouring muscle.

    cap: fat cap thickness (cm) left on the outside. seam: half-width of fat seams that stay.
    silver: area where the outside gets silverskin instead of fat. keep: area whose fat stays as is.
    skip: pieces left untouched (bones and cartilage)."""
    grades = {}
    for piece, mat, grade, g, spans in C.layers:
        if mat == "meat":
            grades.setdefault(piece, {}).setdefault(grade, 0.0)
            grades[piece][grade] += g.area
    skin = band(full, cap)
    out = []
    for piece, mat, grade, g, spans in C.layers:
        if mat != "fat" or piece in skip:
            out.append((piece, mat, grade, g, spans))
            continue
        kept = clean(g.intersection(keep)) if keep is not None else Polygon()
        g = clean(g.difference(keep)) if keep is not None else g
        outer = clean(g.intersection(skin))
        inner = clean(g.difference(skin))
        bulk = clean(inner.buffer(-seam).buffer(seam).intersection(inner)) if not inner.is_empty else Polygon()
        seams = clean(inner.difference(bulk)) if not bulk.is_empty else inner
        if silver is not None and not outer.is_empty:
            sv = clean(outer.intersection(silver))
            outer = clean(outer.difference(silver))
            if not sv.is_empty:
                out.append((piece, "silver", None, clean(sv.intersection(band(full, min(cap, 0.25)))), spans))
                rest = clean(sv.difference(band(full, min(cap, 0.25))))
                if not rest.is_empty:
                    bulk = clean(unary_union([bulk, rest]))
        for gg, m in ((kept, "fat"), (outer, "fat"), (seams, "fat")):
            if not gg.is_empty:
                out.append((piece, m, None, gg, spans))
        if not bulk.is_empty:
            gr = grades.get(piece)
            out.append((piece, "meat", max(gr, key=gr.get) if gr else "lean", bulk, spans))
    C.layers = [l for l in out if not l[3].is_empty]


def half_body(W, H):
    return ell(0, 0, W, H).intersection(box(0, -2 * H, 2 * W, 2 * H))


def sector(W, H, a0, a1):
    return P.sector(W, H, a1, a0)


def side_of(line_a, line_b, sign=1, big=200):
    """Half-plane to the left (sign=1) or right (sign=-1) of the directed line a->b."""
    ax, ay = line_a
    bx, by = line_b
    dx, dy = bx - ax, by - ay
    n = math.hypot(dx, dy)
    dx, dy = dx / n, dy / n
    nx, ny = -dy * sign, dx * sign
    p1 = (ax - dx * big, ay - dy * big)
    p2 = (ax + dx * big, ay + dy * big)
    return Polygon([p1, p2, (p2[0] + nx * big, p2[1] + ny * big), (p1[0] + nx * big, p1[1] + ny * big)])


def smooth(g, r):
    return g.buffer(r).buffer(-r * 2).buffer(r)


def M(piece, *spans):
    return [(piece, [list(s) for s in spans])]


# ------------------------------------------------------------------ beef chuck (torso)

def beef_chuck(d, p):
    W, H = 32.0, 46.0
    body = half_body(W, H)
    full = ell(0, 0, W, H)
    region = body.intersection(sector(W, H, 0, 0.64))
    T0, TB, TR, T1 = 0.10, 0.24, 0.20, 0.33

    # -------- the neck (stewing beef & ground chuck): cervical vertebra, nuchal ligament, neck muscles
    neck = Canvas(region)
    NK = M("Stewing beef & ground chuck", (0.0, T0))
    fat = band(full, 1.3).intersection(body)
    neck.reserve(fat)
    vb = ell(0, 6, 3.6, 3.4)
    neck.paint(ell(0, 6, 2.3, 2.1), "marrow", None, NK)
    neck.paint(vb, "bone", None, NK)
    neck.paint(box(0, 13, 1.0, 40), "silver", None, NK)          # nuchal ligament (paddywhack)
    neck.paint(ell(5.5, 22, 5.5, 9, -8), "meat", "med", NK, gap=0.3)
    neck.paint(ell(9, 4, 6, 7), "meat", "lean", NK, gap=0.3)
    neck.paint(ell(6, -14, 8, 8, 20), "meat", "lean", NK, gap=0.3)
    neck.paint(ell(17, 14, 7, 10, -20), "meat", "med", NK, gap=0.3)
    neck.reserve(ell(0, -22, 5, 9))   # oesophagus and windpipe channel
    neck.paint(ell(0, -22, 5, 9).buffer(1.2).difference(ell(0, -22, 5, 9)), "fat", None, NK, keep=False)
    neck.used = neck.used.difference(fat)
    rest = clean(region.difference(neck.used).difference(fat))
    for g in polys(rest):
        neck.paint(g.buffer(-0.3), "meat", "lean", NK)
    neck.fill(mapping=NK)

    # -------- the chuck proper
    C = Canvas(region)
    roll = [("Blade roast", [[T0, TB]]), ("Chuck eye steak", [[TB, T1]])]
    bones = M("Chine & feather bones", (T0, T1))
    centres, step = rib_centres(d, T0, T1)
    rib_sp = spans_at(centres, step * 0.27)
    gaps = gaps_between(centres, step * 0.27, T0, T1)

    outer = band(full, 1.4).intersection(body)
    C.reserve(outer)
    # spine: vertebral body (sawn), feather bones at each rib, cartilage tips
    C.paint(ell(0, 16, 2.5, 2.3), "marrow", None, bones)
    C.paint(ell(0, 16, 3.9, 3.5), "bone", None, bones)
    C.paint(box(0, 41.0, 0.75, 43.6), "silver", None, M("Chine & feather bones", *rib_sp))
    C.paint(box(0, 19.0, 0.75, 41.0), "bone", None, M("Chine & feather bones", *rib_sp))
    # supraspinous ligament between the feather bones
    C.paint(box(0, 19.0, 0.75, 43.6), "silver", None, M("Chine & feather bones", *gaps), keep=False)
    C.reserve(box(0, 19.0, 0.75, 43.6))

    # scapula: blade inclined down and out, the spine sticking out from its middle, cartilage at the top
    blade_a, blade_b = (10.5, 36.0), (20.5, 5.0)
    spine_a, spine_b = (15.0, 22.0), (22.5, 24.5)
    blade = bar([blade_a, blade_b], 1.1)
    spine = bar([spine_a, spine_b], 0.9).union(ell(22.6, 24.6, 1.0, 0.8))
    C.paint(bar([(9.4, 39.5), blade_a], 1.0), "silver", None, M("Blade roast", (T0, T1)))
    C.paint(unary_union([blade, spine]), "bone", None, M("Blade roast", (T0, T1)))

    # rib wall: ribs at each rib, intercostal meat between, pleura inside, chest cavity reserved
    rib_path = [(4.0, 15.5), (8.5, 17.5), (13.5, 16.0), (18.0, 10.5), (20.6, 2.0), (20.6, -8.0), (18.0, -18.0), (13.5, -27.0), (8.0, -34.0)]
    ribs = bar(rib_path, 1.7)
    cavity = Polygon([(0, 14.0)] + [(x - 1.2, y - 0.6) for x, y in rib_path] + [(0, -40)]).buffer(0)
    cavity = cavity.difference(ribs.buffer(0.2))
    C.reserve(cavity)
    C.paint(ribs, "bone", None, M("Chuck short ribs", *rib_sp), keep=False)
    C.paint(ribs, "meat", "lean", M("Chuck short ribs", *gaps))
    pleura = LineString([(x - 1.0, y - 0.4) for x, y in rib_path]).buffer(0.12)
    C.paint(pleura, "silver", None, M("Chuck short ribs", (T0, T1)))

    # chuck roll by the spine: chuck eye (longissimus), multifidus, spinalis, complexus, rhomboideus
    C.paint(ell(6.6, 24.8, 5.2, 3.5, -12), "meat", "hi", roll, gap=0.3)
    C.paint(ell(2.9, 20.6, 2.0, 2.2), "meat", "med", roll, gap=0.3)
    C.paint(ell(3.4, 30.8, 2.5, 2.9, 10), "meat", "hi", roll, gap=0.3)
    C.paint(ell(4.0, 37.0, 3.1, 3.6), "meat", "med", roll, gap=0.3)
    C.paint(ell(8.8, 39.6, 4.6, 1.9, -30), "meat", "med", roll, gap=0.3)

    # lateral to the blade: supraspinatus above the spine, infraspinatus below with its central seam
    inner = full.buffer(-2.1)
    lat = side_of(blade_a, blade_b, sign=1)          # left of a->b going down = lateral side
    above_spine = side_of(spine_a, spine_b, sign=1)
    sup = smooth(inner.intersection(lat).intersection(above_spine).intersection(box(0, 0, 40, 38.5)), 0.8)
    C.paint(sup, "meat", "med", M("Mock tender", (T0, T1)), gap=0.3)
    inf_zone = inner.intersection(lat).difference(above_spine).intersection(box(0, 1.5, 40, 40))
    inf = smooth(inf_zone, 0.8)
    # the flat iron's seam of connective tissue runs through the middle, parallel to the blade
    off = 3.4
    dx, dy = blade_b[0] - blade_a[0], blade_b[1] - blade_a[1]
    n = math.hypot(dx, dy)
    nx, ny = dy / n, -dx / n   # lateral normal (to the right of travel)
    seam = LineString([(spine_a[0] + nx * off + dx / n * 0.6, spine_a[1] + ny * off + dy / n * 0.6),
                       (blade_b[0] + nx * off, blade_b[1] + ny * off)]).buffer(0.22)
    FI = M("Flat iron steak", (T0, T1))
    C.paint(seam.intersection(inf.buffer(-0.6)), "silver", None, FI)
    C.paint(inf, "meat", "med", FI, gap=0.3)

    # serratus ventralis between the blade and the ribs: Denver steak above, chuck flap below
    med = side_of(blade_a, blade_b, sign=-1)
    serr = smooth(inner.intersection(med).difference(cavity.buffer(1.9)).intersection(box(0, -8, 40, 30))
                  .difference(ell(6.6, 24.8, 6.2, 4.6, -12)), 0.7)
    C.paint(serr.intersection(box(0, 13, 40, 40)), "meat", "med", M("Denver steak", (T0, T1)), gap=0.3)
    C.paint(serr.difference(box(0, 13, 40, 40)), "meat", "hi", M("Chuck flap (boneless short rib)", (T0, T1)), gap=0.3)

    # behind the shoulder joint: triceps (shoulder clod / ranch) and teres major (petite tender)
    tri = ell(25.0, -10.0, 7.0, 9.0, 12).intersection(inner)
    C.paint(tri, "meat", "lean", [("Shoulder pot roast", [[T0, TR]]), ("Ranch steak", [[TR, T1]])], gap=0.3)
    C.paint(ell(20.0, -0.2, 2.3, 3.2, 25), "meat", "lean", M("Petite tender", (T0, T1)), gap=0.3)
    # latissimus and the cutaneous muscle over the side: cross rib
    side_band = full.buffer(-1.4).difference(full.buffer(-3.4)).intersection(box(0, -30, 40, 20))
    C.paint(side_band, "meat", "med", M("Cross rib roast", (T0, T1)), gap=0.2)
    C.paint(inner.intersection(box(0, -40, 40, -8)).difference(cavity.buffer(1.9)), "meat", "lean",
            M("Cross rib roast", (T0, T1)), gap=0.3)

    C.used = C.used.difference(outer)
    C.fill()
    # trimmed: a thin cap along the top only, bare silverskin over the side, arm and shoulder
    low = box(0, -2 * H, 2 * W, 22)
    trim_fat(neck, full, 0.5, silver=low, skip=("Chine & feather bones",))
    trim_fat(C, full, 0.5, silver=low, skip=("Chine & feather bones", "Chuck short ribs"))
    return export(W, H, [neck, C], tip=False)


# ------------------------------------------------------------------ beef brisket and flank (body wall)

def beef_brisket(d, p):
    W, H = 30.0, 43.0
    body = half_body(W, H)
    full = ell(0, 0, W, H)
    region = body.intersection(sector(W, H, 0.6, 1.0))
    T0, TP, T1 = 0.0, 0.2, 0.33
    C = Canvas(region)
    FLAT = M("Brisket flat", (T0, T1))
    BONE = M("Breastbone & cartilage", (T0, T1))
    # breastbone at the bottom of the midline and the costal cartilages / rib ends rising from it
    st = ell(0, -H + 9.0, 3.2, 4.2)
    C.paint(ell(0, -H + 9.0, 1.9, 2.8), "marrow", None, BONE)
    C.paint(st, "bone", None, BONE)
    centres, step = rib_centres(d, T0, T1)
    first = min(centres) if centres else T0
    cart_path = [(2.5, -H + 10.5), (8.5, -H + 13.5), (14.0, -H + 19.5), (18.5, -H + 27.0)]
    cart = bar(cart_path, 1.6)
    rib_sp = spans_at(centres, step * 0.27)
    C.reserve(ell(0, -H + 25, 14, 16).difference(cart.buffer(0.2)).difference(st))   # chest cavity
    C.paint(cart, "bone", None, M("Breastbone & cartilage", *rib_sp), keep=False)
    C.paint(cart, "meat", "lean", M("Breastbone & cartilage", *gaps_between(centres, step * 0.27, first, T1)), keep=False)
    C.paint(cart, "meat", "med", M("Brisket flat", (T0, first)))   # no cartilage ahead of the first rib
    # hard fat (deckle) on the bones, the flat over it, seam fat, then the point at the front
    fatcap = band(full, 1.8)
    C.reserve(fatcap)
    deckle = st.buffer(0.7)   # hard fat on the breastbone; the cartilages stay bare between the meat
    C.paint(deckle, "fat", None, BONE)
    # the point (superficial pectoral) is the thick lump on the outside at the front, with the deckle seam under it
    point = smooth(ell(10.5, -H + 4.6, 11.5, 4.4, 20).intersection(full.buffer(-1.8)), 0.6)
    g = C.paint(point, "meat", "hi", M("Brisket point", (T0, TP)))
    C.paint(g, "fat", None, M("Brisket flat", (TP, T1)), keep=False)
    C.paint(point.buffer(1.0).difference(point), "fat", None, M("Brisket point", (T0, TP)) + M("Brisket flat", (TP, T1)))
    # the flat (deep pectoral) lies on the cartilages and breastbone and runs up the side of the chest
    flat_zone = cart.buffer(5.0).union(st.buffer(4.8)).union(ell(17, -H + 32, 6, 9, -35)) \
        .difference(cart.buffer(0.2)).difference(st.buffer(0.7))
    flat = smooth(flat_zone.intersection(full.buffer(-1.8)), 0.6)
    C.paint(flat, "meat", "med", FLAT, gap=0.3)
    C.used = C.used.difference(fatcap)
    C.fill(mapping=None)
    # the fat cap belongs to the point at the front and to the flat behind it
    rest = [l for l in C.layers]
    C.layers = []
    for piece, mat, grade, geom, spans in rest:
        C.layers.append((piece, mat, grade, geom, spans))
    # trimmed to about a quarter inch of fat; the seam between point and flat stays
    trim_fat(C, full, 0.6, keep=point.buffer(1.0).difference(point), silver=box(9.0, -2 * H, 2 * W, 2 * H),
             skip=("Breastbone & cartilage",))
    return export(W, H, [C], tip=False)


def beef_flank(d, p):
    W, H = 36.7, 44.0
    full = ell(0, 0, W, H)
    body = half_body(W, H)
    T0, T1 = 0.58, 0.79
    C = Canvas(body.intersection(sector(W, H, 0.5, 1.0)))
    # trimmed: a membrane on the outside, a little fat under it
    layers = [("skin", "silver", None, 0.2), ("fat", "fat", None, 0.4), ("cut", "meat", "lean", 1.4), ("seam", "fat", None, 0.35),
              ("mus", "meat", "lean", 2.1), ("silv", "silver", None, 0.18), ("trans", "meat", "lean", 0.8),
              ("perit", "fat", None, 0.6)]
    depth = 0
    rings = {}
    for tag, mat, grade, th in layers:
        rings[tag] = (full.buffer(-depth).difference(full.buffer(-(depth + th))), mat, grade)
        depth += th
    STEAK = M("Flank steak", (T0, T1))
    GROUND = M("Lean ground beef", (T0, T1))
    STRIPS = M("Stir-fry strips", (T0, T1))
    upper, steak_z, low = sector(W, H, 0.5, 0.6), sector(W, H, 0.6, 0.9), sector(W, H, 0.9, 1.0)
    for tag, (g, mat, grade) in rings.items():
        C.paint(g.intersection(upper), mat, grade, STRIPS)
        if tag in ("mus",):
            # the flank steak tapers to thin edges top and bottom
            C.paint(g.intersection(steak_z), mat, grade, STEAK)
        elif tag == "silv":
            C.paint(g.intersection(steak_z), mat, grade, STEAK)
        else:
            C.paint(g.intersection(steak_z), mat, grade, GROUND)
        C.paint(g.intersection(low), mat, grade, GROUND)
    return export(W, H, [C], tip=False)


# ------------------------------------------------------------------ the round: rump end of the torso

def beef_hip_torso(d, p):
    W, H = 31.0, 40.0
    full = ell(0, 0, W, H)
    body = half_body(W, H)
    C = Canvas(body)
    T0, T1 = 0.76, 1.0
    BONE = M("Aitch bone & tail bones", (0.80, T1))
    RUMP = M("Rump roast", (0.80, T1))
    OUT = M("Outside round", (T0, T1))
    INS = M("Inside round", (T0, T1))
    fat = band(full, 1.6).union(band(full, 2.6).intersection(box(0, 18, 40, 50)))
    fat = fat.intersection(body)
    C.reserve(fat)
    # tail (sacral) vertebra and the aitch bone around the pelvic canal
    C.paint(ell(0, 29.5, 2.2, 1.9), "marrow", None, BONE)
    C.paint(ell(0, 29.5, 3.4, 3.0), "bone", None, BONE)
    C.paint(box(0, 32.0, 0.7, 36.0), "bone", None, BONE)
    canal = ell(0, 8.0, 6.2, 12.5)
    C.reserve(canal)
    aitch = bar([(3.2, 26.5), (7.6, 19.0), (8.6, 7.0), (6.6, -4.5), (0.0, -7.0)], 1.7)
    C.paint(ell(8.2, 12.5, 1.1, 3.5).intersection(aitch.buffer(-0.3)), "marrow", None, BONE)
    C.paint(aitch, "bone", None, BONE)
    # the round's muscles under the rump
    C.paint(ell(13.5, 27.0, 9.5, 6.2, -28).intersection(full.buffer(-2.4)), "meat", "med", RUMP, gap=0.3)
    C.paint(ell(21.0, 5.5, 8.6, 14.5, -4).intersection(full.buffer(-1.6)), "meat", "lean", OUT, gap=0.35)
    C.paint(ell(17.0, -17.5, 5.6, 5.0, 10), "meat", "lean", OUT, gap=0.35)        # eye of round (semitendinosus)
    C.paint(ell(9.0, -21.0, 9.5, 11.5, 22).intersection(full.buffer(-1.6)), "meat", "lean", INS, gap=0.35)
    C.paint(ell(12.5, 6.0, 3.6, 8.0).intersection(full.buffer(-1.6)), "meat", "med", INS, gap=0.35)
    C.used = C.used.difference(fat)
    C.fill()
    # fat cap over the top of the rump only; the round below shows lean under silverskin
    trim_fat(C, full, 0.6, silver=box(0, -2 * H, 2 * W, 24), skip=("Aitch bone & tail bones",))
    return export(W, H, [C], tip=False)



def fill_nearest(C, mat="fat", steps=(0.5, 1.0, 1.6, 2.4, 3.5, 5.0, 8.0, 14.0, 40.0)):
    """Like Canvas.fill, but splits each leftover area between the muscles round it, so every muscle
    keeps the fat that touches it instead of one muscle taking a whole connected seam network."""
    rest = clean(C.region.difference(C.used))
    left = rest
    got = [[] for _ in C.groups]
    for r in steps:
        if left.is_empty:
            break
        taken = Polygon()
        for k, (g, mp) in enumerate(C.groups):
            part = clean(left.intersection(g.buffer(r)).difference(taken))
            if part.is_empty or part.area < 0.02:
                continue
            got[k].append(part)
            taken = unary_union([taken, part])
        left = clean(left.difference(taken))
    # one layer per muscle, so trimming sees each muscle's fat as one piece
    merged = {}
    for k, (g, mp) in enumerate(C.groups):
        if got[k]:
            key = repr(mp)
            merged.setdefault(key, (mp, []))[1].extend(got[k])
    for mp, parts in merged.values():
        part = clean(unary_union(parts))
        for piece, spans in mp:
            C.layers.append((piece, mat, None, part, spans))
    C.used = unary_union([C.used, rest])


# ------------------------------------------------------------------ beef sirloin (torso)

def beef_sirloin(d, p):
    """The sirloin between the loin and the round, cut across behind the last lumbar vertebra.

    Top sirloin: the gluteus medius, a big lean muscle lying on the wing of the hip bone (ilium), with the
    top sirloin cap (the front of the biceps femoris, picanha) over its outer top edge under the fat.
    Bottom sirloin: the tri-tip (tensor fasciae latae) on the outside of the lower side, the ball tip (the
    front of the knuckle) in front of it, and the thin flap (internal oblique) on the inside of the wall.
    The tenderloin runs under the hip bone and is its own primal, so its place is left open."""
    W, H = 37.0, 42.0
    full = ell(0, 0, W, H)
    region = full.intersection(sector(W, H, 0.0, 0.5))
    C = Canvas(region)
    T0, T1 = 0.66, 0.82
    BONE = M("Hip bone & backbone", (T0, T1))
    TOP = M("Top sirloin steak", (T0, T1))
    CAP = [("Top sirloin cap", [[0.73, T1]]), ("Top sirloin steak", [[T0, 0.73]])]
    LOW = [("Bottom sirloin ball tip", [[T0, 0.72]]), ("Tri-tip", [[0.72, T1]])]
    FLAP = M("Bottom sirloin flap", (T0, T1))
    inside = full.buffer(-1.8)
    fat = band(full, 1.4).union(band(full, 2.2).intersection(box(0, 24, 40, 50))).intersection(region)
    C.reserve(fat)
    # the open space where the tenderloin (its own primal) and the body cavity are
    cavity = smooth(ell(0, -3.0, 24.0, 14.5).union(ell(8.5, 13.2, 9.0, 4.8, -14)).union(ell(2.5, 15.0, 4.5, 3.2)), 1.2)
    C.reserve(cavity)
    # backbone: vertebral body with marrow, spinous process up to the top line, and the wing of the hip bone
    C.paint(ell(0, 21.0, 3.0, 2.5), "marrow", None, BONE)
    C.paint(ell(0, 21.0, 4.3, 3.7), "bone", None, BONE)
    C.paint(bar([(0, 24.0), (0, 37.5)], 1.6).union(ell(0, 37.6, 1.3, 1.1)), "bone", None, BONE)
    ilium = bar([(3.8, 21.5), (9.5, 20.0), (16.5, 18.0), (23.0, 15.0)], 2.3)
    hook = ell(24.2, 14.6, 2.4, 2.0)
    C.paint(ell(13.0, 18.9, 4.8, 0.55, -16), "marrow", None, BONE)
    C.paint(ilium.union(hook), "bone", None, BONE)
    upper = Polygon([(0, 23.0), (12.0, 20.4), (26.5, 16.0), (40.0, 11.0), (40.0, 50.0), (0, 50.0)])
    lower = Polygon([(0, 23.0), (12.0, 20.4), (26.5, 16.0), (40.0, 11.0), (40.0, -1.0), (0, -1.0)])
    # the tail of the loin eye by the spine, rich in marbling
    C.paint(smooth(ell(5.4, 30.5, 4.6, 5.6, 8), 0.4).intersection(inside).intersection(upper), "meat", "hi", TOP, gap=0.45)
    # top sirloin cap (picanha): a crescent along the outer top edge, under the fat cap
    rim = full.buffer(-2.0).difference(full.buffer(-5.6))
    capz = rim.intersection(sector(W, H, 0.17, 0.36)).intersection(upper)
    C.paint(smooth(capz, 1.0), "meat", "med", CAP, gap=0.45)
    # top sirloin: the gluteus medius fills the rest above the hip bone, gluteus accessorius under its edge
    acc = smooth(ell(19.5, 19.6, 6.0, 2.0, -18), 0.3).intersection(upper)
    C.paint(acc, "meat", "med", TOP, gap=0.45)
    C.paint(smooth(inside.intersection(upper), 1.0), "meat", "med", TOP, gap=0.45)
    # bottom sirloin: tri-tip on the outside, ball tip under it, flap round the inside of the wall
    C.reserve(smooth(ell(9.5, 13.5, 13.0, 6.2, -16).union(ell(3.0, 14.0, 6.0, 5.0)), 0.8).intersection(lower))
    low = inside.intersection(lower)
    tri = smooth(ell(32.5, 11.5, 4.6, 9.0, 14).intersection(low), 1.0)
    C.paint(tri, "meat", "lean", LOW, gap=0.45)
    flap = cavity.buffer(2.8).difference(cavity).intersection(box(13, -1, 40, 12))
    C.paint(smooth(flap, 0.6), "meat", "lean", FLAP, gap=0.45)
    C.paint(smooth(low, 1.0), "meat", "lean", LOW, gap=0.45)
    C.used = C.used.difference(fat)
    fill_nearest(C)
    # fat cap over the top; the bottom sirloin shows lean under silverskin
    trim_fat(C, full, 0.9, seam=0.4, silver=box(0, -2 * H, 2 * W, 14), skip=("Hip bone & backbone",))
    # little meat crumbs left where seams meet go back to fat
    out = []
    for piece, mat, grade, g, spans in C.layers:
        if mat == "meat":
            crumbs = [q for q in polys(g) if q.area < 2.0]
            if crumbs:
                g = clean(g.difference(unary_union(crumbs)))
                out.append((piece, "fat", None, unary_union(crumbs), spans))
        if not g.is_empty:
            out.append((piece, mat, grade, g, spans))
    C.layers = out
    return export(W, H, [C], tip=True)


# ------------------------------------------------------------------ limbs

def leg_dims(d, loft, t0, t1, k):
    knots = d["lofts"][loft]["knots"]
    cum = [0.0]
    for a, b in zip(knots, knots[1:]):
        cum.append(cum[-1] + math.dist(a[:3], b[:3]))
    tot = cum[-1]
    tm = (t0 + t1) / 2 * tot
    i = 0
    while i < len(knots) - 2 and tm > cum[i + 1]:
        i += 1
    f = (tm - cum[i]) / max(cum[i + 1] - cum[i], 1e-9)
    rw = knots[i][3] + (knots[i + 1][3] - knots[i][3]) * f
    rd = knots[i][4] + (knots[i + 1][4] - knots[i][4]) * f
    return round(rw * k, 2), round(rd * k, 2)


def muscle_bundles(C, zone, seeds, mapping, grade="lean", seam=0.35, seam_mat="silver"):
    """Split a zone into muscle bundles around seed points with connective-tissue seams between them."""
    from shapely.ops import voronoi_diagram
    from shapely.geometry import MultiPoint
    vor = voronoi_diagram(MultiPoint(seeds), envelope=zone.envelope.buffer(20))
    cells = [c.intersection(zone) for c in vor.geoms]
    for c in cells:
        m = clean(c.buffer(-seam / 2))
        if not m.is_empty:
            C.paint(smooth(m, min(0.5, seam * 0.8)), "meat", grade, mapping)
    C.paint(zone, seam_mat, None, mapping)


def beef_round_leg(d, p):
    T0, TE, T1 = 0.0, 0.30, 0.45
    W, H = leg_dims(d, "hindleg", T0, T1, 100)
    full = ell(0, 0, W, H)
    C = Canvas(full)
    FEM = M("Round bone (femur)", (T0, T1))
    fat = band(full, 1.5).intersection(box(0, -2 * H, 2 * W, 2 * H)).union(band(full, 0.3))
    C.reserve(fat)
    C.paint(ell(0, 2.0, 1.8, 1.9), "marrow", None, FEM)
    C.paint(ell(0, 2.0, 3.1, 3.2), "bone", None, FEM)
    inner = full.buffer(-1.0)
    # sirloin tip (quadriceps) wraps the front of the femur, in three heads
    tip = ell(0.0, 11.5, W * 0.78, H * 0.52).intersection(inner).difference(ell(0, 2.0, 3.6, 3.7))
    tip = tip.intersection(box(-2 * W, -1.0, 2 * W, 2 * H))
    for g in [tip.intersection(box(-2 * W, -5, -3.0, 2 * H)), tip.intersection(box(-2.6, -5, 3.0, 2 * H)),
              tip.intersection(box(3.6, -5, 2 * W, 2 * H))]:
        C.paint(smooth(g, 0.5), "meat", "lean", M("Sirloin tip", (T0, T1)), gap=0.35)
    # behind: bottom round outside, eye of round at the back, top round inside
    C.paint(ell(W * 0.5, -H * 0.3, W * 0.42, H * 0.48, 8).intersection(inner), "meat", "lean",
            M("Outside round", (T0, T1)), gap=0.4)
    C.paint(ell(1.0, -H * 0.76, 5.6, 5.0).intersection(inner), "meat", "lean",
            [("Eye of round", [[T0, TE]]), ("Heel of round", [[TE, T1]])], gap=0.4)
    C.paint(ell(-W * 0.48, -H * 0.28, W * 0.44, H * 0.5, -10).intersection(inner), "meat", "lean",
            M("Inside round", (T0, T1)), gap=0.4)
    C.used = C.used.difference(fat)
    C.fill(mat="fat")
    # trimmed: a thin cap on the outside of the leg, silverskin on the inside where the legs meet
    trim_fat(C, full, 0.5, silver=box(-2 * W, -2 * H, 2 * W, 2 * H).difference(box(W * 0.35, 0, 2 * W, 2 * H)),
             skip=("Round bone (femur)",))
    return export(W, H, [C], tip=False, loft="hindleg")


def shank(d, loft, T0, TB, T1, cut, bone_piece, fore):
    W, H = leg_dims(d, loft, T0, TB, 100)
    full = ell(0, 0, W, H)
    C = Canvas(full)
    CUT = M(cut, (T0, TB))
    BONE = M(bone_piece, (TB, T1))
    skin = band(full, 0.35)
    C.paint(skin, "silver", None, CUT + [(bone_piece, [[TB, T1]])])
    if fore:
        # radius (with marrow) in front, the ulna fused behind it
        rad = ell(0.0, 2.4, 2.7, 2.0)
        uln = ell(0.3, -1.4, 1.4, 1.5)
        C.paint(ell(0.0, 2.5, 1.5, 1.0), "marrow", None, CUT + [(bone_piece, [[TB, T1]])])
        C.paint(rad.union(uln), "bone", None, CUT + [(bone_piece, [[TB, T1]])])
        bones = rad.union(uln)
    else:
        tib = ell(0.6, 2.8, 2.6, 2.6)
        C.paint(ell(0.6, 2.8, 1.5, 1.5), "marrow", None, CUT + [(bone_piece, [[TB, T1]])])
        C.paint(tib, "bone", None, CUT + [(bone_piece, [[TB, T1]])])
        bones = tib
    # tendons at the back
    tend = ell(0.0, -H * 0.72, 2.2, 1.3).union(ell(-1.8, -H * 0.5, 1.2, 1.0))
    C.paint(tend, "silver", None, CUT + [(bone_piece, [[TB, T1]])])
    zone = clean(full.buffer(-0.35).difference(bones.buffer(0.25)).difference(tend.buffer(0.3)))
    seeds = [(0, H * 0.75), (W * 0.6, H * 0.35), (-W * 0.6, H * 0.35), (W * 0.65, -H * 0.15),
             (-W * 0.62, -H * 0.18), (W * 0.35, -H * 0.55), (-W * 0.38, -H * 0.55), (0, -H * 0.3)]
    muscle_bundles(C, zone, seeds, CUT, grade="lean", seam=0.45)
    # the bone end is sold as marrow bones: bone and marrow only, with the tendon sheath
    return export(W, H, [C], tip=True, loft=loft)


def beef_arm(d, p):
    T0, T1 = 0.0, 0.30
    W, H = leg_dims(d, "foreleg", T0, T1, 100)
    full = ell(0, 0, W, H)
    C = Canvas(full)
    POT = M("Shoulder pot roast", (T0, T1))
    HUM = M("Arm bone (humerus)", (T0, T1))
    fat = band(full, 1.2)
    C.reserve(fat)
    C.paint(ell(0.5, 3.0, 1.9, 2.1), "marrow", None, HUM)
    C.paint(ell(0.5, 3.0, 3.0, 3.3), "bone", None, HUM)
    inner = full.buffer(-0.8)
    C.paint(ell(0.5, -H * 0.42, W * 0.78, H * 0.5).intersection(inner), "meat", "lean", POT, gap=0.4)   # triceps
    C.paint(ell(-1.0, H * 0.66, 4.8, 4.0).intersection(inner), "meat", "lean", POT, gap=0.4)            # biceps
    C.paint(ell(W * 0.55, H * 0.2, 3.6, 5.4, -15).intersection(inner), "meat", "med", POT, gap=0.4)     # brachialis
    C.paint(ell(-W * 0.55, H * 0.2, 3.4, 5.0, 15).intersection(inner), "meat", "lean", POT, gap=0.4)
    C.used = C.used.difference(fat)
    C.fill()
    return export(W, H, [C], tip=False, loft="foreleg")


def build():
    beef = P.load("beef")
    out = {}
    out["beef/na/chuck"] = beef_chuck(beef, P.part(beef, "na", "chuck"))
    out["beef/na/chuck@foreleg"] = beef_arm(beef, P.part(beef, "na", "chuck"))
    out["beef/na/brisket"] = beef_brisket(beef, P.part(beef, "na", "brisket"))
    out["beef/na/flank"] = beef_flank(beef, P.part(beef, "na", "flank"))
    out["beef/na/hip"] = beef_hip_torso(beef, P.part(beef, "na", "hip"))
    out["beef/na/sirloin"] = beef_sirloin(beef, P.part(beef, "na", "sirloin"))
    out["beef/na/hip@hindleg"] = beef_round_leg(beef, P.part(beef, "na", "hip"))
    out["beef/na/foreshank@foreleg"] = shank(beef, "foreleg", 0.30, 0.85, 1.0, "Shank cross-cut", "Marrow bones", True)
    out["beef/na/hindshank@hindleg"] = shank(beef, "hindleg", 0.45, 0.88, 1.0, "Hind shank cross-cut",
                                             "Shin bone (marrow)", False)
    out.update(build_chicken())
    return out


# ------------------------------------------------------------------ chicken

CHICKEN_K = 26.0   # real centimetres per scene metre for the chicken model


def chicken_breast(d, p):
    w, h = sample_body(d, 0.31)
    W, H = round(w * CHICKEN_K, 2), round(h * CHICKEN_K, 2)
    full = ell(0, 0, W, H)
    body = half_body(W, H)
    T0, T1 = 0.0, 0.62
    C = Canvas(body.intersection(sector(W, H, 0.38, 1.0)))
    SKIN = M("Skin", (T0, T1))
    MEAT = M("Boneless skinless breast", (T0, T1))
    BONE = M("Keel bone & rib cage", (T0, T1))
    skin = band(full, 0.18)
    C.paint(skin, "skin", None, SKIN)
    C.paint(band(full.buffer(-0.18), 0.12), "fat", None, SKIN)
    # keel: a thin blade down the midline with cartilage at its edge, on the curved sternal plate
    C.paint(box(0, -H + 0.35, 0.16, -H + 0.9), "silver", None, BONE)
    C.paint(box(0, -H + 0.9, 0.16, -H * 0.18), "bone", None, BONE)
    sternum = LineString([(0.1, -H * 0.2), (W * 0.35, -H * 0.24), (W * 0.62, -H * 0.12), (W * 0.78, H * 0.12)]).buffer(0.12)
    C.paint(sternum, "bone", None, BONE)
    C.reserve(ell(0, H * 0.25, W * 0.75, H * 0.5))   # body cavity
    centres, step = rib_centres(d, T0, T1)
    ribs = LineString([(W * 0.78, H * 0.12), (W * 0.84, H * 0.38)]).buffer(0.14)
    C.paint(ribs, "bone", None, M("Keel bone & rib cage", *spans_at(centres, step * 0.22)))
    # breast meat (pectoralis major) fills the space between the keel and the skin
    meat = clean(full.buffer(-0.3).difference(C.used.buffer(0.08)).intersection(box(0, -H, W, H * 0.3)))
    C.paint(smooth(meat, 0.25), "meat", "white", MEAT)
    C.fill(mapping=MEAT)
    return export(W, H, [C], tip=False)


def chicken_limb(d, loft, piece, bone_piece, skin_on, *, bones, muscles, tendons=()):
    W, H = leg_dims(d, loft, 0.0, 1.0, CHICKEN_K)
    W, H = max(W, 1.0), max(H, 1.0)
    full = ell(0, 0, W, H)
    C = Canvas(full)
    MEAT = M(piece, (0.0, 1.0))
    BONE = M(bone_piece, (0.0, 1.0))
    if skin_on:
        C.paint(band(full, 0.15), "skin", None, MEAT)
        C.paint(band(full.buffer(-0.15), 0.1), "fat", None, MEAT)
    for (cx, cy, rx, ry) in bones:
        C.paint(ell(cx * W, cy * H, rx * W * 0.6, ry * H * 0.6), "marrow", None, BONE)
        C.paint(ell(cx * W, cy * H, rx * W, ry * H), "bone", None, BONE)
    for (cx, cy, rx, ry) in tendons:
        C.paint(ell(cx * W, cy * H, rx * W, ry * H), "silver", None, MEAT)
    zone = clean(full.buffer(-0.25 if skin_on else -0.02).difference(C.used.buffer(0.04)))
    muscle_bundles(C, zone, [(x * W, y * H) for x, y in muscles], MEAT, grade="dark", seam=0.06, seam_mat="silver")
    return export(W, H, [C], tip=False, loft=loft)


def chicken_thigh_torso(d, p):
    w, h = sample_body(d, 0.76)
    W, H = round(w * CHICKEN_K, 2), round(h * CHICKEN_K, 2)
    full = ell(0, 0, W, H)
    C = Canvas(half_body(W, H).intersection(sector(W, H, 0.38, 0.8)))
    T0, T1 = 0.573, 0.95
    MEAT = M("Boneless skinless thigh", (T0, T1))
    BONE = M("Hip joint", (T0, T1))
    C.paint(ell(W * 0.62, -H * 0.05, 0.9, 0.8), "bone", None, BONE)          # head of the femur in its socket
    C.paint(LineString([(W * 0.35, H * 0.35), (W * 0.55, H * 0.05), (W * 0.5, -H * 0.3)]).buffer(0.18), "bone", None, BONE)
    C.reserve(ell(0, 0, W * 0.48, H * 0.62))
    zone = clean(full.buffer(-0.05).difference(C.used.buffer(0.06)))
    muscle_bundles(C, zone, [(W * 0.8, H * 0.25), (W * 0.82, -H * 0.25), (W * 0.55, -H * 0.55)], MEAT, grade="dark",
                   seam=0.08, seam_mat="fat")
    return export(W, H, [C], tip=False)


def chicken_back(d, p):
    w, h = sample_body(d, 0.5)
    W, H = round(w * CHICKEN_K, 2), round(h * CHICKEN_K, 2)
    full = ell(0, 0, W, H)
    C = Canvas(half_body(W, H).intersection(sector(W, H, 0.0, 0.38)))
    BACK = M("Chicken backs", (0.0, 1.0))
    centres, step = rib_centres(d, 0.0, 1.0)
    C.paint(band(full, 0.15), "skin", None, BACK)
    C.paint(ell(0, H * 0.62, 0.55, 0.5), "bone", None, BACK)
    C.paint(box(0, H * 0.62, 0.12, H - 0.25), "bone", None, BACK)
    C.paint(LineString([(0.4, H * 0.55), (W * 0.45, H * 0.6), (W * 0.72, H * 0.3)]).buffer(0.13), "bone", None,
            M("Chicken backs", *spans_at(centres, step * 0.22)))
    C.reserve(ell(0, H * 0.12, W * 0.84, H * 0.6))
    # the oyster and the thin back muscles
    zone = clean(full.buffer(-0.15).difference(C.used.buffer(0.05)))
    for g in polys(zone):
        C.paint(g.buffer(-0.05), "meat", "dark", BACK)
    C.fill(mapping=BACK)
    return export(W, H, [C], tip=False)


def build_chicken():
    c = P.load("chicken")
    out = {}
    out["chicken/all/breast"] = chicken_breast(c, P.part(c, "all", "breast"))
    out["chicken/all/thigh"] = chicken_thigh_torso(c, P.part(c, "all", "thigh"))
    out["chicken/all/thigh@thigh"] = chicken_limb(
        c, "thigh", "Boneless skinless thigh", "Thigh bone (femur)", False,
        bones=[(0.05, 0.05, 0.16, 0.15)],
        muscles=[(0.0, 0.7), (0.6, 0.35), (0.65, -0.35), (0.0, -0.7), (-0.6, -0.3), (-0.6, 0.35)])
    out["chicken/all/drumstick@drumstick"] = chicken_limb(
        c, "drumstick", "Drumsticks", "Drumstick bone", True,
        bones=[(0.1, 0.2, 0.17, 0.16), (0.42, 0.3, 0.06, 0.06)],
        muscles=[(0.0, 0.7), (0.55, 0.15), (0.45, -0.5), (-0.45, -0.5), (-0.55, 0.2), (0.0, -0.75)],
        tendons=[(0.0, -0.45, 0.07, 0.05), (-0.25, 0.55, 0.05, 0.04)])
    out["chicken/all/back"] = chicken_back(c, P.part(c, "all", "back"))
    return out
