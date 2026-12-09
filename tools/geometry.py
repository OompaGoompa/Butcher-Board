#!/usr/bin/env python3
"""Generates the 3D cut geometry for Butcher Board and writes it into the animal JSON files.

Geometry model
--------------
Every animal has "lofts": the torso (implicit, from body.profile) plus limb/internal lofts.
A point on a loft is addressed by (t, a, r):
  t  0..1 along the loft (torso: front->rear, limbs: top->bottom)
  a  0..1 around it (torso: top midline -> bottom midline on one side;
                     limbs: front 0, outside .25, back .5, inside .75)
  r  0..1 from the centre line to the surface
Primal cuts ("regions") and retail cuts ("pieces") are convex polygons in (t, a) with an r range.
Pieces are authored as boxes and clipped here to the outline of the primal they belong to.

usage: python3 tools/geometry.py   (then python3 tools/validate.py)
"""
import json, os, sys

ROOT = os.path.join(os.path.dirname(__file__), "..", "ButcherBoard", "Resources", "Data")


# ----------------------------------------------------------------------------- helpers

def R(t0, t1, a0, a1):
    return [[t0, a0], [t1, a0], [t1, a1], [t0, a1]]


def reg(part, polys, loft="torso", r=(0, 1)):
    if polys and isinstance(polys[0][0], (int, float)):
        polys = [polys]
    return {"part": part, "loft": loft, "polys": polys, "r": list(r)}


def P(name, t0, t1, a0, a1, r0=0, r1=1, kind="meat", loft="torso", slice=None, how=None):
    return {"name": name, "boxes": [(t0, t1, a0, a1)], "r": (r0, r1), "kind": kind,
            "loft": loft, "slice": slice, "how": how}


def PB(name, boxes, r0=0, r1=1, kind="meat", loft="torso", slice=None, how=None):
    return {"name": name, "boxes": boxes, "r": (r0, r1), "kind": kind, "loft": loft,
            "slice": slice, "how": how}


def leg_muscles(loft, t0, t1, front, outside, back, inside, bone, rb=0.25, how=None):
    """Four muscle groups around a limb plus the bone in the middle."""
    hw = how or {}
    out = []
    if front:
        out.append(PB(front, [(t0, t1, 0.875, 1.0), (t0, t1, 0.0, 0.125)], rb, 1, loft=loft, how=hw.get(front)))
    if outside:
        out.append(P(outside, t0, t1, 0.125, 0.4, rb, 1, loft=loft, how=hw.get(outside)))
    if back:
        out.append(P(back, t0, t1, 0.4, 0.6, rb, 1, loft=loft, how=hw.get(back)))
    if inside:
        out.append(P(inside, t0, t1, 0.6, 0.875, rb, 1, loft=loft, how=hw.get(inside)))
    out.append(P(bone, t0, t1, 0, 1, 0, rb, kind="bone", loft=loft))
    return out


def shank(loft, t0, t1, cut, bone, slice=0.12, how=None):
    return [P(cut, t0, t1, 0, 1, 0.25, 1, loft=loft, slice=slice, how=how),
            P(bone, t0, t1, 0, 1, 0, 0.25, kind="bone", loft=loft)]


def whole(loft, cut, t0=0, t1=1, slice=None, how=None):
    return [P(cut, t0, t1, 0, 1, loft=loft, slice=slice, how=how)]


# Sutherland–Hodgman clip of a convex polygon by an axis-aligned rectangle
def clip(poly, box):
    t0, t1, a0, a1 = box
    def clip_edge(pts, inside, inter):
        out = []
        n = len(pts)
        for i in range(n):
            cur, prev = pts[i], pts[i - 1]
            ci, pi = inside(cur), inside(prev)
            if ci:
                if not pi:
                    out.append(inter(prev, cur))
                out.append(cur)
            elif pi:
                out.append(inter(prev, cur))
        return out
    def ix(k, v):
        def f(p, q):
            d = q[k] - p[k]
            s = (v - p[k]) / d if d else 0
            return [p[0] + (q[0] - p[0]) * s, p[1] + (q[1] - p[1]) * s]
        return f
    pts = [list(p) for p in poly]
    for k, v, sign in ((0, t0, 1), (0, t1, -1), (1, a0, 1), (1, a1, -1)):
        pts = clip_edge(pts, lambda p, k=k, v=v, sign=sign: (p[k] - v) * sign >= -1e-9, ix(k, v))
        if not pts:
            return []
    return pts


def area(poly):
    s = 0
    for i in range(len(poly)):
        x1, y1 = poly[i - 1]
        x2, y2 = poly[i]
        s += x1 * y2 - x2 * y1
    return abs(s) / 2


def convex(poly):
    sign = 0
    n = len(poly)
    for i in range(n):
        ax, ay = poly[i - 1]
        bx, by = poly[i]
        cx, cy = poly[(i + 1) % n]
        cr = (bx - ax) * (cy - by) - (by - ay) * (cx - bx)
        if abs(cr) < 1e-12:
            continue
        s = 1 if cr > 0 else -1
        if sign and s != sign:
            return False
        sign = s
    return True


def inside(poly, t, a):
    n = len(poly)
    sign = 0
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


def rnd(poly):
    return [[round(p[0], 4), round(p[1], 4)] for p in poly]


# ----------------------------------------------------------------------------- BEEF

BEEF = {
    "profile": [
        [0.00, 0.14, 0.19, 1.30], [0.05, 0.19, 0.26, 1.25], [0.12, 0.26, 0.38, 1.14],
        [0.20, 0.32, 0.46, 1.07], [0.30, 0.35, 0.48, 1.05], [0.45, 0.37, 0.48, 1.04],
        [0.60, 0.38, 0.46, 1.05], [0.72, 0.36, 0.43, 1.07], [0.82, 0.33, 0.41, 1.09],
        [0.90, 0.30, 0.39, 1.10], [0.96, 0.22, 0.32, 1.12], [1.00, 0.05, 0.12, 1.13]],
    "lofts": {
        "foreleg": {"knots": [[0.58, 0.98, 0.20, 0.15, 0.20], [0.57, 0.75, 0.21, 0.13, 0.17],
                              [0.56, 0.58, 0.20, 0.09, 0.11], [0.56, 0.42, 0.19, 0.072, 0.082]]},
        "hindleg": {"knots": [[-0.68, 1.00, 0.16, 0.21, 0.30], [-0.66, 0.78, 0.21, 0.18, 0.25],
                              [-0.73, 0.60, 0.20, 0.12, 0.15], [-0.80, 0.46, 0.18, 0.072, 0.088]]},
        "tenderloin": {"internal": True, "knots": [[-0.06, 1.26, 0.07, 0.035, 0.03], [-0.30, 1.25, 0.08, 0.06, 0.05],
                                                   [-0.50, 1.24, 0.085, 0.075, 0.065], [-0.63, 1.22, 0.08, 0.07, 0.06]]},
    },
}

CHUCK = [[0, 0], [0.33, 0], [0.33, 0.6], [0.22, 0.66], [0, 0.62]]
BRISKET = [[[0, 0.62], [0.22, 0.66], [0.22, 1], [0, 1]], [[0.22, 0.66], [0.33, 0.6], [0.33, 1], [0.22, 1]]]

