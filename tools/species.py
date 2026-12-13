#!/usr/bin/env python3
"""Animals built on another animal's cut map: veal and bison on beef, goat on lamb, turkey on chicken.

Each one gets its own body, head, coat and names, and keeps the base animal's primal lines, pieces
and anatomical cross-sections (copied into primalsections.json under the new animal, with the
piece names changed the same way). Run after primals.py (which rewrites primalsections.json and
calls this at the end) and before yields.py.

usage: python3 tools/species.py
"""
import copy, json, os, re
from bodies import prof, loft, ell, cloven

DATA = os.path.join(os.path.dirname(__file__), '..', 'ButcherBoard', 'Resources', 'Data')


def load(a):
    return json.load(open(os.path.join(DATA, a + '.json')))


def words(pairs):
    """Whole-word replacements, keeping a capital where the original had one."""
    def f(s):
        for a, b in pairs:
            s = re.sub(r'\b' + a + r'\b', b, s)
            s = re.sub(r'\b' + a.capitalize() + r'\b', b[0].upper() + b[1:], s)
        return s
    return f


def deep(obj, f):
    if isinstance(obj, str):
        return f(obj)
    if isinstance(obj, list):
        return [deep(x, f) for x in obj]
    if isinstance(obj, dict):
        return {k: (v if k in ('id', 'loft', 'model', 'form', 'kind', 'tex', 'group', 'standards', 'slots',
                               'remove', 'highlight', 'part') else deep(v, f)) for k, v in obj.items()}
    return obj


def scale_knots(knots, s, anchor, dy=0.0):
    ax, ay = anchor
    return [[round(ax + (k[0] - ax) * s, 3), round(ay + (k[1] - ay) * s + dy, 3), round(k[2] * s, 3),
             round(k[3] * s, 3), round(k[4] * s, 3)] for k in knots]


def scale_shape(sh, s, anchor, dy=0.0):
    sh = copy.deepcopy(sh)
    ax, ay = anchor
    if 'knots' in sh:
        sh['knots'] = scale_knots(sh['knots'], s, anchor, dy)
    if 'c' in sh:
        c = sh['c']
        sh['c'] = [round(ax + (c[0] - ax) * s, 3), round(ay + (c[1] - ay) * s + dy, 3), round(c[2] * s, 3)]
        sh['r'] = [round(v * s, 3) for v in sh['r']]
    return sh


# ---------------------------------------------------------------- bodies

def bison_body(base):
    profile = prof([
        (0.00, 1.42, 0.96, 0.17),
        (0.06, 1.56, 0.80, 0.23),
        (0.13, 1.71, 0.64, 0.30),     # the hump over the withers
        (0.20, 1.74, 0.55, 0.35),
        (0.30, 1.63, 0.52, 0.37),
        (0.45, 1.49, 0.53, 0.36),
        (0.60, 1.43, 0.58, 0.34),
        (0.72, 1.42, 0.66, 0.32),
        (0.82, 1.43, 0.74, 0.31),     # small, narrow hindquarters
        (0.90, 1.41, 0.80, 0.29),
        (0.96, 1.37, 0.86, 0.23),
        (1.00, 1.29, 1.02, 0.07),
    ])
    keep = [s for s in base['shapes'] if s['slot'] in ('foreleg_lower', 'hindleg_lower', 'hoof')]
    shapes = [
        # big head carried low, forelock and beard
        loft("head", [[0.95, 1.25, 0, 0.17, 0.19], [1.06, 1.25, 0, 0.16, 0.16], [1.14, 1.16, 0, 0.15, 0.15],
                      [1.22, 1.04, 0, 0.12, 0.13], [1.29, 0.94, 0, 0.1, 0.11], [1.34, 0.88, 0, 0.1, 0.09],
                      [1.365, 0.85, 0, 0.085, 0.06]]),
        loft("head", [[1.00, 1.08, 0, 0.13, 0.11], [1.12, 1.00, 0, 0.11, 0.09], [1.25, 0.88, 0, 0.07, 0.05],
                      [1.31, 0.84, 0, 0.05, 0.03]]),
        ell("head", [1.05, 1.37, 0], [0.12, 0.08, 0.15]),                          # woolly forelock
        ell("head", [1.0, 1.29, 0.19], [0.035, 0.022, 0.06], mirror=True),          # ears in the wool
        loft("horn", [[1.03, 1.33, 0.13, 0.034, 0.034], [1.04, 1.36, 0.21, 0.03, 0.03],
                      [1.06, 1.43, 0.245, 0.02, 0.02], [1.07, 1.5, 0.225, 0.006, 0.006]], mirror=True),
        ell("eye", [1.13, 1.19, 0.138], [0.024, 0.019, 0.015], mirror=True),
        ell("nose", [1.375, 0.86, 0], [0.022, 0.05, 0.075]),
        loft("dewlap", [[1.14, 0.96, 0, 0.06, 0.06], [1.12, 0.82, 0, 0.065, 0.05], [1.1, 0.68, 0, 0.035, 0.03]]),
        loft("dewlap", [[0.98, 1.02, 0, 0.09, 0.1], [0.88, 0.82, 0, 0.11, 0.12], [0.76, 0.66, 0, 0.09, 0.1],
                        [0.68, 0.58, 0, 0.05, 0.04]]),
        # long hair on the upper forelegs ("chaps")
        loft("foreleg_lower", [[0.58, 0.72, 0.17, 0.11, 0.13], [0.565, 0.55, 0.185, 0.1, 0.12],
                               [0.56, 0.44, 0.19, 0.08, 0.09]], mirror=True),
        *keep,
        loft("tail", [[-0.97, 1.3, 0, 0.045, 0.04], [-1.02, 1.24, 0, 0.035, 0.035], [-1.04, 1.06, 0, 0.025, 0.025],
                      [-1.045, 0.93, 0, 0.02, 0.02]]),
        ell("tail", [-1.045, 0.85, 0], [0.04, 0.08, 0.04]),
    ]
    return profile, shapes, copy.deepcopy(base['lofts'])


