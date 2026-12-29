#!/usr/bin/env python3
"""Builds the tank crewman, his pistol and his grenade as .glb files.

The body, skeleton and skinning weights come from MakeHuman, whose assets are CC0 (public domain):
    git clone --depth 1 https://github.com/makehumancommunity/makehuman
    python3 make_person.py makehuman/makehuman/data ../../game/models
The uniform, boots, helmet and weapons are made here. Needs numpy and scipy.
Metres, y up, facing -z, feet at 0. Bones have no rotation at rest, so poses are easy to compute.
"""
import json, struct, sys
import numpy as np
from scipy.ndimage import gaussian_filter
from scipy.spatial import cKDTree

DATA, OUT = sys.argv[1].rstrip('/') + '/', sys.argv[2].rstrip('/') + '/'
HEIGHT = 1.76
rng = np.random.default_rng(4)

def lin(*c): return np.array(c, float) / 255      # colors are stored as sRGB; the game sets vertex_color_is_srgb

# --- the body -------------------------------------------------------------------
V, VT, FACES, group = [], [], {}, ''
for line in open(DATA + '3dobjs/base.obj'):
    p = line.split()
    if not p: continue
    if p[0] == 'v': V.append([float(x) for x in p[1:4]])
    elif p[0] == 'vt': VT.append([float(x) for x in p[1:3]])
    elif p[0] == 'g': group = p[1]
    elif p[0] == 'f': FACES.setdefault(group, []).append([[int(x) - 1 for x in q.split('/')[:2]] for q in p[1:]])
V, VT = np.array(V), np.array(VT)
FACES = {k: np.array(f) for k, f in FACES.items()}

def target(name, much=1.0):
    for line in open(DATA + 'targets/' + name + '.target'):
        p = line.split()
        if len(p) == 4 and p[0] != '#': V[int(p[0])] += much * np.array([float(x) for x in p[1:]])

target('macrodetails/caucasian-male-young')
target('macrodetails/universal-male-young-averagemuscle-averageweight')
target('macrodetails/proportions/male-young-averagemuscle-averageweight-idealproportions', .6)
body_ids = np.unique(FACES['body'][:, :, 0])
low, high = V[body_ids, 1].min(), V[body_ids, 1].max()
V = (V - [0, low, 0]) * HEIGHT / (high - low) * [-1, 1, -1]      # turn round to face -z
SOLE = .022
V[:, 1] += SOLE

rig = json.load(open(DATA + 'rigs/default.mhskel'))
KEEP = {'root': 'hips', 'spine04': 'spine', 'spine02': 'chest', 'neck01': 'neck', 'head': 'head'}
for s in 'LR':
    KEEP.update({f'clavicle.{s}': f'clavicle.{s}', f'upperarm01.{s}': f'arm.{s}', f'lowerarm01.{s}': f'fore.{s}', f'wrist.{s}': f'hand.{s}',
                 f'upperleg01.{s}': f'thigh.{s}', f'lowerleg01.{s}': f'shin.{s}', f'foot.{s}': f'foot.{s}'})
    for f in range(1, 6):
        for k in range(1, 4): KEEP[f'finger{f}-{k}.{s}'] = f'f{f}{k}.{s}'

def kept(b):
    while b not in KEEP: b = rig['bones'][b]['parent']
    return b
def joint(b, end='head'): return V[rig['joints'][rig['bones'][b][end]]].mean(0)

BONES, HEADS, PARENT = [], [], []
def add_bone(b):
    n = KEEP[b]
    if n in BONES: return
    up = rig['bones'][b]['parent']
    if up: add_bone(kept(up))
    PARENT.append(BONES.index(KEEP[kept(up)]) if up else -1)
    BONES.append(n); HEADS.append(joint(b))
for b in KEEP: add_bone(b)
HEADS = np.array(HEADS)
W = np.zeros((len(V), len(BONES)))
for b, l in json.load(open(DATA + 'rigs/default_weights.mhw'))['weights'].items():
    k = BONES.index(KEEP[kept(b)])
    for i, x in l: W[i, k] += x
W /= np.maximum(W.sum(1, keepdims=True), 1e-9)
def bone(n): return HEADS[BONES.index(n)]
def share(w, *names): return sum(w[:, BONES.index(n)] for n in names)

