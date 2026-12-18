"""The tiger's mask, as functions of a surface point: position P, normal N, part name, cap flag (numpy arrays).

Red: stripes above 0.5, hair direction and density below. Green: coat light, gold below 0.5 and pale above it. Blue: eye 255, nose 170, lip line 85.
Evaluated per texel of the final mesh (build_mesh.py), so edges are crisp and each mark sits only on its own part.
"""
import numpy as np
import spec


def seg_param(p, a, b):
    a = np.asarray(a, float); b = np.asarray(b, float); d = b - a; L = np.linalg.norm(d); d = d / L
    t = (p - a) @ d
    perp = p - a - np.outer(t, d)
    return t / L, np.linalg.norm(perp, axis=1)


def bone(n):
    return spec.BONES[n][0], spec.BONES[n][1]


# Curves on the skin in rest space. Each stop is (height, distance back, half width).
# The shapes follow the shoulder blade, arch over the ribs and turn along the hock.
BRUSH = [
    [(1.17,-.61,.023),(1.08,-.56,.032),(.99,-.53,.020),(.89,-.56,.016),(.78,-.53,.002)],
    [(1.16,-.53,.022),(1.07,-.46,.026),(.93,-.43,.008)],
    [(1.16,-.45,.028),(1.04,-.37,.029),(.93,-.35,.017),(.80,-.39,.023),(.68,-.45,.003)],
    [(.93,-.35,.009),(.85,-.32,.012),(.78,-.34,.002)],
    [(1.13,-.31,.032),(1.01,-.23,.030),(.90,-.21,.016),(.77,-.23,.026),(.65,-.30,.010),(.56,-.29,.001)],
    [(.80,-.22,.014),(.71,-.19,.009),(.64,-.22,.001)],
    [(1.03,-.19,.002),(.96,-.14,.018),(.86,-.115,.014),(.76,-.12,.001)],
    [(1.13,-.13,.034),(.95,-.055,.029),(.76,-.06,.025),(.61,-.10,.009),(.52,-.08,.002)],
    [(.53,-.027,.022),(.65,-.01,.015),(.76,-.024,.001)],
    [(1.08,.027,.022),(.96,.077,.030),(.84,.07,.018),(.72,.053,.022),(.61,.088,.002)],
    [(.88,.075,.013),(.80,.12,.011),(.72,.14,.001)],
    [(1.14,.19,.033),(.96,.206,.028),(.85,.184,.019),(.75,.21,.015),(.66,.24,.001)],
    [(.51,.15,.016),(.61,.164,.022),(.68,.144,.004)],
    [(1.07,.286,.012),(.94,.31,.021),(.87,.289,.006)],
    [(1.08,.376,.032),(.95,.396,.035),(.82,.356,.029),(.71,.34,.020),(.58,.37,.003)],
    [(.88,.374,.009),(.79,.294,.013),(.72,.274,.002)],
    [(1.11,.52,.022),(.995,.532,.027),(.86,.468,.018),(.79,.46,.002)],
    [(1.12,.66,.030),(.97,.652,.038),(.85,.57,.034),(.74,.55,.017),(.66,.57,.002)],
    [(.94,.643,.012),(.86,.65,.017),(.756,.608,.002)],
    [(1.09,.772,.027),(.98,.763,.025),(.85,.72,.021),(.76,.674,.028),(.64,.586,.017),(.55,.55,.002)],
    [(1.07,.854,.019),(.94,.87,.033),(.81,.813,.027),(.716,.745,.023),(.63,.661,.001)],
    [(.865,.923,.002),(.77,.87,.018),(.69,.812,.027),(.61,.722,.024),(.56,.66,.002)],
    [(.67,.88,.006),(.59,.816,.023),(.54,.75,.017),(.48,.685,.001)],
    [(.58,-.211,.002),(.49,-.26,.019),(.425,-.33,.018),(.41,-.38,.001)],
    [(.51,-.18,.005),(.416,-.24,.016),(.363,-.292,.016),(.34,-.34,.002)],
    [(.51,.858,.025),(.46,.804,.016),(.425,.769,.001)],
    [(.432,.91,.019),(.396,.84,.012),(.362,.806,.001)],
]


TAIL_RINGS = [0.18, 0.31, 0.43, 0.54, 0.64, 0.73, 0.81]


