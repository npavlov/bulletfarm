#!/usr/bin/env python3
"""Bullet Farm brand assets — the single source of truth for every pixel.

Run

    python3 brand/generate.py

to rewrite the SVG files next to this script. Edit this file, never the SVGs.

The mark is drawn procedurally: each bullet is described by where its tip is,
how long and how thick it is, and the script decides every pixel (outline,
three shading bands, trail). Icons and wordmark letters are character grids,
one character per pixel.
"""
import math
import os

HERE = os.path.dirname(os.path.abspath(__file__))

PALETTE = {
    "ink": "#16212b",        # night ground
    "panel": "#22313d",      # raised surface on ink
    "sand": "#ecdcae",       # text on ink
    "brass": "#dba23c",      # the brand colour: cartridge casing
    "brass_hi": "#f8dc8c",
    "brass_lo": "#96611a",
    "rust": "#c4532b",       # bullet tip, alerts
    "rust_hi": "#f0b48c",
    "rust_lo": "#7a2f17",
    "sprout": "#86c24f",     # success
    "soil": "#6b4a33",
    "soil_lo": "#46301f",
    "steel": "#7d93a1",      # muted text, borders, near end of a trail
    "steel_lo": "#465a68",   # far end of a trail
    "line": "#0b1116",       # pixel outline
}

ANGLE = math.radians(45)     # bullets fly down and to the right
AX = (math.cos(ANGLE), math.sin(ANGLE))      # along the bullet
PX = (-math.sin(ANGLE), math.cos(ANGLE))     # across it; negative = lit side

# tip x, tip y, length, half-thickness, trail length
MARK_BULLETS = [
    (28, 11, 10, 1.9, 7),
    (13, 26, 10, 1.9, 7),
    (27, 25, 14, 2.6, 10),   # the near one, drawn last
]
FAVICON_BULLETS = [(14, 14, 10, 2.1, 6)]


def shade(v, w, hi, mid, lo):
    """Three bands across the bullet with a highlight stripe near the lit edge."""
    t = v / w
    if -0.55 <= t < -0.05:
        return hi
    if t >= 0.35:
        return lo
    return mid


def draw_bullet(grid, size, tip_x, tip_y, length, w, trail):
    base = (tip_x - length * AX[0], tip_y - length * AX[1])
    shoulder = length * 0.56          # where the casing ends and the tip starts
    body = {}
    for y in range(size):
        for x in range(size):
            dx, dy = x + 0.5 - base[0], y + 0.5 - base[1]
            u = dx * AX[0] + dy * AX[1]
            v = dx * PX[0] + dy * PX[1]
            if 0 <= u < 1.6:                                   # rim
                if abs(v) <= w + 0.7:
                    body[(x, y)] = shade(v, w + 0.7, "brass_hi", "brass", "brass_lo")
            elif 1.6 <= u < shoulder:                          # casing
                if abs(v) <= w:
                    body[(x, y)] = shade(v, w, "brass_hi", "brass", "brass_lo")
            elif shoulder <= u <= length:                      # tip, rounded
                k = (u - shoulder) / (length - shoulder)
                half = (w - 0.35) * math.sqrt(max(0.0, 1 - k * k))
                if abs(v) <= half and half > 0.3:
                    body[(x, y)] = shade(v, w, "rust_hi", "rust", "rust_lo")
            elif -trail <= u < -1.2:                           # trail
                for lane, reach in ((-0.62, 1.0), (0.0, 0.7), (0.62, 0.85)):
                    if abs(v - lane * w) <= 0.5 and -u <= trail * reach:
                        far = -u / (trail * reach)
                        if far > 0.6 and int(-u) % 2 == 0:
                            continue                           # the trail breaks up
                        grid[y][x] = "steel" if far < 0.45 else "steel_lo"
    for (x, y) in body:
        for nx, ny in ((x + 1, y), (x - 1, y), (x, y + 1), (x, y - 1)):
            if (nx, ny) not in body and 0 <= nx < size and 0 <= ny < size:
                grid[ny][nx] = "line"
    for (x, y), colour in body.items():
        grid[y][x] = colour


def scene(size, bullets, ground_rows=0, far=()):
    grid = [[None] * size for _ in range(size)]
    for x, y in far:                     # small bullets in the distance
        for i in range(3):
            if x + i < size and y + i < size:
                grid[y + i][x + i] = "brass_lo" if i < 2 else "rust_lo"
    for bullet in bullets:
        draw_bullet(grid, size, *bullet)
    for row in range(size - ground_rows, size):
        for x in range(size):
            furrow = (x + 2 * row) % 6 == 0
            grid[row][x] = "soil_lo" if furrow or row == size - 1 else "soil"
    return grid


# Track icons, 8 x 8, single colour.
ICONS = {
    # Architect — the planning agent: a command crown.
    "architect": (
        "brass",
        ["........", "X..XX..X", "XX.XX.XX", "XXXXXXXX",
         "XXXXXXXX", ".XXXXXX.", "........", "........"],
    ),
    # Code Review — an eye. The legacy witness key keeps existing UI links stable.
    "witness": (
        "sand",
        ["........", "..XXXX..", ".X.XX.X.", "X..XX..X",
         ".X.XX.X.", "..XXXX..", "........", "........"],
    ),
    # Guzzoline — token spend: a fuel drop.
    "guzzoline": (
        "rust",
        ["...X....", "...XX...", "..XXXX..", ".XXXXXX.",
         ".XXXXXX.", ".XXXXXX.", "..XXXX..", "........"],
    ),
}

