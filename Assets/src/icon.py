#!/usr/bin/env python3
"""Draws the Last Track app icon as SVG, one file per pixel size.

Standard library only. The icon is the product in one object: a smoked window of lit level
dots over a slide switch whose pilot lamp is on, on a brushed aluminium plate.

Usage: icon.py OUT_DIR [SIZE ...]      (default sizes: 16 32 64 128 256 512 1024)

Every size is drawn on purpose rather than scaled down from the large drawing. There are three
levels of detail, chosen by `tier()`:

  full    256 px and up: dot grid, brushed lines, glass reflection, grip ridges on the knob.
  medium  64 and 128 px: the plate keeps its sheen and the knob its ridges. 128 px has fewer,
          larger dots (a dot grid under 4 px a dot turns to grey noise); 64 px draws the level
          bars as stacks of blocks, because dots that size touch and read as a lattice.
  small   16 and 32 px: the level bars are solid (32 px: split into blocks by thin dark rules),
          the plate fills more of the canvas, the knob has no ridges.

All coordinates below are "board units": the plate is a 216 x 216 square whose top left corner
is at (20, 16), the same numbers as the design board. `Frame` maps them to pixels.
"""
import sys
from pathlib import Path

# Palette, kept in step with docs/brand/README.md.
SMOKE = "#04100f"
VFD = "#5bf2d4"
VFD_HOT = "#a6fbe9"
VFD_CORE = "#d4fff6"
LAMP = "#b9fff0"

PLATE = (20, 16, 216, 216)        # x, y, width, height in board units
PLATE_RX = 50
WINDOW = (40, 40, 176, 114)       # smoked display window
INNER = (44, 52, 168, 96)         # area that holds the dot grid


def tier(size):
    if size >= 256:
        return "full"
    if size >= 64:
        return "medium"
    return "small"


# Share of the canvas the plate takes. macOS icons leave a margin for the shadow (824 of 1024);
# the smallest sizes give most of it back so that the plate keeps whole pixels to draw with.
PLATE_FRACTION = {16: 0.94, 32: 0.90, 64: 0.84}


def plate_fraction(size):
    return PLATE_FRACTION.get(size, 824 / 1024)


def f(x):
    """Short number formatting that keeps files small and stable."""
    s = f"{x:.3f}".rstrip("0").rstrip(".")
    return "0" if s in ("-0", "") else s


class Frame:
    def __init__(self, size):
        self.size = size
        self.k = plate_fraction(size) * size / PLATE[2]
        px, py, pw, ph = PLATE
        self.tx = size / 2 - (px + pw / 2) * self.k
        self.ty = size / 2 - (py + ph / 2) * self.k

    def px(self, units):
        return units * self.k


def defs(size, fr):
    t = tier(size)
    glow = {"full": 3.2, "medium": 2.8, "small": 2.4}[t]
    shadow = {"full": (4, 5), "medium": (3, 4), "small": (2, 2.5)}[t]
    out = [
        '<linearGradient id="plate" x1="0" y1="0" x2="0" y2="1">'
        '<stop offset="0" stop-color="#f3f4f6"/><stop offset=".45" stop-color="#cfd3d7"/>'
        '<stop offset="1" stop-color="#a9afb5"/></linearGradient>',
        '<linearGradient id="sheen" x1="0" y1="0" x2="1" y2="0">'
        '<stop offset="0" stop-color="#fff" stop-opacity="0"/>'
        '<stop offset=".35" stop-color="#fff" stop-opacity=".45"/>'
        '<stop offset=".6" stop-color="#fff" stop-opacity="0"/></linearGradient>',
        '<radialGradient id="glass" cx=".5" cy="0" r="1.1">'
        f'<stop offset="0" stop-color="#0f2b26"/><stop offset=".6" stop-color="#051312"/>'
        f'<stop offset="1" stop-color="#020808"/></radialGradient>',
        '<linearGradient id="knob" x1="0" y1="0" x2="0" y2="1">'
        '<stop offset="0" stop-color="#fafafa"/><stop offset=".55" stop-color="#bfc3c8"/>'
        '<stop offset="1" stop-color="#8e949a"/></linearGradient>',
        '<linearGradient id="slot" x1="0" y1="0" x2="0" y2="1">'
        '<stop offset="0" stop-color="#050607"/><stop offset="1" stop-color="#1b1d20"/></linearGradient>',
        f'<filter id="glow" filterUnits="userSpaceOnUse" x="0" y="0" width="256" height="256">'
        f'<feGaussianBlur in="SourceAlpha" stdDeviation="{glow}" result="a"/>'
        f'<feFlood flood-color="{VFD}"/><feComposite in2="a" operator="in" result="g"/>'
        '<feMerge><feMergeNode in="g"/><feMergeNode in="g"/><feMergeNode in="SourceGraphic"/></feMerge></filter>',
        f'<clipPath id="plate-clip"><rect x="{PLATE[0]}" y="{PLATE[1]}" width="{PLATE[2]}" height="{PLATE[3]}" rx="{PLATE_RX}"/></clipPath>',
        f'<filter id="drop" filterUnits="userSpaceOnUse" x="-20" y="-20" width="296" height="296">'
        f'<feDropShadow dx="0" dy="{shadow[0]}" stdDeviation="{shadow[1]}" flood-color="#000" flood-opacity=".5"/></filter>',
    ]
    return "<defs>" + "".join(out) + "</defs>"