def veal_body(base):
    profile = prof([
        (0.00, 1.27, 0.93, 0.13),
        (0.06, 1.30, 0.86, 0.17),
        (0.12, 1.32, 0.78, 0.21),
        (0.20, 1.34, 0.72, 0.26),
        (0.30, 1.32, 0.70, 0.28),
        (0.45, 1.30, 0.70, 0.29),
        (0.60, 1.30, 0.71, 0.29),
        (0.72, 1.32, 0.75, 0.285),
        (0.82, 1.34, 0.80, 0.28),
        (0.90, 1.33, 0.84, 0.26),
        (0.96, 1.29, 0.88, 0.21),
        (1.00, 1.21, 1.00, 0.06),
    ])
    anchor = (0.95, 1.30)
    shapes = []
    for s in base['shapes']:
        slot = s['slot']
        if slot == 'horn':
            continue
        if slot in ('head', 'eye', 'nose'):
            if slot == 'head' and s['kind'] == 'ellipsoid':
                # a calf's ears are big and soft
                shapes.append(ell("head", [1.02, 1.25, 0.16], [0.05, 0.022, 0.11], mirror=True))
                continue
            shapes.append(scale_shape(s, 0.84, anchor, dy=-0.06))
        elif slot == 'dewlap':
            shapes.append(scale_shape(s, 0.6, (0.98, 1.03), dy=-0.04))
        elif slot == 'tail':
            shapes.append(scale_shape(s, 0.85, (-0.97, 1.34), dy=-0.12))
        else:
            shapes.append(copy.deepcopy(s))
    lofts = copy.deepcopy(base['lofts'])
    for k in ('foreleg', 'hindleg'):
        lofts[k]['knots'] = [[x, y, z, round(w * 0.84, 3), round(d * 0.84, 3)] for x, y, z, w, d in lofts[k]['knots']]
    lofts['tenderloin']['knots'] = [[x, round(y - 0.13, 3), round(z * 0.85, 3), round(w * 0.8, 3), round(d * 0.8, 3)]
                                    for x, y, z, w, d in lofts['tenderloin']['knots']]
    return profile, shapes, lofts


