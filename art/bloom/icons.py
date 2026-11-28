#!/usr/bin/env python3
"""Large, clear item icons for the interface (backpack, recipes, costs, shop): 24x24 px.

The world keeps the small 12 px drops; these bloom_icon_* sets are picked by PixelIcon
whenever a bloom_item_* icon is shown in the UI. Each icon is drawn for its silhouette first:
two things must never look alike at a glance (pearl vs cotton, ice vs glass, iron vs silver).
Run: python3 art/bloom/icons.py  (writes into Bloom.spriteatlas)."""
import math
import os
import sys

sys.path.insert(0, os.path.dirname(__file__))
import sprites as S  # noqa: E402
from sprites import Canvas, C  # noqa: E402

C.update(
    wood0="#5c3420", wood1="#8a5230", wood2="#b8743e", wood3="#e0a868", ring="#f2c98c",
    st0="#4e5670", st1="#7c86a0", st2="#a8b2c8", st3="#dce3ee",
    rust="#e07a3a", rust_l="#ffb070",
    cr0="#2a5ad0", cr1="#4aa8ff", cr2="#9ee4ff",
    br0="#8e3a2a", br1="#c85a3c", br2="#ee8a5e", mortar="#e8d6c0",
    ag0="#6e7488", ag1="#a4aabb", ag2="#d4d9e4", ag3="#ffffff",
    au0="#b8761e", au1="#f0b030", au2="#ffd85a", au3="#fff4b0",
    jamr="#d42a48", jamr_l="#ff6a7e",
    leaf0="#2f7a3a", leaf1="#4cae4a", leaf2="#8ad860",
    crust0="#a8602a", crust1="#d8904a", crust2="#f4c27a",
    silk0="#9a7ad8", silk1="#c8b0f4", silk2="#f0e6ff",
    bronze0="#5e6a3a", bronze1="#8a9a52", bronze2="#c0cc7a",
)


def new():
    return Canvas(24, 24)


def shadow(cv, cx=12, y=21, rx=8):
    """No ground shadow: on the dark panels it read as a pedestal. Kept as a no-op hook."""
    return


def line(cv, x0, y0, x1, y1, c, a=255):
    n = int(max(abs(x1 - x0), abs(y1 - y0))) + 1
    for i in range(n + 1):
        t = i / max(1, n)
        cv.put(x0 + (x1 - x0) * t, y0 + (y1 - y0) * t, c, a)


def poly(cv, pts, c, a=255):
    """Filled polygon (even-odd scanline)."""
    ys = [p[1] for p in pts]
    for y in range(int(min(ys)), int(max(ys)) + 1):
        yc = y + 0.5
        xs = []
        for i in range(len(pts)):
            (x0, y0), (x1, y1) = pts[i], pts[(i + 1) % len(pts)]
            if (y0 <= yc < y1) or (y1 <= yc < y0):
                xs.append(x0 + (yc - y0) * (x1 - x0) / (y1 - y0))
        xs.sort()
        for k in range(0, len(xs) - 1, 2):
            for x in range(int(round(xs[k])), int(round(xs[k + 1]))):
                cv.put(x, y, c, a)


