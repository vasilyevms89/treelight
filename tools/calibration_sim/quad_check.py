"""Проверка контура ёлки (treeQuad в calib_math.dart) на синтетическом кадре: ёлка + отсвет на полу."""
import math, random
import numpy as np
from check import make_tree, shoot, W, H

def tree_quad(blinks, w, h):
    m = np.full(w * h, 255, np.int32)
    for dark, on in blinks:
        m = np.minimum(m, np.clip(on.astype(np.int32) - dark, 0, 255))
    p995 = np.sort(m)[int(len(m) * 0.995)]
    thr = max(25, round(p995 * 0.45))
    idx = np.nonzero(m >= thr)[0]
    if len(idx) < 30: return None
    xs, ys = idx % w, idx // w
    top, bot = np.percentile(ys, 1), np.percentile(ys, 99)
    band = max((bot - top) * 0.15, 2)
    def span(up):
        sel = xs[ys <= top + band] if up else xs[ys >= bot - band]
        if len(sel) < 3: sel = xs
        return np.percentile(sel, 3), np.percentile(sel, 97)
    tl, tr = span(True); bl, br = span(False)
    mn = (br - bl) * 0.15
    if tr - tl < mn: c = (tl + tr) / 2; tl, tr = c - mn / 2, c + mn / 2
    mx, my = 0.04 * w, 0.04 * h
    return [(tl - mx, top - my), (tr + mx, top - my), (br + mx, bot + my), (bl - mx, bot + my)]

def inside(q, x, y):
    c = False
    for k in range(4):
        (ax, ay), (bx, by) = q[k], q[(k + 1) % 4]
        if (ay <= y) != (by <= y) and x < ax + (y - ay) / (by - ay) * (bx - ax): c = not c
    return c

if __name__ == '__main__':
    rng = random.Random(2)
    tree = make_tree(300, rng)
    v = shoot(tree, 0, 0, rng)
    yy, xx = np.mgrid[0:H, 0:W]
    img = np.zeros((H, W))
    for x, y, _ in v['pts'].values():
        img += 200 * np.exp(-((xx - x) ** 2 + (yy - y) ** 2) / (2 * 1.5 ** 2))
    # отсвет на полу под ёлкой: широкое тусклое пятно, и блик на стене справа
    img += 45 * np.exp(-((xx - 180) ** 2 / (2 * 60 ** 2) + (yy - 440) ** 2 / (2 * 15 ** 2)))
    img += 60 * np.exp(-((xx - 330) ** 2 + (yy - 150) ** 2) / (2 * 6 ** 2))
    blinks = []
    for _ in range(3):
        noise = lambda: np.random.normal(0, 3, (H, W))
        dark = np.clip(20 + noise(), 0, 255).astype(np.uint8).ravel()
        on = np.clip(20 + img + noise(), 0, 255).astype(np.uint8).ravel()
        blinks.append((dark, on))
    q = tree_quad(blinks, W, H)
    print('контур', [(round(a), round(b)) for a, b in q])
    pts = list(v['pts'].values())
    print('ламп внутри', sum(inside(q, x, y) for x, y, _ in pts), 'из', len(pts))
    print('пол (180,440) внутри:', inside(q, 180, 440), ' блик (330,150) внутри:', inside(q, 330, 150))