BEEF["na"] = {
    "regions": [
        reg("chuck", CHUCK), reg("brisket", BRISKET),
        reg("rib", [[0.33, 0], [0.5, 0], [0.5, 0.52], [0.33, 0.58]]),
        reg("plate", [[0.33, 0.58], [0.5, 0.52], [0.58, 0.51], [0.58, 1], [0.33, 1]]),
        reg("loin", [[0.5, 0], [0.66, 0], [0.66, 0.5], [0.58, 0.51], [0.5, 0.52]]),
        reg("sirloin", [[0.66, 0], [0.82, 0], [0.79, 0.5], [0.66, 0.5]]),
        reg("flank", [[0.58, 0.51], [0.66, 0.5], [0.79, 0.5], [0.76, 1], [0.58, 1]]),
        reg("hip", [[0.82, 0], [1, 0], [1, 1], [0.76, 1], [0.79, 0.5]]),
        reg("chuck", R(0, 0.3, 0, 1), "foreleg"), reg("foreshank", R(0.3, 1, 0, 1), "foreleg"),
        reg("hip", R(0, 0.45, 0, 1), "hindleg"), reg("hindshank", R(0.45, 1, 0, 1), "hindleg"),
        reg("tenderloin", R(0, 1, 0, 1), "tenderloin"),
    ],
    "slots": {"head": "head", "tail": "oxtail"},
    "pieces": {
        "chuck": [
            P("Stewing beef & ground chuck", 0, 0.1, 0, 1, how="Bone out the neck; trim the heavy sinew and cut 2.5 cm (1 in) cubes or grind."),
            P("Blade roast", 0.1, 0.24, 0, 0.25, 0.35, 1, how="The chuck roll: seam it off the backbone and ribs, tie it and cut 1.5–2 kg roasts."),
            P("Chuck eye steak", 0.24, 0.33, 0, 0.25, 0.35, 1, slice=0.03, how="The last few inches of the chuck roll next to the rib — cut 2.5 cm (1 in) steaks."),
            P("Chine & feather bones", 0.1, 0.33, 0, 0.25, 0, 0.35, kind="bone"),
            P("Mock tender", 0.1, 0.18, 0.25, 0.42, 0.6, 1, how="The supraspinatus, on top of the blade bone's ridge — looks like a tenderloin but needs braising."),
            P("Flat iron steak", 0.18, 0.33, 0.25, 0.42, 0.6, 1, slice=0.035, how="Lift the top blade off the shoulder blade, split it along the centre sinew, and cut steaks."),
            P("Denver steak", 0.1, 0.33, 0.25, 0.42, 0.3, 0.6, how="The under-blade muscle (serratus ventralis) — trim and cut steaks across the grain."),
            P("Chuck short ribs", 0.1, 0.33, 0.25, 0.42, 0, 0.3, how="Ribs 2–5: saw into 3-bone plates or single English-cut ribs."),
            P("Cross rib roast", 0.1, 0.24, 0.42, 0.52, how="Remove from between the blade and brisket; tie as a pot roast."),
            P("Chuck flap (boneless short rib)", 0.24, 0.33, 0.42, 0.52, 0.5, 1, how="The flap under the chuck roll near the rib — cut thick strips for boneless short ribs."),
            P("Cross rib roast", 0.24, 0.33, 0.42, 0.52, 0, 0.5),
            P("Petite tender", 0.1, 0.2, 0.52, 0.75, 0.5, 1, how="The teres major, a small tender muscle beside the shoulder blade — remove whole and trim silverskin."),
            P("Ranch steak", 0.2, 0.33, 0.52, 0.75, 0.5, 1, slice=0.04, how="Cut from the shoulder clod's centre (heart of clod) across the grain."),
            P("Shoulder pot roast", 0.1, 0.33, 0.52, 0.75, 0, 0.5, how="The shoulder clod — seam out and cut into pot roasts."),
            P("Shoulder pot roast", 0, 0.3, 0, 1, 0.25, 1, loft="foreleg"),
            P("Arm bone (humerus)", 0, 0.3, 0, 1, 0, 0.25, kind="bone", loft="foreleg"),
        ],
        "rib": [
            P("Chine & feather bones", 0.33, 0.5, 0, 0.08, kind="bone", how="Saw off the chine (backbone) so the roast carves easily."),
            P("Rib cap", 0.33, 0.5, 0.08, 0.32, 0.88, 1, how="The spinalis — peel it off the eye along the fat seam; roll and tie or cut pinwheels."),
            P("Rib eye steak", 0.33, 0.5, 0.08, 0.32, 0.45, 0.88, slice=0.024, how="Cut 2.5–3 cm (1–1¼ in) steaks, or leave whole and bone-in as a prime rib roast."),
            P("Back ribs", 0.33, 0.5, 0.08, 0.32, 0, 0.45, kind="bone", how="Removed when boning out the rib eye — keep the meat between the bones."),
            P("Lifter meat & rib trim", 0.33, 0.5, 0.32, 1, 0.5, 1, how="The cap and lifter muscles over the lower ribs — trim for grind or stew."),
            P("Back ribs", 0.33, 0.5, 0.32, 1, 0, 0.5, kind="bone"),
        ],
        "loin": [
            P("Lumbar vertebrae (the T in a T-bone)", 0.5, 0.66, 0, 0.08, kind="bone"),
            P("Wing steak", 0.5, 0.54, 0.08, 0.32, 0.4, 1, how="The first steaks off the front of the loin, with little or no tenderloin."),
            P("Strip loin steak", 0.54, 0.66, 0.08, 0.32, 0.4, 1, slice=0.03, how="Boneless: cut 2.5–3 cm (1–1¼ in) steaks. Bone-in with the tenderloin attached they become T-bones, and porterhouses at the rear."),
            P("Lumbar vertebrae (the T in a T-bone)", 0.5, 0.66, 0.08, 0.32, 0, 0.4, kind="bone"),
            P("Loin tail (trim)", 0.5, 0.66, 0.32, 1, kind="trim", how="The thin belly edge below the eye — trim for grind."),
        ],
        "sirloin": [
            P("Hip bone & backbone", 0.66, 0.82, 0, 0.08, kind="bone"),
            P("Top sirloin steak", 0.66, 0.73, 0.08, 0.32, 0.45, 1, slice=0.035, how="Cut boneless top sirloin into 2.5–4 cm (1–1½ in) steaks across the grain."),
            P("Top sirloin cap", 0.73, 0.82, 0.08, 0.32, 0.85, 1, how="Separate the cap along its seam; keep the fat on for picanha."),
            P("Top sirloin steak", 0.73, 0.82, 0.08, 0.32, 0.45, 0.85, slice=0.035),
            P("Hip bone & backbone", 0.66, 0.82, 0.08, 0.32, 0, 0.45, kind="bone"),
            P("Bottom sirloin ball tip", 0.66, 0.72, 0.32, 0.5, 0.35, 1, how="Seam out the ball tip; roast whole or cut kebabs."),
            P("Tri-tip", 0.72, 0.82, 0.32, 0.5, 0.35, 1, how="Remove the triangle muscle, trim the fat and silverskin; roast or smoke whole."),
            P("Bottom sirloin flap", 0.66, 0.82, 0.32, 0.5, 0, 0.35, how="The thin flap meat (bavette) under the sirloin — grill and slice across the grain."),
        ],
        "hip": [
            P("Rump roast", 0.76, 1, 0, 0.35, 0.3, 1, how="Cut from the top of the hip; bone out and tie."),
            P("Aitch bone & tail bones", 0.76, 1, 0, 0.35, 0, 0.3, kind="bone"),
            P("Outside round", 0.76, 1, 0.35, 0.75, how="The bottom round — seam out, remove the heel and silverskin."),
            P("Inside round", 0.76, 1, 0.75, 1, how="The top round — the most tender round muscle; roast or cut steaks."),
        ] + leg_muscles("hindleg", 0, 0.45, "Sirloin tip", "Outside round", None, "Inside round",
                        "Round bone (femur)", how={"Sirloin tip": "The knuckle — seam it off the front of the femur."})
        + [P("Eye of round", 0, 0.3, 0.4, 0.6, 0.25, 1, loft="hindleg", how="Seam out between the outside round and the bone; roast or slice for jerky."),
           P("Heel of round", 0.3, 0.45, 0.4, 0.6, 0.25, 1, loft="hindleg", how="The heel at the bottom of the round — lots of connective tissue; braise or grind.")],
        "brisket": [
            P("Brisket point", 0, 0.2, 0.55, 1, 0.35, 1, how="The thick, fatty end (deckle) — smoke for burnt ends."),
            P("Brisket flat", 0.2, 0.33, 0.55, 1, 0.35, 1, how="The lean end — braise, corn or smoke. Slice across the grain."),
            P("Breastbone & cartilage", 0, 0.33, 0.55, 1, 0, 0.35, kind="bone"),
        ],
        "plate": [
            P("Short ribs", 0.33, 0.5, 0.5, 0.78, 0.3, 1, slice=0.042, how="Saw across 3 bones for English cut, or thin across the bones for flanken."),
            P("Rib bones", 0.33, 0.5, 0.5, 0.78, 0, 0.3, kind="bone"),
            P("Plate ribs", 0.5, 0.58, 0.5, 0.78, 0.3, 1, how="Big 3-bone plates — smoke low and slow."),
            P("Hanger steak", 0.5, 0.58, 0.5, 0.78, 0, 0.3, how="Hangs from the diaphragm by the kidney; split it off the centre sinew."),
            P("Plate trim (ground beef)", 0.33, 0.58, 0.78, 1, 0.5, 1, kind="trim"),
            P("Inside skirt", 0.33, 0.47, 0.78, 1, 0, 0.5, how="Peel the membrane; cut with the grain into hand-length pieces."),
            P("Outside skirt steak", 0.47, 0.58, 0.78, 1, 0, 0.5, how="The diaphragm muscle — peel both membranes; grill hot."),
        ],
        "flank": [
            P("Stir-fry strips", 0.58, 0.8, 0.5, 0.6, how="Cut thin strips across the grain."),
            P("Flank steak", 0.58, 0.8, 0.6, 0.9, 0.45, 1, how="Peel off as one flat steak; trim the fat and membrane."),
            P("Lean ground beef", 0.58, 0.8, 0.6, 0.9, 0, 0.45),
            P("Lean ground beef", 0.58, 0.8, 0.9, 1),
        ],
        "foreshank": shank("foreleg", 0.3, 1, "Shank cross-cut", "Marrow bones",
                           how="Saw across the bone into 4 cm (1½ in) osso buco slices."),
        "hindshank": shank("hindleg", 0.45, 1, "Hind shank cross-cut", "Shin bone (marrow)",
                           how="Saw across the bone into 4 cm (1½ in) slices."),
        "tenderloin": [
            P("Tenderloin tips", 0, 0.25, 0, 1, loft="tenderloin", how="The thin tail — tips for stir-fry or tuck under and tie."),
            P("Filet mignon", 0.25, 0.62, 0, 1, loft="tenderloin", slice=0.075, how="Cut 4–5 cm (1½–2 in) steaks from the centre."),
            P("Chateaubriand", 0.62, 0.85, 0, 1, loft="tenderloin", how="The thick centre-to-head section — roast whole."),
            P("Tenderloin butt", 0.85, 1, 0, 1, loft="tenderloin", how="The head end — roast or cut into steaks after removing the side chain."),
        ],
    },
    "retail_add": {
        "chuck": [
            {"name": "Mock tender", "aka": ["Chuck tender", "Scotch tender"], "method": "Braise", "note": "Looks like a small tenderloin but it's a working muscle."},
            {"name": "Petite tender", "aka": ["Teres major", "Shoulder tender"], "method": "Grill", "note": "Second most tender muscle on the steer; about 250–350 g."},
            {"name": "Ranch steak", "aka": ["Shoulder clod steak", "Clod heart steak"], "method": "Grill", "note": "Lean steak from the centre of the clod."},
            {"name": "Chuck flap (boneless short rib)", "aka": ["Chuck flap tail", "Boneless short ribs (US)"], "method": "Braise", "note": "Well-marbled flap — braise, smoke or grill thin."},
        ],
        "sirloin": [{"name": "Bottom sirloin flap", "aka": ["Sirloin flap", "Flap meat", "Bavette (sirloin)"], "method": "Grill", "note": "Coarse-grained, flavourful; marinate and slice thin."}],
        "hip": [{"name": "Heel of round", "aka": ["Pikes peak roast", "Horseshoe"], "method": "Braise", "note": "Many small muscles and connective tissue."}],
        "rib": [{"name": "Lifter meat & rib trim", "aka": ["Blade meat"], "method": "Grind", "note": "Muscles over the lower ribs."}],
        "tenderloin": [{"name": "Tenderloin butt", "aka": ["Head of tenderloin"], "method": "Roast", "note": "The thick rear end of the tenderloin."}],
    },
}