def goat_body(base):
    profile = prof([
        (0.00, 1.14, 0.88, 0.09),
        (0.10, 1.17, 0.74, 0.14),
        (0.22, 1.19, 0.60, 0.21),
        (0.45, 1.17, 0.58, 0.235),
        (0.70, 1.16, 0.60, 0.235),
        (0.88, 1.17, 0.63, 0.21),
        (0.96, 1.13, 0.70, 0.15),
        (1.00, 1.03, 0.82, 0.04),
    ])
    keep = [s for s in base['shapes'] if s['slot'] in ('foreleg_lower', 'hindleg_lower', 'hoof')]
    shapes = [
        loft("head", [[0.68, 1.1, 0, 0.075, 0.08], [0.78, 1.2, 0, 0.075, 0.085], [0.86, 1.17, 0, 0.065, 0.075],
                      [0.95, 1.08, 0, 0.048, 0.058], [1.02, 1.0, 0, 0.036, 0.042], [1.05, 0.97, 0, 0.028, 0.028]]),
        # long drooping ears
        loft("head", [[0.8, 1.19, 0.06, 0.026, 0.012], [0.82, 1.11, 0.12, 0.03, 0.01], [0.84, 1.03, 0.14, 0.006, 0.004]],
             mirror=True),
        loft("horn", [[0.82, 1.24, 0.035, 0.018, 0.018], [0.79, 1.31, 0.05, 0.015, 0.015], [0.73, 1.36, 0.07, 0.011, 0.011],
                      [0.67, 1.36, 0.085, 0.005, 0.005]], mirror=True),
        ell("eye", [0.9, 1.155, 0.058], [0.018, 0.015, 0.012], mirror=True),
        ell("nose", [1.055, 0.975, 0], [0.011, 0.022, 0.025]),
        loft("dewlap", [[1.0, 0.99, 0, 0.018, 0.018], [0.99, 0.92, 0, 0.016, 0.014], [0.97, 0.86, 0, 0.006, 0.006]]),
        *keep,
        loft("tail", [[-0.69, 1.05, 0, 0.025, 0.02], [-0.72, 1.12, 0, 0.02, 0.016], [-0.73, 1.17, 0, 0.008, 0.006]]),
    ]
    return profile, shapes, copy.deepcopy(base['lofts'])


def turkey_body(base):
    profile = [[0.0, 0.13, 0.15, 0.8], [0.1, 0.23, 0.3, 0.7], [0.25, 0.3, 0.36, 0.66], [0.5, 0.31, 0.35, 0.67],
               [0.75, 0.27, 0.3, 0.71], [0.92, 0.19, 0.2, 0.77], [1.0, 0.05, 0.07, 0.8]]
    shapes = [
        loft("neck", [[0.36, 0.88, 0, 0.1, 0.11], [0.45, 1.0, 0, 0.065, 0.07], [0.5, 1.12, 0, 0.048, 0.05],
                      [0.53, 1.2, 0, 0.042, 0.042]]),
        loft("head", [[0.51, 1.22, 0, 0.045, 0.05], [0.56, 1.245, 0, 0.045, 0.05], [0.61, 1.235, 0, 0.033, 0.035],
                      [0.635, 1.225, 0, 0.022, 0.022]]),
        loft("beak", [[0.625, 1.225, 0, 0.02, 0.02], [0.665, 1.21, 0, 0.01, 0.012], [0.685, 1.195, 0, 0.003, 0.003]]),
        ell("comb", [0.645, 1.2, 0], [0.012, 0.055, 0.012]),                  # snood over the beak
        ell("comb", [0.54, 1.15, 0], [0.032, 0.05, 0.022]),                   # wattle
        ell("comb", [0.5, 1.11, 0.03], [0.022, 0.028, 0.016], mirror=True),   # caruncles
        ell("eye", [0.585, 1.25, 0.036], [0.01, 0.01, 0.007], mirror=True),
        ell("eye", [0.45, 0.68, 0], [0.012, 0.09, 0.012]),                     # the "beard" of bristles on the chest
    ]
    for s in base['shapes']:
        if s['slot'].startswith('wing_'):
            w = copy.deepcopy(s)
            w['knots'] = [[x, round(y - 0.02, 3), round(z + 0.075, 3), round(a * 1.1, 3), round(b * 1.15, 3)]
                          for x, y, z, a, b in w['knots']]
            shapes.append(w)
        elif s['slot'] == 'foot':
            shapes.append(copy.deepcopy(s))
    # a strutting tom's tail fan
    import math
    for ang in (-64, -44, -22, 0, 22, 44, 64):
        r = math.radians(ang)
        L = 0.46 if abs(ang) < 50 else 0.4
        bx, by = -0.42, 0.88
        knots = []
        for f, hw in ((0.0, 0.045), (0.35, 0.06), (0.75, 0.07), (1.0, 0.035)):
            knots.append([bx - 0.05 * f, by + L * f * math.cos(r), L * f * math.sin(r), hw, 0.012])
        shapes.append(loft("tail", knots))
    shapes.append(loft("tail", [[-0.36, 0.84, 0, 0.1, 0.08], [-0.42, 0.88, 0, 0.08, 0.04], [-0.44, 0.92, 0, 0.05, 0.02]]))
    return profile, shapes, copy.deepcopy(base['lofts'])


