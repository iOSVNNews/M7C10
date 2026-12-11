import cairocffi as cairo, math, sys
S = 1024
def rgb(h, a=1.0): return ((h >> 16 & 255) / 255, (h >> 8 & 255) / 255, (h & 255) / 255, a)
def rrect(c, x, y, w, h, r):
    c.new_sub_path()
    c.arc(x + w - r, y + r, r, -math.pi / 2, 0); c.arc(x + w - r, y + h - r, r, 0, math.pi / 2)
    c.arc(x + r, y + h - r, r, math.pi / 2, math.pi); c.arc(x + r, y + r, r, math.pi, 3 * math.pi / 2)
    c.close_path()
def draw(path, variant):
    surf = cairo.ImageSurface(cairo.FORMAT_ARGB32, S, S); c = cairo.Context(surf)
    if variant == 'light':
        g = cairo.LinearGradient(0, 0, 0, S); g.add_color_stop_rgba(0, *rgb(0x161B22)); g.add_color_stop_rgba(1, *rgb(0x0D1117))
        c.set_source(g); c.paint()
    elif variant == 'tinted':
        c.set_source_rgba(0, 0, 0, 1); c.paint()
    fg = rgb(0xE6EDF3) if variant != 'tinted' else (1, 1, 1, 1)
    blue = rgb(0x2F81F7) if variant != 'tinted' else (0.62, 0.62, 0.62, 1)
    green = rgb(0x3FB950) if variant != 'tinted' else (0.85, 0.85, 0.85, 1)
    border = rgb(0x30363D) if variant != 'tinted' else (0.35, 0.35, 0.35, 1)
    # folder card
    x, y, w, h = 196, 268, 632, 488
    c.set_line_width(22)
    rrect(c, x, y + 46, w, h - 46, 56)
    c.set_source_rgba(*rgb(0x161B22) if variant != 'tinted' else (0.08, 0.08, 0.08, 1)); c.fill_preserve()
    c.set_source_rgba(*border); c.stroke()
    # folder tab
    rrect(c, x + 40, y - 10, 230, 96, 32); c.set_source_rgba(*blue); c.fill()
    # monogram
    c.select_font_face("Open Sans", cairo.FONT_SLANT_NORMAL, cairo.FONT_WEIGHT_BOLD)
    c.set_font_size(300)
    text = "M7"
    xb, yb, tw, th, xa, ya = c.text_extents(text)
    c.move_to(S / 2 - tw / 2 - xb, y + 46 + (h - 46) / 2 - th / 2 - yb + 6)
    c.set_source_rgba(*fg); c.show_text(text)
    # status dot
    c.arc(x + w - 70, y + h - 70, 30, 0, 2 * math.pi); c.set_source_rgba(*green); c.fill()
    surf.write_to_png(path)
out = sys.argv[1]
draw(out + '/AppIcon1024.png', 'light')
draw(out + '/AppIcon1024-dark.png', 'dark')
draw(out + '/AppIcon1024-tinted.png', 'tinted')