BEEF["uk"] = {
    "regions": [
        reg("neck_clod", R(0, 0.14, 0, 1)), reg("chuck_blade", R(0.14, 0.36, 0, 0.5)),
        reg("thick_rib", R(0.14, 0.36, 0.5, 0.72)), reg("brisket", R(0.14, 0.36, 0.72, 1)),
        reg("fore_rib", R(0.36, 0.5, 0, 0.55)), reg("flat_rib", R(0.36, 0.58, 0.55, 1)),
        reg("sirloin", R(0.5, 0.72, 0, 0.55)), reg("thin_flank", R(0.58, 0.8, 0.55, 1)),
        reg("rump", R(0.72, 0.84, 0, 0.55)), reg("thick_flank", R(0.8, 1, 0.55, 1)),
        reg("topside_silverside", R(0.84, 1, 0, 0.55)),
        reg("neck_clod", R(0, 0.3, 0, 1), "foreleg"), reg("shin", R(0.3, 1, 0, 1), "foreleg"),
        reg("topside_silverside", R(0, 0.45, 0, 1), "hindleg"), reg("leg", R(0.45, 1, 0, 1), "hindleg"),
        reg("fillet", R(0, 1, 0, 1), "tenderloin"),
    ],
    "slots": {"head": "head", "tail": "oxtail"},
    "pieces": {
        "neck_clod": [P("Diced stewing steak", 0, 0.14, 0, 1, how="Bone out and dice."),
                      P("Diced stewing steak", 0, 0.3, 0, 1, 0.25, 1, loft="foreleg"),
                      P("Arm bone", 0, 0.3, 0, 1, 0, 0.25, kind="bone", loft="foreleg")],
        "chuck_blade": [P("Chine bones", 0.14, 0.36, 0, 0.08, kind="bone"),
                        P("Chuck steak", 0.14, 0.36, 0.08, 0.25, 0.4, 1, slice=0.04, how="Cut braising steaks across the grain."),
                        P("Blade pot roast", 0.14, 0.36, 0.08, 0.25, 0, 0.4),
                        P("Feather blade", 0.14, 0.36, 0.25, 0.5, 0.55, 1, slice=0.035, how="Lift off the blade bone and split along the sinew for flat irons."),
                        P("Blade pot roast", 0.14, 0.36, 0.25, 0.5, 0, 0.55)],
        "thick_rib": [P("Thick rib joint", 0.14, 0.36, 0.5, 0.72, how="Bone and roll as a braising joint.")],
        "brisket": [P("Rolled brisket", 0.14, 0.36, 0.72, 1, 0.35, 1, how="Bone out, roll and tie."),
                    P("Breastbone", 0.14, 0.36, 0.72, 1, 0, 0.35, kind="bone")],
        "fore_rib": [P("Chine bones", 0.36, 0.5, 0, 0.08, kind="bone"),
                     P("Rib-eye steak", 0.36, 0.5, 0.08, 0.32, 0.45, 1, slice=0.024, how="Cut steaks, or leave bone-in as a fore rib joint / côte de boeuf."),
                     P("Rib bones", 0.36, 0.5, 0.08, 0.32, 0, 0.45, kind="bone"),
                     P("Fore rib joint", 0.36, 0.5, 0.32, 0.55)],
        "flat_rib": [P("Short ribs", 0.36, 0.58, 0.55, 1, 0.3, 1, slice=0.045, how="Saw into Jacob's ladder strips."),
                     P("Rib ends", 0.36, 0.58, 0.55, 1, 0, 0.3, kind="bone")],
        "sirloin": [P("Backbone", 0.5, 0.72, 0, 0.08, kind="bone"),
                    P("Sirloin steak", 0.5, 0.72, 0.08, 0.32, 0.4, 1, slice=0.03, how="Cut 2.5–3 cm steaks; bone-in with the fillet they are T-bones."),
                    P("Backbone", 0.5, 0.72, 0.08, 0.32, 0, 0.4, kind="bone"),
                    P("Sirloin joint", 0.5, 0.72, 0.32, 0.55)],
        "rump": [P("Hip bone", 0.72, 0.84, 0, 0.08, kind="bone"),
                 P("Picanha", 0.72, 0.84, 0.08, 0.35, 0.85, 1, how="Remove the cap with its fat."),
                 P("Rump steak", 0.72, 0.84, 0.08, 0.35, 0.4, 0.85, slice=0.035),
                 P("Hip bone", 0.72, 0.84, 0.08, 0.35, 0, 0.4, kind="bone"),
                 P("Tri-tip", 0.72, 0.84, 0.35, 0.55)],
        "thin_flank": [P("Bavette", 0.58, 0.8, 0.55, 0.85, 0.45, 1, how="Peel off as one flat steak."),
                       P("Skirt", 0.58, 0.8, 0.55, 0.85, 0, 0.45),
                       P("Skirt", 0.58, 0.8, 0.85, 1)],
        "thick_flank": [P("Thick flank joint", 0.8, 1, 0.55, 1)],
        "topside_silverside": [P("Silverside", 0.84, 1, 0, 0.55, 0.3, 1),
                               P("Aitch bone", 0.84, 1, 0, 0.55, 0, 0.3, kind="bone")]
        + leg_muscles("hindleg", 0, 0.45, "Thick flank joint", "Silverside", "Minute steaks", "Topside joint", "Femur"),
        "shin": shank("foreleg", 0.3, 1, "Shin of beef", "Shin bone"),
        "leg": shank("hindleg", 0.45, 1, "Leg of beef", "Shin bone"),
        "fillet": [P("Fillet tail", 0, 0.25, 0, 1, loft="tenderloin", kind="trim"),
                   P("Fillet steak", 0.25, 0.65, 0, 1, loft="tenderloin", slice=0.075),
                   P("Chateaubriand", 0.65, 1, 0, 1, loft="tenderloin")],
    },
}