# eye shape: half width along the eye, half height, the rim's outer edge as a multiple of the almond, the slant
EYE_HW, EYE_HH, EYE_RIM, EYE_SLANT = 0.029, 0.019, 1.57, 0.21


def eye_frame(P, e):
    """The eye at spec point `e` in its own frame: along the eye (outward and back), up, and out of the face.
    Return iris, rim, pale patches and local iris coordinates."""
    e = np.asarray(e, float); sx = 1.0 if e[0] >= 0 else -1.0
    nrm = np.array((0.45 * sx, -0.85, 0.25)); nrm /= np.linalg.norm(nrm)
    h = np.array((0.85 * sx, 0.45, 0.0)); h -= nrm * (h @ nrm); h /= np.linalg.norm(h)
    v = np.cross(nrm, h) * sx; v /= np.linalg.norm(v)
    if v[2] < 0:
        v = -v
    d = P - e
    dh, dv, dn = d @ h, d @ v, d @ nrm
    dv = dv - EYE_SLANT * dh                          # the outer corner sits higher
    r = np.sqrt((dh / EYE_HW) ** 2 + (dv / EYE_HH) ** 2)
    near = np.abs(dn) < 0.03
    inside = near & (r < 1)
    ring = near & (r >= 1) & (r < EYE_RIM)
    rr = EYE_RIM * EYE_HH
    above = near & ~inside & ~ring & (np.abs(dh) < 1.25 * EYE_HW) & (dv > 0) & (dv < rr + 0.024)
    below = near & ~inside & ~ring & (np.abs(dh) < 1.1 * EYE_HW) & (dv < 0) & (dv > -(rr + 0.018))
    return inside, ring, above, below, dh/EYE_HW, dv/EYE_HH


