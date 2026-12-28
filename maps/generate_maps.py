"""Generate ten tank-battle maps: heightmap, ground types, obstacles, spawns, preview.

Each map tries seeds until it passes: both teams reach the centre, travel times
differ by at most 8%, and each team still has a second route if the first is shut.
Usage: python generate_maps.py [output_dir]
"""
import json, sys, pathlib
import numpy as np
from PIL import Image
from scipy.ndimage import gaussian_filter, binary_dilation, distance_transform_edt as edt
from skimage.graph import MCP_Geometric
import matplotlib; matplotlib.use("Agg")
import matplotlib.pyplot as plt

N = 513
ROAD, GRASS, MUD, SHALLOW, DEEP, SAND, SNOW, ICE, ROCK = range(9)
GROUND = ["road", "grass", "mud", "shallow_water", "deep_water", "sand", "snow", "ice", "rock"]
SPEED = np.array([1, .8, .45, .4, 0, .65, .6, .7, .7])   # share of top speed; 0 = impassable
COLOR = np.array([[178,164,136],[120,142,78],[104,84,58],[112,158,168],[44,88,118],
                  [214,188,134],[228,232,236],[176,206,222],[138,130,120]]) / 255
MAX_SLOPE = 30.0          # degrees a tank can climb
MEDIUM_MS = 45 / 3.6      # medium tank top speed, m/s
RED, BLUE, MID = (.09, .5), (.91, .5), (.5, .5)   # x, y as share of map size
Y, X = np.mgrid[0:1:N*1j, 0:1:N*1j]

class Map:
    def __init__(s, size, seed, fn, base=GRASS):
        s.size, s.cell, s.rng = size, size / (N - 1), np.random.default_rng(seed)
        s.h = np.zeros((N, N)); s.g = np.full((N, N), base); s.buildings = []; s.trees = np.zeros((N, N), bool)
        s.built = np.zeros((N, N), bool)
        w = {town: 0, river: 14}.get(fn, 30)     # metres roads wander from their plan line
        calm = np.clip((abs(X-.5) - .1)/.1, 0, 1) if fn is river else 1   # keep bridges straight
        s.wx, s.wy = (X + s.noise(75, w, 2)*calm/size, Y + s.noise(75, w, 2)*calm/size)
    def noise(s, scale, height, octaves=4):
        out = np.zeros((N, N))
        for o in range(octaves):
            n = gaussian_filter(s.rng.standard_normal((N, N)), scale / s.cell / 2**o, mode="wrap")
            out += n / n.std() * .45**o
        return out * height / 2
    def dist(s, pts):
        """metres to a polyline given in map shares"""
        for _ in range(3 if len(pts) > 2 else 0):    # round the corners
            pts = [pts[0]] + [(a[0]*(1-k)+b[0]*k, a[1]*(1-k)+b[1]*k) for a, b in zip(pts, pts[1:]) for k in (.25, .75)] + [pts[-1]]
        X, Y = s.wx, s.wy
        d = np.full((N, N), 9e9)
        for (ax, ay), (bx, by) in zip(pts, pts[1:]):
            vx, vy = bx-ax, by-ay
            t = np.clip(((X-ax)*vx + (Y-ay)*vy) / (vx*vx + vy*vy + 1e-12), 0, 1)
            d = np.minimum(d, np.hypot(X-ax-t*vx, Y-ay-t*vy))
        return d * s.size
    def flatten(s, d, r, fall):
        w = np.clip((r + fall - d) / fall, 0, 1); w = w*w*(3-2*w)
        s.h = s.h*(1-w) + gaussian_filter(s.h, max(r, 12)/s.cell)*w
    def road(s, pts, width=9, level=True):
        d = s.dist(pts)
        if level: s.flatten(d, width, 35)
        s.g[(d < width/2 + s.cell/2) & (s.g != DEEP)] = ROAD
        return d
    def house(s, x, y, w, l, ht):
        m = (abs(X-x)*s.size < w/2) & (abs(Y-y)*s.size < l/2)
        near = np.pad(np.zeros((1,1), bool), 0)
        if (s.g[binary_dilation(m, iterations=2)] == ROAD).any() or (s.g[m] == DEEP).any() or s.built[m].any(): return
        s.built |= m
        s.buildings.append(dict(x=round(x*s.size,1), y=round(y*s.size,1), width=round(w,1), length=round(l,1), height=round(ht,1)))
    def village(s, cx, cy, r, n, big=1):
        for _ in range(n):
            a, q = s.rng.uniform(0, 2*np.pi), r*np.sqrt(s.rng.uniform(.02, 1))
            w, l = s.rng.uniform(8, 17, 2)*big
            s.house(cx + q*np.cos(a)/s.size, cy + q*np.sin(a)/s.size, w, l, s.rng.uniform(5, 11))
    def forest(s, cover, scale=45):
        n = s.noise(scale, 2, 2); s.trees |= n > np.quantile(n, 1-cover)