class Mesh:
    """Four-sided faces with positions and texture places kept apart, so seams stay smooth."""
    def __init__(s, pos, w, faces, uv, uvf, color=None):
        s.p, s.w, s.f, s.uv, s.uvf = np.array(pos, float), np.array(w, float), np.array(faces, int), np.array(uv, float), np.array(uvf, int)
        s.c = np.ones((len(s.p), 3)) if color is None else np.array(color, float)
    @staticmethod
    def of(faces):
        ids, f = np.unique(faces[:, :, 0], return_inverse=True)
        t, tf = np.unique(faces[:, :, 1], return_inverse=True)
        return Mesh(V[ids], W[ids], f.reshape(-1, 4), VT[t], tf.reshape(-1, 4))
    def pick(s, keep):
        """Only the faces whose corners all pass."""
        f = keep[s.f].all(1)
        ids, nf = np.unique(s.f[f], return_inverse=True)
        t, tf = np.unique(s.uvf[f], return_inverse=True)
        return Mesh(s.p[ids], s.w[ids], nf.reshape(-1, 4), s.uv[t], tf.reshape(-1, 4), s.c[ids])
    def split(s):
        def cut(f, *arrays):
            e = np.sort(np.stack([f, np.roll(f, -1, 1)], 2).reshape(-1, 2), 1)
            u, inv = np.unique(e, axis=0, return_inverse=True)
            n = len(arrays[0]); mid = n + inv.reshape(-1, 4); cen = n + len(u) + np.arange(len(f))
            new = [np.concatenate([a, a[u].mean(1), a[f].mean(1)]) for a in arrays]
            q = np.concatenate([np.stack([f[:, k], mid[:, k], cen, mid[:, k - 1]], 1) for k in range(4)])
            return q, new
        s.f, (s.p, s.w, s.c) = cut(s.f, s.p, s.w, s.c)
        s.uvf, (s.uv,) = cut(s.uvf, s.uv)
        return s
    def edges(s):
        e = np.stack([s.f, np.roll(s.f, -1, 1)], 2).reshape(-1, 2)
        return e
    def border(s):
        e = np.sort(s.edges(), 1)
        u, n = np.unique(e, axis=0, return_counts=True)
        out = np.zeros(len(s.p), bool); out[u[n == 1].ravel()] = True
        return out
    def smooth(s, times, much=.5, hold=None, weights=False):
        e = np.unique(np.sort(s.edges(), 1), axis=0)
        free = np.ones((len(s.p), 1)) if hold is None else (~hold)[:, None].astype(float)
        n = np.bincount(e.ravel(), minlength=len(s.p))[:, None]
        for _ in range(times):
            for name in (['p', 'w'] if weights else ['p']):
                a = getattr(s, name); m = np.zeros_like(a)
                np.add.at(m, e[:, 0], a[e[:, 1]]); np.add.at(m, e[:, 1], a[e[:, 0]])
                setattr(s, name, a + (m / n - a) * much * free)
        return s
    def normals(s):
        a, b = s.p[s.f[:, 2]] - s.p[s.f[:, 0]], s.p[s.f[:, 3]] - s.p[s.f[:, 1]]
        fn = np.cross(a, b); n = np.zeros_like(s.p)
        for k in range(4): np.add.at(n, s.f[:, k], fn)
        return n / np.maximum(np.linalg.norm(n, axis=1, keepdims=True), 1e-12)
    def grow(s, d): s.p = s.p + s.normals() * np.asarray(d).reshape(-1, 1); return s
    def join(s, o):
        n, t = len(s.p), len(s.uv)
        return Mesh(np.vstack([s.p, o.p]), np.vstack([s.w, o.w]), np.vstack([s.f, o.f + n]), np.vstack([s.uv, o.uv]), np.vstack([s.uvf, o.uvf + t]), np.vstack([s.c, o.c]))

def rigid(name, n): w = np.zeros((n, len(BONES))); w[:, BONES.index(name)] = 1; return w
def grid(points, w, color, closed=True, flip=False, tile=1.0):
    """A sheet from rows of points; closed joins the ends of each row."""
    r, c = points.shape[:2]
    i = np.arange(r * c).reshape(r, c)
    j = np.roll(i, -1, 1) if closed else i[:, 1:]
    a = i if closed else i[:, :-1]
    f = np.stack([a[:-1], j[:-1], j[1:], a[1:]], -1).reshape(-1, 4)
    if flip: f = f[:, ::-1]
    p = points.reshape(-1, 3)
    uv = np.stack([np.tile(np.linspace(0, tile, c), r), np.repeat(np.linspace(0, tile * r / c, r), c)], 1)
    w = rigid(w, len(p)) if isinstance(w, str) else w
    return Mesh(p, w, f, uv, f, np.tile(color, (len(p), 1)))
def noise(p, size, seed):
    r = np.random.default_rng(seed); out = 0
    for k in range(6):
        d = r.normal(size=3); d /= np.linalg.norm(d)
        out = out + np.sin(p @ d * 2 * np.pi / size * r.uniform(.7, 1.4) + r.uniform(0, 7) + 1.3 * np.sin(p @ np.roll(d, 1) * 2 * np.pi / size * .8 + k))
    return out / 6