def dot(cx, cy, r, fill, opacity=None):
    op = f' fill-opacity="{f(opacity)}"' if opacity is not None else ""
    return f'<circle cx="{f(cx)}" cy="{f(cy)}" r="{f(r)}" fill="{fill}"{op}/>'


def dot_grid(cols, rows, pitch, radius, bars, bar_cols, gap_cols, first_col):
    """Ghost dots over the whole inner area, lit dots in the level bars.

    bars is the list of bar heights in rows; bar i covers bar_cols columns starting at
    first_col + i * (bar_cols + gap_cols). Rows count from the bottom.
    """
    ix, iy, iw, ih = INNER
    x0 = ix + (iw - cols * pitch) / 2 + pitch / 2
    y0 = iy + (ih - rows * pitch) / 2 + pitch / 2
    lit = set()
    for i, h in enumerate(bars):
        for c in range(bar_cols):
            col = first_col + i * (bar_cols + gap_cols) + c
            for r in range(h):
                lit.add((col, rows - 1 - r))
    ghost, on = [], []
    for row in range(rows):
        for col in range(cols):
            cx, cy = x0 + col * pitch, y0 + row * pitch
            if (col, row) in lit:
                on.append(dot(cx, cy, radius, LAMP))
            else:
                ghost.append(dot(cx, cy, radius, VFD, 0.1))
    return "".join(ghost), "".join(on)


def bars_solid(heights, width, gap, x_start, bottom, unit, segment=None):
    """Level bars as rectangles. segment=(height, rule) cuts each bar into stacked blocks."""
    out = []
    for i, h in enumerate(heights):
        x = x_start + i * (width + gap)
        top = bottom - h * unit
        out.append(f'<rect x="{f(x)}" y="{f(top)}" width="{f(width)}" height="{f(h * unit)}" rx="{f(width * 0.12)}" fill="{LAMP}"/>')
    shapes = "".join(out)
    if segment:
        rule = segment
        cuts = []
        n = max(heights)
        for j in range(1, n):
            y = bottom - j * unit
            cuts.append(f'<rect x="{f(x_start - 1)}" y="{f(y - rule / 2)}" '
                        f'width="{f(len(heights) * width + (len(heights) - 1) * gap + 2)}" height="{f(rule)}" fill="#061513"/>')
        return shapes, "".join(cuts)
    return shapes, ""


def display(size):
    """The smoked window and what is lit in it. Returns SVG in board units."""
    t = tier(size)
    wx, wy, ww, wh = WINDOW
    ix, iy, iw, ih = INNER
    parts = []
    # Bezel shadow, window, hairline.
    sw = {"full": 2, "medium": 2.4, "small": 3}[t]
    rx = {"full": 16, "medium": 16, "small": 14}[t]
    if t != "small":
        parts.append(f'<rect x="{wx - 2}" y="{wy + 2}" width="{ww + 4}" height="{wh + 4}" rx="{rx + 2}" fill="#000" fill-opacity=".35"/>')
    parts.append(f'<rect x="{wx}" y="{wy}" width="{ww}" height="{wh}" rx="{rx}" fill="url(#glass)" stroke="#000" stroke-width="{sw}"/>')

    if t == "full":
        ghost, lit = dot_grid(21, 12, 8, 2.7, [3, 6, 9, 5, 8, 4], 2, 1, 2)
        parts.append(ghost)
        parts.append(f'<g filter="url(#glow)">{lit}</g>')
    elif size == 64:
        # Dots would touch at this size, so the bars are stacks of blocks: five bars, six rows.
        shapes, cuts = bars_solid([2, 4, 6, 3, 5], 22, 11, ix + (iw - (5 * 22 + 4 * 11)) / 2, iy + ih - 2, 15, segment=4.5)
        parts.append(f'<g filter="url(#glow)">{shapes}</g>{cuts}')
    elif t == "medium":
        # 14 x 8 dots, five bars of two dots with one dot between: 5 * 2 + 4 = 14.
        ghost, lit = dot_grid(14, 8, 12, 4.1, [3, 6, 8, 4, 6], 2, 1, 0)
        parts.append(ghost)
        parts.append(f'<g filter="url(#glow)">{lit}</g>')
    elif t == "small" and size >= 32:
        # Four solid bars, split into segments by dark rules, 4 rows of 24 units.
        shapes, cuts = bars_solid([2, 3, 4, 3], 28, 14, ix + (iw - (4 * 28 + 3 * 14)) / 2, iy + ih + 2, 24, segment=4)
        parts.append(f'<g filter="url(#glow)">{shapes}</g>{cuts}')
    else:
        # 16 px: four plain bars, no rules; the window is about 10 px wide.
        shapes, _ = bars_solid([2, 4, 5, 3], 30, 15, ix + (iw - (4 * 30 + 3 * 15)) / 2, iy + ih + 2, 19)
        parts.append(f'<g filter="url(#glow)">{shapes}</g>')

    if t == "full" or t == "medium":
        # Reflection across the top of the glass, and a hairline where the lower edge catches light.
        parts.append(f'<path d="M42 41h172a14 14 0 0 1 14 14v18c-60 -14 -140 -14 -186 -4v-14a14 14 0 0 1 0 -14z" fill="#fff" fill-opacity=".06"/>')
        parts.append(f'<path d="M{wx} {wy + wh - 16}a16 16 0 0 0 16 16H{wx + ww - 16}a16 16 0 0 0 16 -16" fill="none" '
                     f'stroke="#fff" stroke-opacity=".5" stroke-width="1" transform="translate(0 1.5)"/>')
    return "".join(parts)