def farmland(s):
    s.h = s.noise(150, 16); d = [s.road([(0,.5),(.3,.47),(.5,.5),(.7,.53),(1,.5)]), s.road([(.47,0),(.5,.5),(.54,1)])]
    s.forest(.07, 28)
    for k in range(1, 7):                       # hedgerows with gateways
        for line, along in ((abs(X-k/7), Y), (abs(Y-k/7+.02), X)):
            s.trees |= (line*s.size < 2.2) & ((along*s.size + 40*k) % 130 > 38)
    s.g[(s.noise(60, 2, 1) > 1.35) & (s.g == GRASS)] = MUD; s.village(.5, .5, 130, 45)
def town(s):
    s.h = s.noise(260, 7)
    for k in (.26,.38,.5,.62,.74): s.road([(k,.1),(k,.9)], 11); s.road([(0 if k==.5 else .2,k),(1 if k==.5 else .8,k)], 11)
    for x in np.arange(.22,.8,.03):
        for y in np.arange(.13,.89,.036):
            if s.rng.random() < .72 and np.hypot(x-.5,y-.5) > .055: s.house(x, y, s.rng.uniform(14,24), s.rng.uniform(14,28), s.rng.uniform(6,18))
    s.g[(s.noise(35,2,2) > 1.3) & (s.g == GRASS)] = ROCK
def dunes(s):
    s.g[:] = SAND; w = s.noise(220, 90, 2)
    p = ((X*s.size*.8 + Y*s.size*.35 + w) / 170) % 1
    s.h = gaussian_filter(np.where(p < .72, p/.72, (1-p)/.28), 14/s.cell)*17 + s.noise(300, 14)
    s.g[s.noise(90,2,2) > 1.5] = ROCK; s.road([(0,.62),(.3,.58),(.5,.5),(.7,.42),(1,.38)]); s.village(.5,.5,75,14)
def frozen(s):
    s.g[:] = SNOW; s.h = s.noise(170, 26)
    lake = np.hypot((X-.5)*1.0, (Y-.5)*1.35)*s.size + s.noise(90, 45, 2)
    w = np.clip((lake-190)/130, 0, 1); s.h = s.h*w + s.h.min()*.35*(1-w); s.g[lake < 215] = ICE
    s.forest(.16); s.trees &= lake > 260; s.road([(0,.5),(.2,.24),(.5,.16),(.8,.24),(1,.5)]); s.road([(0,.5),(.2,.76),(.5,.85),(.8,.76),(1,.5)])
    s.village(.5,.17,70,14); s.village(.5,.84,70,14)
def mountain(s):
    s.h = s.noise(130, 26); lanes = [[(0,.5),(.2,.5),(.36,.45),(.5,.5),(.64,.55),(.8,.5),(1,.5)], [(.13,.5),(.27,.2),(.5,.14),(.73,.2),(.87,.5)], [(.13,.5),(.27,.82),(.5,.87),(.73,.82),(.87,.5)], [(.5,.14),(.5,.5),(.5,.87)]]
    d = np.min([s.dist(l) for l in lanes], 0); r = np.clip((d-38+s.noise(60, 22, 3)*np.clip((d-30)/40,0,1))/170, 0, 1); s.h += r**1.1*(75+s.noise(60, 22, 3))
    s.g[d > 75] = ROCK; [s.road(l, 14) for l in lanes]; s.forest(.12, 30); s.village(.5,.14,45,7)