def box(center, size, name, color, turn=0.0, round_=.25):
    """A box with rounded edges."""
    n = 5; g = np.array([-1, -.8, 0, .8, 1.]); m = None; s = np.array(size) / 2; rad = s.min() * round_ * 2
    for ax in range(3):
        for sg in (-1, 1):
            a, b2 = np.meshgrid(g, g, indexing='ij'); q = np.zeros((n, n, 3)); q[..., ax] = sg; q[..., (ax + 1) % 3] = a; q[..., (ax + 2) % 3] = b2
            q = np.sign(q) * np.abs(q) ** .6 * s if False else q * s
            core = np.clip(q, -(s - rad), s - rad); dq = q - core; L = np.linalg.norm(dq, axis=-1, keepdims=True)
            q = core + dq / np.maximum(L, 1e-9) * np.minimum(L, rad)
            k = grid(q, name, color, closed=False, flip=sg < 0)
            m = k if m is None else m.join(k)
    ca, sa = np.cos(turn), np.sin(turn)
    m.p = m.p @ np.array([[1, 0, 0], [0, ca, sa], [0, -sa, ca]]) + np.array(center)
    return m
parts = {}
# --- skin: head, neck and hands ----------------------------------------------------
skin = Mesh.of(FACES['body'])
eye_l, eye_r = Mesh.of(FACES['helper-l-eye']), Mesh.of(FACES['helper-r-eye'])
eye = eye_l.p.mean(0) * [0, 1, 1]
eye_x = abs(eye_l.p.mean(0)[0])
hands = sum(share(skin.w, *[n for n in BONES if n.endswith(s) and (n[0] == 'f' and n[1].isdigit() or n.startswith('hand'))]) for s in 'LR')
fore = share(skin.w, 'fore.L', 'fore.R')
near_wrist = np.minimum(np.linalg.norm(skin.p - bone('hand.L'), axis=1), np.linalg.norm(skin.p - bone('hand.R'), axis=1)) < .075
top = (skin.p[:, 1] > bone('neck')[1] - .035) & (abs(skin.p[:, 0]) < .1)
skin = skin.pick(top | (hands > .4) | (near_wrist & (fore > .1)))
p = skin.p; d = p - eye; x = abs(p[:, 0])
face = p[:, 1] > bone('neck')[1]
tone = np.tile(lin(196, 146, 118), (len(p), 1))
def tint(mask, color, much): tone[:] = tone + (color - tone) * (np.clip(mask, 0, 1) * much)[:, None]
blob = lambda c, r: np.exp(-(((p * [0, 1, 1] + x[:, None] * [1, 0, 0]) - c) ** 2 / np.array(r) ** 2).sum(1))
tint(blob(eye + [.04, -.04, -.01], [.02, .02, .04]), lin(186, 104, 86), .45)          # cheeks
tint(blob(eye + [0, -.045, -.05], [.014, .014, .03]), lin(190, 104, 84), .5)            # nose
mouth = share(skin.w, 'head') * blob(eye + [0, -.077, -.03], [.022, .0065, .04])
tint(mouth * 1.3, lin(150, 82, 74), .8)
tint(blob(eye + [.018, -.09, 0], [.05, .028, .08]) * face, lin(120, 98, 88), .35)      # shaved beard
brow = np.exp(-((d[:, 1] - .021 + (x - eye_x) ** 2 * 5) / .0052) ** 2) * (x > .013) * (x < eye_x + .026) * (d[:, 2] < .03)
tint(brow * 1.4, lin(58, 40, 28), .9)
tint(blob(eye + [eye_x, 0, 0], [.02, .009, .02]), lin(150, 100, 84), .45)               # eyelids
tone *= (1 + .07 * noise(p, .02, 1) + .05 * noise(p, .006, 2))[:, None]
skin.c = tone
parts['skin'] = skin
for e in (eye_l, eye_r):
    n = e.p - e.p.mean(0); n /= np.linalg.norm(n, axis=1, keepdims=True)
    f = -n[:, 2]
    n = e.p - e.p.mean(0); n /= np.linalg.norm(n, axis=1, keepdims=True); f = -n[:, 2]
    e.c = np.where((f > .975)[:, None], lin(8, 7, 7), np.where((f > .885)[:, None], lin(74, 88, 92), lin(205, 196, 188)))
parts['eyes'] = eye_l.join(eye_r)