# ----------------------------------------------------------------------------- PORK

PORK = {
    "profile": [
        [0.00, 0.20, 0.24, 0.72], [0.08, 0.26, 0.30, 0.70], [0.20, 0.30, 0.34, 0.70],
        [0.45, 0.32, 0.35, 0.70], [0.70, 0.32, 0.34, 0.71], [0.86, 0.30, 0.33, 0.72],
        [0.95, 0.23, 0.27, 0.73], [1.00, 0.06, 0.09, 0.74]],
    "lofts": {
        "foreleg": {"knots": [[0.44, 0.62, 0.17, 0.11, 0.13], [0.44, 0.42, 0.17, 0.09, 0.11], [0.44, 0.22, 0.16, 0.06, 0.07]]},
        "hindleg": {"knots": [[-0.58, 0.68, 0.16, 0.15, 0.20], [-0.60, 0.45, 0.17, 0.12, 0.15], [-0.64, 0.22, 0.16, 0.06, 0.07]]},
        "tenderloin": {"internal": True, "knots": [[0.03, 0.86, 0.06, 0.025, 0.022], [-0.25, 0.86, 0.065, 0.04, 0.035], [-0.53, 0.85, 0.065, 0.05, 0.04]]},
    },
}
HAM = [[0.8, 0], [1, 0], [1, 1], [0.75, 1]]
PORK["na"] = {
    "regions": [
        reg("shoulder_butt", [[0, 0], [0.3, 0], [0.3, 0.42], [0, 0.48]]),
        reg("picnic", [[0, 0.48], [0.3, 0.42], [0.3, 1], [0, 1]]),
        reg("loin", [[0.3, 0], [0.8, 0], [0.7775, 0.45], [0.3, 0.45]]),
        reg("belly", [[0.3, 0.45], [0.7775, 0.45], [0.75, 1], [0.3, 1]], r=(0.55, 1)),
        reg("spareribs", R(0.3, 0.65, 0.45, 1), r=(0, 0.55)),
        reg("belly", [[0.65, 0.45], [0.7775, 0.45], [0.75, 1], [0.65, 1]], r=(0, 0.55)),
        reg("ham", HAM),
        reg("picnic", R(0, 0.35, 0, 1), "foreleg"), reg("hocks", R(0.35, 1, 0, 1), "foreleg"),
        reg("ham", R(0, 0.5, 0, 1), "hindleg"), reg("hocks", R(0.5, 1, 0, 1), "hindleg"),
        reg("tenderloin", R(0, 1, 0, 1), "tenderloin"),
    ],
    "slots": {"head": "head", "foreleg_lower": "trotters", "hindleg_lower": "trotters"},
    "pieces": {
        "shoulder_butt": [P("Coppa", 0, 0.3, 0, 0.18, 0.45, 1, how="Seam out the neck muscle that continues from the loin; dry-cure whole."),
                          P("Country-style ribs", 0, 0.3, 0, 0.18, 0, 0.45, how="Blade-end strips cut with part of the blade bone."),
                          P("Shoulder butt roast", 0, 0.3, 0.18, 0.5, 0.5, 1, how="Leave bone-in for pulled pork, or bone and tie."),
                          P("Shoulder blade steak", 0, 0.3, 0.18, 0.5, 0, 0.5, slice=0.045, how="Saw 2 cm (¾ in) steaks through the blade.")],
        "picnic": [P("Picnic roast", 0, 0.3, 0.4, 1, 0.35, 1, how="Leave the skin on for crackling."),
                   P("Ground pork & cubes", 0, 0.3, 0.4, 1, 0, 0.35),
                   P("Picnic roast", 0, 0.35, 0, 1, 0.25, 1, loft="foreleg"),
                   P("Arm bone", 0, 0.35, 0, 1, 0, 0.25, kind="bone", loft="foreleg")],
        "loin": [P("Chine & feather bones", 0.3, 0.8, 0, 0.07, kind="bone"),
                 P("Rib chops", 0.3, 0.5, 0.07, 0.3, 0.35, 1, slice=0.035, how="Cut 2.5 cm (1 in) chops between the ribs."),
                 P("Loin chops", 0.5, 0.68, 0.07, 0.3, 0.35, 1, slice=0.035, how="Cut through the backbone — each chop has a piece of tenderloin."),
                 P("Sirloin chops & roast", 0.68, 0.8, 0.07, 0.3, 0.35, 1),
                 P("Back ribs", 0.3, 0.6, 0.07, 0.3, 0, 0.35, kind="bone", how="Cut off in one slab when boning the loin."),
                 P("Lumbar vertebrae", 0.6, 0.8, 0.07, 0.3, 0, 0.35, kind="bone"),
                 P("Centre-cut loin roast", 0.3, 0.8, 0.3, 0.45, how="Or cure the boneless eye for back bacon.")],
        "spareribs": [P("St. Louis–style ribs", 0.3, 0.65, 0.45, 0.78, how="Square the slab by cutting off the breastbone and rib tips."),
                      P("Rib tips", 0.3, 0.65, 0.78, 1, how="The cartilage strip along the bottom of the slab.")],
        "belly": [P("Pork belly", 0.3, 0.52, 0.45, 1, 0.55, 1, how="Square off for roasting."),
                  P("Side bacon", 0.52, 0.8, 0.45, 1, 0.55, 1, slice=0.055, how="Cure, smoke, then slice."),
                  P("Pancetta", 0.65, 0.8, 0.45, 1, 0, 0.55)],
        "ham": [P("Fresh leg roast", 0.75, 1, 0, 0.4, 0.3, 1),
                P("Aitch bone", 0.75, 1, 0, 0.4, 0, 0.3, kind="bone"),
                P("Cured / smoked ham", 0.75, 1, 0.4, 0.75),
                P("Inside round", 0.75, 1, 0.75, 1, how="Seam out for schnitzel and cutlets.")]
        + leg_muscles("hindleg", 0, 0.5, "Fresh leg roast", "Cured / smoked ham", "Ham steak", "Inside round", "Leg bone (femur)"),
        "hocks": shank("foreleg", 0.35, 1, "Fresh hock", "Shank bones", slice=None)
        + shank("hindleg", 0.5, 1, "Smoked ham hock", "Shank bones", slice=None),
        "tenderloin": [P("Pork tenderloin", 0, 0.3, 0, 1, loft="tenderloin"),
                       P("Medallions", 0.3, 1, 0, 1, loft="tenderloin", slice=0.08, how="Cut 2.5 cm (1 in) medallions; press flat.")],
    },
}
PORK["uk"] = {
    "regions": [
        reg("neck_end", [[0, 0], [0.3, 0], [0.3, 0.42], [0, 0.48]]),
        reg("hand_spring", [[0, 0.48], [0.3, 0.42], [0.3, 1], [0, 1]]),
        reg("loin", R(0.3, 0.72, 0, 0.45)),
        reg("chump", [[0.72, 0], [0.8, 0], [0.7775, 0.45], [0.72, 0.45]]),
        reg("belly", [[0.3, 0.45], [0.7775, 0.45], [0.75, 1], [0.3, 1]]),
        reg("leg", HAM),
        reg("hand_spring", R(0, 0.35, 0, 1), "foreleg"), reg("hock", R(0.35, 1, 0, 1), "foreleg"),
        reg("leg", R(0, 0.5, 0, 1), "hindleg"), reg("hock", R(0.5, 1, 0, 1), "hindleg"),
        reg("tenderloin", R(0, 1, 0, 1), "tenderloin"),
    ],
    "slots": {"head": "head", "foreleg_lower": "trotters", "hindleg_lower": "trotters"},
    "pieces": {
        "neck_end": [P("Pork collar", 0, 0.3, 0, 0.18, 0.45, 1), P("Spare rib joint", 0, 0.3, 0.18, 0.5, 0.45, 1),
                     P("Shoulder steaks", 0, 0.3, 0, 0.5, 0, 0.45, slice=0.045)],
        "hand_spring": [P("Hand of pork", 0, 0.3, 0.4, 1), P("Hand of pork", 0, 0.35, 0, 1, 0.25, 1, loft="foreleg"),
                        P("Arm bone", 0, 0.35, 0, 1, 0, 0.25, kind="bone", loft="foreleg")],
        "loin": [P("Chine bones", 0.3, 0.72, 0, 0.07, kind="bone"),
                 P("Loin chops", 0.3, 0.72, 0.07, 0.3, 0.35, 1, slice=0.035),
                 P("Rib bones", 0.3, 0.72, 0.07, 0.3, 0, 0.35, kind="bone"),
                 P("Back bacon", 0.3, 0.72, 0.3, 0.45)],
        "chump": [P("Hip bone", 0.72, 0.8, 0, 0.07, kind="bone"), P("Chump chops", 0.72, 0.8, 0.07, 0.45, slice=0.035)],
        "belly": [P("Streaky bacon", 0.3, 0.6, 0.45, 1, 0.55, 1, slice=0.05), P("Belly pork", 0.6, 0.8, 0.45, 1, 0.55, 1),
                  P("Belly ribs", 0.3, 0.65, 0.45, 1, 0, 0.55), P("Belly pork", 0.65, 0.8, 0.45, 1, 0, 0.55)],
        "leg": [P("Leg joint", 0.75, 1, 0, 0.4, 0.3, 1), P("Aitch bone", 0.75, 1, 0, 0.4, 0, 0.3, kind="bone"),
                P("Gammon", 0.75, 1, 0.4, 1)]
        + leg_muscles("hindleg", 0, 0.5, "Leg joint", "Gammon", "Gammon", "Escalopes", "Femur"),
        "hock": shank("foreleg", 0.35, 1, "Ham hock", "Shank bones", slice=None) + shank("hindleg", 0.5, 1, "Ham hock", "Shank bones", slice=None),
        "tenderloin": [P("Pork fillet", 0, 1, 0, 1, loft="tenderloin")],
    },
}


