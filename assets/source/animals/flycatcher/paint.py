"""The flycatcher's colours and mask, as functions of a surface point: position P, normal N, part name, cap flag and
crest flag (numpy arrays, rest pose). Evaluated per texel of the final mesh (build_mesh.py), so edges are crisp.

baseColor (white morph): white body, wings and tail with fine black shafts; glossy blue-black hood, crest and
throat; pale blue eye ring round a dark eye; blue-grey bill; slate legs.
rufous: the same, with rufous back, wings and tail and a grey-white belly.
mask: red = the black hood and crest, green = the white underparts, blue = eyes 255, nostril 170, gape line 85.
Colours are sRGB here; build_mesh.py turns them linear for the float image it saves.
"""
import numpy as np
import spec

WHITE = np.array((0.94, 0.94, 0.92))
UNDER = np.array((0.97, 0.97, 0.96))
SHAFT = np.array((0.10, 0.10, 0.12))
HOOD = np.array((0.035, 0.045, 0.085))
SHEEN = np.array((0.12, 0.20, 0.38))
RING = np.array((0.52, 0.76, 0.96))
IRIS = np.array((0.05, 0.035, 0.03))
BILL = np.array((0.40, 0.50, 0.66))
BILL_TIP = np.array((0.20, 0.24, 0.32))
LEGS = np.array((0.24, 0.27, 0.34))
MOUTH = np.array((0.08, 0.06, 0.09))
RUFOUS = np.array((0.66, 0.29, 0.10))
RUFOUS_DARK = np.array((0.48, 0.18, 0.06))
GREYWHITE = np.array((0.84, 0.84, 0.86))


def plane(P, pl):
    c, n = np.asarray(pl[0], float), np.asarray(pl[1], float)
    n = n / np.linalg.norm(n)
    return (P - c) @ n


def fields(P, N, part, cap, crest):
    n = len(P)
    X, Y, Z = P[:, 0], P[:, 1], P[:, 2]
    is_ = {k: part == k for k in spec.PARTS}
    head, body, jaw, tail = is_["head"], is_["body"], is_["jaw"], is_["tail"]
    wing = is_["wing.L"] | is_["wing.R"]
    leg = is_["leg.BL"] | is_["leg.BR"]
    capb = cap.astype(bool)
    crestb = crest.astype(bool)

    # -- the bill: bare in front of the feathers, near the bill's axis
    bill = (head & (Y < spec.BILL_BASE_Y) & ~crestb) | jaw
    tipness = np.clip((spec.BILL_BASE_Y - Y) / (spec.BILL_BASE_Y + 0.0999), 0, 1)
    # -- the eyes
    de = np.full(n, 9.0)
    for e in spec.EYES:
        de = np.minimum(de, np.linalg.norm(P - np.array(e), axis=1))
    eye_any = head & (de < spec.EYE_RING)
    # -- the hood: the whole head and crest, and the neck and throat on the body down to the hood line
    hood = (head | (body & (plane(P, spec.HOOD_PLANE) < 0))) & ~bill
    # -- underparts: the white belly and undertail on the body
    under = body & ~hood & (N[:, 2] < -0.30) & (Y > -0.06)

    base = np.tile(WHITE, (n, 1))
    base[under] = UNDER
    # wings: fine black shafts fanning back to the tip of the folded wing, on the flight feathers
    wt = np.array(spec.WING[3])
    r = np.hypot(Z - wt[2], wt[1] - Y)
    th = np.arctan2(Z - wt[2], wt[1] - Y)
    shafts = np.zeros(n, bool)
    for k in np.arange(-0.10, 0.30, 0.055):
        shafts |= wing & (np.abs(th - k) * r < 0.00055) & (Y > 0.035) & (r > 0.004)
    # the primaries' dark outer edges: the lowest rear band of the folded wing
    edge = wing & (Y > 0.06) & (th < -0.05) & (th > -0.16)
    # tail: shafts down the middle and two on each side
    tshaft = tail & ((np.abs(X) < 0.0006) | (np.abs(np.abs(X) - 0.0032) < 0.0004)) & (Y > spec.TAIL_PLANE_Y + 0.005)
    base[shafts | tshaft] = SHAFT
    base[edge & ~shafts] = 0.5 * WHITE + 0.5 * SHAFT
    white_base = base.copy()
    # hood: blue-black with a blue sheen where it faces up
    sheen = np.clip((N[:, 2] - 0.2) / 0.8, 0, 1) ** 2 * 0.55
    hoodc = HOOD[None, :] * (1 - sheen[:, None]) + SHEEN[None, :] * sheen[:, None]
    base[hood] = hoodc[hood]
    # eye: dark eye in a pale blue ring
    base[eye_any] = RING
    base[head & (de < spec.EYE_IRIS)] = IRIS
    # bill: blue-grey, darker to the tip
    billc = BILL[None, :] * (1 - tipness[:, None] * 0.6) + BILL_TIP[None, :] * (tipness[:, None] * 0.6)
    base[bill] = billc[bill]
    base[leg] = LEGS
    base[capb] = MOUTH

    # -- the rufous morph: rufous back, wings and tail, grey-white belly; the same head
    ruf = base.copy()
    plain = (body | wing | tail) & ~hood & ~capb
    shade = np.clip(0.5 + 0.5 * N[:, 2], 0, 1)[:, None]
    rufc = RUFOUS_DARK[None, :] * (1 - shade) + RUFOUS[None, :] * shade
    ruf[plain] = rufc[plain]
    ruf[(shafts | tshaft) & plain] = RUFOUS_DARK * 0.7
    belly = body & ~hood & (N[:, 2] < -0.15) & (Y > -0.06)
    ruf[belly] = GREYWHITE

    # -- mask
    red = (hood & ~eye_any & ~capb).astype(float)
    green = (under & ~capb).astype(float)
    blue = np.zeros(n)
    blue = np.where(head & (de < spec.EYE_R), 1.0, blue)
    dn = np.linalg.norm((P - np.array(spec.NOSTRIL)) / np.array((0.0042, 0.0030, 0.0030)), axis=1)
    blue = np.where(head & ~crestb & (dn < 1) & (N[:, 2] > 0.2) & (blue == 0), 2 / 3, blue)
    above = plane(P, spec.GAPE_PLANE)
    gape = head & (Y < spec.BILL_BASE_Y) & (above > -0.0002) & (above < spec.GAPE_BAND) & ~capb & ~crestb
    blue = np.where(gape & (blue == 0), 1 / 3, blue)
    blue = np.where(capb, 0, blue)
    return base, ruf, red, green, blue