# --- coverall and boots, from the clothing layer of the body ------------------------
suit = Mesh.of(FACES['helper-tights']).split()
suit.smooth(3, weights=True, hold=suit.border())
BOOT = .27
cloth = suit.pick(suit.p[:, 1] > BOOT - .03)
arm = share(cloth.w, 'arm.L', 'arm.R', 'fore.L', 'fore.R')
leg = share(cloth.w, 'thigh.L', 'thigh.R', 'shin.L', 'shin.R')
trunk = np.clip(1 - arm - leg, 0, 1)
cloth.smooth(6, hold=cloth.border())
def near(names, r): return sum(np.exp(-(np.linalg.norm(cloth.p - bone(n), axis=1) / r) ** 2) for n in names)
wrist = near(['hand.L', 'hand.R'], .05)
blouse = np.exp(-((cloth.p[:, 1] - BOOT - .035) / .035) ** 2)
waist = np.exp(-((cloth.p[:, 1] - bone('spine')[1] - .0) / .03) ** 2) * trunk
cloth.grow(.017 + .006 * trunk + .008 * leg - .007 * wrist + .016 * blouse - .012 * waist)
arm, leg = share(cloth.w, 'arm.L', 'arm.R', 'fore.L', 'fore.R'), share(cloth.w, 'thigh.L', 'thigh.R', 'shin.L', 'shin.R')
trunk = np.clip(1 - arm - leg, 0, 1)
bends = near(['fore.L', 'fore.R'], .09) + near(['shin.L', 'shin.R'], .12) + near(['thigh.L', 'thigh.R', 'arm.L', 'arm.R'], .1) * .8 + np.exp(-((cloth.p[:, 1] - bone('spine')[1]) / .07) ** 2) * trunk
def ridge(q, size, seed): return (1 - abs(noise(q, size, seed)) * 2.4).clip(-.6, 1)
stretched = cloth.p * [1.0, 1.7, 1.0]                                                  # folds run more across than along
fold = ridge(stretched, .17, 5) * .0042 + ridge(stretched, .08, 6) * .0026 * (0.4 + bends)
cloth.grow(fold * (.55 + .8 * bends.clip(0, 1.2)))
q = cloth.p
shade = 1 + .035 * noise(q, .3, 8) + fold * 13
front = (cloth.normals()[:, 2] < -.2)
dirt = np.exp(-((q[:, 1] - .3) / .2) ** 2) * .35 + near(['shin.L', 'shin.R'], .09) * .25 + near(['hand.L', 'hand.R'], .1) * .3
shade *= 1 - dirt * (.5 + .5 * noise(q, .09, 11)).clip(0, 1)
cloth.c = np.repeat(shade.clip(.25, 1.5)[:, None], 3, 1) * .86
cloth.uv *= 14
# collar: the open edge at the neck, folded outward
def loop(mesh, keep):
    e = mesh.edges(); s = np.sort(e, 1); u, inv, n = np.unique(s, axis=0, return_inverse=True, return_counts=True)
    e = e[(n[inv.ravel()] == 1) & keep[e].all(1)]
    nxt = dict(e.tolist()); start = e[0, 0]; out = [start]
    while nxt[out[-1]] != start: out.append(nxt[out[-1]])
    return np.array(out)
ring = loop(cloth, cloth.p[:, 1] > bone('neck')[1] - .06)
base = cloth.p[ring]; mid = base.mean(0); outward = (base - mid) * [1, 0, 1]; outward /= np.linalg.norm(outward, axis=1, keepdims=True)
tall = .034 - .012 * (-outward[:, 2]).clip(0, 1)
rows = np.stack([base, base + outward * .003 + np.outer(tall * .6, [0, 1, 0]), base + outward * .007 + np.outer(tall, [0, 1, 0]), base + outward * .014 + np.outer(tall * .92, [0, 1, 0]),
                 base + outward * .021 + np.outer(tall * .35, [0, 1, 0]), base + outward * .027 - np.outer(tall * .25, [0, 1, 0])])
collar = grid(rows, np.tile(cloth.w[ring], (6, 1)), np.ones(3) * .74, tile=6)
cloth_all = cloth.join(collar)
# pockets, their flaps and the covered buttons in front: patches that lie on the cloth
fr = np.where(front & (trunk > .5))[0]; ftree = cKDTree(q[fr][:, :2]); qn = cloth.normals()
def patch(x0, x1, y0, y1, lift, bright, nx=12, ny=14):
    X, Y = np.meshgrid(np.linspace(x0, x1, nx), np.linspace(y0, y1, ny)); at = np.stack([X, Y], -1)
    far, k = ftree.query(at, 10); w = 1 / (far + .004) ** 2; w /= w.sum(-1, keepdims=True); k = fr[k]
    z = (q[k][..., 2] * w).sum(-1); nn = (qn[k] * w[..., None]).sum(-2); nn /= np.linalg.norm(nn, axis=-1, keepdims=True)
    e = np.minimum(np.minimum(np.arange(nx), np.arange(nx)[::-1])[None], np.minimum(np.arange(ny), np.arange(ny)[::-1])[:, None])
    pts = np.concatenate([at, z[..., None]], -1) + nn * np.where(e == 0, -.003, lift)[..., None]
    m = grid(pts, (cloth.w[k] * w[..., None]).sum(-2).reshape(-1, len(BONES)), np.ones(3) * bright, closed=False, tile=(x1 - x0) * 20)
    m.c = m.c * np.select([e == 0, e == 1, e == 2], [.45, .8, .93], 1.0).reshape(-1, 1)
    return m
