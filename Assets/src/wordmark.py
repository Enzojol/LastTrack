#!/usr/bin/env python3
"""Outlines the Last Track wordmark from Inter into SVG paths.

Needs fonttools and uharfbuzz (scripts/make-brand.sh installs both into build/brand-venv).
The variable Inter is pinned to semibold (weight 600) at its display optical size, HarfBuzz shapes
the text so the font's kerning applies, a slight negative tracking closes the letters up as a
wordmark wants, and fontTools draws each glyph.

Usage: wordmark.py OUT_DIR

Writes wordmark-ink.svg (dark ink, for light backgrounds) and wordmark-light.svg (light print,
for dark backgrounds). The viewBox is the tight box around the letters, 100 units tall for the
capital height, so the clear space the brand guide asks for (one cap height) is easy to compute.
"""
import io
import sys
from pathlib import Path

import uharfbuzz as hb
from fontTools.pens.boundsPen import BoundsPen
from fontTools.pens.svgPathPen import SVGPathPen
from fontTools.pens.transformPen import TransformPen
from fontTools.ttLib import TTFont
from fontTools.varLib import instancer

TEXT = "Last Track"
INK = "#1D1D1F"
LIGHT = "#F5F5F7"
WEIGHT = 600
OPTICAL_SIZE = 32
TRACKING = -0.012  # in em, added after every letter
HERE = Path(__file__).resolve().parent
FONT = HERE.parent / "fonts" / "Inter" / "Inter-Variable.ttf"


def pinned_font():
    """The variable font instanced at one weight and one optical size, as a font and as bytes."""
    tt = instancer.instantiateVariableFont(
        TTFont(str(FONT)), {"wght": WEIGHT, "opsz": OPTICAL_SIZE}, inplace=False
    )
    buffer = io.BytesIO()
    tt.save(buffer)
    return TTFont(io.BytesIO(buffer.getvalue())), buffer.getvalue()


def outline(text):
    tt, data = pinned_font()
    glyphs = tt.getGlyphSet()
    order = tt.getGlyphOrder()
    cap = tt["OS/2"].sCapHeight
    scale = 100.0 / cap

    hbfont = hb.Font(hb.Face(data))
    buf = hb.Buffer()
    buf.add_str(text)
    buf.guess_segment_properties()
    hb.shape(hbfont, buf, {"kern": True, "liga": True})

    # First pass: bounds of the whole run, in font units, y up.
    placed = []
    x = 0
    track = TRACKING * tt["head"].unitsPerEm
    for info, pos in zip(buf.glyph_infos, buf.glyph_positions):
        placed.append((order[info.codepoint], x + pos.x_offset, pos.y_offset))
        x += pos.x_advance + track
    minx = miny = float("inf")
    maxx = maxy = float("-inf")
    for name, ox, oy in placed:
        bp = BoundsPen(glyphs)
        glyphs[name].draw(TransformPen(bp, (1, 0, 0, 1, ox, oy)))
        if bp.bounds is None:
            continue
        a, b, c, d = bp.bounds
        minx, miny, maxx, maxy = min(minx, a), min(miny, b), max(maxx, c), max(maxy, d)

    # Second pass: path data in SVG space (y down), origin at the top left of the ink box.
    pen = SVGPathPen(glyphs, ntos=lambda v: f"{v:.2f}".rstrip("0").rstrip("."))
    for name, ox, oy in placed:
        t = TransformPen(pen, (scale, 0, 0, -scale, (ox - minx) * scale, (maxy - oy) * scale))
        glyphs[name].draw(t)
    width = (maxx - minx) * scale
    height = (maxy - miny) * scale
    return pen.getCommands(), width, height


def document(path_data, width, height, fill, label):
    w = f"{width:.2f}".rstrip("0").rstrip(".")
    h = f"{height:.2f}".rstrip("0").rstrip(".")
    return (
        f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 {w} {h}" width="{round(width / 2)}" height="{round(height / 2)}" '
        f'role="img" aria-label="{label}">\n'
        f"  <title>{label}</title>\n"
        f'  <path fill="{fill}" d="{path_data}"/>\n'
        "</svg>\n"
    )


def main(argv):
    if len(argv) != 2:
        sys.exit(__doc__)
    out = Path(argv[1])
    out.mkdir(parents=True, exist_ok=True)
    d, w, h = outline(TEXT)
    (out / "wordmark-ink.svg").write_text(document(d, w, h, INK, TEXT), encoding="utf-8")
    (out / "wordmark-light.svg").write_text(document(d, w, h, LIGHT, TEXT), encoding="utf-8")
    print(f"wordmark {w:.1f} x {h:.1f} units", file=sys.stderr)


if __name__ == "__main__":
    main(sys.argv)
