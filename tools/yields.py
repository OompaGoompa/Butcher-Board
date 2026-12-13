#!/usr/bin/env python3
"""Writes ButcherBoard/Resources/Data/yields.json: how much of a typical carcass each primal is.

usage: python3 tools/yields.py [repo root]

Figures come from university extension cut-out guides (sources below). "basis" says whether
a number is straight from the source, split by us from a combined figure, or a rough estimate.
"""
import json, sys
S = {
 "psu": {"title": "Penn State Extension: Understanding beef carcass yields and losses during processing", "url": "https://extension.psu.edu/understanding-beef-carcass-yields-and-losses-during-processing"},
 "msu": {"title": "Montana State University Extension: Beef carcass breakdown", "url": "https://animalrangeextension.montana.edu/beef/documents/CarcassBreakdown.pdf"},
 "uwhog": {"title": "University of Wisconsin–Madison Extension: How much meat should a hog yield?", "url": "https://livestock.extension.wisc.edu/articles/how-much-meat-should-a-hog-yield/"},
 "uwlamb": {"title": "University of Wisconsin–Madison Extension: How much meat should a lamb yield?", "url": "https://livestock.extension.wisc.edu/articles/how-much-meat-should-a-lamb-yield"},
 "uwbird": {"title": "University of Wisconsin–Madison Extension: Bird breakdown, exploring yields and cuts of poultry", "url": "https://livestock.extension.wisc.edu/articles/bird-breakdown-exploring-yields-and-cuts-of-poultry"},
 "veal": {"title": "Welsch & Thibodeaux, Meat Identification and Fabrication, 5.1: Introduction to veal identification and fabrication", "url": "https://workforce.libretexts.org/Bookshelves/Food_Production_Service_and_Culinary_Arts/Meat_Identification_and_Fabrication_(Welsch_and_Thibodeaux)/05%3A_Veal_Identification_and_Fabrication/5.01%3A_Introduction_to_Veal_Identification_and_Fabrication"},
 "okgoat": {"title": "Oklahoma State University Extension: A tool to help consumers evaluate the economics of purchasing a goat or sheep", "url": "https://extension.okstate.edu/fact-sheets/a-tool-to-help-consumers-evaluate-the-economics-of-purchasing-a-goat-or-sheep"},
 "ohio": {"title": "Ohio Division of Wildlife: Venison yield (115 white-tailed deer, 2017 gun season)", "url": "https://dam.assets.ohio.gov/image/upload/ohiodnr.gov/documents/wildlife/wild-ohio-harvest-community/Venison%20Yield.pdf"},
}
def P(pct, basis="source", note=None): 
    d = {"pct": pct, "basis": basis}
    if note: d["note"] = note
    return d
