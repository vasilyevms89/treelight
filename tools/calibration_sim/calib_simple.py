"""
Простая сборка карты (эталон для lib/calibration/calib_math.dart).
views: [{'angle': град, 'pts': {i: (x, y, w)}, 'w': W, 'h': H}]
"""
import math


def pct(vals, p):
    v = sorted(vals)
    return v[min(len(v) - 1, int(p * (len(v) - 1) + 0.5))]


def view_geometry(v):
    """Центр ствола, низ/верх ёлки и полуширина как функция высоты (конус) для одного ракурса."""
    xs = [p[0] for p in v['pts'].values()]
    ys = [p[1] for p in v['pts'].values()]
    cx = pct(xs, 0.5)
    ybot, ytop = pct(ys, 0.98), pct(ys, 0.02)     # y на снимке растёт вниз
    span = max(ybot - ytop, 1.0)
    # полуширина по поясам высоты -> прямая hw(h) = a + b*h
    bins = 8
    hs, hws = [], []
    for b in range(bins):
        lo, hi = b / bins, (b + 1) / bins
        d = [abs(x - cx) for x, y in zip(xs, ys) if lo <= (ybot - y) / span < hi]
        if len(d) >= 3:
            hs.append((lo + hi) / 2)
            hws.append(pct(d, 0.9))
    if len(hs) >= 2:
        m = len(hs)
        sx, sy = sum(hs), sum(hws)
        sxx = sum(h * h for h in hs)
        sxy = sum(h * w for h, w in zip(hs, hws))
        den = m * sxx - sx * sx
        b_ = (m * sxy - sx * sy) / den if abs(den) > 1e-12 else 0.0
        a_ = (sy - b_ * sx) / m
    else:
        a_, b_ = max(pct([abs(x - cx) for x in xs], 0.9), 1.0), 0.0
    base = max(a_, a_ + b_, 1.0)
    return cx, ybot, span, a_, b_, base


def chain_outliers(P, n, factor=2.5, scale=None, min_lim=2.0, max_part=1.0):
    """Убрать точки, которые не ложатся в цепочку (соседние лампы физически рядом).
    P: {i: (координаты...)}. Повторяется, пока что-то убирается. Возвращает новый dict.
    scale - множители координат (в 3D высоту растягиваем по пропорциям ёлки).
    max_part - если набирается больше этой доли точек, ничего не трогаем (данные шумные)."""
    if scale is None:
        scale = (1.0,) * len(next(iter(P.values()), (0,)))
    Q = {i: tuple(c * k for c, k in zip(p, scale)) for i, p in P.items()}
    d = lambda a, b: math.sqrt(sum((x - y) ** 2 for x, y in zip(a, b)))
    gaps = [d(Q[i], Q[i + 1]) for i in range(n - 1) if i in Q and i + 1 in Q]
    if len(gaps) < 5:
        return dict(P)
    lim = max(pct(gaps, 0.5) * factor, min_lim)
    out = dict(Q)
    for _ in range(20):
        # каждую точку сверяем с двумя ближайшими найденными с каждой стороны цепочки:
        # между лампами i и k провод не длиннее |i-k| шагов, значит расстояние <= lim*|i-k|.
        # Убираем точку, если она не согласна с большинством этих соседей.
        idx = sorted(out)
        rm = []
        for j, i in enumerate(idx):
            nb = idx[max(0, j - 2):j] + idx[j + 1:j + 3]
            bad = sum(1 for k in nb if d(out[i], out[k]) > lim * abs(k - i))
            if bad * 2 > len(nb):
                rm.append(i)
        if not rm:
            break
        for i in rm:
            del out[i]
    if len(P) - len(out) > max_part * len(P):
        return dict(P)
    return {i: P[i] for i in out}


def wrap(a):
    return math.atan2(math.sin(a), math.cos(a))


def circ_mean(vals):
    return math.atan2(sum(math.sin(a) for a in vals), sum(math.cos(a) for a in vals))


def front_back(obs, views, direction, n, dim):
    """Угол каждой лампы с учётом того, что её могли увидеть сквозь ветки с обратной стороны.
    По одному снимку лампа спереди со сдвигом s и лампа сзади с тем же сдвигом неотличимы:
    угол = азимут + asin(s) или азимут + 180° - asin(s). Выбираем вариант, который лучше сходится:
      - с другими ракурсами, где лампа тоже видна;
      - с тем, где её НЕ видно: если она смотрит на камеру, а там не нашлась - вряд ли она там;
      - с соседями по цепочке (соседние лампы на проводе рядом и по углу);
      - с яркостью: сквозь ветки лампа заметно тусклее соседей (dim[k][i] = True).
    """
    az = [math.radians(direction * v['angle']) for v in views]
    cand = {}   # i -> [(k, спереди, сзади)]
    for k in range(len(views)):
        for i, o in obs[k].items():
            a = math.asin(max(-1.0, min(1.0, o[1])))
            cand.setdefault(i, []).append((k, az[k] + a, az[k] + math.pi - a))
    BACK = 0.6      # штраф "сквозь ветки" (радиан): обычно лампу видно спереди
    BACK_DIM = 0.1  # ... если лампа тусклая - почти без штрафа
    FRONT_DIM = 0.3 # тусклая лампа "спереди" - небольшой штраф
    HIDDEN = 0.5    # лампа смотрит на камеру (в пределах ±50°), а на снимке её нет
    NEIGH = 0.7     # вес согласия с соседями по цепочке
    MARGIN = 0.1    # насколько вариант «сзади» должен быть лучше, чем «всё спереди»
    theta = {i: circ_mean([c[1] for c in cs]) for i, cs in cand.items()}   # начально - всё спереди

    def cost(i, th, pred):
        c = 0.0
        for k, f, b in cand[i]:
            pf = FRONT_DIM if dim[k].get(i) else 0.0
            pb = BACK_DIM if dim[k].get(i) else BACK
            c += min(abs(wrap(th - f)) + pf, abs(wrap(th - b)) + pb)
        seen = {k for k, _, _ in cand[i]}
        for k in range(len(views)):
            if k not in seen and math.cos(th - az[k]) > math.cos(math.radians(55)):
                c += HIDDEN
        if pred is not None:
            c += NEIGH * abs(wrap(th - pred))
        return c

    for _ in range(3):
        new = {}
        for i, cs in cand.items():
            nb = [theta[j] for j in (i - 2, i - 1, i + 1, i + 2) if j in theta]
            pred = circ_mean(nb) if nb else None
            front = circ_mean([f for _, f, _ in cs])
            options = [f for _, f, _ in cs] + [b for _, _, b in cs]
            best = min(options, key=lambda th: cost(i, th, pred))
            # "сзади" - только если это заметно лучше, чем "всё спереди" (иначе - как раньше)
            if cost(i, best, pred) > cost(i, front, pred) - MARGIN:
                best = front
            # итог - среднее объяснений, согласных с лучшим вариантом
            chosen = []
            for k, f, b in cs:
                chosen.append(f if abs(wrap(best - f)) <= abs(wrap(best - b)) else b)
            new[i] = circ_mean(chosen)
        theta = new
    return theta