def river(s):
    s.h = s.noise(170, 20); pts = [(.47+.06*np.sin(t*5.5), t) for t in np.linspace(-.05,1.05,40)]
    d = s.dist(pts); w = np.clip((d-20)/110, 0, 1); s.h = s.h*w + (s.h.min()*.5-2)*(1-w)
    s.g[d < 55] = MUD; s.g[d < 24] = DEEP
    for y in (.33,.7): s.g[(d < 24) & (abs(Y-y)*s.size < 24)] = SHALLOW       # fords
    for y in (.14,.5,.86):                                                  # bridges
        s.g[(d < 60) & (abs(Y-y)*s.size < 7)] = ROAD
        s.road([(.09,.5),(.28,y),(.5,y),(.72,y),(.91,.5)], 9)
    s.forest(.1); s.trees &= d > 45; s.village(.6,.5,85,18); s.village(.36,.5,70,13)
def forest(s):
    s.h = s.noise(140, 24); s.forest(.52, 32)
    t = [s.road(p, 10) for p in ([(0,.5),(.25,.4),(.5,.5),(.75,.6),(1,.5)], [(.12,.48),(.3,.15),(.6,.2),(.88,.48)], [(.12,.52),(.4,.8),(.7,.85),(.88,.52)], [(.45,.17),(.5,.5),(.55,.82)])]
    s.trees &= np.min(t,0) > 14
    for c in ((.28,.68),(.72,.3),(.5,.5)): s.trees &= np.hypot(X-c[0],Y-c[1])*s.size > 65
def coast(s):
    shore = (Y*s.size - .84*s.size) + s.noise(150, 50, 2)
    inland = np.clip((-shore-70)/60, 0, 1); inland = inland*inland*(3-2*inland)
    s.h = inland*(24 + s.noise(160, 14)) + np.clip(-shore, -30, 70)*.05
    s.g[shore > -75] = SAND; s.g[shore > 0] = SHALLOW; s.g[shore > 28] = DEEP
    s.road([(0,.5),(.3,.45),(.5,.5),(.7,.45),(1,.5)]); s.road([(.5,0),(.5,.5)]); s.forest(.08); s.trees &= shore < -130
    for x in (.24,.5,.76): s.road([(x,.5),(x+.02,.8)], 16)                    # ramps down to the beach
    s.village(.5,.47,110,26)
def marsh(s):
    s.h = s.noise(150, 5); n = s.noise(55, 2, 3); s.g[n > -.1] = MUD; s.g[n > .55] = SHALLOW; s.g[n > 1.45] = DEEP
    s.h -= np.clip(n+.1, 0, 2)*1.2
    for p in ([(0,.5),(.25,.56),(.5,.5),(.75,.44),(1,.5)], [(.12,.5),(.3,.2),(.7,.18),(.88,.5)], [(.12,.5),(.3,.82),(.7,.8),(.88,.5)]):
        d = s.dist(p); s.h += np.clip((22-d)/12, 0, 1)*2.2; s.g[d < 7] = ROAD
    s.forest(.1, 25); s.trees &= s.g != ROAD; s.village(.5,.5,60,9)
def quarry(s):
    s.h = s.noise(170, 12); r = np.hypot(X-.5, Y-.5)*s.size + s.noise(120, 24, 2)
    lvl = np.clip((r-105)/70, 0, 3); step = np.floor(lvl) + np.clip((lvl%1)*4.5-3.5, 0, 1); s.h += (step-3)*10
    s.g[r < 330] = ROCK; ramps = [[(.09,.5),(.36,.5),(.5,.5)], [(.91,.5),(.64,.5),(.5,.5)], [(.4,.06),(.46,.3),(.5,.5)], [(.6,.94),(.54,.7),(.5,.5)]]
    for p in ramps:
        d = s.dist(p); w = np.clip((34-d)/18, 0, 1); ramp = np.clip((r-105)/210, 0, 1)*30-30
        s.h = s.h*(1-w) + ramp*w; s.g[d < 9] = ROAD
    s.road([(.09,.5),(.2,.2),(.4,.06),(.8,.2),(.91,.5)]); s.road([(.09,.5),(.2,.8),(.6,.94),(.8,.8),(.91,.5)])
    s.village(.2,.33,60,8,1.8); s.village(.8,.67,60,8,1.8)

