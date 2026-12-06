#!/usr/bin/env python3
"""Draws the Last Track app icon: SVG for every pixel size, and the layered Liquid Glass document.

Standard library only. The mark is three upright bars with fully rounded ends, standing on one
baseline and rising left to right: two white, the last and tallest orange. It is the level bars of
the app's menu-bar glyph and of the panel's activity rows; the orange bar is the last track. They
stand on a ground that runs from indigo at the top to night at the bottom.

Usage: icon.py OUT_DIR [--document ICON_DIR] [SIZE ...]   (default sizes: 16 32 64 128 256 512 1024)

Writes, in OUT_DIR:
  icon-master.svg   the full-bleed 1024 master: ground and bars to the edges, no shape, no shadow
  icon-<size>.svg   the classic icon for one size: the ground in a rounded square on Apple's macOS
                    icon grid, with a soft shadow, transparent around it

With --document, also writes the Liquid Glass icon document that `actool` compiles (the folder
macOS 26 reads through Assets.car): ICON_DIR/icon.json, which holds the ground as the fill
gradient and one glass group, and ICON_DIR/Assets/bars-white.svg and bars-orange.svg, its two
layers on the 1024 canvas. All output is byte-for-byte the same on every run.

Sizes 128 and up are the master scaled into the grid's rounded square (824 of 1024, centred,
corner radius 185.4). 16, 32 and 64 px have their own drawings, `SMALL` below: the square fills
more of the canvas and every bar, gap and baseline falls on a whole pixel, so they stay crisp.
"""
import json
import sys
from pathlib import Path

# Colours, kept in step with docs/brand/README.md.
NIGHT = "#131A33"    # bottom of the ground
INDIGO = "#3B4A7A"   # top of the ground
WHITE = "#FFFFFF"    # the first two bars
ORANGE = "#FF9F0A"   # the last bar

# The master, in pixels of the 1024 canvas. Bars 134 wide (13 % of the canvas) with 67 between
# (half a bar); 307, 471 and 655 tall (30, 46 and 64 %), on a baseline at 840 so that the group
# is centred both ways. Ends are fully rounded: the radius is half the width.
CANVAS = 1024
BAR_WIDTH = 134
BAR_GAP = 67
BAR_HEIGHTS = (307, 471, 655)
BASELINE = 840
FIRST_BAR_X = (CANVAS - 3 * BAR_WIDTH - 2 * BAR_GAP) / 2   # 244

# Apple's macOS icon grid: the rounded square is 824 of 1024, centred, corner radius 185.4.
GRID_SQUARE = 824
GRID_RADIUS = 185.4

# Hand-placed sizes, in that size's own pixels: the square (offset, side, corner radius), the
# bar width, gap and end radius, the bar heights, the baseline. Bars are centred across the
# canvas. At 16 px a fully round end on a 2 px bar is a blurred row, so its ends are only eased.
SMALL = {
    16: dict(square=(1, 14, 3.2), width=2, gap=1, end=0.6, heights=(4, 6, 8), baseline=12),
    32: dict(square=(2, 28, 6.4), width=4, gap=2, end=2, heights=(8, 13, 18), baseline=25),
    64: dict(square=(4, 56, 12.6), width=8, gap=4, end=4, heights=(17, 26, 36), baseline=50),
}


def f(x):
    """Short number formatting that keeps files small and stable."""
    s = f"{x:.3f}".rstrip("0").rstrip(".")
    return "0" if s in ("-0", "") else s


def bar(x, top, width, bottom, fill, end=None):
    """One bar; `end` is the corner radius, half the width (a full round end) unless given."""
    radius = width / 2 if end is None else end
    return (f'<rect x="{f(x)}" y="{f(top)}" width="{f(width)}" height="{f(bottom - top)}" '
            f'rx="{f(radius)}" fill="{fill}"/>')


def master_bars(which):
    """The bars of the master in 1024 canvas pixels. which: 'white', 'orange' or 'all'."""
    out = []
    for i, h in enumerate(BAR_HEIGHTS):
        is_last = i == len(BAR_HEIGHTS) - 1
        if which == "white" and is_last or which == "orange" and not is_last:
            continue
        x = FIRST_BAR_X + i * (BAR_WIDTH + BAR_GAP)
        out.append(bar(x, BASELINE - h, BAR_WIDTH, BASELINE, ORANGE if is_last else WHITE))
    return "".join(out)


def ground_gradient(gid):
    return (f'<linearGradient id="{gid}" x1="0" y1="0" x2="0" y2="1">'
            f'<stop offset="0" stop-color="{INDIGO}"/><stop offset="1" stop-color="{NIGHT}"/>'
            '</linearGradient>')


def svg_doc(size, body):
    return (f'<svg xmlns="http://www.w3.org/2000/svg" width="{size}" height="{size}" '
            f'viewBox="0 0 {size} {size}">{body}</svg>\n')


def master_svg():
    body = (f'<defs>{ground_gradient("ground")}</defs>'
            f'<rect width="{CANVAS}" height="{CANVAS}" fill="url(#ground)"/>{master_bars("all")}')
    return svg_doc(CANVAS, body)


def layer_svg(which):
    return svg_doc(CANVAS, master_bars(which))


