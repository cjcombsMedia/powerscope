#!/usr/bin/env python3
"""Draws the CJ's PowerScope app icon for every platform from one set of shapes.

    python3 -I tools/make-icon.py

Writes:
  PowerScope/Resources/AppIcon.icon          Icon Composer document, shared by the Mac and iPhone targets.
                                             macOS 26+ shrinks a classic PNG icon set onto a grey system tile;
                                             an .icon document fills the tile.
  PowerScope/Support/BrandMarkGeometry.swift the same shapes as numbers, for the small in-app icon (Mac, iPhone).
  android/.../drawable/ic_launcher_*.xml     adaptive icon: background, foreground and themed (monochrome) layers.

The look matches CJ's other apps: a black gradient tile, white line art at a stroke of 34 on a 1024 canvas,
and exactly one accent in yellow #F7CA53. Here the mark is the charge ring in white outline (an open arc, the
app's gauge) with a yellow bolt in the middle. The bolt is the accent: it says the app is about power.

Preview the way the system draws it:
  "/Applications/Xcode.app/Contents/Applications/Icon Composer.app/Contents/Executables/ictool" \\
    PowerScope/Resources/AppIcon.icon --export-image --output-file out.png --platform macOS \\
    --rendition Default --width 1024 --height 1024 --scale 1
"""
import json
import math
import os

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
WHITE, YELLOW = "#FFFFFF", "#F7CA53"
CANVAS = 1024.0
STROKE = 34.0                 # on the 1024 canvas, as in CJ's other app icons
SPAN = 0.62                   # the mark spans about 60-63% of the tile, centred

# The charge ring: an open arc, clockwise from 12 o'clock, like the gauge on the card.
ARC_START = -90.0             # degrees, 0 = 3 o'clock, clockwise positive (y points down)
ARC_SWEEP = 280.0
RADIUS = (SPAN * CANVAS - STROKE) / 2          # centreline radius, so the outer edge spans SPAN
CENTER = (CANVAS / 2, CANVAS / 2)

# The bolt, in a unit box with y down (the same six points as the menu bar glyph's bolt).
BOLT_UNIT = [(0.64, 0.0), (0.05, 0.57), (0.45, 0.57), (0.34, 1.0), (0.95, 0.41), (0.55, 0.41)]
BOLT_W, BOLT_H = 232.0, 330.0
BOLT_SOFTEN = 12.0            # a same-colour round-join stroke that takes the needle points off the corners


def on_ring(deg):
    a = math.radians(deg)
    return (CENTER[0] + RADIUS * math.cos(a), CENTER[1] + RADIUS * math.sin(a))


arc_from, arc_to = on_ring(ARC_START), on_ring(ARC_START + ARC_SWEEP)
# Centre the bolt's ink (its bounding box) on the tile.
ux = [p[0] for p in BOLT_UNIT]
uy = [p[1] for p in BOLT_UNIT]
ox = CENTER[0] - (min(ux) + max(ux)) / 2 * BOLT_W
oy = CENTER[1] - (min(uy) + max(uy)) / 2 * BOLT_H
bolt = [(ox + x * BOLT_W, oy + y * BOLT_H) for x, y in BOLT_UNIT]


def f(v):
    return f"{v:.2f}".rstrip("0").rstrip(".")


def pt(p):
    return f"{f(p[0])},{f(p[1])}"


# MARK: Icon Composer document (Mac and iPhone)

SVG = '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1024 1024" width="1024" height="1024">\n{body}</svg>\n'
large = 1 if ARC_SWEEP > 180 else 0
ring_d = f"M{pt(arc_from)} A{f(RADIUS)},{f(RADIUS)} 0 {large} 1 {pt(arc_to)}"
bolt_d = "M" + " L".join(pt(p) for p in bolt) + " Z"
ring_svg = SVG.format(body=f'<path d="{ring_d}" fill="none" stroke="{WHITE}" stroke-width="{f(STROKE)}" '
                           f'stroke-linecap="round"/>\n')
bolt_svg = SVG.format(body=f'<path d="{bolt_d}" fill="{YELLOW}" stroke="{YELLOW}" stroke-width="{f(BOLT_SOFTEN)}" '
                           f'stroke-linejoin="round"/>\n')


def fill(top, bottom):
    return {
        "linear-gradient": [f"display-p3:{top:.5f},{top:.5f},{top:.5f},1.00000",
                            f"display-p3:{bottom:.5f},{bottom:.5f},{bottom:.5f},1.00000"],
        "orientation": {"start": {"x": 0.5, "y": 0}, "stop": {"x": 0.5, "y": 1}},
    }


TILE_LIGHT, TILE_DARK = (0.17, 0.02), (0.14, 0.01)
icon = {
    "color-space-for-untagged-svg-colors": "display-p3",
    "fill-specializations": [{"value": fill(*TILE_LIGHT)}, {"appearance": "dark", "value": fill(*TILE_DARK)}],
    "groups": [{
        "layers": [
            {"glass": True, "image-name": "ring.svg", "name": "Ring"},
            {"glass": True, "image-name": "bolt.svg", "name": "Bolt"},
        ],
        "lighting": "combined",
        "name": "Mark",
        "shadow": {"kind": "neutral", "opacity": 0.5},
        "translucency": {"enabled": False, "value": 0},
    }],
    "supported-platforms": {"squares": "shared"},
}