# ----------------------------------------------------------------------------- LAMB

LAMB = {
    "profile": [
        [0.00, 0.12, 0.15, 0.98], [0.10, 0.17, 0.22, 0.92], [0.22, 0.25, 0.30, 0.85],
        [0.45, 0.28, 0.32, 0.84], [0.70, 0.28, 0.31, 0.85], [0.88, 0.25, 0.29, 0.86],
        [0.96, 0.18, 0.23, 0.87], [1.00, 0.04, 0.07, 0.88]],
    "lofts": {
        "foreleg": {"knots": [[0.35, 0.74, 0.14, 0.08, 0.10], [0.35, 0.50, 0.135, 0.06, 0.07], [0.35, 0.35, 0.13, 0.045, 0.05]]},
        "hindleg": {"knots": [[-0.50, 0.80, 0.13, 0.11, 0.15], [-0.52, 0.56, 0.14, 0.08, 0.10], [-0.56, 0.36, 0.13, 0.045, 0.05]]},
        "tenderloin": {"internal": True, "knots": [[-0.07, 0.98, 0.045, 0.018, 0.016], [-0.25, 0.98, 0.05, 0.028, 0.024], [-0.42, 0.97, 0.05, 0.032, 0.028]]},
    },
}
LAMB["na"] = {
    "regions": [
        reg("neck", R(0, 0.12, 0, 1)),
        reg("shoulder", [[0.12, 0], [0.38, 0], [0.38, 0.6], [0.12, 0.62]]),
        reg("breast", [[0.12, 0.62], [0.38, 0.6], [0.58, 0.6], [0.58, 1], [0.12, 1]]),
        reg("rack", R(0.38, 0.58, 0, 0.6)),
        reg("loin", [[0.58, 0], [0.78, 0], [0.756, 0.6], [0.58, 0.6]]),
        reg("flank", [[0.58, 0.6], [0.756, 0.6], [0.74, 1], [0.58, 1]]),
        reg("leg", [[0.78, 0], [1, 0], [1, 1], [0.74, 1]]),
        reg("shoulder", R(0, 0.3, 0, 1), "foreleg"), reg("shank", R(0.3, 1, 0, 1), "foreleg"),
        reg("leg", R(0, 0.5, 0, 1), "hindleg"), reg("shank", R(0.5, 1, 0, 1), "hindleg"),
        reg("tenderloin", R(0, 1, 0, 1), "tenderloin"),
    ],
    "slots": {},
    "pieces": {
        "neck": [P("Neck fillet", 0, 0.12, 0, 0.4, 0.45, 1, how="Bone out the top of the neck in one piece."),
                 P("Neck slices", 0, 0.12, 0, 0.4, 0, 0.45, slice=0.03), P("Neck slices", 0, 0.12, 0.4, 1, slice=0.03)],
        "shoulder": [P("Chine bones", 0.12, 0.38, 0, 0.08, kind="bone"),
                     P("Blade chops", 0.12, 0.38, 0.08, 0.35, 0.35, 1, slice=0.03, how="Saw 2 cm (¾ in) chops through the blade."),
                     P("Bone-in shoulder roast", 0.12, 0.38, 0.08, 0.35, 0, 0.35),
                     P("Boneless rolled shoulder", 0.12, 0.38, 0.35, 0.65),
                     P("Bone-in shoulder roast", 0, 0.3, 0, 1, 0.25, 1, loft="foreleg"),
                     P("Arm bone", 0, 0.3, 0, 1, 0, 0.25, kind="bone", loft="foreleg")],
        "rack": [P("Chine & feather bones", 0.38, 0.58, 0, 0.08, kind="bone"),
                 P("Rib chops", 0.38, 0.58, 0.08, 0.32, 0.45, 1, slice=0.025, how="Cut between each bone for cutlets, or roast the whole rack."),
                 P("Fat cap & rib-end trim", 0.38, 0.58, 0.32, 0.6, 0.45, 1, kind="fat", how="Removed when Frenching — score 5 cm (2 in) from the tips and scrape the bones clean."),
                 P("Rib bones", 0.38, 0.58, 0.08, 0.6, 0, 0.45, kind="bone")],
        "loin": [P("Backbone", 0.58, 0.78, 0, 0.08, kind="bone"),
                 P("Loin chops", 0.58, 0.78, 0.08, 0.35, 0.4, 1, slice=0.03, how="Saw 2.5–3 cm chops through the backbone."),
                 P("Backbone", 0.58, 0.78, 0.08, 0.35, 0, 0.4, kind="bone"),
                 P("Boneless loin", 0.58, 0.78, 0.35, 0.6)],
        "leg": [P("Sirloin chops", 0.74, 0.86, 0, 0.35, 0.3, 1, slice=0.03),
                P("Bone-in leg of lamb", 0.86, 1, 0, 0.35, 0.3, 1),
                P("Aitch bone", 0.74, 1, 0, 0.35, 0, 0.3, kind="bone"),
                P("Butterflied leg", 0.74, 1, 0.35, 1)]
        + leg_muscles("hindleg", 0, 0.5, "Butterflied leg", "Leg steaks & kebab cubes", "Leg steaks & kebab cubes",
                      "Bone-in leg of lamb", "Leg bone (femur)"),
        "breast": [P("Breast of lamb", 0.12, 0.4, 0.6, 1, 0.35, 1), P("Riblets", 0.4, 0.58, 0.6, 1, 0.35, 1, slice=0.03),
                   P("Rib ends & breastbone", 0.12, 0.58, 0.6, 1, 0, 0.35, kind="bone")],
        "flank": [P("Flank trim", 0.58, 0.78, 0.6, 1, kind="trim")],
        "shank": shank("foreleg", 0.3, 1, "Lamb shank", "Shank bone", slice=None) + shank("hindleg", 0.5, 1, "Lamb shank", "Shank bone", slice=None),
        "tenderloin": [P("Lamb tenderloin", 0, 1, 0, 1, loft="tenderloin")],
    },
}
LAMB["uk"] = {
    "regions": [
        reg("neck", R(0, 0.18, 0, 1)), reg("shoulder", R(0.18, 0.4, 0, 0.6)), reg("best_end", R(0.4, 0.58, 0, 0.6)),
        reg("loin", R(0.58, 0.74, 0, 0.6)), reg("chump", [[0.74, 0], [0.82, 0], [0.796, 0.6], [0.74, 0.6]]),
        reg("breast", [[0.18, 0.6], [0.796, 0.6], [0.78, 1], [0.18, 1]]),
        reg("leg", [[0.82, 0], [1, 0], [1, 1], [0.78, 1]]),
        reg("shoulder", R(0, 0.3, 0, 1), "foreleg"), reg("shank", R(0.3, 1, 0, 1), "foreleg"),
        reg("leg", R(0, 0.5, 0, 1), "hindleg"), reg("shank", R(0.5, 1, 0, 1), "hindleg"),
        reg("fillet", R(0, 1, 0, 1), "tenderloin"),
    ],
    "slots": {},
    "pieces": {
        "neck": [P("Neck fillet", 0, 0.18, 0, 0.4, 0.45, 1), P("Middle neck chops", 0, 0.18, 0, 0.4, 0, 0.45, slice=0.03),
                 P("Middle neck chops", 0, 0.18, 0.4, 1, slice=0.03)],
        "shoulder": [P("Shoulder of lamb", 0.18, 0.4, 0, 0.6), P("Shoulder of lamb", 0, 0.3, 0, 1, 0.25, 1, loft="foreleg"),
                     P("Arm bone", 0, 0.3, 0, 1, 0, 0.25, kind="bone", loft="foreleg")],
        "best_end": [P("Chine bones", 0.4, 0.58, 0, 0.08, kind="bone"), P("Cutlets", 0.4, 0.58, 0.08, 0.32, 0.45, 1, slice=0.025),
                     P("Rib bones", 0.4, 0.58, 0.08, 0.32, 0, 0.45, kind="bone"), P("Rack of lamb", 0.4, 0.58, 0.32, 0.6)],
        "loin": [P("Backbone", 0.58, 0.74, 0, 0.08, kind="bone"), P("Loin chops", 0.58, 0.74, 0.08, 0.35, 0.4, 1, slice=0.03),
                 P("Backbone", 0.58, 0.74, 0.08, 0.35, 0, 0.4, kind="bone"), P("Noisettes", 0.58, 0.74, 0.35, 0.6)],
        "chump": [P("Hip bone", 0.74, 0.82, 0, 0.08, kind="bone"), P("Chump chops", 0.74, 0.82, 0.08, 0.6, slice=0.03)],
        "leg": [P("Leg of lamb", 0.78, 1, 0, 1)]
        + leg_muscles("hindleg", 0, 0.5, "Leg of lamb", "Leg steaks", "Leg steaks", "Leg of lamb", "Femur"),
        "breast": [P("Breast of lamb", 0.18, 0.8, 0.6, 1, 0.35, 1), P("Rib ends", 0.18, 0.8, 0.6, 1, 0, 0.35, kind="bone")],
        "shank": shank("foreleg", 0.3, 1, "Lamb shank", "Shank bone", slice=None) + shank("hindleg", 0.5, 1, "Lamb shank", "Shank bone", slice=None),
        "fillet": [P("Lamb fillet", 0, 1, 0, 1, loft="tenderloin")],
    },
}