MAPS = [("farmland","Farmland",1000,farmland), ("ruined_town","Ruined Town",1000,town), ("desert_dunes","Desert Dunes",1400,dunes),
        ("frozen_lake","Frozen Lake",1200,frozen), ("mountain_pass","Mountain Pass",1200,mountain), ("river_crossing","River Crossing",1200,river),
        ("deep_forest","Deep Forest",1000,forest), ("coastal_bluffs","Coastal Bluffs",1200,coast), ("marshland","Marshland",1000,marsh), ("quarry","Quarry",1000,quarry)]

def route(cost, a, b):
    m = MCP_Geometric(cost); c, _ = m.find_costs([a], [b]); return (c[b], m.traceback(b)) if np.isfinite(c[b]) else (np.inf, [])

def build(size, fn, seed):
    s = Map(size, seed, fn); fn(s)
    for p in (RED, BLUE):                      # flat, clear, dry spawn zones
        d = np.hypot(X-p[0], Y-p[1])*size; s.flatten(d, 60, 60)
        s.trees &= d > 70; s.g[(d < 70) & np.isin(s.g, (DEEP, SHALLOW, MUD))] = GRASS
        hit = s.built & (d < 75); assert not hit.any()
    s.trees &= (np.hypot(X-.5, Y-.5)*size > 25) & ~s.built & ~np.isin(s.g, (ROAD, DEEP, SHALLOW, ICE))
    s.h = gaussian_filter(s.h, 1); s.h -= s.h.min()
    gy, gx = np.gradient(s.h, s.cell); s.slope = np.degrees(np.arctan(np.hypot(gx, gy)))
    v = SPEED[s.g] * np.clip(1 - s.slope/45, .25, 1) * MEDIUM_MS
    block = (s.slope > MAX_SLOPE) | (s.g == DEEP) | s.built | s.trees
    block = binary_dilation(block, iterations=1)  # clearance for hull width
    cost = np.where(block, -1, s.cell / np.maximum(v, .1))
    px = lambda p: (round(p[1]*(N-1)), round(p[0]*(N-1)))
    s.t, s.t2, s.paths = [], [], []
    for p in (RED, BLUE):
        if block[px(p)] or block[px(MID)]: return None
        t, path = route(cost, px(p), px(MID))
        if not path: return None
        m = np.ones((N, N), bool); q = np.array(path[int(len(path)*.4):int(len(path)*.75)]); m[q[:,0], q[:,1]] = False
        t2, p2 = route(np.where(edt(m)*s.cell < 30, -1, cost), px(p), px(MID))
        if not p2: return None
        s.t.append(t); s.t2.append(t2); s.paths.append(path)
    s.block = block
    return s if abs(s.t[0]-s.t[1])/max(s.t) <= .08 else None

def draw(ax, s, title):
    gy, gx = np.gradient(s.h, s.cell); z = 1.6
    shade = np.clip((1 + z*gx + z*gy) / np.sqrt(1+(z*gx)**2+(z*gy)**2) / 1.25, .25, 1.35)
    img = COLOR[s.g] * shade[..., None]; img[s.trees] = np.array([.17,.27,.13])*np.clip(shade[s.trees],.7,1.2)[:,None]; img[s.built] = [.36,.2,.17]
    e = [0, s.size, s.size, 0]; ax.imshow(np.clip(img,0,1), extent=e, interpolation="lanczos")
    c = np.linspace(0, s.size, N); ax.contour(c, c, s.h, levels=np.arange(5, s.h.max(), 5), colors="k", linewidths=.35, alpha=.28)
    for p, col, n in ((RED,"#d22626","R"),(BLUE,"#1f55d8","B")):
        ax.add_patch(plt.Circle((p[0]*s.size,p[1]*s.size), 60, fc=col, ec="white", lw=1.2, alpha=.8)); ax.text(p[0]*s.size,p[1]*s.size,n,color="w",ha="center",va="center",weight="bold",fontsize=9)
    ax.add_patch(plt.Circle((s.size/2,s.size/2), 40, fc="none", ec="white", lw=2.4)); ax.add_patch(plt.Circle((s.size/2,s.size/2), 40, fc="none", ec="black", lw=.8))
    ax.set_title(title, fontsize=11); ax.set_xticks([]); ax.set_yticks([])