chest = bone('chest')[1] + .06; low_front = bone('hips')[1] - .01
for s in (-1, 1):
    a, b2 = sorted((s * .042, s * .132))
    cloth_all = cloth_all.join(patch(a, b2, chest - .06, chest + .05, .004, .86)).join(patch(a - .002, b2 + .002, chest + .018, chest + .055, .0085, .92, ny=8)).join(box([s * .087, chest + .027, 0], [.011, .011, .005], 'chest', np.ones(3) * .3))
    k = ftree.query([s * .087, chest + .027])[1]; cloth_all.p[-150:, 2] += q[fr[k], 2] - .0105
cloth_all = cloth_all.join(patch(-.017, .017, low_front, bone('neck')[1] - .045, .0055, .9, nx=9, ny=60))
parts['cloth'] = cloth_all

boots = suit.pick(suit.p[:, 1] < BOOT + .03)
boots.smooth(10, hold=boots.border())
shaft = np.clip((boots.p[:, 1] - .12) / .1, 0, 1)
boots.grow(.010 + .009 * shaft)
b = boots.p
b[:, 1] = np.maximum(b[:, 1], 0)
sole = b[:, 1] < SOLE + .006
n = boots.normals()
b[sole] += (n * [1, 0, 1])[sole] * .005
lace = (abs(np.sin(b[:, 1] * 2 * np.pi / .022)) > .8) & (n[:, 2] < -.55) & (b[:, 1] > .075) & (b[:, 1] < .25)
boots.c = np.where(sole[:, None], lin(26, 24, 22), lin(58, 42, 30) * (1 + .25 * noise(b, .05, 14) + .35 * lace)[:, None])
boots.c[b[:, 1] < .07] *= .8
boots.uv *= 8
parts['boots'] = boots

# --- helmet: a padded cap with ear cups, shaped over the real head --------------------
head = Mesh.of(FACES['body']); head = head.pick(head.p[:, 1] > eye[1] - .11)
c = np.array([0, eye[1] + .028, head.p[:, 2].min() * .45 + head.p[:, 2].max() * .55])
r = head.p - c; dist = np.linalg.norm(r, axis=1); tree = cKDTree(r / dist[:, None])
ROWS, COLS = 26, 56
th = np.arange(COLS) / COLS * 2 * np.pi                          # 0 = front, a quarter = the person's left (-x)
ahead = np.cos(th)
limit = np.radians(np.interp(ahead, [-1, -.5, .1, .45, .62, 1], [122, 125, 128, 118, 74, 70]))
phi = np.linspace(.0, 1, ROWS)[:, None] * limit[None] + .012
dirs = np.stack([-np.sin(phi) * np.sin(th), np.cos(phi), -np.sin(phi) * np.cos(th)], -1)
R = np.array([[dist[k].max() if len(k) else np.nan for k in row] for row in [tree.query_ball_point(d, .13) for d in dirs]], dtype=float)
R = np.where(np.isnan(R), np.nanmean(R), R)
R = gaussian_filter(R, [2.2, 3.0], mode=['nearest', 'wrap'])
pt = dirs * R[..., None]
rolls = abs(np.cos(pt[..., 0] * np.pi / .036)) ** .55
crown = np.clip((np.radians(82) - phi) / .5, 0, 1)
side = np.exp(-(((np.abs(np.angle(np.exp(1j * (th - np.pi / 2)))) / .42)[None] ** 2) + ((phi - np.radians(101)) / .36) ** 2)) + np.exp(-(((np.abs(np.angle(np.exp(1j * (th + np.pi / 2)))) / .42)[None] ** 2) + ((phi - np.radians(101)) / .36) ** 2))
thick = .010 + .010 * rolls * crown + .016 * np.clip(side * 1.5, 0, 1)
shell = c + dirs * (R + thick)[..., None]
edge = c + dirs[-1:] * (R[-1:] + .002)[..., None]
shell = np.concatenate([shell, (shell[-1:] + edge) / 2 - dirs[-1:] * 0 + (dirs[-1:] - dirs[-2:-1]) * .06, edge])
leather = np.ones(3)
helmet = grid(shell, 'head', leather, flip=True, tile=5)
dark = np.concatenate([1 - .45 * crown * (1 - rolls), np.full((2, COLS), .55)]).ravel()
helmet.c = helmet.c * (dark * (1 + .1 * noise(helmet.p, .03, 21)))[:, None]
parts['helmet'] = helmet