# ----------------------------------------------------------------------------- DEER

DEER = {
    "profile": [
        [0.00, 0.09, 0.12, 1.22], [0.10, 0.12, 0.17, 1.14], [0.20, 0.18, 0.26, 1.03],
        [0.40, 0.21, 0.28, 1.00], [0.65, 0.21, 0.26, 1.01], [0.86, 0.19, 0.26, 1.03],
        [0.96, 0.14, 0.21, 1.05], [1.00, 0.03, 0.06, 1.06]],
    "lofts": {
        "foreleg": {"knots": [[0.29, 0.92, 0.12, 0.075, 0.09], [0.29, 0.68, 0.12, 0.055, 0.065], [0.29, 0.48, 0.11, 0.035, 0.04]]},
        "hindleg": {"knots": [[-0.50, 0.95, 0.10, 0.10, 0.14], [-0.53, 0.72, 0.12, 0.075, 0.10], [-0.60, 0.52, 0.11, 0.035, 0.04]]},
        "tenderloin": {"internal": True, "knots": [[0.0, 1.12, 0.04, 0.016, 0.014], [-0.20, 1.12, 0.045, 0.024, 0.02], [-0.43, 1.11, 0.045, 0.028, 0.024]]},
    },
}
DEER["na"] = {
    "regions": [
        reg("neck", R(0, 0.18, 0, 1)), reg("shoulder", R(0.18, 0.4, 0, 0.7)), reg("brisket", R(0.18, 0.4, 0.7, 1)),
        reg("backstrap", [[0.4, 0], [0.8, 0], [0.794, 0.3], [0.4, 0.3]]),
        reg("ribs", R(0.4, 0.62, 0.3, 1)),
        reg("flank", [[0.62, 0.3], [0.794, 0.3], [0.78, 1], [0.62, 1]]),
        reg("hindquarter", [[0.8, 0], [1, 0], [1, 1], [0.78, 1]]),
        reg("shoulder", R(0, 0.35, 0, 1), "foreleg"), reg("shanks", R(0.35, 1, 0, 1), "foreleg"),
        reg("hindquarter", R(0, 0.5, 0, 1), "hindleg"), reg("shanks", R(0.5, 1, 0, 1), "hindleg"),
        reg("tenderloin", R(0, 1, 0, 1), "tenderloin"),
    ],
    "slots": {},
    "pieces": {
        "neck": [P("Neck meat for grind", 0, 0.18, 0, 1, 0.3, 1, how="Bone out along the vertebrae; or keep bone-in as a braising roast."),
                 P("Neck vertebrae", 0, 0.18, 0, 1, 0, 0.3, kind="bone")],
        "shoulder": [P("Flat iron", 0.18, 0.4, 0, 0.3, 0.45, 1, how="Lift the top blade off the shoulder blade."),
                     P("Shoulder blade", 0.18, 0.4, 0, 0.3, 0, 0.45, kind="bone"),
                     P("Shoulder roast", 0.18, 0.4, 0.3, 0.7, 0.5, 1, how="Bone-in for braising, or bone out for stew and grind."),
                     P("Stew meat", 0.18, 0.4, 0.3, 0.7, 0, 0.5, how="Trim silverskin and cube 2.5 cm (1 in)."),
                     P("Ground venison & sausage", 0, 0.35, 0, 1, 0.25, 1, loft="foreleg"),
                     P("Arm bone", 0, 0.35, 0, 1, 0, 0.25, kind="bone", loft="foreleg")],
        "brisket": [P("Brisket trim", 0.18, 0.4, 0.7, 1, 0.35, 1, kind="trim"), P("Breastbone", 0.18, 0.4, 0.7, 1, 0, 0.35, kind="bone")],
        "backstrap": [P("Spine", 0.4, 0.8, 0, 0.07, kind="bone"),
                      P("Backstrap medallions", 0.4, 0.62, 0.07, 0.3, 0.35, 1, slice=0.03, how="Remove all silverskin, then cut 2.5 cm (1 in) medallions."),
                      P("Butterfly steaks", 0.62, 0.8, 0.07, 0.3, 0.35, 1, slice=0.035, how="Cut 5 cm (2 in) pieces and slice almost through to open like a book."),
                      P("Rib tops & vertebrae", 0.4, 0.8, 0.07, 0.3, 0, 0.35, kind="bone")],
        "ribs": [P("Venison ribs", 0.4, 0.62, 0.3, 1, 0.45, 1), P("Rib meat", 0.4, 0.62, 0.3, 1, 0, 0.45)],
        "flank": [P("Belly / flank meat", 0.62, 0.8, 0.3, 1)],
        "hindquarter": [P("Rump roast", 0.78, 1, 0, 0.35, 0.3, 1), P("Pelvis", 0.78, 1, 0, 0.35, 0, 0.3, kind="bone"),
                        P("Bottom round", 0.78, 1, 0.35, 1)]
        + leg_muscles("hindleg", 0, 0.5, "Sirloin tip", "Bottom round", "Eye of round", "Top round", "Femur",
                      how={"Top round": "Seam out from the inside of the leg — the best roast or steaks.",
                           "Eye of round": "Seam out; perfect for jerky."}),
        "shanks": shank("foreleg", 0.35, 1, "Osso buco", "Shank bone") + shank("hindleg", 0.5, 1, "Osso buco", "Shank bone"),
        "tenderloin": [P("Tenderloins", 0, 1, 0, 1, loft="tenderloin", how="Pull out by hand from inside the cavity.")],
    },
}
DEER["uk"] = {
    "regions": [
        reg("neck", R(0, 0.18, 0, 1)), reg("shoulder", R(0.18, 0.4, 0, 1)),
        reg("best_end", R(0.4, 0.6, 0, 0.5)), reg("saddle", [[0.6, 0], [0.8, 0], [0.79, 0.5], [0.6, 0.5]]),
        reg("breast", [[0.4, 0.5], [0.79, 0.5], [0.78, 1], [0.4, 1]]),
        reg("haunch", [[0.8, 0], [1, 0], [1, 1], [0.78, 1]]),
        reg("shoulder", R(0, 0.35, 0, 1), "foreleg"), reg("shin", R(0.35, 1, 0, 1), "foreleg"),
        reg("haunch", R(0, 0.5, 0, 1), "hindleg"), reg("shin", R(0.5, 1, 0, 1), "hindleg"),
        reg("fillet", R(0, 1, 0, 1), "tenderloin"),
    ],
    "slots": {},
    "pieces": {
        "neck": [P("Neck of venison", 0, 0.18, 0, 1, 0.3, 1), P("Neck vertebrae", 0, 0.18, 0, 1, 0, 0.3, kind="bone")],
        "shoulder": [P("Diced venison", 0.18, 0.4, 0, 1, 0.3, 1), P("Shoulder blade", 0.18, 0.4, 0, 1, 0, 0.3, kind="bone"),
                     P("Venison mince", 0, 0.35, 0, 1, 0.25, 1, loft="foreleg"), P("Arm bone", 0, 0.35, 0, 1, 0, 0.25, kind="bone", loft="foreleg")],
        "best_end": [P("Spine", 0.4, 0.6, 0, 0.07, kind="bone"), P("Rack of venison", 0.4, 0.6, 0.07, 0.5, 0.4, 1, slice=0.03),
                     P("Rib bones", 0.4, 0.6, 0.07, 0.5, 0, 0.4, kind="bone")],
        "saddle": [P("Spine", 0.6, 0.8, 0, 0.07, kind="bone"), P("Venison loin", 0.6, 0.8, 0.07, 0.35, 0.35, 1, slice=0.035),
                   P("Spine", 0.6, 0.8, 0.07, 0.35, 0, 0.35, kind="bone"), P("Saddle flap", 0.6, 0.8, 0.35, 0.5, kind="trim")],
        "breast": [P("Trim for mince", 0.4, 0.8, 0.5, 1, kind="trim")],
        "haunch": [P("Haunch joint", 0.78, 1, 0, 1)]
        + leg_muscles("hindleg", 0, 0.5, "Haunch joint", "Haunch steaks", "Haunch steaks", "Haunch joint", "Femur"),
        "shin": shank("foreleg", 0.35, 1, "Venison shank", "Shank bone", slice=None) + shank("hindleg", 0.5, 1, "Venison shank", "Shank bone", slice=None),
        "fillet": [P("Venison fillet", 0, 1, 0, 1, loft="tenderloin")],
    },
}