def main(out):
    game = pathlib.Path(__file__).resolve().parent.parent/"game"/"maps"
    fig, axes = plt.subplots(4, 3, figsize=(12, 16.9)); fig.subplots_adjust(.01, .01, .99, .975, .04, .09); rows = []
    for i, (slug, name, size, fn) in enumerate(MAPS):
        for seed in range(100*i, 100*i+60):
            s = build(size, fn, seed)
            if s: break
        else: sys.exit(f"{name}: no seed passed")
        d = out/slug; d.mkdir(parents=True, exist_ok=True); top = float(s.h.max())
        h16 = (s.h/top*65535).round().astype("<u2")
        Image.fromarray(h16.astype(np.uint16)).save(d/"height.png")
        Image.fromarray(s.g.astype(np.uint8)).save(d/"ground.png"); Image.fromarray((s.trees*255).astype(np.uint8)).save(d/"trees.png")
        info = dict(name=name, seed=seed, size_m=size, height_range_m=round(top,1), ground_types=GROUND,
            spawns={"red":[RED[0]*size,RED[1]*size],"blue":[BLUE[0]*size,BLUE[1]*size]}, spawn_radius_m=60,
            capture_point=dict(x=size/2,y=size/2,radius_m=40),
            medium_tank_seconds_to_centre={"red":round(s.t[0]),"blue":round(s.t[1])}, second_route_seconds={"red":round(s.t2[0]),"blue":round(s.t2[1])},
            drivable_percent=round(100*(1-s.block.mean())), buildings=s.buildings)
        (d/"map.json").write_text(json.dumps(info, indent=1))
        # what the game loads: heights (u16), ground types (u8), trees (u8), row by row from the north-west
        g = game/slug; g.mkdir(parents=True, exist_ok=True); (g/"map.json").write_text(json.dumps(info))
        (g/"terrain.bin").write_bytes(h16.tobytes() + s.g.astype(np.uint8).tobytes() + s.trees.astype(np.uint8).tobytes())
        f, a = plt.subplots(figsize=(7,7.3)); draw(a, s, f"{name}, {size} m × {size} m"); f.savefig(d/"preview.png", dpi=130, bbox_inches="tight"); plt.close(f)
        draw(axes.flat[i], s, f"{i+1}. {name} ({size/1000:g} km)")
        print(f"{name:15} seed {seed:4} range {top:5.1f} m  red {s.t[0]:4.0f}s/{s.t2[0]:4.0f}s  blue {s.t[1]:4.0f}s/{s.t2[1]:4.0f}s  drivable {info['drivable_percent']}%  buildings {len(s.buildings)}")
    a = axes.flat[10]; a.axis("off"); axes.flat[11].axis("off")
    names = ["Road","Grass","Mud","Shallow water","Deep water","Sand","Snow","Ice","Rock"]
    hs = [plt.Rectangle((0,0),1,1,fc=c) for c in COLOR] + [plt.Rectangle((0,0),1,1,fc=(.17,.27,.13)), plt.Rectangle((0,0),1,1,fc=(.36,.2,.17)), plt.Line2D([],[],marker="o",ls="",ms=11,mfc="none",mec="k"), plt.Line2D([],[],marker="o",ls="",ms=11,color="#d22626"), plt.Line2D([],[],marker="o",ls="",ms=11,color="#1f55d8")]
    a.legend(hs, names+["Trees","Buildings","Capture point","Red spawn","Blue spawn"], ncol=2, loc="center left", frameon=False, fontsize=12)
    fig.savefig(out/"overview.png", dpi=110)

if __name__ == "__main__": main(pathlib.Path(sys.argv[1] if len(sys.argv) > 1 else pathlib.Path(__file__).parent))