# ---------------------------------------------------------------- names and notes

def edit_parts(d, map_id, edits):
    m = next(x for x in d['maps'] if x['id'] == map_id)
    for pid, e in edits.items():
        p = next(x for x in m['parts'] if x['id'] == pid)
        for k, v in e.items():
            if k == 'retail_drop':
                p['retail'] = [r for r in p['retail'] if r['name'] not in v]
            elif k == 'retail_add':
                p['retail'] += v
            elif k == 'retail_edit':
                for r in p['retail']:
                    if r['name'] in v:
                        r.update(v[r['name']])
            else:
                p[k] = v


def R(name, model, form, method, note="", aka=(), made=None):
    r = {"name": name, "aka": list(aka), "method": method, "note": note, "model": model, "form": form}
    if made:
        r["made"] = made
    return r


VEAL_RENAME = {
    "Stewing beef & ground chuck": "Stewing veal & ground veal",
    "Blade roast": "Shoulder blade chops",
    "Cross rib roast": "Shoulder clod roast",
    "Shoulder pot roast": "Boneless shoulder roast",
    "Chuck short ribs": "Veal short ribs",
    "Chuck flap (boneless short rib)": "Shoulder flap",
    "Rib eye steak": "Veal rib chop",
    "Rib cap": "Rib cap",
    "Lifter meat & rib trim": "Rib trim",
    "Strip loin steak": "Veal loin chop",
    "Wing steak": "Veal wing chop",
    "Loin tail (trim)": "Loin tail (trim)",
    "Top sirloin steak": "Sirloin steak",
    "Top sirloin cap": "Sirloin cap",
    "Inside round": "Top round (cutlets & scallopini)",
    "Outside round": "Bottom round",
    "Sirloin tip": "Knuckle",
    "Brisket point": "Breast point",
    "Brisket flat": "Breast flat",
    "Short ribs": "Breast riblets",
    "Plate ribs": "Rib tips",
    "Plate trim (ground beef)": "Breast trim (ground veal)",
    "Shank cross-cut": "Osso buco (fore shank)",
    "Hind shank cross-cut": "Osso buco (hind shank)",
    "Filet mignon": "Veal medallions",
    "Tenderloin butt": "Tenderloin head",
    "Lean ground beef": "Lean ground veal",
}

BISON_RENAME = {}

GOAT_RENAME = {}

TURKEY_RENAME = {
    "Chicken tenders": "Turkey tenderloins",
    "Drumsticks": "Turkey drumsticks",
    "Boneless skinless thigh": "Boneless thigh",
}


def species_fn(rename, words_fn):
    def f(s):
        return rename.get(s, words_fn(s))
    return f


def apply_names(d, f):
    """Rename pieces, retail cuts and the cuts they're made from the same way; reword the rest."""
    for m in d['maps']:
        for p in m['parts']:
            for pc in p.get('pieces') or []:
                for k in ('cut', 'label'):
                    if pc.get(k):
                        pc[k] = f(pc[k])
            for r in p['retail']:
                r['name'] = f(r['name'])
                if r.get('made'):
                    r['made'] = [f(x) for x in r['made']]


