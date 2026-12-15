"""The langur's body as one signed distance field (numpy), from the primitives in spec.GROUPS."""
import numpy as np
import spec


def smin(a, b, k):
    """Polynomial smooth minimum: blends two distances over about k metres."""
    if k <= 0:
        return np.minimum(a, b)
    h = np.clip(0.5 + 0.5 * (b - a) / k, 0, 1)
    return b * (1 - h) + a * h - k * h * (1 - h)


def ellipsoid(P, c, r):
    r = np.asarray(r, float)
    q = (P - np.asarray(c, float))
    k0 = np.linalg.norm(q / r, axis=-1)
    k1 = np.linalg.norm(q / (r * r), axis=-1)
    return k0 * (k0 - 1) / np.maximum(k1, 1e-9)


def round_cone(P, a, b, ra, rb):
    a = np.asarray(a, float); b = np.asarray(b, float)
    d = b - a; L2 = d @ d
    t = np.clip(((P - a) @ d) / L2, 0, 1)
    q = P - (a + t[..., None] * d)
    return np.linalg.norm(q, axis=-1) - (ra + (rb - ra) * t)


def flat(P, a, b, w, t):
    """A capsule squashed to an oval cross-section: width w across (x), thickness t (up, at right angles)."""
    a = np.asarray(a, float); b = np.asarray(b, float)
    d = b - a; L = np.linalg.norm(d); u = d / L
    side = np.cross(u, (0, 0, 1)); side /= np.linalg.norm(side)
    up = np.cross(side, u)
    q = P - a
    s = np.clip(q @ u, 0, L)
    ax = q @ u - s
    q = q - (q @ u)[..., None] * u
    x = q @ side; z = q @ up
    taper = 1.0 - 0.25 * s / L
    r = np.sqrt((x / (w * taper)) ** 2 + (z / t) ** 2 + (ax / (w * taper)) ** 2)
    return (r - 1) * min(w, t)


def prim(P, p):
    kind = p[0]
    if kind == "ell":
        return ellipsoid(P, p[1], p[2])
    if kind == "cap":
        return round_cone(P, *p[1:])
    if kind == "flat":
        return flat(P, *p[1:])
    raise ValueError(kind)


def group(P, name):
    k, prims = spec.GROUPS[name]
    d = None
    for p in prims:
        e = prim(P, p)
        d = e if d is None else smin(d, e, k)
    return d


def field(P, groups=None):
    """Signed distance (negative inside) at points P (..., 3)."""
    g = {n: group(P, n) for n in spec.GROUPS}
    # the head first gathers its own bits, then everything joins the torso
    head = g["head"]
    for (n, into, k) in spec.UNION:
        if into == "head":
            head = smin(head, g[n], k)
    body = g["torso"]
    body = smin(body, head, dict((a, k) for a, b, k in spec.UNION)["head"])
    for (n, into, k) in spec.UNION:
        if into == "torso" and n != "head":
            body = smin(body, g[n], k)
    return body