NOTE_UK = "Rough match to the Canada/US breakdown; UK cutting lines differ."
data = {
 "beef": {
  "base": "carcass", "weightLb": 630,
  "baseNote": "A 630 lb (286 kg) carcass, both sides, from a 1,000 lb steer at 63% dressing.",
  "sources": ["psu", "msu"],
  "maps": {
   "na": {
    "chuck": P(29), "rib": P(9),
    "loin": P(7, "split", "The loin, sirloin and tenderloin together are 16% of the carcass."),
    "sirloin": P(7, "split", "The loin, sirloin and tenderloin together are 16% of the carcass."),
    "tenderloin": P(2, "source", "Peeled tenderloin plus butt tender, about 2% of the carcass (Montana State)."),
    "hip": P(22, "source", "Includes the hind shank."),
    "hindshank": P(None, "source", "Counted in the hip's 22%."),
    "brisket": P(4), "plate": P(9), "flank": P(5),
    "foreshank": P(3),
    "head": P(None, "source", "Removed at slaughter, so not part of the carcass weight."),
    "oxtail": P(None, "source", "Removed at slaughter, so not part of the carcass weight."),
   },
   "uk": {
    "neck_clod": P(10, "estimate", NOTE_UK), "chuck_blade": P(12, "estimate", NOTE_UK), "thick_rib": P(7, "estimate", NOTE_UK),
    "brisket": P(5, "estimate", NOTE_UK), "fore_rib": P(9, "estimate", NOTE_UK), "flat_rib": P(9, "estimate", NOTE_UK),
    "sirloin": P(9, "estimate", NOTE_UK), "rump": P(6, "estimate", NOTE_UK), "fillet": P(2, "estimate", NOTE_UK),
    "thin_flank": P(5, "estimate", NOTE_UK), "topside_silverside": P(13, "estimate", NOTE_UK),
    "thick_flank": P(5, "estimate", NOTE_UK), "leg": P(2, "estimate", NOTE_UK), "shin": P(3, "estimate", NOTE_UK),
    "head": P(None, "source", "Removed at slaughter, so not part of the carcass weight."),
    "oxtail": P(None, "source", "Removed at slaughter, so not part of the carcass weight."),
   }
  }
 },
 "pork": {
  "base": "carcass", "weightLb": 169,
  "baseNote": "A 169 lb (77 kg) chilled carcass from a 250 lb hog.",
  "sources": ["uwhog"],
  "maps": {
   "na": {
    "shoulder_butt": P(10), "picnic": P(11, "source", "Includes the front hock."),
    "loin": P(24, "split", "The loin with its tenderloin is 25% of the carcass."),
    "tenderloin": P(1, "split", "The loin with its tenderloin is 25% of the carcass."),
    "spareribs": P(4, "split", "The side ribs and belly together are 21% of the carcass."),
    "belly": P(17, "split", "The side ribs and belly together are 21% of the carcass."),
    "ham": P(25, "source", "Includes the hind hock."),
    "hocks": P(None, "source", "Counted with the picnic and ham."),
    "trotters": P(None, "source", "Part of the last 8% with the head, jowl, tail and trim."),
    "head": P(None, "source", "Part of the last 8% with the feet, tail and trim."),
   },
   "uk": {
    "neck_end": P(10, "estimate", NOTE_UK), "hand_spring": P(11, "estimate", NOTE_UK), "loin": P(23, "estimate", NOTE_UK),
    "belly": P(21, "estimate", NOTE_UK), "chump": P(4, "estimate", NOTE_UK), "leg": P(22, "estimate", NOTE_UK),
    "tenderloin": P(1, "estimate", NOTE_UK),
    "hock": P(None, "source", "Counted with the hand and leg."),
    "trotters": P(None, "source", "Part of the last 8% with the head, tail and trim."),
    "head": P(None, "source", "Part of the last 8% with the feet, tail and trim."),
   }
  }
 },
 "lamb": {
  "base": "carcass", "weightLb": 68,
  "baseNote": "A 68 lb (31 kg) chilled carcass from a 130 lb lamb.",
  "sources": ["uwlamb"],
  "maps": {
   "na": {
    "leg": P(33, "source", "Includes the hind shank."),
    "shoulder": P(20, "split", "The shoulder and neck together are 23% of the carcass."),
    "neck": P(3, "split", "The shoulder and neck together are 23% of the carcass."),
    "rack": P(15), "loin": P(12, "source", "Includes the tenderloin."),
    "tenderloin": P(None, "source", "Counted in the loin's 12%."),
    "breast": P(7, "split", "The breast, flank and fore shank together are 12% of the carcass."),
    "flank": P(2, "split", "The breast, flank and fore shank together are 12% of the carcass."),
    "shank": P(3, "split", "The breast, flank and fore shank together are 12% of the carcass."),
   },
   "uk": {
    "neck": P(5, "estimate", NOTE_UK), "shoulder": P(20, "estimate", NOTE_UK), "best_end": P(13, "estimate", NOTE_UK),
    "loin": P(9, "estimate", NOTE_UK), "chump": P(5, "estimate", NOTE_UK), "leg": P(28, "estimate", NOTE_UK),
    "breast": P(9, "estimate", NOTE_UK), "shank": P(6, "estimate", NOTE_UK),
    "fillet": P(None, "source", "Counted in the loin."),
   }
  }
 },
 "deer": {
  "base": "boneless", "weightLb": 52,
  "baseNote": "About 52 lb (24 kg) of boneless venison, the average from a 108 lb field-dressed Ohio white-tailed deer (48.5% yield).",
  "sources": ["ohio"],
  "maps": {
   "na": {
    "hindquarter": P(40, "estimate"), "shoulder": P(20, "estimate"), "backstrap": P(12, "estimate"),
    "tenderloin": P(2, "estimate"), "neck": P(8, "estimate"), "ribs": P(5, "estimate"),
    "flank": P(4, "estimate"), "brisket": P(3, "estimate"), "shanks": P(6, "estimate"),
   },
   "uk": {
    "haunch": P(40, "estimate"), "shoulder": P(20, "estimate"), "saddle": P(10, "estimate"), "best_end": P(4, "estimate"),
    "fillet": P(2, "estimate"), "neck": P(8, "estimate"), "breast": P(10, "estimate"), "shin": P(6, "estimate"),
   }
  },
  "estimateNote": "No study we found splits deer yield by cut, so these shares are rough guides. The total comes from the Ohio data."
 },
 "chicken": {
  "base": "carcass", "weightLb": 5,
  "baseNote": "A 5 lb (2.3 kg) chilled broiler carcass, ready to cook.",
  "sources": ["uwbird"],
  "maps": {
   "all": {
    "breast": P(28, "split", "The breast quarter (breast, tender and half the back) is 40% of the carcass."),
    "tender": P(5, "split", "The breast quarter (breast, tender and half the back) is 40% of the carcass."),
    "back": P(15, "split", "Split between the breast quarter (40%) and the thigh with its back portion (32%)."),
    "thigh": P(24, "split", "The thigh with its back portion is 32% of the carcass."),
    "drumstick": P(16),
    "drumette": P(5, "split", "The whole wing is 12% of the carcass."),
    "flat": P(4, "split", "The whole wing is 12% of the carcass."),
    "wingtip": P(3, "split", "The whole wing is 12% of the carcass."),
    "neck": P(None, "source", "Packed with the giblets, not part of the ready-to-cook carcass."),
    "feet": P(None, "source", "Removed at slaughter, so not part of the carcass weight."),
   }
  }
 },
}

