#!/usr/bin/env python3
# M7C10 app icon in the iOSVN style: a folder with the iOSVN lightning bolt.
# Writes the three iOS 18+ variants into the folder given:
#   python3 tools/make_icon.py icons
# Needs cairocffi (pip install cairocffi).
import cairocffi as cairo, math, sys

S = 1024


def rgb(h, a=1.0):
    return ((h >> 16 & 255) / 255, (h >> 8 & 255) / 255, (h & 255) / 255, a)


def rrect(c, x, y, w, h, r):
    c.new_sub_path()
    c.arc(x + w - r, y + r, r, -math.pi / 2, 0)
    c.arc(x + w - r, y + h - r, r, 0, math.pi / 2)
    c.arc(x + r, y + h - r, r, math.pi / 2, math.pi)
    c.arc(x + r, y + r, r, math.pi, 3 * math.pi / 2)
    c.close_path()


def folder_path(c):
    # back panel with its tab, then the front panel drawn separately
    x, y, w, h = 168, 262, 688, 520
    c.new_path()
    rrect(c, x, y + 58, w, h - 58, 72)
    rrect(c, x, y, 300, 150, 52)


def front_path(c):
    x, y, w, h = 168, 372, 688, 410
    c.new_path()
    rrect(c, x, y, w, h, 72)


def bolt_path(c, cx=512, cy=590, k=1.0):
    pts = [(48, -232), (-150, 34), (-12, 34), (-58, 232), (150, -40), (12, -40)]
    c.new_path()
    for i, (px, py) in enumerate(pts):
        (c.move_to if i == 0 else c.line_to)(cx + px * k, cy + py * k)
    c.close_path()


def orange(c, x0=0, y0=0, x1=S, y1=S):
    g = cairo.LinearGradient(x0, y0, x1, y1)
    g.add_color_stop_rgba(0, *rgb(0xFFA31A))
    g.add_color_stop_rgba(1, *rgb(0xFF4D00))
    return g


def draw(path, variant):
    surf = cairo.ImageSurface(cairo.FORMAT_ARGB32, S, S)
    c = cairo.Context(surf)
    c.set_line_join(cairo.LINE_JOIN_ROUND)

    if variant == 'light':
        c.set_source(orange(c)); c.paint()
        glow = cairo.RadialGradient(260, 180, 0, 260, 180, 620)
        glow.add_color_stop_rgba(0, 1, 1, 1, 0.28); glow.add_color_stop_rgba(1, 1, 1, 1, 0)
        c.set_source(glow); c.paint()
        back, front, bolt = (1, 1, 1, 0.55), (1, 1, 1, 1), None
    elif variant == 'dark':
        g = cairo.LinearGradient(0, 0, 0, S)
        g.add_color_stop_rgba(0, *rgb(0x1C1C21)); g.add_color_stop_rgba(1, *rgb(0x0D0D10))
        c.set_source(g); c.paint()
        glow = cairo.RadialGradient(780, 160, 0, 780, 160, 640)
        glow.add_color_stop_rgba(0, *rgb(0xFF6A13, 0.32)); glow.add_color_stop_rgba(1, *rgb(0xFF6A13, 0))
        c.set_source(glow); c.paint()
        back, front, bolt = rgb(0xFF6A13, 0.45), None, rgb(0x121215)
    else:  # tinted: the system recolors the grays
        c.set_source_rgba(0, 0, 0, 1); c.paint()
        back, front, bolt = (0.55, 0.55, 0.55, 1), (1, 1, 1, 1), (0, 0, 0, 1)

    # back panel + tab
    folder_path(c); c.set_source_rgba(*back); c.fill()
    # front panel
    front_path(c)
    if front is None:
        c.set_source(orange(c, 168, 372, 856, 782))
    else:
        c.set_source_rgba(*front)
    c.fill()
    # bolt
    bolt_path(c)
    if bolt is None:
        c.set_source(orange(c, 360, 360, 660, 820))
    else:
        c.set_source_rgba(*bolt)
    c.fill()
    surf.write_to_png(path)


out = sys.argv[1] if len(sys.argv) > 1 else 'icons'
draw(out + '/AppIcon1024.png', 'light')
draw(out + '/AppIcon1024-dark.png', 'dark')
draw(out + '/AppIcon1024-tinted.png', 'tinted')