def veal(beef):
    d = copy.deepcopy(beef)
    wf = words([("beef", "veal"), ("steer", "calf"), ("cattle", "calves")])
    f = species_fn(VEAL_RENAME, wf)
    apply_names(d, f)
    d = deep(d, wf)
    d.update(id="veal", name="Veal", icon="🐮", base="beef", safeTempC=63,
             summary="Veal is young cattle, mostly dairy bull calves, so the carcass is small, pale and lean. It's broken like beef but often not split: shoulder, rack, loin, leg, breast and shanks. The leg gives cutlets and scallopini, the shanks give osso buco, and the sweetbreads, liver and bones are prized too.",
             yieldInfo={"start": "Live weight", "stages": [
                 {"label": "Hanging (carcass) weight", "pct": [55, 62], "note": "Hide, head, feet and offal removed. Milk-fed calves dress lower than heavier grain-fed veal."},
                 {"label": "Take-home meat", "pct": [65, 78], "note": "Share of hanging weight. Veal is lean, so there's little fat to trim, but a lot of the weight is bone."}]})
    edit_parts(d, 'na', {
        'chuck': {'names': {"CA": "Shoulder", "US": "Shoulder"},
                  'uses': "Shoulder roasts, chops and stewing veal. Mild and lean, so it braises well without much fat to trim.",
                  'tip': "Veal shoulder has the same seams as a beef chuck, just smaller: the clod, the blade and the chuck roll come apart by hand."},
        'rib': {'names': {"CA": "Rack (Rib)", "US": "Rib (Hotel Rack)"},
                'retail_edit': {"Prime rib roast": {"name": "Veal rack roast", "aka": ["Hotel rack"], "note": "The whole rib section, frenched for roasting."},
                                "Bone-in rib steak": {"name": "Frenched veal chop", "aka": ["Veal rib chop, bone-in"], "note": "A thick chop with the rib bone cleaned."}}},
        'loin': {'names': {"CA": "Loin", "US": "Loin"},
                 'retail_edit': {"T-bone steak": {"name": "Veal T-bone chop", "aka": []},
                                 "Porterhouse steak": {"name": "Veal porterhouse chop", "aka": []},
                                 "Strip loin roast": {"name": "Veal loin roast", "aka": ["Saddle of veal"]}}},
        'sirloin': {'names': {"CA": "Sirloin", "US": "Sirloin (part of Leg)"}},
        'hip': {'names': {"CA": "Leg", "US": "Leg"},
                'uses': "The leg is veal's most valuable primal: thin cutlets, scallopini and schnitzel from the top round, plus leg roasts.",
                'retail_edit': {"Marinating steak & jerky strips": {"name": "Scallopini & schnitzel", "aka": ["Escalopes", "Cutlets"], "method": "Pan-sear",
                                                                     "note": "Thin slices across the grain, pounded flat."}},
                'tip': "Seam the leg into its four big muscles, then slice against the grain and pound thin for cutlets."},
        'brisket': {'names': {"CA": "Breast", "US": "Breast"},
                    'retail_drop': ["Corned veal"],
                    'retail_edit': {"Whole brisket": {"name": "Stuffed veal breast", "aka": ["Breast of veal"], "method": "Braise",
                                                      "note": "Boned, filled and rolled, then braised."}}},
        'plate': {'names': {"CA": "Breast (Plate)", "US": "Breast (Riblets)"}},
        'foreshank': {'names': {"CA": "Fore Shank", "US": "Fore Shank"},
                      'uses': "Cross-cut into osso buco, braised until the marrow is soft.",
                      'retail_edit': {"Shank centre cut": {"name": "Osso buco centre cut"}}},
        'hindshank': {'names': {"CA": "Hind Shank", "US": "Hind Shank"},
                      'uses': "Meatier than the fore shank: the classic osso buco.",
                      'retail_edit': {"Shin meat": {"name": "Shank meat"}}},
                'head': {'names': {"CA": "Head (Cheek & Tongue)", "US": "Head (Cheek & Tongue)"}},
        'oxtail': {'names': {"CA": "Tail", "US": "Tail"}},
    })
    for p in next(m for m in d['maps'] if m['id'] == 'na')['parts']:
        if p['id'] == 'oxtail':
            for r in p['retail']:
                if r['name'] == 'Oxtail segments':
                    r['name'] = 'Veal tail segments'
    prof_, shapes, lofts = veal_body(beef)
    d['body']['profile'] = prof_
    d['shapes'] = shapes
    d['lofts'] = lofts
    d['tint'] = {"meat": [0.55, 0.6, 0.6, 0.42, 0.36, 0.33], "fat": [1.0, 1.0, 1.0, 0.02, 0.03, 0.04]}
    d['coatScale'] = 1.4
    return d