# ----------------------------------------------------------------------------- CHICKEN

CHICKEN = {
    "profile": [
        [0.00, 0.13, 0.15, 0.80], [0.10, 0.22, 0.26, 0.74], [0.25, 0.28, 0.32, 0.70],
        [0.50, 0.29, 0.32, 0.70], [0.75, 0.26, 0.28, 0.73], [0.92, 0.18, 0.20, 0.77],
        [1.00, 0.04, 0.06, 0.80]],
    "lofts": {
        "thigh": {"knots": [[-0.13, 0.62, 0.15, 0.12, 0.13], [-0.10, 0.45, 0.16, 0.11, 0.12], [-0.08, 0.35, 0.15, 0.085, 0.09]]},
        "drumstick": {"knots": [[-0.08, 0.35, 0.15, 0.08, 0.085], [-0.07, 0.25, 0.14, 0.06, 0.065], [-0.06, 0.16, 0.13, 0.025, 0.027]]},
        "tender": {"internal": True, "knots": [[0.30, 0.50, 0.07, 0.028, 0.02], [0.15, 0.48, 0.075, 0.03, 0.022], [0.02, 0.46, 0.07, 0.018, 0.014]]},
    },
}
CB = 0.62 - 0.07 * (0.42 / 0.62)
CHICKEN["all"] = {
    "regions": [
        reg("back", R(0, 1, 0, 0.38)),
        reg("breast", [[0, 0.38], [0.62, 0.38], [0.55, 1], [0, 1]]),
        reg("thigh", [[0.62, 0.38], [0.95, 0.38], [0.95, 0.8], [CB, 0.8]]),
        reg("back", [[CB, 0.8], [0.95, 0.8], [0.95, 1], [0.55, 1]]),
        reg("back", R(0.95, 1, 0.38, 1)),
        reg("thigh", R(0, 1, 0, 1), "thigh"), reg("drumstick", R(0, 1, 0, 1), "drumstick"),
        reg("tender", R(0, 1, 0, 1), "tender"),
    ],
    "slots": {"neck": "neck", "wing_drumette": "drumette", "wing_flat": "flat", "wing_tip": "wingtip",
              "foot": "feet", "tail": "back"},
    "pieces": {
        "breast": [P("Skin", 0, 0.62, 0.38, 1, 0.92, 1, kind="fat", how="Peel off by hand for skinless breasts."),
                   P("Boneless skinless breast", 0, 0.62, 0.38, 1, 0.4, 0.92, how="Cut down each side of the keel bone and peel the meat off the ribs."),
                   P("Keel bone & rib cage", 0, 0.62, 0.38, 1, 0, 0.4, kind="bone")],
        "thigh": [P("Boneless skinless thigh", 0.55, 0.95, 0.38, 0.8, 0.3, 1),
                  P("Hip joint", 0.55, 0.95, 0.38, 0.8, 0, 0.3, kind="bone"),
                  P("Boneless skinless thigh", 0, 1, 0, 1, 0.3, 1, loft="thigh", how="Cut along the bone on the inside of the thigh and scrape it out."),
                  P("Thigh bone (femur)", 0, 1, 0, 1, 0, 0.3, kind="bone", loft="thigh")],
        "drumstick": [P("Drumsticks", 0, 1, 0, 1, 0.3, 1, loft="drumstick"),
                      P("Drumstick bone", 0, 1, 0, 1, 0, 0.3, kind="bone", loft="drumstick")],
        "back": [P("Chicken backs", 0, 1, 0, 0.38, kind="bone", how="Cut along both sides of the backbone with shears."),
                 P("Chicken backs", 0.55, 1, 0.38, 1, kind="bone")],
        "tender": [P("Chicken tenders", 0, 1, 0, 1, loft="tender", how="Pull from the breast and strip out the tendon.")],
    },
}

ALL = {"beef": BEEF, "pork": PORK, "lamb": LAMB, "deer": DEER, "chicken": CHICKEN}
REMOVE_SLOTS = {"foreleg_upper", "hindleg_upper", "tenderloin", "thigh_upper", "drumstick"}



# ----------------------------------------------------------------------------- composite retail cuts
# Retail cuts that are made from several pieces (or are another way of portioning them).
MADE = {
    ("beef", "na"): {
        "rib": {"Prime rib roast": ["Rib eye steak", "Rib cap", "Back ribs", "Chine & feather bones"],
                "Bone-in rib steak": ["Rib eye steak", "Rib cap", "Back ribs"]},
        "loin": {"T-bone steak": ["Strip loin steak", "Lumbar vertebrae (the T in a T-bone)"],
                 "Porterhouse steak": ["Strip loin steak", "Lumbar vertebrae (the T in a T-bone)"],
                 "Strip loin roast": ["Strip loin steak"]},
        "sirloin": {"Sirloin kebabs": ["Top sirloin steak"]},
        "hip": {"Marinating steak & jerky strips": ["Inside round", "Outside round", "Eye of round"]},
        "brisket": {"Whole brisket": ["Brisket point", "Brisket flat"], "Corned beef": ["Brisket flat"]},
        "foreshank": {"Shank centre cut": ["Shank cross-cut"], "Stewing beef": ["Shank cross-cut"]},
        "hindshank": {"Shin meat": ["Hind shank cross-cut"]},
        "tenderloin": {"Whole tenderloin": ["Tenderloin tips", "Filet mignon", "Chateaubriand", "Tenderloin butt"]},
    },
    ("beef", "uk"): {
        "neck_clod": {"Beef mince": ["Diced stewing steak"]},
        "brisket": {"Salt beef": ["Rolled brisket"]},
        "fore_rib": {"Côte de boeuf": ["Rib-eye steak", "Rib bones"]},
        "sirloin": {"T-bone & Porterhouse": ["Sirloin steak", "Backbone"]},
    },
    ("pork", "na"): {
        "shoulder_butt": {"Sausage meat": ["Shoulder butt roast"]},
        "picnic": {"Smoked picnic": ["Picnic roast"]},
        "loin": {"Back bacon": ["Rib chops", "Loin chops"]},
        "spareribs": {"Side ribs": ["St. Louis–style ribs", "Rib tips"]},
        "ham": {"Prosciutto": ["Fresh leg roast", "Cured / smoked ham", "Inside round", "Ham steak"]},
    },
    ("pork", "uk"): {
        "loin": {"Rack of pork": ["Loin chops", "Rib bones"]},
    },
    ("lamb", "na"): {
        "shoulder": {"Ground lamb": ["Boneless rolled shoulder"]},
        "rack": {"Frenched rack of lamb": ["Rib chops", "Rib bones"], "Crown roast": ["Rib chops", "Rib bones"]},
        "loin": {"Saddle of lamb": ["Loin chops", "Backbone"]},
    },
    ("lamb", "uk"): {
        "shoulder": {"Lamb mince": ["Shoulder of lamb"]},
    },
    ("deer", "na"): {
        "neck": {"Bone-in neck roast": ["Neck meat for grind", "Neck vertebrae"]},
        "backstrap": {"Whole backstrap": ["Backstrap medallions", "Butterfly steaks"],
                      "Bone-in loin chops": ["Backstrap medallions", "Butterfly steaks", "Rib tops & vertebrae"]},
        "shanks": {"Whole shank": ["Osso buco", "Shank bone"]},
    },
    ("deer", "uk"): {},
    ("chicken", "all"): {
        "breast": {"Bone-in split breast": ["Skin", "Boneless skinless breast", "Keel bone & rib cage"],
                   "Supreme": ["Skin", "Boneless skinless breast"], "Cutlets": ["Boneless skinless breast"]},
        "thigh": {"Bone-in thigh": ["Boneless skinless thigh", "Thigh bone (femur)"],
                  "Leg quarter": ["Boneless skinless thigh", "Thigh bone (femur)", "Hip joint"]},
        "drumstick": {"Lollipop drumsticks": ["Drumsticks"]},
        "back": {"Spatchcock chicken": ["Chicken backs"], "Parson's nose": ["Chicken backs"]},
    },
}