doc = os.path.join(ROOT, "PowerScope/Resources/AppIcon.icon")
os.makedirs(os.path.join(doc, "Assets"), exist_ok=True)
open(os.path.join(doc, "Assets/ring.svg"), "w").write(ring_svg)
open(os.path.join(doc, "Assets/bolt.svg"), "w").write(bolt_svg)
open(os.path.join(doc, "icon.json"), "w").write(json.dumps(icon, indent=2) + "\n")

# MARK: The same shapes for the small in-app icon (SwiftUI, Mac and iPhone)

swift = f"""// Written by tools/make-icon.py; edit that, not this.
import CoreGraphics

/// The app icon's shapes as fractions of the tile, so the small in-app icon is the same drawing.
enum BrandMarkGeometry {{
    static let stroke: CGFloat = {STROKE / CANVAS:.5f}
    static let ringRadius: CGFloat = {RADIUS / CANVAS:.5f}
    /// Degrees, 0 at 3 o'clock, clockwise on screen.
    static let arcStart: Double = {ARC_START}
    static let arcSweep: Double = {ARC_SWEEP}
    static let bolt: [CGPoint] = [{", ".join(f"CGPoint(x: {x / CANVAS:.5f}, y: {y / CANVAS:.5f})" for x, y in bolt)}]
    static let boltSoften: CGFloat = {BOLT_SOFTEN / CANVAS:.5f}
    /// Tile gradient, top to bottom, as grey levels: light appearance, then dark.
    static let tileLight: (top: Double, bottom: Double) = ({TILE_LIGHT[0]}, {TILE_LIGHT[1]})
    static let tileDark: (top: Double, bottom: Double) = ({TILE_DARK[0]}, {TILE_DARK[1]})
    /// #F7CA53
    static let accent: (r: Double, g: Double, b: Double) = ({0xF7 / 255:.5f}, {0xCA / 255:.5f}, {0x53 / 255:.5f})
}}
"""
open(os.path.join(ROOT, "PowerScope/Support/BrandMarkGeometry.swift"), "w").write(swift)

# MARK: Android adaptive icon
# The 108dp layer shows its centre 72dp; the 1024 canvas maps onto that 72dp, so the mark keeps the same size
# in the tile (62% of 72dp = 44.6dp) and sits well inside the 66dp safe zone.

K = 72 / CANVAS


def dp(p):
    return (18 + p[0] * K, 18 + p[1] * K)


def dpt(p):
    q = dp(p)
    return f"{q[0]:.2f},{q[1]:.2f}"


a_ring = f"M{dpt(arc_from)} A{RADIUS * K:.2f},{RADIUS * K:.2f} 0 {large} 1 {dpt(arc_to)}"
a_bolt = "M" + " L".join(dpt(p) for p in bolt) + " Z"

HEAD = ('<?xml version="1.0" encoding="utf-8"?>\n<!-- Written by tools/make-icon.py; edit that, not this. {note} -->\n'
        '<vector xmlns:android="http://schemas.android.com/apk/res/android"{aapt}\n'
        '    android:width="108dp" android:height="108dp"\n    android:viewportWidth="108" android:viewportHeight="108">\n')


def layer(note, body, aapt=""):
    return HEAD.format(note=note, aapt=aapt) + body + "</vector>\n"


def mark(bolt_color):
    return (f'    <path android:pathData="{a_ring}" android:fillColor="#00000000"\n'
            f'        android:strokeColor="#FFFFFFFF" android:strokeWidth="{STROKE * K:.2f}" android:strokeLineCap="round" />\n'
            f'    <path android:pathData="{a_bolt}" android:fillColor="{bolt_color}"\n'
            f'        android:strokeColor="{bolt_color}" android:strokeWidth="{BOLT_SOFTEN * K:.2f}" android:strokeLineJoin="round" />\n')


def grey(v):
    return f"#FF{round(v * 255):02X}{round(v * 255):02X}{round(v * 255):02X}"


background = (
    '    <path android:pathData="M0,0h108v108h-108z">\n'
    '        <aapt:attr name="android:fillColor">\n'
    '            <gradient android:type="linear" android:startX="54" android:startY="0" android:endX="54" android:endY="108">\n'
    f'                <item android:offset="0" android:color="{grey(TILE_LIGHT[0])}" />\n'
    f'                <item android:offset="1" android:color="{grey(TILE_LIGHT[1])}" />\n'
    '            </gradient>\n        </aapt:attr>\n    </path>\n')

res = os.path.join(ROOT, "android/app/src/main/res/drawable")
open(os.path.join(res, "ic_launcher_foreground.xml"), "w").write(
    layer("White charge ring in outline, yellow (#F7CA53) bolt.", mark("#FF" + YELLOW[1:])))
open(os.path.join(res, "ic_launcher_monochrome.xml"), "w").write(
    layer("Themed icon: the same mark in one color; Android tints it.", mark("#FFFFFFFF")))
open(os.path.join(res, "ic_launcher_background.xml"), "w").write(
    layer("Black tile, the same top-to-bottom gradient as CJ's other app icons.", background,
          aapt='\n    xmlns:aapt="http://schemas.android.com/aapt"'))

print("wrote", os.path.relpath(doc, ROOT), "BrandMarkGeometry.swift and the Android launcher layers")
print("ring", f(RADIUS), "from", pt(arc_from), "to", pt(arc_to), "| bolt", [pt(p) for p in bolt],
      "| span", f"{(2 * RADIUS + STROKE) / CANVAS:.0%}")