def layout(size):
    """Square (x, side, radius), bars [(x, top, width, bottom)] and their end radius, in pixels
    of `size`. An end radius of None means fully round."""
    if size in SMALL:
        s = SMALL[size]
        offset, side, radius = s["square"]
        w, gap = s["width"], s["gap"]
        x0 = (size - 3 * w - 2 * gap) / 2
        bars = [(x0 + i * (w + gap), s["baseline"] - h, w, s["baseline"]) for i, h in enumerate(s["heights"])]
        return (offset, side, radius), bars, s["end"]
    side = GRID_SQUARE * size / CANVAS
    offset = (size - side) / 2
    k = side / CANVAS
    bars = []
    for i, h in enumerate(BAR_HEIGHTS):
        x = FIRST_BAR_X + i * (BAR_WIDTH + BAR_GAP)
        bars.append((offset + x * k, offset + (BASELINE - h) * k, BAR_WIDTH * k, offset + BASELINE * k))
    return (offset, side, GRID_RADIUS * side / GRID_SQUARE), bars, None


def icon_svg(size):
    (offset, side, radius), bars, end = layout(size)
    # The grid's shadow: about 10 px down and 10 px soft at 1024, kept inside the margin. The
    # smallest sizes have no margin to spare: 32 and 64 get a hint of it, 16 none.
    shadow = {16: None, 32: (0.5, 0.6), 64: (1, 1.2)}.get(size, (10 * size / CANVAS, 10 * size / CANVAS))
    big = size >= 128
    defs = [ground_gradient("ground")]
    if shadow:
        defs.append(f'<filter id="drop" x="-10%" y="-10%" width="120%" height="125%">'
                    f'<feDropShadow dx="0" dy="{f(shadow[0])}" stdDeviation="{f(shadow[1])}" '
                    'flood-color="#000" flood-opacity=".3"/></filter>')
    if big:
        # A faint rim, brighter at the top, so that the dark ground keeps its edge on a dark
        # desktop; and a short soft shadow under the bars, the depth the glass version has.
        defs.append('<linearGradient id="rim" x1="0" y1="0" x2="0" y2="1">'
                    '<stop offset="0" stop-color="#fff" stop-opacity=".22"/>'
                    '<stop offset="1" stop-color="#fff" stop-opacity=".05"/></linearGradient>')
        defs.append(f'<filter id="lift" x="-50%" y="-20%" width="200%" height="140%">'
                    f'<feDropShadow dx="0" dy="{f(6 * size / CANVAS)}" stdDeviation="{f(8 * size / CANVAS)}" '
                    'flood-color="#000" flood-opacity=".28"/></filter>')
    square = f'x="{f(offset)}" y="{f(offset)}" width="{f(side)}" height="{f(side)}" rx="{f(radius)}"'
    filt = ' filter="url(#drop)"' if shadow else ""
    parts = [f'<defs>{"".join(defs)}</defs>', f'<rect {square} fill="url(#ground)"{filt}/>']
    if big:
        rim = max(1.0, size / 512)
        inset = rim / 2
        parts.append(f'<rect x="{f(offset + inset)}" y="{f(offset + inset)}" width="{f(side - rim)}" '
                     f'height="{f(side - rim)}" rx="{f(radius - inset)}" fill="none" stroke="url(#rim)" '
                     f'stroke-width="{f(rim)}"/>')
    marks = "".join(bar(x, top, w, bottom, ORANGE if i == 2 else WHITE, end)
                    for i, (x, top, w, bottom) in enumerate(bars))
    parts.append(f'<g filter="url(#lift)">{marks}</g>' if big else marks)
    return svg_doc(size, "".join(parts))


def srgb(hex_colour):
    r, g, b = (int(hex_colour[i:i + 2], 16) / 255 for i in (1, 3, 5))
    return f"srgb:{r:.5f},{g:.5f},{b:.5f},1.00000"


def icon_document():
    """icon.json of the Liquid Glass document. The first layer of a group is drawn on top."""
    return {
        "fill": {
            "linear-gradient": [srgb(INDIGO), srgb(NIGHT)],
            "orientation": {"start": {"x": 0.5, "y": 0}, "stop": {"x": 0.5, "y": 1}},
        },
        "groups": [
            {
                "name": "Bars",
                "layers": [
                    {"glass": True, "image-name": "bars-orange.svg", "name": "Orange bar"},
                    {"glass": True, "image-name": "bars-white.svg", "name": "White bars"},
                ],
                "lighting": "combined",
                "shadow": {"kind": "neutral", "opacity": 0.5},
                "specular": True,
                "translucency": {"enabled": True, "value": 0.2},
            }
        ],
        "supported-platforms": {"squares": ["macOS"]},
    }


def write(path, text):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(text, encoding="utf-8")


def main(argv):
    args = argv[1:]
    if not args:
        sys.exit(__doc__)
    out = Path(args.pop(0))
    document = None
    if args[:1] == ["--document"]:
        if len(args) < 2:
            sys.exit(__doc__)
        document = Path(args[1])
        args = args[2:]
    sizes = [int(a) for a in args] or [16, 32, 64, 128, 256, 512, 1024]
    write(out / "icon-master.svg", master_svg())
    for size in sizes:
        write(out / f"icon-{size}.svg", icon_svg(size))
    if document:
        text = json.dumps(icon_document(), indent=2, sort_keys=True, separators=(",", " : ")) + "\n"
        write(document / "icon.json", text)
        write(document / "Assets" / "bars-white.svg", layer_svg("white"))
        write(document / "Assets" / "bars-orange.svg", layer_svg("orange"))


if __name__ == "__main__":
    main(sys.argv)