def bison(beef):
    d = copy.deepcopy(beef)
    wf = words([("beef", "bison"), ("steer", "bison"), ("cattle", "bison")])
    f = species_fn(BISON_RENAME, wf)
    apply_names(d, f)
    d = deep(d, wf)
    d.update(id="bison", name="Bison", icon="🦬", base="beef", safeTempC=63,
             summary="Bison are cut on the same lines as beef, but the animal carries much more of its weight up front under the hump, and the hindquarters are small. The meat is darker and much leaner, with little marbling or fat cover, so it cooks faster and dries out if cooked past medium.",
             yieldInfo={"start": "Live weight", "stages": [
                 {"label": "Hanging (carcass) weight", "pct": [55, 62], "note": "Bison carry a heavy hide and head. Grain-finished animals dress at the higher end."},
                 {"label": "Take-home meat", "pct": [60, 70], "note": "Share of hanging weight. Little fat to trim, so yield is good."}]})
    edit_parts(d, 'na', {
        'chuck': {'location': "Front shoulder, neck and the hump: from the neck back to the 5th rib. On a bison this is the biggest primal by far.",
                  'tip': "The hump meat sits on the tall spinous processes over the withers. Bone it out in one piece; it slow-roasts or braises beautifully."},
        'rib': {'tip': "Bison rib eyes are lean, so they are best grilled hot and fast, to rare or medium-rare."},
        'hip': {'tip': "Bison rounds are lean and small. Slice thin across the grain for jerky or roast to no more than medium."},
    })
    prof_, shapes, lofts = bison_body(beef)
    d['body']['profile'] = prof_
    d['shapes'] = shapes
    d['lofts'] = lofts
    d['tint'] = {"meat": [0.72, 0.62, 0.62, 0, 0, 0], "fat": [0.97, 0.93, 0.85, 0, 0, 0]}
    d['coats'] = {"head": "hide_bison_mane", "dewlap": "hide_bison_mane", "foreleg_lower": "hide_bison_mane"}
    d['colors'] = {"horn": "#2A2420", "nose": "#1E1916", "hoof": "#1E1916"}
    d['coatScale'] = 2.0
    # bison is rarely cut to UK lines: keep only the North American map
    d['maps'] = [m for m in d['maps'] if m['id'] == 'na']
    d['maps'][0]['standards'] = ["CA", "US", "UK"]
    return d


def goat(lamb):
    d = copy.deepcopy(lamb)
    wf = words([("lamb", "goat"), ("lambs", "goats"), ("fleece", "skin")])
    f = species_fn(GOAT_RENAME, wf)
    apply_names(d, f)
    d = deep(d, wf)
    d.update(id="goat", name="Goat", icon="🐐", base="lamb", safeTempC=63,
             summary="Goat is broken on the same lines as lamb: neck, shoulder, rack, loin, leg, breast and shanks. Goats lay down very little outside fat, so the carcass is lean and the meat dries out with dry heat. A lot of goat is sold bone-in, cut into cubes for curry and stew, and young kid goat is roasted whole.",
             yieldInfo={"start": "Live weight", "stages": [
                 {"label": "Hanging (carcass) weight", "pct": [40, 56], "note": "Dressing percentage (Oklahoma State Extension). Goats carry much of their fat inside, around the organs."},
                 {"label": "Take-home meat", "pct": [63, 68], "note": "Wholesale cuts as a share of hot carcass weight (Oklahoma State Extension). Grinding and boning change it."}]})
    edit_parts(d, 'na', {
        'shoulder': {'retail_add': [R("Curry cut (bone-in cubes)", "cubes_med", "pile", "Stew",
                                      "Sawn through the bone into 2–3 cm pieces for curry.", made=["Bone-in shoulder roast"])]},
        'leg': {'retail_add': [R("Curry goat (bone-in leg cubes)", "cubes_med", "pile", "Stew",
                                 "Leg sawn into bone-in cubes for curry goat.", made=["Bone-in leg of goat"])],
                'tip': "Goat legs are lean: roast to medium at most, or braise long and slow."},
        'rack': {'tip': "There's little fat on a goat rack, so leave what there is when frenching, and cook it pink."},
    })
    prof_, shapes, lofts = goat_body(lamb)
    d['body']['profile'] = prof_
    d['shapes'] = shapes
    d['lofts'] = lofts
    d['tint'] = {"meat": [0.85, 0.8, 0.8, 0, 0, 0]}
    d['coats'] = {"head": "hide_goat_head", "nose": "hide_goat_head", "dewlap": "hide_goat_head"}
    d['colors'] = {"horn": "#4A4038"}
    return d