# Interface icons, 8 x 8, single colour. The control center draws every icon in
# the current text colour (currentColor), so the colour here is only for
# looking at the SVG on its own.
UI_ICONS = {
    "close": ["........", ".X....X.", "..X..X..", "...XX...",
              "...XX...", "..X..X..", ".X....X.", "........"],
    "check": ["........", ".......X", "......XX", "X....XX.",
              "XX..XX..", ".XXXX...", "..XX....", "........"],
    "chevron-down": ["........", "........", "X......X", "XX....XX",
                     ".XX..XX.", "..XXXX..", "...XX...", "........"],
    "sort-up": ["........", "...XX...", "..XXXX..", ".XXXXXX.",
                "XXXXXXXX", "........", "........", "........"],
    "sort-down": ["........", "........", "........", "XXXXXXXX",
                  ".XXXXXX.", "..XXXX..", "...XX...", "........"],
    "copy": ["XXXXX...", "X...X...", "X..XXXXX", "X..X...X",
             "XXXX...X", "...X...X", "...XXXXX", "........"],
    "more": ["........", "........", "........", "XX.XX.XX",
             "XX.XX.XX", "........", "........", "........"],
    "alert": ["...XX...", "...XX...", "...XX...", "...XX...",
              "...XX...", "........", "...XX...", "........"],
    "plus": ["...XX...", "...XX...", "...XX...", "XXXXXXXX",
             "XXXXXXXX", "...XX...", "...XX...", "...XX..."],
}

# 5 x 7 bitmap letters — only the ones the wordmark needs.
FONT = {
    "B": ["XXXX.", "X...X", "X...X", "XXXX.", "X...X", "X...X", "XXXX."],
    "U": ["X...X", "X...X", "X...X", "X...X", "X...X", "X...X", ".XXX."],
    "L": ["X....", "X....", "X....", "X....", "X....", "X....", "XXXXX"],
    "E": ["XXXXX", "X....", "X....", "XXXX.", "X....", "X....", "XXXXX"],
    "T": ["XXXXX", "..X..", "..X..", "..X..", "..X..", "..X..", "..X.."],
    "F": ["XXXXX", "X....", "X....", "XXXX.", "X....", "X....", "X...."],
    "A": [".XXX.", "X...X", "X...X", "XXXXX", "X...X", "X...X", "X...X"],
    "R": ["XXXX.", "X...X", "X...X", "XXXX.", "X.X..", "X..X.", "X...X"],
    "M": ["X...X", "XX.XX", "X.X.X", "X.X.X", "X...X", "X...X", "X...X"],
}


def cell_rects(grid, ox=0, oy=0, scale=1):
    """A grid of colour names (or None) -> <rect>s, merging horizontal runs."""
    out = []
    for y, row in enumerate(grid):
        x = 0
        while x < len(row):
            colour = row[x]
            if colour is None:
                x += 1
                continue
            run = 1
            while x + run < len(row) and row[x + run] == colour:
                run += 1
            out.append(
                '<rect x="%d" y="%d" width="%d" height="%d" fill="%s"/>'
                % (ox + x * scale, oy + y * scale, run * scale, scale, PALETTE[colour])
            )
            x += run
    return out


def chars(rows, colour):
    return [[colour if ch == "X" else None for ch in row] for row in rows]


def text_rects(text, colour, ox, oy, scale):
    out = []
    for i, letter in enumerate(text):
        out += cell_rects(chars(FONT[letter], colour), ox + i * 6 * scale, oy, scale)
    return out


def svg(width, height, rects, title, background=None):
    body = []
    if background:
        body.append('<rect width="%d" height="%d" fill="%s"/>' % (width, height, PALETTE[background]))
    body += rects
    return (
        '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 %d %d" '
        'shape-rendering="crispEdges" role="img" aria-label="%s">'
        "<title>%s</title>%s</svg>\n" % (width, height, title, title, "".join(body))
    )


def mark_grid():
    return scene(32, MARK_BULLETS, ground_rows=3, far=((3, 4), (27, 15), (6, 12)))


def lockup(text_colour):
    rects = cell_rects(mark_grid())
    rects += text_rects("BULLET", text_colour, 38, 2, 2)
    rects += text_rects("FARM", "brass", 38, 18, 2)
    return svg(108, 32, rects, "Bullet Farm")


def build():
    files = {
        "mark.svg": svg(32, 32, cell_rects(mark_grid()), "Bullet Farm"),
        # Small sizes get one bullet: three do not survive 16 px.
        "favicon.svg": svg(16, 16, cell_rects(scene(16, FAVICON_BULLETS)), "Bullet Farm", "ink"),
        "lockup-on-dark.svg": lockup("sand"),
        "lockup-on-light.svg": lockup("ink"),
    }
    labels = {"architect": "Architect", "witness": "Code Review", "guzzoline": "Guzzoline"}
    for name, (colour, grid) in ICONS.items():
        files["icon-%s.svg" % name] = svg(8, 8, cell_rects(chars(grid, colour)), labels[name])
    for name, grid in UI_ICONS.items():
        title = name.replace("-", " ").capitalize()
        files["icon-%s.svg" % name] = svg(8, 8, cell_rects(chars(grid, "sand")), title)
    return files


def preview(grid):
    """Print a grid as text, for a quick look in the terminal."""
    keys = {None: ".", "line": "#", "brass": "B", "brass_hi": "H", "brass_lo": "b",
            "rust": "R", "rust_hi": "r", "rust_lo": "q", "steel": "T", "steel_lo": "t",
            "soil": "S", "soil_lo": "s"}
    return "\n".join("".join(keys[c] for c in row) for row in grid)


if __name__ == "__main__":
    for name, content in build().items():
        with open(os.path.join(HERE, name), "w") as fh:
            fh.write(content)
        print("wrote", name)