def switch(size):
    """The slide switch, thrown to ON, with its pilot lamp lit."""
    t = tier(size)
    parts = []
    if t == "small":
        # Plain slot, plain knob, a bigger lamp so that it still reads as a lit point.
        parts.append('<rect x="58" y="176" width="138" height="30" rx="10" fill="#0b0c0d"/>')
        parts.append('<rect x="136" y="168" width="54" height="44" rx="9" fill="url(#knob)" stroke="#000" stroke-opacity=".7" stroke-width="3"/>')
        parts.append(f'<circle cx="44" cy="191" r="{9 if size >= 32 else 11}" fill="{LAMP}" filter="url(#glow)"/>')
        return "".join(parts)
    parts.append('<rect x="62" y="178" width="132" height="26" rx="8" fill="#0b0c0d" stroke="#000" stroke-width="2"/>')
    parts.append('<rect x="64" y="180" width="128" height="22" rx="7" fill="url(#slot)"/>')
    parts.append('<rect x="72" y="189" width="112" height="4" rx="2" fill="#000"/>')
    parts.append('<rect x="140" y="170" width="46" height="40" rx="7" fill="url(#knob)" stroke="#000" stroke-opacity=".7" stroke-width="1.5"/>')
    if t == "full":
        parts.append('<g stroke="#000" stroke-opacity=".4" stroke-width="2.4"><path d="M154 178v24M163 178v24M172 178v24"/></g>')
    else:
        parts.append('<g stroke="#000" stroke-opacity=".4" stroke-width="3.2"><path d="M155 178v24M165 178v24M175 178v24"/></g>')
    parts.append(f'<circle cx="48" cy="191" r="{5 if t == "full" else 6.2}" fill="{LAMP}" filter="url(#glow)"/>')
    return "".join(parts)


def plate(size):
    t = tier(size)
    x, y, w, h = PLATE
    rx = PLATE_RX if t != "small" else 46
    parts = [f'<g filter="url(#drop)"><rect x="{x}" y="{y}" width="{w}" height="{h}" rx="{rx}" fill="url(#plate)"/></g>']
    if t == "full":
        # Brushed lines and a broad sheen, drawn once and kept faint.
        lines = "".join(f"M24 {yy}H232" for yy in (24, 32, 40, 46, 52, 61, 70, 84, 99, 118, 140, 158, 175, 190, 205, 218))
        parts.append(f'<g clip-path="url(#plate-clip)" stroke="#000" stroke-opacity=".05"><path d="{lines}"/></g>')
    if t != "small":
        parts.append(f'<rect x="{x}" y="{y}" width="{w}" height="{h}" rx="{rx}" fill="url(#sheen)"/>')
    parts.append(f'<rect x="{x}" y="{y}" width="{w}" height="{h}" rx="{rx}" fill="none" stroke="#fff" stroke-opacity=".85" stroke-width="{1.5 if t != "small" else 2}"/>')
    return "".join(parts)


def svg(size):
    fr = Frame(size)
    body = plate(size) + display(size) + switch(size)
    return (
        f'<svg xmlns="http://www.w3.org/2000/svg" width="{size}" height="{size}" viewBox="0 0 {size} {size}">'
        f'{defs(size, fr)}'
        f'<g transform="translate({f(fr.tx)} {f(fr.ty)}) scale({f(fr.k)})">{body}</g></svg>\n'
    )


def main(argv):
    if len(argv) < 2:
        sys.exit(__doc__)
    out = Path(argv[1])
    out.mkdir(parents=True, exist_ok=True)
    sizes = [int(a) for a in argv[2:]] or [16, 32, 64, 128, 256, 512, 1024]
    for size in sizes:
        (out / f"icon-{size}.svg").write_text(svg(size), encoding="utf-8")


if __name__ == "__main__":
    main(sys.argv)