def turkey(chicken):
    d = copy.deepcopy(chicken)
    wf = words([("chicken", "turkey"), ("chickens", "turkeys"), ("broiler", "turkey")])
    f = species_fn(TURKEY_RENAME, wf)
    apply_names(d, f)
    d = deep(d, wf)
    d.update(id="turkey", name="Turkey", icon="🦃", base="chicken", safeTempC=74, frame=1.3,
             summary="A turkey is broken down by joints like a chicken, but everything is bigger and the tendons in the drumsticks are tough enough to need pulling. The breast is the main prize: whole, boned into a roast, or sliced into cutlets. Thighs and drumsticks are dark meat for braising, and the back, neck and wings make rich stock.",
             yieldInfo={"start": "Live weight", "stages": [
                 {"label": "Dressed (ready-to-cook) weight", "pct": [78, 82], "note": "About 80.5% for young hens and toms (University of Wisconsin–Madison Extension)."},
                 {"label": "Meat off the bone (with skin)", "pct": [55, 65], "note": "Share of dressed weight. Rough guide."}]})
    edit_parts(d, 'all', {
        'breast': {'retail_drop': ["Supreme"],
                   'retail_add': [R("Boneless breast roast", "chk_breast_skin", "whole", "Roast",
                                    "Both breast halves boned, skin on, tied into a roast.", made=["Skin", "Boneless skinless breast"])]},
        'drumstick': {'tip': "Pull the tendons out of the drumstick (with pliers, after cutting around the knuckle) before cooking, or the meat stays stringy."},
        'feet': {'retail': [R("Turkey feet", "bones", "pile", "Slow cook", "Rarely sold; used for stock where they are.")]},
    })
    prof_, shapes, lofts = turkey_body(chicken)
    d['body']['profile'] = prof_
    d['shapes'] = shapes
    d['lofts'] = lofts
    d['tint'] = {"meat": [0.86, 0.78, 0.76, 0, 0, 0], "white": [0.97, 0.92, 0.9, 0, 0, 0]}
    d['coats'] = {"head": "hide_turkey_head", "neck": "hide_turkey_head"}
    d['colors'] = {"foot": "#C7A49A", "beak": "#D8C6A4", "comb": "#C2303A"}
    d['coatScale'] = 1.6
    return d


BUILD = {"veal": ("beef", veal), "bison": ("beef", bison), "goat": ("lamb", goat), "turkey": ("chicken", turkey)}


def piece_fn(new):
    base, _ = BUILD[new]
    if new == 'veal':
        return species_fn(VEAL_RENAME, words([("beef", "veal"), ("steer", "calf"), ("cattle", "calves")]))
    if new == 'bison':
        return species_fn(BISON_RENAME, words([("beef", "bison"), ("steer", "bison"), ("cattle", "bison")]))
    if new == 'goat':
        return species_fn(GOAT_RENAME, words([("lamb", "goat"), ("lambs", "goats"), ("fleece", "skin")]))
    return species_fn(TURKEY_RENAME, words([("chicken", "turkey"), ("chickens", "turkeys"), ("broiler", "turkey")]))


def write_sections(path=None):
    """Copy the base animals' cross-sections to the new animals, renaming pieces the same way."""
    path = path or os.path.join(DATA, 'primalsections.json')
    secs = json.load(open(path))
    secs = {k: v for k, v in secs.items() if k.split('/')[0] not in BUILD}
    out = dict(secs)
    for new, (base, _) in BUILD.items():
        f = piece_fn(new)
        maps = {m['id'] for m in load(new)['maps']} if os.path.exists(os.path.join(DATA, new + '.json')) else None
        for k, v in secs.items():
            a, m, rest = k.split('/', 2)
            if a != base or (maps is not None and m not in maps):
                continue
            c = copy.deepcopy(v)
            for l in c['layers']:
                l['piece'] = f(l['piece'])
            out[f"{new}/{m}/{rest}"] = c
    with open(path, 'w') as fh:
        json.dump(out, fh, separators=(',', ':'))
    print("sections:", sum(1 for k in out if k.split('/')[0] in BUILD), "copied")


def main():
    for new, (base, fn) in BUILD.items():
        d = fn(load(base))
        with open(os.path.join(DATA, new + '.json'), 'w') as fh:
            json.dump(d, fh, indent=1, ensure_ascii=False)
            fh.write('\n')
        print("wrote", new)
    write_sections()


if __name__ == '__main__':
    main()
