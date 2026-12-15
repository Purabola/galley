"""The squirrel's form as signed distance fields (numpy only), and a surface-nets mesher.

Each part group (body, head, ear.L, ...) is a union of primitives: chains (tubes round a smoothed centre line, with an
elliptical section) and ellipsoids. Groups join each other with a smooth minimum, so the body reads as one skin.
The same group fields label the mesh's parts: a point belongs to the group whose field is lowest there, so part
borders follow the creases where one form meets another.
"""
import numpy as np
import spec

M = lambda p, sx: (p[0] * sx, p[1], p[2])


def smin(a, b, k):
    if k <= 0:
        return np.minimum(a, b)
    h = np.clip(0.5 + 0.5 * (b - a) / k, 0, 1)
    return b + (a - b) * h - k * h * (1 - h)


def catmull(pts, n):
    """n points along a Catmull-Rom curve through pts (and the parameter 0..1 at each)."""
    P = np.asarray(pts, float)
    P = np.vstack([2 * P[0] - P[1], P, 2 * P[-1] - P[-2]])
    out, us = [], []
    segs = len(P) - 3
    for i in range(segs):
        p0, p1, p2, p3 = P[i:i + 4]
        m = max(2, n // segs)
        for t in np.linspace(0, 1, m, endpoint=(i == segs - 1)):
            t2, t3 = t * t, t * t * t
            out.append(0.5 * ((2 * p1) + (-p0 + p2) * t + (2 * p0 - 5 * p1 + 4 * p2 - p3) * t2 + (-p0 + 3 * p1 - 3 * p2 + p3) * t3))
            us.append((i + t) / segs)
    return np.array(out), np.array(us)


class Chain:
    """A tube along a curve. rx: half width across (world X side), ry: half depth (in the curve's own plane).
    Both are given per control point and interpolated."""

    def __init__(self, pts, rx, ry, n=40, side=(1, 0, 0)):
        self.c, u = catmull(pts, n)
        k = np.linspace(0, 1, len(pts))
        self.rx = np.interp(u, k, rx)
        self.ry = np.interp(u, k, ry)
        self.side = np.asarray(side, float)

    def bbox(self):
        r = np.maximum(self.rx, self.ry)[:, None]
        return (self.c - r).min(0), (self.c + r).max(0)

    def dist(self, P):
        best = np.full(len(P), 1e3)
        for i in range(len(self.c) - 1):
            a, b = self.c[i], self.c[i + 1]
            d = b - a; L2 = d @ d
            lo = np.minimum(a, b) - max(self.rx[i], self.ry[i], self.rx[i + 1], self.ry[i + 1]) - 0.004
            hi = np.maximum(a, b) + max(self.rx[i], self.ry[i], self.rx[i + 1], self.ry[i + 1]) + 0.004
            sel = np.all((P > lo) & (P < hi), 1)
            if not sel.any():
                continue
            Q = P[sel]
            t = np.clip((Q - a) @ d / L2, 0, 1)
            q = Q - (a + t[:, None] * d)
            T = d / np.sqrt(L2)
            S = self.side - (self.side @ T) * T; S /= np.linalg.norm(S)
            U = np.cross(T, S)
            ax = self.rx[i] + t * (self.rx[i + 1] - self.rx[i])
            ay = self.ry[i] + t * (self.ry[i + 1] - self.ry[i])
            qs, qu, qt = q @ S, q @ U, q @ T
            az = np.minimum(ax, ay)
            e = np.sqrt((qs / ax) ** 2 + (qu / ay) ** 2 + (qt / az) ** 2)
            dd = (e - 1) * np.minimum(ax, ay)
            best[sel] = np.minimum(best[sel], dd)
        return best


class Ellipsoid:
    def __init__(self, c, r):
        self.c = np.asarray(c, float); self.r = np.asarray(r, float)

    def bbox(self):
        return self.c - self.r, self.c + self.r

    def dist(self, P):
        e = np.linalg.norm((P - self.c) / self.r, axis=1)
        return (e - 1) * self.r.min()


# ------------------------------------------------------------------ the form
T = np.array(spec.TAIL)
TAIL_R = [0.010, 0.023, 0.032, 0.037, 0.039, 0.039, 0.037, 0.032, 0.022]


def build():
    """[(group, primitive, k_in_group)] in order, and the k each group joins the body with."""
    prims = []
    # body: rump to neck, an elliptical tube; deeper at the haunch, slimmer at the chest
    body_pts = [(0, 0.134, 0.079), (0, 0.116, 0.085), (0, 0.085, 0.092), (0, 0.048, 0.087), (0, 0.010, 0.079),
                (0, -0.030, 0.076), (0, -0.060, 0.080), (0, -0.084, 0.097), (0, -0.104, 0.114)]
    body_rx = [0.012, 0.034, 0.040, 0.038, 0.034, 0.031, 0.030, 0.028, 0.025]
    body_ry = [0.012, 0.038, 0.045, 0.043, 0.039, 0.035, 0.034, 0.031, 0.027]
    prims.append(("body", Chain(body_pts, body_rx, body_ry, n=48), 0))
    # head: skull, snout, cheeks, chin, eye bulges
    prims.append(("head", Ellipsoid((0, -0.119, 0.127), (0.034, 0.036, 0.033)), 0))
    prims.append(("head", Chain([(0, -0.132, 0.121), (0, -0.156, 0.115), (0, -0.166, 0.113)], [0.022, 0.016, 0.012],
                                [0.020, 0.015, 0.011], n=12), 0.008))
    for sx in (1, -1):
        prims.append(("head", Ellipsoid((0.016 * sx, -0.136, 0.111), (0.016, 0.020, 0.016)), 0.006))
    prims.append(("head", Ellipsoid((0, -0.150, 0.1015), (0.009, 0.0125, 0.006)), 0.004))
    for e in spec.EYES:
        prims.append(("head", Ellipsoid(e, (spec.EYE_R, spec.EYE_R, spec.EYE_R)), 0.0025))
    # ears: flat leaves standing up, facing forward
    for s, sx in (("L", 1), ("R", -1)):
        h, t = np.array(spec.BONES[f"ear.{s}"][0]), np.array(spec.BONES[f"ear.{s}"][1])
        base = h - (t - h) * 0.12
        mid = h + (t - h) * 0.45
        prims.append((f"ear.{s}", Chain([base, mid, t], [0.0115, 0.0100, 0.0030], [0.0042, 0.0036, 0.0017], n=10), 0))
    # legs
    for s, sx in (("L", 1), ("R", -1)):
        F = [np.array(M(p, sx)) for p in spec.FRONT]
        arm = [F[0] * 0.5 + F[1] * 0.5, F[1], F[2], F[3], F[3] * 0.4 + F[4] * 0.6, F[4] + np.array((0, -0.004, 0.0015))]
        prims.append((f"leg.F{s}", Chain(arm, [0.016, 0.0140, 0.0115, 0.0088, 0.0085, 0.0055],
                                         [0.018, 0.0140, 0.0110, 0.0080, 0.0052, 0.0034], n=24), 0))
        H = [np.array(M(p, sx)) for p in spec.HIND]
        leg = [H[0], H[0] * 0.5 + H[1] * 0.5, H[1], H[1] * 0.45 + H[2] * 0.55, H[2] + np.array((0, 0.002, 0.001)),
               H[2] * 0.5 + H[3] * 0.5, H[3], H[4] + np.array((0, -0.003, 0.0015))]
        prims.append((f"leg.B{s}", Chain(leg, [0.026, 0.028, 0.019, 0.0125, 0.0090, 0.0088, 0.0082, 0.0052],
                                         [0.030, 0.030, 0.020, 0.0120, 0.0080, 0.0062, 0.0056, 0.0034], n=32), 0))
    # tail: bushy, wider across than deep
    rr = np.array(TAIL_R)
    prims.append(("tail", Chain(T, rr * 1.30, rr * 0.88, n=56), 0))
    join = {"head": 0.010, "ear.L": 0.003, "ear.R": 0.003, "leg.FL": 0.007, "leg.FR": 0.007,
            "leg.BL": 0.010, "leg.BR": 0.010, "tail": 0.007}
    return prims, join


PRIMS, JOIN = build()
GROUPS = ["body", "head", "ear.L", "ear.R", "leg.FL", "leg.FR", "leg.BL", "leg.BR", "tail"]


def group_dist(P):
    """Each group's own field at points P: dict group -> (n,) array."""
    out = {}
    for g, pr, k in PRIMS:
        d = pr.dist(P)
        out[g] = d if g not in out else smin(out[g], d, k)
    return out


def field(P, groups=None):
    gd = groups or group_dist(P)
    F = gd["body"]
    for g in GROUPS[1:]:
        F = smin(F, gd[g], JOIN[g])
    return np.maximum(F, -P[:, 2])          # flat soles: nothing below the ground


# ------------------------------------------------------------------ surface nets
def surface_nets(F, origin, h):
    """F: (nx, ny, nz) samples, negative inside. Returns verts (n,3) and quads (m,4), outward-facing."""
    nx, ny, nz = F.shape
    inside = F < 0
    S = np.zeros((nx - 1, ny - 1, nz - 1, 3), np.float64)
    C = np.zeros((nx - 1, ny - 1, nz - 1), np.int32)
    ax_edges = []
    for ax in range(3):
        sl0 = [slice(None)] * 3; sl1 = [slice(None)] * 3
        sl0[ax] = slice(0, -1); sl1[ax] = slice(1, None)
        f0, f1 = F[tuple(sl0)], F[tuple(sl1)]
        ch = (f0 < 0) != (f1 < 0)
        t = np.where(ch, f0 / np.where(ch, f0 - f1, 1), 0)
        idx = np.nonzero(ch)
        pos = np.stack(idx, 1).astype(np.float64)
        pos[:, ax] += t[idx]
        P = np.zeros(f0.shape + (3,)); P[idx] = pos
        Cn = ch.astype(np.int32)
        # each edge touches up to 4 cells: the other two axes at index-1 and index
        o = [a for a in range(3) if a != ax]
        for da in (0, 1):
            for db in (0, 1):
                src = [slice(None)] * 3; dst = [slice(None)] * 3
                for a, d in ((o[0], da), (o[1], db)):
                    n = F.shape[a]
                    # edge index j touches cell j-1 (d=1) and cell j (d=0)
                    if d == 0:
                        src[a] = slice(0, n - 1); dst[a] = slice(0, n - 1)
                    else:
                        src[a] = slice(1, n); dst[a] = slice(0, n - 1)
                S[tuple(dst)] += P[tuple(src)]
                C[tuple(dst)] += Cn[tuple(src)]
        ax_edges.append((ax, ch, f0 < 0))
    has = C > 0
    vid = -np.ones(C.shape, np.int64)
    vid[has] = np.arange(has.sum())
    V = S[has] / C[has][:, None]
    V = origin + V * h
    quads = []
    for ax, ch, in0 in ax_edges:
        o = [a for a in range(3) if a != ax]
        idx = np.array(np.nonzero(ch)).T
        ok = np.ones(len(idx), bool)
        for a in o:
            ok &= (idx[:, a] >= 1) & (idx[:, a] <= F.shape[a] - 2)
        ok &= idx[:, ax] <= F.shape[ax] - 2
        idx = idx[ok]
        flip = in0[tuple(idx.T)]

        def cell(da, db):
            c = idx.copy()
            c[:, o[0]] -= 1 - da
            c[:, o[1]] -= 1 - db
            return vid[tuple(c.T)]
        q = np.stack([cell(0, 0), cell(1, 0), cell(1, 1), cell(0, 1)], 1)
        # (o0, o1, ax) is right-handed for ax = 0 (y,z,x), 1 (z,x,y), 2 (x,y,z) when o is in cyclic order
        cyc = {0: (1, 2), 1: (2, 0), 2: (0, 1)}[ax]
        if tuple(o) != cyc:
            q = q[:, ::-1]
        q = np.where(flip[:, None], q, q[:, ::-1])
        quads.append(q)
    Q = np.vstack(quads)
    Q = Q[(Q >= 0).all(1)]
    return V, Q


def grid_field(xs, ys, zs):
    """The field on a grid, each primitive evaluated only over its own box."""
    F = np.full((len(xs), len(ys), len(zs)), 1e3, np.float32)

    def box(lo, hi, m=0.006):
        i = [np.searchsorted(a, l - m) for a, l in zip((xs, ys, zs), lo)]
        j = [np.searchsorted(a, u + m) for a, u in zip((xs, ys, zs), hi)]
        return tuple(slice(a, b) for a, b in zip(i, j))

    for g in GROUPS:
        ps = [(pr, k) for gg, pr, k in PRIMS if gg == g]
        lo = np.min([pr.bbox()[0] for pr, _ in ps], 0); hi = np.max([pr.bbox()[1] for pr, _ in ps], 0)
        gb = box(lo, hi, 0.012)
        G = np.full(tuple(s.stop - s.start for s in gb), 1e3, np.float32)
        for pr, k in ps:
            b = box(*pr.bbox())
            X, Y, Z = np.meshgrid(xs[b[0]], ys[b[1]], zs[b[2]], indexing="ij")
            d = pr.dist(np.stack([X.ravel(), Y.ravel(), Z.ravel()], 1)).reshape(X.shape)
            lb = tuple(slice(bb.start - g0.start, bb.stop - g0.start) for bb, g0 in zip(b, gb))
            G[lb] = smin(G[lb], d, k)
        F[gb] = G if g == "body" else smin(F[gb], G, JOIN[g])
    Zg = np.broadcast_to(zs[None, None, :], F.shape)
    return np.maximum(F, -Zg)


def mesh(h=0.0014):
    lo = np.array([-0.075, -0.185, -0.006]); hi = np.array([0.075, 0.235, 0.315])
    n = np.ceil((hi - lo) / h).astype(int) + 1
    xs = lo[0] + np.arange(n[0]) * h
    xs = xs - (xs[0] + xs[-1]) / 2                 # symmetric about x = 0
    ys = lo[1] + np.arange(n[1]) * h
    zs = lo[2] + np.arange(n[2]) * h
    F = grid_field(xs, ys, zs)
    return surface_nets(F, np.array([xs[0], ys[0], zs[0]]), h)
