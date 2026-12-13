# Butcher Board

An iOS app for learning meat cutting.

## Features

- **3D animals**: beef, pork, lamb, deer and chicken. Spin them 360°, zoom in, and tap any section to select it.
- **Cut names for Canada, the USA and the UK**: Canada and the US share primal lines with different names (hip vs round, loin vs short loin, side ribs vs spareribs). The UK uses different lines, so the 3D map changes when you switch.
- **Layers**:
  - X-ray shows internal muscles such as the tenderloin.
  - Bones shows the skeleton landmarks.
  - Fat cap adds the fat layer.
  - Explode pulls the cuts apart so you can see where they separate.
- **Breakdown mode**: a step-by-step cutting order for each animal and standard, animated on the model.
- **Cut it yourself**: do the breakdown with your finger. Tap **Cut it**, then drag along the yellow line on the model to make each cut; the piece comes off when the line is traced. Works on the whole animal (into primals) and inside a primal (into retail cuts), where you can also slice steaks and chops. Drag anywhere off the line to turn the model; **Show cut** swings back to the line and **Cut it for me** skips the dragging.
- **Yield info**: roughly how much of a typical carcass each primal is, in lb or kg, shown when you select a primal, on its detail page and in the animal's info sheet. Figures come from university extension cut-out guides (Penn State, Montana State, UW–Madison) and Ohio DNR for deer, listed in the app; deer per-cut and UK figures are estimates. Shares of the retail cuts inside a primal are estimated from the 3D model. Data: `Resources/Data/yields.json`, written by `tools/yields.py`.
- **Cut details**: for each cut, where it is, how it separates, its bones and landmarks, tenderness, cooking methods, retail cuts (with their regional names), cutter's tips, and the same area on the other animals.
- **My Media**: attach photos and videos (from your library or the camera) to any cut, optionally tagged to a retail cut, with notes. Everything stays on the phone. You can also see it in the Files app and save it to a single backup file.
- **Food safety**:
  - Health Canada cooking temperatures and BC danger-zone and cooling rules
  - Storage times, cross-contamination, cleaning, hygiene, grinding and knife/saw safety
  - Beef SRM rules
  - Wild game handling and BC chronic wasting disease (CWD) rules, with links to sources
- **Quiz**: tap-the-cut on the 3D model, and multiple-choice questions on retail cuts, methods, bones, regional names and safe temperatures.
- **Cut sheets**: plan how an animal gets cut and share the sheet as text.
- **Yield calculator**: live → hanging → take-home weight, plus cost per lb/kg.
- **Knives & tools guide**: includes a sharpening and honing guide.

## Building

Every push to `main` triggers GitHub Actions to build an **unsigned IPA**, which is attached to a new GitHub Release (and saved as a workflow artifact). Download `ButcherBoard.ipa` and sideload it.

To build locally on a Mac:

```sh
brew install xcodegen
xcodegen generate
open ButcherBoard.xcodeproj
```

## Content

All cut, safety and tool content lives in `ButcherBoard/Resources/Data/*.json`. Run `python3 tools/validate.py` after editing to check the data:

- references between parts, slots and breakdown steps resolve
- every point on each animal's body is covered by exactly one cut

Add `--preview /tmp/out` to render PNG previews of each model.

Models are stylized for learning. Cut lines are approximate.