def fields(P, N, part, cap):
    n = len(P)
    X, Y, Z = P[:, 0], P[:, 1], P[:, 2]
    AX = np.abs(X)
    sgn = np.where(X >= 0, 1.0, -1.0)
    red = np.full(n, -1.0)
    is_ = {k: part == k for k in spec.PARTS}
    legF = is_["leg.FL"] | is_["leg.FR"]
    legB = is_["leg.BL"] | is_["leg.BR"]

    def mark(sel, f):
        nonlocal red
        red = np.where(sel, np.maximum(red, f), red)

    # flank and shoulder: bands round the body, by the angle phi down from the spine
    zc = 0.62 + 0.05 * np.clip((0.2 - Y) / 0.6, 0, 1)
    phi = np.arctan2(AX, Z - zc)
    body = is_["body"]
    hide = body | legF | legB
    # Bias each side separately, but join the stripes over the spine.
    for i, path in enumerate(BRUSH):
        stops = sorted(path)
        z, y, w = np.array(stops).T
        take = hide & (Z >= z[0]) & (Z <= z[-1]) & (np.abs(Y - y.mean()) < .29)
        h = Z[take]
        bend = .009 * np.sin(37*h + i) + .003 * np.sin(92*h + i)
        offset = .014 * np.tanh(X[take] / .09) * np.sin(3.7*i + 6*h)
        distance = np.abs(Y[take] - np.interp(h, z, y) - bend - offset)
        red[take] = np.maximum(red[take], np.interp(h, z, w) - distance)

    # Short tapered hooks around the wrist and back of the hock.
    for leg, centre, level, pitch in ((legF,-.30,.327,.31), (legF,-.29,.267,.25),
                                     (legB,.87,.29,.34), (legB,.85,.224,.25)):
        stroke = np.clip((Y-centre+.051)/.136, 0, 1)
        mark(leg & (Y>centre-.051), .012*stroke - np.abs(Z-level-pitch*(Y-centre)))
    # Cream toe caps with short clefts, widening at the sole.
    foot = (legF | legB) & (Z < .12)
    front = np.where(legF, -.365, .756)
    toe = foot & (Y < front + .034 - .51 * Z)
    for gap in (-.043, 0, .043):
        mark(toe, .013 - .056 * Z - np.abs(AX - .156 - gap - .065 * Z))

    # tail: rings, and a black tip
    s_tail = np.full(n, 9.0); best = np.full(n, 9.0); acc = 0.0
    for i in range(6):
        a, b = bone(f"tail.{i}")
        L = float(np.linalg.norm(np.subtract(b, a)))
        t, d = seg_param(P, a, b)
        tc = np.clip(t, 0, 1)
        dd = np.linalg.norm(P - (np.asarray(a) + np.outer(tc, np.subtract(b, a))), axis=1)
        take = dd < best
        best = np.where(take, dd, best); s_tail = np.where(take, acc + tc * L, s_tail)
        acc += L
    tail = is_["tail"]
    for k, r0 in enumerate(TAIL_RINGS):
        mark(tail, 0.024 + 0.006 * k / len(TAIL_RINGS) - np.abs(s_tail - r0))
    mark(tail, s_tail - 0.875)
    # Follow the slope of the forehead over the brow and round the skull.
    # Two broken chevrons either side of a tapering central spear.
    head = is_["head"]
    jaw = is_["jaw"]
    Pyz = np.stack([np.zeros(n), Y, Z], 1)
    forehead = head & (Y < -.705) & (Z > 1.008)
    h = Z - 1.015 + .57*(Y+.83)
    x = AX + .003*np.sin(119*Z + 21*Y) + .002*sgn
    mark(forehead & (h > .008), .003 + .010*np.sin(np.clip((h-.008)*19,0,np.pi)) - x)
    for height, width, end, slope in ((.065,.009,.055,.92), (.106,.012,.10,.71),
                                      (.154,.013,.14,.49), (.202,.011,.15,.25)):
        length = np.clip(1 - x/end, 0, 1)
        ridge = height - slope*x + .008*np.sin(62*x+height*46)
        mark(forehead & (x < end), width*np.sqrt(length) - np.abs(h-ridge))
    mark(forehead & (x > .105) & (x < .169), .009 - np.abs(h-.05-.45*(x-.107)))
    for sx in (1, -1):
        side = X * sx
        # the line back from the outer corner of the eye
        t, d = seg_param(Pyz, (0, -0.812, 1.022), (0, -0.715, 1.05))
        mark(head & (t > -0.02) & (t < 1) & (side > 0.092), 0.011 * (1 - 0.35 * np.clip(t, 0, 1)) - d)
        # two bold cheek bars, sweeping down and back over the white cheek
        for (p, q, w) in (((-0.795, 0.988), (-0.675, 0.893), 0.017), ((-0.745, 0.865), (-0.630, 0.775), 0.016)):   # 3+ cm, 6.5 cm apart (readable at 6 pt)
            t, d = seg_param(Pyz, (0, p[0], p[1]), (0, q[0], q[1]))
            mark((head | (body & (Y < -0.62))) & (t > 0) & (t < 1) & (side > 0.075),
                 w * np.sqrt(np.clip(np.minimum(t, 1 - t) / 0.15, 0, 1)) - d)
    # the lower lip: a dark band along the top edge of the jaw (signed distance below the lip plane)
    lp0, lpn = np.array(spec.LIP_PLANE[0]), np.array(spec.LIP_PLANE[1]) / np.linalg.norm(spec.LIP_PLANE[1])
    s_lip = (P - lp0) @ lpn
    mark(jaw, 0.022 + s_lip)
    # ear backs: dark
    ears = is_["ear.L"] | is_["ear.R"]
    mark(ears & (N[:, 1] > 0.1), np.full(n, 0.02))

    # green: the big pale areas
    green = toe.copy()
    bl = 2.04 + 0.12 * np.sin(Y * 6 + 1) + 0.25 * np.clip((Y - 0.45) / 0.3, 0, 1)
    green |= body & (phi > bl) & (Y > -0.5)
    green |= body & (Y < -0.36) & (Z < 0.84) & (AX < 0.12) & (N[:, 1] < -0.1)        # throat and chest
    for s, sx in (("L", 1), ("R", -1)):
        green |= (is_[f"leg.F{s}"] | is_[f"leg.B{s}"]) & ((N[:, 0] * sx < -0.68) & (Z > .15))       # inner legs
    green |= head & (Y < -0.86) & (Z < 0.895) & (AX < 0.075)                          # whisker pads
    green |= head & (Y < -0.83) & (Z < 0.95) & (AX > 0.028) & (N[:, 0] * sgn - N[:, 1] > 0.3)   # muzzle sides (outward faces only)
    green |= jaw                                                                       # chin (the lip edge is red)
    green |= head & (Y < -0.74) & (Z < 0.84) & (AX < 0.11)
    for sx in (1, -1):
        # the cheek ruff: big and clean, back onto the neck below the jaw line
        q = (P - np.array((0.13 * sx, -0.72, 0.915))) / np.array((0.105, 0.102, 0.064))
        green |= (head | (body & (Y < -0.60))) & (X * sx > 0.05) & (np.linalg.norm(q, axis=1) < 1)
    # Light above a heavy lid, with only a sliver of cream under the eye.
    in_eye = np.zeros(n, bool); rim_eye = np.zeros(n, bool)
    iris_x = np.zeros(n)
    iris_y = np.zeros(n)
    for e in spec.EYES:
        inside, ring, above, below, ix, iy = eye_frame(P, e)
        iris_x[inside] = ix[inside]
        iris_y[inside] = iy[inside]
        in_eye |= head & inside
        rim_eye |= head & ring
        green |= head & (above | (below & (AX < .083)))
    near_eye = in_eye | rim_eye
    ear_spot = np.zeros(n, bool)
    for sx in (1, -1):
        ear_spot |= ears & (N[:, 1] > 0.1) & (np.linalg.norm((P - np.array((0.15 * sx, -0.655, 1.158))) * np.array((1, 1.6, 1)), axis=1) < 0.03)
    # Keep the bridge copper all the way from the inner canthus to the
    # nose. White arches and black tear lines curve round it.
    face = head & (Y < -.783)
    green &= ~(face & (AX < .043) & (Z > .922))
    arch = 1.042 + .79*(AX-.046) - 7.5*(AX-.078)**2
    eyebrow = face & (AX > .039) & (AX < .115) & (Z > arch) & (Z < arch+.025) & ~near_eye
    green |= eyebrow
    red[eyebrow] = -1.
    mark(face & (AX > .033) & (AX < .123), .007 - np.abs(Z-arch-.033))
    tear = .042 + 4.4*(Z-.98)**2 + .003*np.sin(146*Z)
    mark(face & (Z < 1.03) & (Z > .917), .006 + .004*(Z > .968) - np.abs(AX-tear))
    # Separate the cheek fan with hooked strokes, leaving gaps of russet.
    for z0, tilt, width in ((.954,.69,.012), (.908,.47,.009), (.875,.26,.007)):
        q = np.clip((AX-.064)/.093, 0, 1)
        ridge = z0 + tilt*(AX-.078) - 3.1*(AX-.086)**2 + .005*np.sin(73*AX+z0*60)
        mark(head & (Y < -.716) & (AX > .064), width*np.sqrt(q) - np.abs(Z-ridge))
    # A pale crescent below the eye. Keep a russet island at the temple
    # and separate the throat ruff from the white muzzle by a black seam.
    below_lid = head & (Y < -.776) & (AX > .049) & (AX < .107)
    crescent = below_lid & (np.abs(Z - (.98 + .29*(AX-.072))) < .009) & ~near_eye
    fringe = .006*np.sin(217*Z + 47*Y) + .004*np.sin(371*Z - 31*Y)
    beard = (head | body) & (AX > .094) & (Z > .818 + fringe) & (Z < 1.02 + fringe)
    beard &= (Y < -.618) & (Y > -.76 + .34*(Z-.92) + fringe)
    green |= beard | crescent
    red[crescent] = -1.
    red[beard & (np.sin(136*Z-81*Y+.6*np.sin(190*Z)) < .54)] = -1.
    mark(head & (AX > .073) & (Z < 1.006) & (Z > .844),
         .010 - np.abs(Y + .757 - .31*(Z-.92) - fringe))
    # Whisker follicles lie in staggered rows on the cream pads.
    for i in range(4):
        for j in range(3):
            dx = AX-(.027+.016*i+.004*j)
            dz = Z-(.895-.013*j+.002*i)
            mark(head & (Y < -.87), .0049 - np.hypot(dx, dz))
    # Dark shell, pale edging and a flash of white on the reverse of each ear.
    ear_rad = np.hypot((AX-.15)/.056, (Z-1.146)/.066)
    mark(ears & (ear_rad < .74), .01)
    green |= ears & (ear_rad > .84)
    # Nose leather: broad across the top and tapering to the philtrum.
    mark(head & (Y < -.925) & (Z < .926), (.041 + .61 * (Z - .92)) - AX)
    stripe = red > 0
    stripe &= ~(green & body & (phi > bl))       # no stripes on the belly
    stripe &= ~ear_spot
    stripe &= ~in_eye
    stripe |= rim_eye
    green &= ~near_eye
    # folds inside the mouth corners face into the head: no marks there
    inward = (head | jaw) & (np.sum(N * (P - np.array((0.0, -0.78, 0.95))), axis=1) < 0)
    stripe &= ~inward
    green &= ~inward
    green = (green & ~stripe) | ear_spot

    # blue: eyes, nose, lip line (head only)
    blue = in_eye.astype(float)
    nose = head & (Y < -.908) & (Z > .886) & (Z < .923-.12*AX) & (AX < .041+.83*(Z-.92))
    nose &= ~((AX > .021) & (Z < .91) & (Z > .893 + .31*AX))
    blue = np.where(nose & (blue == 0), 2 / 3, blue)
    for sx in (1, -1):
        pts = [np.array((p[0] * sx, p[1], p[2])) for p in spec.LIP]
        for a, b in zip(pts, pts[1:]):
            t, dd = seg_param(P, a, b)
            blue = np.where(head & (t >= -0.05) & (t <= 1.05) & (dd < 0.0075) & (blue == 0), 1 / 3, blue)

    # Leave the lip line dark under a copper nose.
    stripe &= ~((blue > .5) & (blue < .8))
    # Hand-placed pools of light on the moving skin. The renderer combines this
    # relief with actual sunlight. Tufts follow the sweep of the flank.
    def wash(y, z, ry, rz):
        return np.exp(-((Y-y)/ry)**2 - ((Z-z)/rz)**2)
    relief = .28 + .48*np.clip((Z-.51)/.54, 0, 1)
    relief += .42*wash(-.34,.88,.135,.21) - .22*wash(-.13,.77,.08,.18)
    relief += .14*wash(.69,.94,.26,.19) - .16*wash(.45,.78,.12,.16)
    relief += .12*N[:,2] - .10*N[:,1]
    relief = np.where(legF | legB, .42 + .26*N[:,2] - .23*N[:,1], relief)
    # Raking light down the front of the cannon bone onto the toes.
    relief += legF * (.18 + .22*np.clip(-N[:,1]+.16,0,1))
    # Cream inside the legs and under the ribs sits in deep reflected shade.
    relief = np.where(green & (legF | legB | body), .10 + .19 * relief, relief)
    relief = np.where(foot, .84+.28*N[:,2]-.18*N[:,1], relief)
    # The cheek tucks into shadow below the eye. Brighten only the outer
    # ruff and the high planes rather than every pale hair on the face.
    plane = .30 + .27*N[:,2] - .15*N[:,1] + .22*np.clip((AX-.095)/.045,0,1)
    plane += .31*wash(-.823,1.102,.066,.045) - .24*wash(-.834,.978,.083,.035)
    plane += .13*wash(-.896,.94,.046,.047) - .21*wash(-.907,.894,.066,.033)
    relief = np.where(head | ears | jaw, plane, relief)
    relief[eyebrow | crescent] = .98
    relief[beard] = .66 + .20*np.sin(204*Z - 108*Y)[beard]
    relief[jaw] += .27
    relief[head & (Z < .9) & green] += .12
    relief = np.where(tail, .57+.36*N[:,2], relief)
    grain = np.sin(174*Z + 56*Y + 6*np.sin(13*Y+9*X)) * np.cos(117*Y - 70*X)
    relief = np.clip(relief + .19*grain, 0, 1)
    # The mask is Non-Color. Reserve a guard interval on either
    # side of the palette boundary so filtering doesn't flip whole patches.
    value = np.where(green, .57, .02) + .41 * relief
    value = np.round(value*96)/96
    # Pack a second, finer comb into the unused interval below the stripe
    # threshold. Both the strokes and the broken edges travel with the skin.
    angle = 298*Z - 83*Y + 76*X + 3*np.sin(35*Y-14*Z)
    lock = np.sin(angle)*np.cos(147*Y+142*X+32*Z)
    edge = np.clip(.5 + .5*lock,0,1)
    pigment = np.where(stripe, 1., np.round(12*edge)*.025)
    # Iris coordinates give the shader a stable pupil and lid at any scale.
    pigment[in_eye] = .2 + .19*iris_x[in_eye]
    value[in_eye] = .5 - .48*iris_y[in_eye]
    c = cap.astype(bool)
    return np.where(c, 0, pigment), np.where(c, 0, value), np.where(c, 0, blue)