# --- belt, holster, chin strap, goggles ----------------------------------------------
def band(y0, y1, thick, name, color, source, steps=56, tilt=0.0):
    a = np.arange(steps) / steps * 2 * np.pi
    m = source[(source[:, 1] > y0) & (source[:, 1] < y1)]; mid = np.array([m[:, 0].mean(), 0, (m[:, 2].min() + m[:, 2].max()) / 2])
    f = m - mid; ang = np.arctan2(f[:, 0], -f[:, 2]); far = np.hypot(f[:, 0], f[:, 2])
    r = np.array([np.median(far[np.abs(np.angle(np.exp(1j * (ang - t)))) < .13]) for t in a])
    r = gaussian_filter(r, 1.5, mode='wrap')
    rows = []
    for y, k in ((y0, -.004), (y0, thick), (y1, thick), (y1, -.004)):
        rows.append(np.stack([mid[0] + np.sin(a) * (r + k), np.full(steps, y) + tilt * -np.cos(a), mid[2] - np.cos(a) * (r + k)], 1))
    return grid(np.array(rows), name, color, tile=8, flip=True), mid, r
wy = bone('spine')[1] - .03
torso = cloth.p[(share(cloth.w, 'hips', 'spine', 'chest') > .6)]
belt, mid, r = band(wy - .022, wy + .022, .008, 'hips', lin(92, 58, 34), torso)
belt.w = np.zeros_like(belt.w); belt.w[:, BONES.index('hips')] = .55; belt.w[:, BONES.index('spine')] = .45
buckle = box([mid[0], wy, mid[2] - r[0] - .007], [.05, .052, .008], 'hips', lin(150, 128, 70))
hip = r[56 // 4]
holster = box([mid[0] + hip + .03, wy - .09, mid[2] - .015], [.036, .16, .085], 'hips', lin(80, 50, 30), turn=.1).join(box([mid[0] + hip + .034, wy - .035, mid[2] - .015], [.036, .06, .096], 'hips', lin(96, 62, 38)))
pouch = box([mid[0] - hip * .72, wy - .03, mid[2] - r[56 * 7 // 8] * .72], [.075, .075, .035], 'hips', lin(88, 56, 34))
parts['leather'] = belt.join(holster).join(pouch)
gy = c[1] + .062
gog, gm, gr = band(gy - .011, gy + .011, .004, 'head', lin(34, 30, 27), np.asarray(shell).reshape(-1, 3), tilt=.012)
parts['leather'] = parts['leather'].join(gog)
for s in (-1, 1): parts['leather'] = parts['leather'].join(box([s * .036, gy + .013, gm[2] - gr[2] - .012], [.062, .044, .03], 'head', lin(38, 33, 29), turn=.35, round_=.5))
glass = None
for s in (-1, 1):
    g = box([s * .036, gy + .017, gm[2] - gr[2] - .0265], [.048, .031, .008], 'head', lin(30, 42, 46), turn=.35, round_=.5); glass = g if glass is None else glass.join(g)
parts['glass'] = glass
parts['metal'] = buckle
print('height %.2f, eyes %.2f' % (max(m.p[:, 1].max() for m in parts.values()), eye[1]))

# --- files --------------------------------------------------------------------------
class Glb:
    def __init__(s): s.bin = b''; s.j = {'asset': {'version': '2.0'}, 'scene': 0, 'scenes': [{'nodes': []}], 'nodes': [], 'meshes': [], 'materials': [], 'accessors': [], 'bufferViews': []}
    def data(s, a, kind, ctype, target=None, norm=False):
        raw = a.tobytes(); s.bin += b'\0' * (-len(s.bin) % 4); v = {'buffer': 0, 'byteOffset': len(s.bin), 'byteLength': len(raw)}
        if target: v['target'] = target
        s.bin += raw; s.j['bufferViews'].append(v)
        acc = {'bufferView': len(s.j['bufferViews']) - 1, 'componentType': ctype, 'count': len(a), 'type': kind}
        if norm: acc['normalized'] = True
        if kind == 'VEC3' and ctype == 5126: acc['min'], acc['max'] = a.min(0).tolist(), a.max(0).tolist()
        s.j['accessors'].append(acc); return len(s.j['accessors']) - 1
    def material(s, name, rough, metal=0.0, two=False):
        for i, m in enumerate(s.j['materials']):
            if m['name'] == name: return i
        s.j['materials'].append({'name': name, 'doubleSided': two, 'pbrMetallicRoughness': {'roughnessFactor': rough, 'metallicFactor': metal}}); return len(s.j['materials']) - 1
    def mesh(s, name, some, skinned):
        prims = []
        for key, m in some.items():
            n = m.normals(); pair = np.stack([m.f.ravel(), m.uvf.ravel()], 1); u, inv = np.unique(pair, axis=0, return_inverse=True); f = inv.reshape(-1, 4)
            i, t = u[:, 0], u[:, 1]
            a = {'POSITION': s.data(m.p[i].astype('<f4'), 'VEC3', 5126, 34962), 'NORMAL': s.data(n[i].astype('<f4'), 'VEC3', 5126, 34962), 'TEXCOORD_0': s.data(m.uv[t].astype('<f4'), 'VEC2', 5126, 34962),
                 'COLOR_0': s.data(np.hstack([(m.c[i].clip(0, 1) * 65535), np.full((len(i), 1), 65535)]).astype('<u2'), 'VEC4', 5123, 34962, True)}
            if skinned:
                w = m.w[i]; o = np.argsort(-w, 1)[:, :4]; ww = np.take_along_axis(w, o, 1); ww /= ww.sum(1, keepdims=True)
                a['JOINTS_0'] = s.data(o.astype('u1'), 'VEC4', 5121, 34962); a['WEIGHTS_0'] = s.data(ww.astype('<f4'), 'VEC4', 5126, 34962)
            tri = np.concatenate([f[:, [0, 1, 2]], f[:, [0, 2, 3]]]).ravel().astype('<u4')
            rough, metal, two = LOOK[key]
            prims.append({'attributes': a, 'indices': s.data(tri, 'SCALAR', 5125, 34963), 'material': s.material(key, rough, metal, two)})
            print('  %s/%s: %d triangles' % (name, key, len(tri) // 3))
        s.j['meshes'].append({'name': name, 'primitives': prims}); return len(s.j['meshes']) - 1
    def save(s, path):
        s.bin += b'\0' * (-len(s.bin) % 4); s.j['buffers'] = [{'byteLength': len(s.bin)}]
        j = json.dumps(s.j, separators=(',', ':')).encode(); j += b' ' * (-len(j) % 4)
        open(path, 'wb').write(struct.pack('<III', 0x46546C67, 2, 28 + len(j) + len(s.bin)) + struct.pack('<II', len(j), 0x4E4F534A) + j + struct.pack('<II', len(s.bin), 0x004E4942) + s.bin)
        print(path, (28 + len(j) + len(s.bin)) // 1024, 'KB')
LOOK = {'skin': (.55, 0, False), 'eyes': (.12, 0, False), 'cloth': (.92, 0, True), 'boots': (.6, 0, True), 'helmet': (.65, 0, True), 'leather': (.6, 0, True), 'glass': (.08, .2, True), 'metal': (.35, .9, True),
        'steel': (.38, .85, True), 'grip': (.7, 0, True), 'iron': (.62, .45, True)}

g = Glb(); g.j['nodes'] = [{'name': 'Person', 'children': []}]; g.j['scenes'][0]['nodes'] = [0]; first = 1
for i, n in enumerate(BONES):
    g.j['nodes'].append({'name': n.replace('.', '_'), 'translation': (HEADS[i] - (HEADS[PARENT[i]] if PARENT[i] >= 0 else 0)).tolist(), 'children': [first + k for k in range(len(BONES)) if PARENT[k] == i]})
for n in g.j['nodes']:
    if not n['children'] and n['name'] != 'Person': del n['children']
inv = np.tile(np.eye(4), (len(BONES), 1, 1)); inv[:, :3, 3] = -HEADS
g.j['skins'] = [{'joints': list(range(first, first + len(BONES))), 'skeleton': first, 'inverseBindMatrices': g.data(inv.transpose(0, 2, 1).astype('<f4').reshape(-1, 16), 'MAT4', 5126)}]
arms_c = share(cloth.w, *[n for n in BONES if n.startswith(('arm', 'fore', 'hand'))]) > .55
ALL_HANDS = [n for n in BONES if n.startswith(('fore', 'hand')) or n[0] == 'f' and n[1].isdigit()]
arms = {'skin': skin.pick(share(skin.w, *ALL_HANDS) > .5), 'cloth': cloth.pick(arms_c)}
nodes = []
for name, some in (('body', parts), ('arms', arms)):
    g.j['nodes'].append({'name': name, 'mesh': g.mesh(name, some, True), 'skin': 0}); nodes.append(len(g.j['nodes']) - 1)
g.j['nodes'][0]['children'] = [first] + nodes
g.save(OUT + 'person.glb')

# --- the pistol: grip at the origin, barrel along -z, 20 cm long -----------------------
B = lambda c, s, col, turn=0.0, rd=.18: box(c, s, 'hips', col, turn, rd)
black, blue = lin(40, 41, 44), lin(58, 60, 64)
def tube(z0, z1, r0, r1, y, col, steps=20):
    a = np.arange(steps) / steps * 2 * np.pi; ringp = lambda z, r: np.stack([np.cos(a) * r, y + np.sin(a) * r, np.full(steps, z)], 1)
    return grid(np.array([ringp(z0, 1e-4), ringp(z0, r0), ringp(z1, r1), ringp(z1, 1e-4)]), 'hips', col, tile=2)
steel = B([0, .062, -.055], [.026, .029, .192], blue)                                           # slide
for k in range(9): steel = steel.join(B([0, .062, .019 + k * .0028], [.0272, .024, .0012], black, 0, .05))       # grooves for the hand
steel = steel.join(tube(-.158, -.12, .0068, .0068, .060, black)).join(B([0, .042, -.045], [.022, .016, .15], black))
steel = steel.join(B([0, .079, .03], [.012, .006, .006], black)).join(B([0, .0795, -.142], [.004, .007, .012], black)).join(B([0, .066, .046], [.009, .022, .012], black, -.5))
guard = np.linspace(0, np.pi, 14)
bow = np.stack([np.stack([np.full(4, 0) + np.array([-.005, .005, .005, -.005]), .034 - np.sin(t) * (.030 + np.array([0, 0, .003, .003])), -.033 + np.cos(t) * (.024 + np.array([0, 0, .003, .003]))], 1) for t in guard])
steel = steel.join(grid(bow, 'hips', black)).join(B([0, .022, -.028], [.006, .02, .005], blue, .25))
steel = steel.join(B([0, -.012, .021], [.022, .098, .042], black, .2))
grip = B([0, -.012, .021], [.031, .082, .038], lin(62, 38, 24), .2, .3)
lines = np.sin(grip.p[:, 1] * 2 * np.pi / .0055) ; grip.c *= (1 + .25 * lines)[:, None]
g = Glb(); g.j['nodes'] = [{'name': 'Pistol', 'mesh': g.mesh('pistol', {'steel': steel, 'grip': grip}, False)}]; g.j['scenes'][0]['nodes'] = [0]; g.save(OUT + 'pistol.glb')

# --- the grenade: a ribbed iron egg with a lever, 11 cm tall ------------------------------
a = np.arange(32) / 32 * 2 * np.pi; t = np.linspace(.02, np.pi - .02, 30)
rad = .0285 * np.sin(t) ** .75; y = -np.cos(t) * .042
cut = 1 - .10 * (np.abs(np.sin(a * 4))[None] < .22) * (np.sin(t) > .45)[:, None] - .10 * ((np.abs(np.sin((y + .042) * np.pi / .017)) < .25) & (np.sin(t) > .45))[:, None]
egg = grid(np.stack([np.cos(a)[None] * rad[:, None] * cut, np.tile(y[:, None], (1, 32)), np.sin(a)[None] * rad[:, None] * cut], -1), 'hips', lin(66, 72, 44), flip=True)
egg.c *= np.where(cut.reshape(-1, 1) < .95, .55, 1)
cap = B([0, .047, 0], [.018, .024, .018], lin(120, 112, 88)).join(B([.014, .048, 0], [.028, .005, .010], lin(120, 112, 88))).join(B([.029, .015, 0], [.004, .066, .011], lin(120, 112, 88)))
g = Glb(); g.j['nodes'] = [{'name': 'Grenade', 'mesh': g.mesh('grenade', {'iron': egg, 'steel': cap}, False)}]; g.j['scenes'][0]['nodes'] = [0]; g.save(OUT + 'grenade.glb')

# --- the wrench for repairs: held at the origin, 26 cm, pointing along -z ------------------
w = B([0, 0, -.05], [.006, .018, .20], lin(150, 152, 156), 0, .4).join(B([0, .004, -.165], [.010, .046, .030], lin(150, 152, 156), 0, .4))
w = w.join(B([0, .021, -.190], [.010, .013, .030], lin(165, 167, 170), .25, .4)).join(B([0, -.014, -.190], [.010, .013, .030], lin(165, 167, 170), -.25, .4)).join(B([0, 0, .055], [.010, .032, .030], lin(150, 152, 156), 0, .5))
g = Glb(); g.j['nodes'] = [{'name': 'Wrench', 'mesh': g.mesh('wrench', {'steel': w}, False)}]; g.j['scenes'][0]['nodes'] = [0]; g.save(OUT + 'wrench.glb')