def build_map(views, n, mirror=False):
    """-> (карта [(x,y,z) 0..255], сколько не найдено). 1 ракурс - плоская карта."""
    is3d = len(views) > 1
    geo = [view_geometry(v) for v in views]
    sgn = -1 if mirror else 1
    # высота и смещение от оси (в долях полуширины на этой высоте) в каждом ракурсе
    obs = [dict() for _ in views]
    for k, v in enumerate(views):
        cx, ybot, span, a_, b_, base = geo[k]
        for i, (x, y, _) in v['pts'].items():
            h = (ybot - y) / span
            hw = max(a_ + b_ * min(max(h, 0), 1), 0.05 * base)
            obs[k][i] = (h, sgn * (x - cx) / hw, hw / base)

    def angles(direction):
        """Угол каждой лампы (по всем ракурсам) и разброс между ракурсами."""
        res, spread, cnt = {}, 0.0, 0
        for i in range(n):
            vals = []
            for k, v in enumerate(views):
                if i in obs[k]:
                    s = max(-1.0, min(1.0, obs[k][i][1]))
                    vals.append(math.radians(direction * v['angle']) + math.asin(s))
            if not vals:
                continue
            sx = sum(math.sin(a) for a in vals)
            cy = sum(math.cos(a) for a in vals)
            mean = math.atan2(sx, cy)
            res[i] = mean
            if len(vals) > 1:
                for a in vals:
                    d = math.atan2(math.sin(a - mean), math.cos(a - mean))
                    spread += abs(d)
                    cnt += 1
        return res, spread / max(cnt, 1)

    P = [None] * n
    if is3d:
        # направление обхода: то, при котором ракурсы согласуются
        ang, sp = angles(1)
        ang2, sp2 = angles(-1)
        flipped = sp2 < sp
        if flipped:
            ang = ang2
        # спереди или сквозь ветки сзади
        dim = []
        for k, v in enumerate(views):
            ws = {i: p[2] for i, p in v['pts'].items()}
            dk = {}
            for i, w in ws.items():
                nb = [ws[j] for j in range(i - 4, i + 5) if j != i and j in ws]
                if len(nb) >= 2:
                    dk[i] = w < 0.5 * sorted(nb)[len(nb) // 2]
            dim.append(dk)
        ang = front_back(obs, views, -1 if flipped else 1, n, dim)
        for i, th in ang.items():
            hs = [obs[k][i][0] for k in range(len(views)) if i in obs[k]]
            rs = [obs[k][i][2] for k in range(len(views)) if i in obs[k]]
            h = sum(hs) / len(hs)
            r = sum(rs) / len(rs)
            P[i] = (r * math.sin(th), h, r * math.cos(th))
    else:
        flipped = False
        for i, (h, s, r) in obs[0].items():
            P[i] = (s * r, h, 0.0)
    # aspect: полуширина основания / высота (по снимкам), для спирали в прошивке
    aspect = sorted(g[5] / g[2] for g in geo)[len(geo) // 2]
    # проверка цепочки по готовым точкам (в 3D: высота в единицах радиуса основания)
    D = {i: P[i] for i in range(n) if P[i] is not None}
    if D:
        D = chain_outliers(D, n, factor=3.0 if is3d else 2.5,
                           scale=(1.0, 1.0 / max(aspect, 0.05), 1.0), min_lim=0.02, max_part=0.15 if is3d else 0.5)
        P = [D.get(i) for i in range(n)]
    # пропуски - по соседям цепочки
    known = [i for i in range(n) if P[i] is not None]
    if not known:
        return [(128, 128, 128)] * n, n, flipped, 0.33
    Q = []
    for i in range(n):
        if P[i] is not None:
            Q.append(P[i])
            continue
        prev = max([k for k in known if k < i], default=None)
        nxt = min([k for k in known if k > i], default=None)
        if prev is None:
            Q.append(P[nxt])
        elif nxt is None:
            Q.append(P[prev])
        else:
            t = (i - prev) / (nxt - prev)
            Q.append(tuple(P[prev][c] * (1 - t) + P[nxt][c] * t for c in range(3)))
    b = lambda v: int(round(min(255, max(0, v))))
    out = [(b(128 + q[0] * 127), b(q[1] * 255), b(128 + q[2] * 127) if is3d else 128) for q in Q]
    return out, n - len(known), flipped, aspect