def tex_for(animal, name, kind):
    n = name.lower()
    if kind in ("bone", "fat"):
        return None
    if animal == "chicken":
        return "dark" if any(w in n for w in ("thigh", "drum", "leg", "back", "wing", "neck", "hip")) else "white"
    if animal == "deer":
        return "lean"
    if animal == "pork":
        if any(w in n for w in ("belly", "bacon", "pancetta", "streaky")):
            return "belly"
        if any(w in n for w in ("butt", "coppa", "country", "shoulder", "collar", "spare rib", "rib tips", "st. louis",
                                "side ribs", "belly ribs", "picnic", "hand", "ground")):
            return "med"
        return "lean"
    if animal == "lamb":
        if any(w in n for w in ("breast", "riblet", "neck", "shoulder", "rib chop", "cutlet", "rack", "flank", "middle")):
            return "med"
        return "lean"
    # beef
    if any(w in n for w in ("rib eye", "rib-eye", "rib cap", "chuck eye", "short rib", "plate rib", "brisket point",
                            "chuck flap", "lifter", "denver", "côte", "fore rib", "picanha", "cap")):
        return "hi"
    if any(w in n for w in ("round", "sirloin tip", "heel", "flank", "bavette", "shank", "shin", "leg of", "topside",
                            "silverside", "thick flank", "minute", "fillet", "filet", "chateaubriand", "tenderloin",
                            "lean", "stir-fry", "mock tender", "skirt", "hanger")):
        return "lean"
    return "med"


EXTRA_SHAPES = {
    "beef": [{"slot": "eye", "kind": "ellipsoid", "c": [1.21, 1.31, 0.13], "r": [0.03, 0.025, 0.02], "mirror": True},
             {"slot": "nose", "kind": "ellipsoid", "c": [1.485, 1.13, 0], "r": [0.02, 0.05, 0.08]}],
    "pork": [{"slot": "eye", "kind": "ellipsoid", "c": [1.02, 0.80, 0.16], "r": [0.022, 0.02, 0.018], "mirror": True},
             {"slot": "nose", "kind": "ellipsoid", "c": [1.225, 0.60, 0], "r": [0.02, 0.08, 0.075]}],
    "lamb": [{"slot": "eye", "kind": "ellipsoid", "c": [0.93, 1.02, 0.075], "r": [0.02, 0.018, 0.015], "mirror": True},
             {"slot": "nose", "kind": "ellipsoid", "c": [1.055, 0.93, 0], "r": [0.012, 0.025, 0.03]}],
    "deer": [{"slot": "eye", "kind": "ellipsoid", "c": [0.93, 1.37, 0.062], "r": [0.02, 0.017, 0.015], "mirror": True},
             {"slot": "nose", "kind": "ellipsoid", "c": [1.075, 1.30, 0], "r": [0.012, 0.025, 0.03]}],
    "chicken": [{"slot": "eye", "kind": "ellipsoid", "c": [0.645, 1.18, 0.056], "r": [0.014, 0.014, 0.01], "mirror": True}],
}

# ----------------------------------------------------------------------------- build

def build_pieces(part_id, specs, regions, problems):
    out = []
    mine = [r for r in regions if r["part"] == part_id]
    for s in specs:
        polys = []
        for rg in mine:
            if rg["loft"] != s["loft"]:
                continue
            # piece's r range must sit inside the region's r range
            r0 = max(s["r"][0], rg["r"][0])
            r1 = min(s["r"][1], rg["r"][1])
            if r1 - r0 < 1e-6:
                continue
            for poly in rg["polys"]:
                for box in s["boxes"]:
                    c = clip(poly, box)
                    if len(c) >= 3 and area(c) > 2e-5:
                        polys.append((rnd(c), (round(r0, 4), round(r1, 4))))
        if not polys:
            problems.append(f"{part_id}: piece '{s['name']}' doesn't overlap its primal")
            continue
        # group by r range (a piece can only have one r range in the output)
        by_r = {}
        for poly, rr in polys:
            by_r.setdefault(rr, []).append(poly)
        for rr, ps in by_r.items():
            out.append({"name": s["name"], "kind": s["kind"], "loft": s["loft"], "polys": ps, "r": list(rr),
                        **({"sliceT": s["slice"]} if s["slice"] else {}),
                        **({"how": s["how"]} if s["how"] else {})})
    return out


def main():
    problems = []
    for aid, g in ALL.items():
        path = os.path.join(ROOT, f"{aid}.json")
        data = json.load(open(path))
        data["body"]["profile"] = g["profile"]
        data["lofts"] = g["lofts"]
        shapes = [s for s in data["shapes"] if s["slot"] not in REMOVE_SLOTS | {"eye", "nose"}]
        for sh in shapes:
            if aid == "chicken" and sh["slot"] in ("head", "beak") and sh["kind"] == "tube":
                sh["slot"] = "beak"
        data["shapes"] = shapes + EXTRA_SHAPES.get(aid, [])
        for m in data["maps"]:
            spec = g[m["id"]]
            for rg in spec["regions"]:
                for poly in rg["polys"]:
                    if not convex(poly):
                        problems.append(f"{aid}/{m['id']}: region {rg['part']} polygon not convex: {poly}")
            m.pop("torso", None)
            m["regions"] = [{"part": r["part"], "loft": r["loft"], "polys": [rnd(p) for p in r["polys"]],
                             **({"r": r["r"]} if tuple(r["r"]) != (0, 1) else {})} for r in spec["regions"]]
            m["slots"] = spec["slots"]
            for pid, extra in spec.get("retail_add", {}).items():
                part = next(p for p in m["parts"] if p["id"] == pid)
                names = {r["name"] for r in part["retail"]}
                for e in extra:
                    if e["name"] not in names:
                        part["retail"].append(e)
            retail_names = {r["name"] for p in m["parts"] for r in p["retail"]}
            for part in m["parts"]:
                specs = spec["pieces"].get(part["id"])
                if not specs:
                    part.pop("pieces", None)
                    continue
                pieces = build_pieces(part["id"], specs, spec["regions"], problems)
                for pc in pieces:
                    nm = pc.pop("name")
                    if nm in retail_names:
                        pc["cut"] = nm
                    else:
                        pc["label"] = nm
                        if pc["kind"] == "meat":
                            pc["kind"] = "trim" if "trim" in nm.lower() else "meat"
                    t = tex_for(aid, nm, pc["kind"])
                    if t:
                        pc["tex"] = t
                part["pieces"] = pieces
                made = MADE.get((aid, m["id"]), {}).get(part["id"], {})
                piece_names = {pc.get("cut") or pc.get("label") for pc in pieces}
                for r in part["retail"]:
                    r.pop("made", None)
                    if r["name"] in made:
                        r["made"] = made[r["name"]]
                        for x in made[r["name"]]:
                            if x not in piece_names:
                                problems.append(f"{aid}/{m['id']}/{part['id']}: '{r['name']}' made from unknown piece '{x}'")
                    elif r["name"] not in piece_names:
                        problems.append(f"{aid}/{m['id']}/{part['id']}: retail cut '{r['name']}' has no piece and no 'made' list")
        with open(path, "w") as f:
            json.dump(data, f, indent=1, ensure_ascii=False)
            f.write("\n")
    if problems:
        print("\n".join(problems))
        sys.exit(1)
    print("geometry written")


if __name__ == "__main__":
    main()