def mirror(cv):
    """Copy the left half onto the right: perfectly symmetric about the centre line (x 11.5)."""
    px = cv.px
    for y in range(cv.h):
        for x in range(cv.w // 2):
            px[cv.w - 1 - x, y] = px[x, y]


def done(cv, name):
    cv.outline('ink')
    S.sprite('bloom_icon_' + name, cv)


# ---------------------------------------------------------------- raw goods

def wood():
    cv = new(); shadow(cv)
    for (y, x0, x1) in ((13, 3, 17), (7, 6, 20)):        # two logs, the top one set back
        cv.rect(x0, y, x1, y + 5, 'wood1'); cv.rect(x0, y, x1, y + 1, 'wood2'); cv.rect(x0, y + 5, x1, y + 5, 'wood0')
        for gx in range(x0 + 2, x1 - 2, 4):
            cv.put(gx, y + 3, 'wood0'); cv.put(gx + 1, y + 3, 'wood0')
        cv.disc(x1 + 1, y + 2.6, 2.6, 3.2, 'wood3'); cv.disc(x1 + 1, y + 2.6, 1.6, 2.1, 'ring'); cv.put(x1 + 1, y + 2, 'wood2')
    cv.put(9, 6, 'leaf1'); cv.put(10, 5, 'leaf2'); cv.put(10, 6, 'leaf1')   # a twig with a leaf
    done(cv, 'wood')


def stone():
    cv = new(); shadow(cv)
    poly(cv, [(4, 18), (5, 10), (9, 6), (15, 5), (19, 9), (20, 17), (16, 20), (8, 20)], 'st1')
    poly(cv, [(6, 11), (9, 7), (14, 6), (12, 11)], 'st2')
    poly(cv, [(14, 6), (18, 9), (16, 12), (12, 11)], 'st3')
    poly(cv, [(4, 18), (8, 20), (16, 20), (20, 17), (19, 15), (6, 16)], 'st0')
    line(cv, 12, 11, 10, 16, 'st0'); line(cv, 12, 11, 17, 14, 'st0')
    done(cv, 'stone')


def berry():
    cv = new(); shadow(cv)
    for (x, y, r) in ((8, 14, 4.2), (15, 14, 4.2), (11.5, 9, 4)):
        cv.disc(x, y, r, r, 'berry_d'); cv.disc(x - 0.5, y - 0.5, r - 0.8, r - 0.8, 'berry')
        cv.put(x - 1.6, y - 1.8, 'white'); cv.put(x - 1, y - 2.4, 'berry_l')
    cv.disc(15, 5, 3, 1.6, 'leaf1'); cv.put(14, 4, 'leaf2'); line(cv, 12, 7, 15, 5, 'leaf0')
    done(cv, 'berry')


def cotton():
    cv = new()
    # three fluffy puffs bursting from a brown star of sepals, short stem; left half mirrored
    cv.rect(11, 18, 11, 21, 'wood1')
    for (x, y, r) in ((6.5, 10, 4.2), (11.5, 7, 4.8)):
        cv.disc(x, y, r, r * 0.92, 'cotton_d'); cv.disc(x - 0.3, y - 0.6, r - 0.9, r * 0.92 - 0.9, 'cotton')
    cv.disc(11.5, 12, 4.4, 3.6, 'cotton_d'); cv.disc(11.5, 11.4, 3.6, 2.9, 'cotton')
    # sepals on top of the puffs' lower edge, so they show
    poly(cv, [(3, 14), (11.5, 19), (11.5, 15)], 'wood1'); poly(cv, [(6, 16), (11.5, 19), (11.5, 16.5)], 'wood2')
    mirror(cv)
    cv.put(9, 4, 'white'); cv.put(10, 4, 'white'); cv.put(5, 8, 'white')
    done(cv, 'cotton')


def flower():
    cv = new(); shadow(cv, rx=5)
    line(cv, 12, 20, 12, 12, 'leaf0'); cv.disc(15, 16, 2.6, 1.3, 'leaf1'); cv.put(16, 15, 'leaf2')
    for k in range(5):
        a = -math.pi / 2 + k * 2 * math.pi / 5
        cv.disc(12 + math.cos(a) * 3.6, 9 + math.sin(a) * 3.4, 2.7, 2.7, 'cream_d')
        cv.disc(12 + math.cos(a) * 3.6 - 0.4, 9 + math.sin(a) * 3.4 - 0.4, 2, 2, 'cream')
    cv.disc(12, 9, 2, 2, 'gold'); cv.put(11, 8, 'gold_l')
    done(cv, 'flower')


def ore(name, nug, nug_l):
    cv = new(); shadow(cv)
    poly(cv, [(4, 18), (5, 11), (10, 6), (16, 6), (20, 11), (20, 17), (15, 20), (8, 20)], 'st1')
    poly(cv, [(5, 12), (10, 7), (14, 7), (10, 12)], 'st2')
    poly(cv, [(4, 18), (8, 20), (15, 20), (20, 17), (20, 15), (5, 16)], 'st0')
    for (x, y) in ((9, 11), (15, 10), (12, 15), (17, 15), (7, 15)):
        poly(cv, [(x - 1.5, y), (x, y - 1.8), (x + 1.8, y - 0.4), (x + 1, y + 1.5), (x - 1, y + 1.4)], nug)
        cv.put(x, y - 1, nug_l)
    done(cv, name)


def crystal():
    cv = new(); shadow(cv)
    for (x, top, w, h) in ((8, 8, 3, 11), (16, 9, 3, 10), (12, 3, 4, 16)):
        poly(cv, [(x - w, top + 3), (x, top), (x + w, top + 3), (x + w, top + h), (x - w, top + h)], 'cr1')
        poly(cv, [(x, top), (x + w, top + 3), (x + w, top + h), (x, top + h)], 'cr0')
        line(cv, x - w + 1, top + 4, x - w + 1, top + h - 2, 'cr2')
    cv.put(11, 5, 'white'); cv.put(7, 10, 'white')
    done(cv, 'crystal')


def sand():
    cv = new(); shadow(cv, rx=9)
    cv.disc(12, 16, 9, 5, 'sand_d'); cv.disc(11.5, 15, 8, 4.4, 'sand'); cv.disc(10, 13, 4.6, 2.4, 'sand_l')
    for (x, y) in ((7, 16), (14, 13), (16, 17), (11, 18), (18, 15)):
        cv.put(x, y, 'sand_d')
    cv.put(9, 12, 'white')
    # a little scoop stuck in the pile
    line(cv, 15, 11, 19, 5, 'wood1'); cv.disc(14.5, 12, 1.8, 1.4, 'st2')
    done(cv, 'sand')


def fish(name='fish', smoked=False):
    cv = new(); shadow(cv)
    body, light, dark = ('wood2', 'crust2', 'wood0') if smoked else ('fish', 'fish_l', 'fish_d')
    cv.disc(11, 13, 7, 4.4, dark); cv.disc(11, 12.4, 6.4, 3.6, body); cv.disc(10, 11, 4.4, 1.6, light)
    poly(cv, [(17, 13), (22, 8), (21, 13), (22, 18)], dark)
    poly(cv, [(18, 13), (21, 10), (20.5, 13), (21, 16)], body)
    cv.disc(7, 11.5, 1.3, 1.3, 'white'); cv.put(7, 12, 'ink')
    line(cv, 12, 9, 15, 9, dark)
    if smoked:
        line(cv, 2, 13, 21, 13, 't0')                          # on a stick
        for k, (x, y) in enumerate(((8, 6), (11, 4), (14, 6))):
            cv.disc(x, y, 1.6, 1.3, 'st2', 200); cv.put(x, y - 1, 'st3', 200)
    else:
        line(cv, 11, 15, 14, 15, light)
    done(cv, name)


def mushroom():
    cv = new(); shadow(cv, rx=6)
    cv.rect(10, 11, 14, 20, 'stem_d'); cv.rect(10, 11, 13, 20, 'stem')
    cv.disc(12, 10, 8.4, 5.6, 'berry_d'); cv.disc(12, 9.4, 7.8, 5, 'mush')
    cv.rect(4, 10, 20, 11, 'berry_d')
    for (x, y, r) in ((8, 7, 1.4), (14, 6, 1.6), (17, 9, 1.1), (11, 9, 1)):
        cv.disc(x, y, r, r, 'white')
    cv.put(7, 6, 'mush_l')
    done(cv, 'mushroom')


def jar(name, fill, fill_l, lid, lid_d, label=None):
    cv = new(); shadow(cv, rx=7)
    cv.rect(6, 8, 17, 20, 'glass_d'); cv.rect(7, 9, 16, 19, fill); cv.rect(7, 9, 9, 18, fill_l)
    cv.rect(5, 5, 18, 8, lid_d); cv.rect(5, 5, 18, 6, lid)
    cv.put(8, 10, 'white'); cv.put(8, 11, 'white')
    if label:
        cv.rect(10, 12, 16, 16, label); cv.rect(10, 12, 16, 12, 'white')
    done(cv, name)


def honey():
    cv = new()
    # a round honey pot with a wooden lid and a dipper standing straight up
    cv.disc(11.5, 14.5, 8, 6.4, 'honey_d'); cv.disc(11.5, 14, 7.2, 5.6, 'honey')
    cv.rect(5, 7, 11, 9, 'wood1'); cv.rect(5, 7, 11, 7, 'wood2')
    poly(cv, [(4, 9), (11.5, 9), (11.5, 12), (6, 12)], 'honey_d')      # honey running over the rim
    poly(cv, [(5, 9), (11.5, 9), (11.5, 11), (7, 11)], 'honey')
    mirror(cv)
    cv.disc(8, 14, 2.4, 2.6, 'honey_l'); cv.put(7, 13, 'white'); cv.put(7, 14, 'white')
    cv.rect(11, 1, 12, 7, 'wood2'); cv.rect(10, 2, 13, 3, 'wood1')
    done(cv, 'honey')


def elixir():
    cv = new(); shadow(cv, rx=6)
    cv.disc(12, 14, 7, 6.6, 'glass_d'); cv.disc(12, 14.4, 6, 5.6, 'potion'); cv.disc(12, 12, 6, 2.6, 'glass')
    cv.disc(12, 15, 6, 5, 'potion'); cv.disc(10, 13, 2.4, 2.4, 'potion_l')
    cv.rect(10, 3, 14, 8, 'glass_d'); cv.rect(11, 3, 13, 8, 'glass'); cv.rect(10, 2, 14, 4, 'wood2')
    for (x, y) in ((14, 16), (9, 17)):
        cv.put(x, y, 'white')
    done(cv, 'elixir')


def obsidian():
    cv = new(); shadow(cv)
    poly(cv, [(6, 19), (5, 12), (10, 3), (14, 6), (19, 11), (18, 19)], 'obs')
    poly(cv, [(10, 3), (14, 6), (12, 13), (7, 12)], 'obs_l')
    poly(cv, [(12, 13), (19, 11), (18, 19), (11, 19)], 'obs_d')
    line(cv, 9, 6, 8, 10, 'silk2'); cv.put(15, 9, 'lava'); cv.put(16, 10, 'lava')
    done(cv, 'obsidian')


def stardust():
    cv = new(); shadow(cv, rx=6)
    # a little glass vial full of starlight, with stars spilling out
    cv.rect(8, 9, 15, 20, 'glass_d'); cv.rect(9, 10, 14, 19, 'night'); cv.rect(9, 14, 14, 19, 'star_d')
    cv.rect(9, 14, 14, 14, 'star'); cv.rect(10, 6, 13, 9, 'glass'); cv.rect(10, 5, 13, 6, 'wood2')
    for (x, y) in ((10, 11), (13, 12), (11, 16), (13, 18)):
        cv.put(x, y, 'white')

    def star(x, y, r):
        for k in range(4):
            a = k * math.pi / 2
            line(cv, x, y, x + math.cos(a) * r, y + math.sin(a) * r, 'star')
        cv.put(x, y, 'white')
    star(19, 6, 2.5); star(4, 9, 2); star(18, 14, 1.5)
    done(cv, 'stardust')


def ice():
    cv = new(); shadow(cv)
    poly(cv, [(4, 9), (12, 5), (20, 9), (20, 17), (12, 21), (4, 17)], 'ice_d')
    poly(cv, [(4, 9), (12, 5), (20, 9), (12, 13)], 'ice_l')
    poly(cv, [(4, 9), (12, 13), (12, 21), (4, 17)], 'ice')
    line(cv, 7, 12, 9, 16, 'white'); line(cv, 15, 14, 17, 12, 'sky')
    cv.put(11, 7, 'sky'); cv.put(13, 8, 'sky')
    done(cv, 'ice')


def glass():
    cv = new(); shadow(cv, rx=6)
    # a clear bottle: clearly a made thing, not a lump of ice
    cv.rect(8, 9, 16, 20, 'glass_d'); cv.rect(9, 10, 15, 19, 'glass')
    cv.rect(10, 4, 14, 9, 'glass_d'); cv.rect(11, 5, 13, 9, 'glass'); cv.rect(10, 3, 14, 4, 'glass_d')
    line(cv, 10, 11, 10, 18, 'white'); cv.put(12, 6, 'white')
    cv.rect(9, 17, 15, 19, 'glass_d', 120)
    done(cv, 'glass')


# ---------------------------------------------------------------- made things

def brick():
    cv = new(); shadow(cv)
    for (x0, y0, x1) in ((3, 13, 13), (11, 13, 21), (7, 7, 17)):
        cv.rect(x0, y0, x1, y0 + 5, 'br1'); cv.rect(x0, y0, x1, y0, 'br2'); cv.rect(x0, y0 + 5, x1, y0 + 5, 'br0')
        cv.put(x0 + 2, y0 + 2, 'br0'); cv.put(x1 - 3, y0 + 3, 'br0')
    cv.rect(3, 19, 21, 19, 'br0')
    done(cv, 'brick')


def bar(name, c0, c1, c2, c3):
    cv = new()
    # a classic ingot seen from the front: narrow bright top, wide front, symmetric
    poly(cv, [(6, 7), (12, 7), (12, 11), (3, 11)], c2)
    cv.rect(3, 11, 11, 17, c1)
    cv.rect(3, 17, 11, 18, c0)
    line(cv, 4, 11, 6, 8, c3)
    mirror(cv)
    line(cv, 7, 8, 16, 8, c3)
    cv.rect(9, 13, 14, 15, c0); cv.rect(10, 13, 13, 14, c2)          # the stamp, centred
    cv.rect(4, 12, 4, 16, c2)
    done(cv, name)


def plank():
    cv = new(); shadow(cv)
    for y in (13, 7):
        cv.rect(3, y, 21, y + 4, 'wood2'); cv.rect(3, y, 21, y, 'wood3'); cv.rect(3, y + 4, 21, y + 4, 'wood1')
        for gx in (6, 12, 17):
            line(cv, gx, y + 2, gx + 3, y + 2, 'wood1')
        cv.put(20, y + 2, 'wood0')
    done(cv, 'plank')


def rope():
    cv = new(); shadow(cv)
    for r in (8, 5.6, 3.2):
        for k in range(48):
            a = k * 2 * math.pi / 48
            x, y = 12 + math.cos(a) * r, 13 + math.sin(a) * r * 0.75
            cv.put(x, y, 'wood2'); cv.put(x, y + 1, 'wood1')
            if k % 6 == 0:
                cv.put(x, y, 'crust2')
    line(cv, 19, 14, 22, 20, 'wood2'); cv.put(22, 21, 'crust2')
    done(cv, 'rope')


def cloth(name='cloth', c0='cloth_d', c1='cloth', c2='white'):
    cv = new()
    # three folded layers of fabric, stitched along the edge
    for k, y in enumerate((14, 10, 6)):
        dx = (0, 1, 2)[k]
        cv.rect(3 + dx, y, 20 - dx, y + 4, c1); cv.rect(3 + dx, y + 4, 20 - dx, y + 5, c0)
        cv.disc(3.5 + dx, y + 2.5, 1.6, 2.6, c0)
        for x in range(6 + dx, 19 - dx, 3):
            cv.put(x, y + 2, c2)
    line(cv, 6, 6, 17, 6, c2)
    done(cv, name)


def cloud_silk():
    cloth('cloud_silk', 'silk0', 'silk1', 'silk2')
    px = S.SPRITES['bloom_icon_cloud_silk'].load()
    for (x, y) in ((7, 11), (12, 15), (15, 7)):
        px[x, y] = (255, 246, 176, 255)


def lantern():
    cv = new(); shadow(cv, rx=6)
    cv.rect(11, 1, 13, 3, 'ag1'); cv.rect(7, 4, 17, 6, 'au0'); cv.rect(7, 4, 17, 4, 'au1')
    cv.rect(8, 7, 16, 17, 'au0'); cv.rect(9, 7, 15, 17, 'star')
    cv.disc(12, 13, 2.6, 3.2, 'fire1'); cv.disc(12, 13, 1.4, 2, 'fire2'); cv.put(12, 11, 'white')
    cv.rect(7, 18, 17, 20, 'au0'); cv.rect(7, 18, 17, 18, 'au1')
    cv.rect(12, 7, 12, 17, 'au0')
    done(cv, 'lantern')


def pie(name='pie', fishy=False):
    cv = new(); shadow(cv, rx=9)
    cv.disc(12, 15, 9.4, 4.6, 'crust0'); cv.disc(12, 14, 8.6, 4, 'crust1')
    cv.disc(12, 13.4, 7, 3, 'jamr' if not fishy else 'crust2')
    for x in (7, 11, 15):
        line(cv, x, 11, x + 2, 16, 'crust2')
    for x in (9, 13):
        line(cv, x, 16, x + 3, 11, 'crust2')
    cv.rect(3, 15, 21, 15, 'crust0')
    if fishy:   # a fish tail pokes out of the crust
        poly(cv, [(15, 10), (20, 5), (19, 10), (21, 13)], 'fish_d'); poly(cv, [(16, 10), (19, 7), (18.5, 10)], 'fish')
    else:
        cv.put(9, 12, 'jamr_l'); cv.put(14, 13, 'jamr_l')
    done(cv, name)


def ring():
    cv = new(); shadow(cv, rx=6)
    for k in range(60):
        a = k * 2 * math.pi / 60
        for r in (5.2, 6.2):
            cv.put(12 + math.cos(a) * r, 14 + math.sin(a) * r * 0.85, 'au1' if math.sin(a) < 0.3 else 'au0')
    for k in range(20):
        a = -math.pi * 0.9 + k * 0.06
        cv.put(12 + math.cos(a) * 5.7, 14 + math.sin(a) * 4.8, 'au3')
    poly(cv, [(9, 8), (12, 3), (15, 8), (12, 10)], 'cr1'); poly(cv, [(12, 3), (15, 8), (12, 10)], 'cr0'); cv.put(11, 6, 'white')
    done(cv, 'ring')


def crown():
    cv = new()
    # three points, a band with three gems; drawn on the left and mirrored
    poly(cv, [(3, 18), (3, 7), (7.5, 12), (12, 4), (12, 18)], 'au1')
    poly(cv, [(3, 8), (3, 14), (5, 12)], 'au2')
    cv.rect(3, 15, 11, 18, 'au0'); cv.rect(3, 15, 11, 15, 'au2')
    cv.disc(3, 6.5, 1.3, 1.3, 'au3'); cv.rect(6, 16, 7, 17, 'berry'); cv.put(6, 16, 'berry_l')
    mirror(cv)
    cv.disc(11.5, 3.5, 1.5, 1.5, 'au3')
    cv.rect(10, 15, 13, 18, 'au0'); cv.rect(10, 15, 13, 15, 'au2'); cv.rect(11, 16, 12, 17, 'cr1'); cv.put(11, 16, 'cr2')
    line(cv, 6, 11, 10, 7, 'au3')
    done(cv, 'crown')


def coral():
    cv = new(); shadow(cv, rx=6)
    def branch(x0, y0, x1, y1):
        line(cv, x0, y0, x1, y1, 'coral'); line(cv, x0 + 1, y0, x1 + 1, y1, 'coral_d')
    branch(12, 20, 12, 5); branch(12, 14, 7, 8); branch(7, 8, 6, 4); branch(12, 12, 17, 6); branch(17, 6, 19, 3)
    branch(12, 17, 17, 13); branch(7, 11, 4, 9)
    for (x, y) in ((12, 5), (6, 4), (19, 3), (17, 13), (4, 9)):
        cv.disc(x, y, 1.3, 1.3, 'coral_l')
    cv.rect(8, 20, 16, 21, 'sand_d')
    done(cv, 'coral')


def pearl():
    cv = new(); shadow(cv)
    # an open shell with a big shining pearl: never a cotton ball
    cv.disc(12, 16, 9, 4.6, 'shell_d'); cv.disc(12, 15.4, 8.2, 3.8, 'shell')
    for x in (6, 9, 12, 15, 18):
        line(cv, 12, 19, x, 13, 'shell_d')
    poly(cv, [(4, 12), (12, 3), (20, 12), (16, 10), (12, 9), (8, 10)], 'shell')
    for x in (7, 10, 14, 17):
        line(cv, 12, 4, x, 11, 'shell_d')
    cv.disc(12, 13, 3.6, 3.4, 'lilac'); cv.disc(11.7, 12.7, 3, 2.8, 'white'); cv.put(11, 12, 'sky')
    done(cv, 'pearl')


def old_coin():
    cv = new(); shadow(cv)
    cv.disc(12, 12, 8.6, 8.6, 'bronze0'); cv.disc(11.6, 11.6, 7.8, 7.8, 'bronze1'); cv.disc(11, 11, 5.6, 5.6, 'bronze0')
    cv.disc(11, 11, 5, 5, 'bronze1')
    cv.rect(10, 10, 12, 12, 'ink')                         # a square hole: an ancient coin
    for (x, y) in ((7, 9), (14, 8), (15, 14), (8, 15)):
        cv.put(x, y, 'bronze2')
    cv.put(6, 6, 'bronze2'); cv.put(7, 5, 'bronze2'); cv.put(17, 17, 'moss')
    done(cv, 'old_coin')


def herb():
    cv = new(); shadow(cv, rx=6)
    for (x1, y1) in ((6, 4), (10, 3), (14, 3), (18, 5)):
        line(cv, 12, 19, x1, y1 + 3, 'leaf0')
        cv.disc(x1, y1 + 2, 1.8, 2.6, 'leaf1'); cv.put(x1, y1 + 1, 'leaf2')
    for (x, y) in ((8, 9), (16, 10), (12, 7)):
        cv.disc(x, y, 1.6, 2.2, 'herb_l')
    cv.rect(10, 14, 14, 16, 'canvas_r'); cv.put(10, 14, 'berry_l')       # tied with a red string
    done(cv, 'herb')


def fluff():
    cv = new(); shadow(cv)
    for (x, y, r) in ((7, 13, 4), (17, 13, 4), (12, 10, 5.2), (12, 15, 4.6)):
        cv.disc(x, y, r, r * 0.9, 'fluff_dd')
    for (x, y, r) in ((7, 12.4, 3.2), (17, 12.4, 3.2), (12, 9.4, 4.4), (12, 14.4, 3.8)):
        cv.disc(x, y, r, r * 0.9, 'fluff_d')
    cv.disc(11, 8.6, 3, 2.4, 'white'); cv.disc(6.4, 11.6, 1.6, 1.4, 'white')
    for (x, y) in ((19, 5), (4, 6)):                         # tiny sparkles: it's cloud stuff
        cv.put(x, y, 'star'); cv.put(x - 1, y, 'star_d'); cv.put(x + 1, y, 'star_d'); cv.put(x, y - 1, 'star_d'); cv.put(x, y + 1, 'star_d')
    done(cv, 'fluff')


def sorbet():
    cv = new(); shadow(cv, rx=6)
    poly(cv, [(5, 12), (19, 12), (16, 19), (8, 19)], 'glass_d'); poly(cv, [(6, 13), (18, 13), (15.5, 18), (8.5, 18)], 'glass')
    cv.rect(10, 19, 14, 21, 'glass_d')
    for (x, y, c, d) in ((9, 10, 'coral_l', 'coral'), (15, 10, 'herb_l', 'herb'), (12, 6, 'ice_l', 'ice')):
        cv.disc(x, y, 3.6, 3, d); cv.disc(x - 0.4, y - 0.6, 2.8, 2.2, c)
    cv.put(12, 2, 'berry'); cv.put(12, 3, 'berry_d'); cv.put(13, 1, 'leaf1')
    done(cv, 'sorbet')


def necklace():
    cv = new(); shadow(cv, rx=6)
    for k in range(34):
        a = math.pi * 0.05 + k * math.pi * 0.9 / 33
        x, y = 12 + math.cos(a) * 9, 5 + math.sin(a) * 10
        cv.put(x, y, 'au1' if k % 2 else 'au2')
    cv.disc(12, 16.5, 3.2, 3.2, 'au0'); cv.disc(12, 16.5, 2.4, 2.4, 'lilac'); cv.disc(11.7, 16.2, 1.8, 1.8, 'white')
    for x in (5, 19):
        cv.disc(x, 9, 1.2, 1.2, 'white')
    done(cv, 'necklace')


def charm():
    cv = new(); shadow(cv, rx=6)
    line(cv, 6, 2, 12, 8, 'wood1'); line(cv, 18, 2, 12, 8, 'wood1')
    poly(cv, [(12, 7), (18, 13), (12, 21), (6, 13)], 'au0')
    poly(cv, [(12, 9), (16, 13), (12, 19), (8, 13)], 'cr1')
    poly(cv, [(12, 9), (16, 13), (12, 13)], 'cr2'); cv.put(11, 12, 'white')
    for (x, y) in ((4, 14), (20, 14)):
        cv.disc(x, y, 1.5, 2.4, 'herb')
    done(cv, 'charm')


def coin():
    cv = new(); shadow(cv)
    cv.disc(12, 12, 8.6, 8.6, 'au0'); cv.disc(11.6, 11.6, 7.8, 7.8, 'au1'); cv.disc(11, 11, 5.6, 5.6, 'au0')
    cv.disc(11, 11, 5, 5, 'au2')
    # a little sprout stamped in the middle: the game's own coin
    line(cv, 11, 14, 11, 9, 'au0'); cv.disc(9.4, 9, 1.6, 1, 'au0'); cv.disc(12.6, 8.4, 1.6, 1, 'au0')
    cv.put(6, 6, 'au3'); cv.put(7, 5, 'au3'); cv.put(5, 8, 'au3')
    done(cv, 'coin')


def gem():
    cv = new(); shadow(cv, rx=6)
    poly(cv, [(12, 2), (18, 12), (18, 15), (15, 20), (9, 20), (6, 15), (6, 12)], 'cr0')
    cv.disc(12, 14.5, 6, 5.6, 'cr0'); cv.disc(12, 14, 5.2, 5, 'cr1')
    poly(cv, [(12, 3), (17, 12), (12, 12)], 'cr1'); cv.disc(10, 12, 2, 3, 'cr2'); cv.put(9, 10, 'white'); cv.put(9, 11, 'white')
    done(cv, 'gem')


def seed():
    cv = new(); shadow(cv, rx=6)
    cv.disc(12, 14, 5.6, 6, 'au0'); cv.disc(11.6, 13.6, 4.8, 5.2, 'au1'); cv.disc(10.4, 12, 2, 2.6, 'au2')
    line(cv, 12, 8, 12, 4, 'leaf0'); cv.disc(9.5, 4, 2.6, 1.4, 'leaf1'); cv.disc(14.5, 3, 2.6, 1.4, 'leaf2')
    done(cv, 'seed')


def jam():
    jar('jam', 'jamr', 'jamr_l', 'canvas_w', 'canvas_r')


def build_all():
    wood(); stone(); berry(); cotton(); flower()
    ore('iron_ore', 'rust', 'rust_l'); ore('gold_ore', 'au1', 'au3')
    crystal(); sand(); fish(); fish('smoked_fish', smoked=True); mushroom(); honey(); jam(); elixir()
    obsidian(); stardust(); ice(); glass()
    brick(); bar('iron_bar', 'ag0', 'ag1', 'ag2', 'ag3'); bar('gold_bar', 'au0', 'au1', 'au2', 'au3')
    plank(); rope(); cloth(); cloud_silk(); lantern(); pie(); pie('fish_pie', fishy=True); ring(); crown()
    coral(); pearl(); old_coin(); herb(); fluff(); sorbet(); necklace(); charm(); coin(); gem(); seed()


if __name__ == '__main__':
    S.SPRITES.clear()
    build_all()
    for name, im in S.SPRITES.items():
        S.save_imageset(name, im)
    print(len(S.SPRITES), 'icons')