VEAL_SPLIT_FB = "The fore shank and breast together are about 16% of the carcass; the flank is counted with them here."
VEAL_SPLIT_LEG = "The leg, including the sirloin and hind shank, is about 42% of the carcass."
data["veal"] = {
 "base": "carcass", "weightLb": 150,
 "baseNote": "A 150 lb (68 kg) veal carcass. Veal carcasses run from about 60 to 245 lb.",
 "sources": ["veal"],
 "maps": {
  "na": {
   "chuck": P(21), "rib": P(9),
   "loin": P(8.5, "split", "The loin with its tenderloin is about 10% of the carcass."),
   "tenderloin": P(1.5, "split", "The loin with its tenderloin is about 10% of the carcass."),
   "sirloin": P(8, "split", VEAL_SPLIT_LEG), "hip": P(31, "split", VEAL_SPLIT_LEG), "hindshank": P(3, "split", VEAL_SPLIT_LEG),
   "brisket": P(6, "split", VEAL_SPLIT_FB), "plate": P(5, "split", VEAL_SPLIT_FB),
   "flank": P(2, "split", VEAL_SPLIT_FB), "foreshank": P(3, "split", VEAL_SPLIT_FB),
   "head": P(None, "source", "Removed at slaughter, so not part of the carcass weight."),
   "oxtail": P(None, "source", "Removed at slaughter, so not part of the carcass weight."),
  },
  "uk": {k: P(v["pct"], "estimate", NOTE_UK) if v["pct"] else v for k, v in data["beef"]["maps"]["uk"].items()},
 }
}
BISON_NOTE = "No study we found splits bison by primal; this is beef's split with more weight in the forequarter."
data["bison"] = {
 "base": "carcass", "weightLb": 550,
 "baseNote": "A 550 lb (250 kg) carcass from a bison of about 950 lb at 58% dressing (rough guide).",
 "sources": [],
 "estimateNote": BISON_NOTE,
 "maps": {
  "na": {
   "chuck": P(31, "estimate"), "rib": P(9, "estimate"), "loin": P(6, "estimate"), "sirloin": P(7, "estimate"),
   "tenderloin": P(2, "estimate"), "hip": P(20, "estimate", "Includes the hind shank."),
   "hindshank": P(None, "estimate", "Counted in the hip."),
   "brisket": P(5, "estimate"), "plate": P(9, "estimate"), "flank": P(4, "estimate"), "foreshank": P(3, "estimate"),
   "head": P(None, "source", "Removed at slaughter, so not part of the carcass weight."),
   "oxtail": P(None, "source", "Removed at slaughter, so not part of the carcass weight."),
  }
 }
}
GOAT_NOTE = "No study we found splits goat by cut; these follow the lamb split. Goat carcasses carry less outside fat."
data["goat"] = {
 "base": "carcass", "weightLb": 40,
 "baseNote": "A 40 lb (18 kg) carcass from an 85 lb goat at 47% dressing (Oklahoma State Extension gives 40 to 56%).",
 "sources": ["okgoat"],
 "estimateNote": GOAT_NOTE,
 "maps": {m: {k: (P(v["pct"], "estimate") if v["pct"] else P(None, "estimate", v.get("note"))) for k, v in data["lamb"]["maps"][m].items()}
          for m in ("na", "uk")},
}
data["turkey"] = {
 "base": "carcass", "weightLb": 12.7,
 "baseNote": "A 12.7 lb (5.8 kg) chilled carcass from a 16 lb turkey hen at 80.5% dressing (UW–Madison Extension).",
 "sources": ["uwbird"],
 "estimateNote": "The source gives the turkey dressing figure but no turkey parts split, so the shares are a rough guide.",
 "maps": {
  "all": {
   "breast": P(35, "estimate"), "tender": P(4, "estimate"), "thigh": P(16, "estimate"), "drumstick": P(13, "estimate"),
   "drumette": P(4, "estimate"), "flat": P(4, "estimate"), "wingtip": P(2, "estimate"), "back": P(22, "estimate"),
   "neck": P(None, "source", "Packed with the giblets, not part of the ready-to-cook carcass."),
   "feet": P(None, "source", "Removed at slaughter, so not part of the carcass weight."),
  }
 }
}
# check every part id exists
root = sys.argv[1]
for a, v in data.items():
    d = json.load(open(f"{root}/ButcherBoard/Resources/Data/{a}.json"))
    for m in d["maps"]:
        ids = {p["id"] for p in m["parts"]}
        got = set(v["maps"].get(m["id"], {}))
        assert ids == got, (a, m["id"], ids ^ got)
        tot = sum(x["pct"] or 0 for x in v["maps"][m["id"]].values())
        print(a, m["id"], tot)
out = {"sources": S, "animals": data}
json.dump(out, open(f"{root}/ButcherBoard/Resources/Data/yields.json", "w"), indent=1, ensure_ascii=False)
