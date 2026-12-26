import re, collections
from PIL import Image, ImageDraw, ImageFont, ImageEnhance

DEF = '/home/share/rustvue/RV_Boot/build/layout_run/final/def/RV_CHIP.def'
PNG = '/home/share/rustvue/RV_Boot/build/layout_run/web/full.png'
OUT = '/home/share/rustvue/RV_Boot/build/layout_run/web/labeled.png'
UNITS = 4000.0
W, H = 84.996, 63.504          # die, um
BX0, BY0, BX1, BY1 = -1.0, -1.0, W + 1.0, H + 1.0   # rendered box of full.png

GROUPS = [
    # (prefix list, label, color)
    (['u_soc.u_core.u_fetch'],   'FETCH',    (255, 90, 90)),
    (['u_soc.u_core.u_decode'],  'DECODE',   (255, 170, 60)),
    (['u_soc.u_core.u_exec'],    'EXECUTE',  (255, 240, 70)),
    (['u_soc.u_core.u_mem'],     'MEM',      (170, 255, 90)),
    (['u_soc.u_core.u_rf'],      'REGFILE',  (70, 230, 120)),
    (['u_soc.u_core.u_csr',
      'u_soc.u_core.u_trap'],    'CSR+TRAPS',(80, 240, 220)),
    (['u_soc.u_core.u_dbg',
      'u_soc.u_dm', 'u_soc.u_dtm',
      'u_soc.u_tap'],            'DEBUG/JTAG',(90, 170, 255)),
    (['u_soc.u_dma'],            'DMA',      (150, 110, 255)),
    (['u_soc.u_loader'],         'SPI LOADER',(255, 110, 255)),
    (['u_soc.u_spi'],            'SPI',      (255, 60, 160)),
    (['u_soc.u_uart0', 'u_soc.u_uart1'], 'UART0/1', (0, 190, 255)),
    (['u_soc.u_timer', 'u_soc.u_wdt'],   'TIMER+WDT', (255, 200, 160)),
    (['u_soc.u_gpio'],           'GPIO',     (200, 255, 200)),
    (['u_soc.u_irq'],            'IRQ',      (255, 255, 180)),
    (['u_soc.u_bus', 'u_soc.u_arb',
      'u_soc.u_iodec'],          'BUS+IODEC',(230, 140, 110)),
]

def group_of(name):
    for i, (prefs, _, _) in enumerate(GROUPS):
        for p in prefs:
            if name.startswith(p + '.') or name == p:
                return i
    return None

pts = collections.defaultdict(list)
inside = False
pat = re.compile(r'\s*-\s+(\S+)\s+(\S+).*?PLACED\s+\(\s*(-?\d+)\s+(-?\d+)\s*\)')
buf = ''
for line in open(DEF):
    if line.startswith('COMPONENTS'): inside = True; continue
    if line.startswith('END COMPONENTS'): break
    if not inside: continue
    buf += line.rstrip('\n')
    if ';' not in buf: continue
    stmt, buf = buf, ''
    m = pat.match(stmt)
    if not m: continue
    name, x, y = m.group(1), int(m.group(3)), int(m.group(4))
    g = group_of(name)
    if g is not None:
        pts[g].append((x / UNITS, y / UNITS))

img = Image.open(PNG).convert('RGB')
img = img.resize((3840, int(3840 * img.height / img.width)), Image.LANCZOS)
img = ImageEnhance.Brightness(img).enhance(0.33)
iw, ih = img.size
def to_px(x, y):
    return ((x - BX0) / (BX1 - BX0) * iw,
            (1 - (y - BY0) / (BY1 - BY0)) * ih)

dr = ImageDraw.Draw(img)
R = 3
for g, pl in pts.items():
    col = GROUPS[g][2]
    for (x, y) in pl:
        px, py = to_px(x, y)
        dr.ellipse([px - R, py - R, px + R, py + R], fill=col)

font = ImageFont.truetype('/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf', 58)
font_m = ImageFont.truetype('/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf', 72)

def median_pt(pl):
    xs = sorted(p[0] for p in pl); ys = sorted(p[1] for p in pl)
    return xs[len(xs)//2], ys[len(ys)//2]

labels = []
for g, pl in pts.items():
    mx, my = median_pt(pl)
    px, py = to_px(mx, my)
    labels.append([px, py, GROUPS[g][1], GROUPS[g][2]])

# nudge overlapping labels apart vertically
labels.sort(key=lambda l: (l[1], l[0]))
for i in range(len(labels)):
    for j in range(i):
        if abs(labels[i][0] - labels[j][0]) < 560 and abs(labels[i][1] - labels[j][1]) < 90:
            labels[i][1] = labels[j][1] + 95

def text_outlined(d, xy, s, fill, fnt):
    x, y = xy
    bb = d.textbbox((0, 0), s, font=fnt)
    x -= (bb[2] - bb[0]) / 2; y -= (bb[3] - bb[1]) / 2
    d.text((x, y), s, font=fnt, fill=fill, stroke_width=5, stroke_fill=(0, 0, 0))

for px, py, lab, col in labels:
    text_outlined(dr, (px, py), lab, col, font)

# the two SRAM macros
for cx, lab in [((3.24 + 15.352 / 2), 'CODE\nSRAM'), ((66.42 + 15.352 / 2), 'DATA\nSRAM')]:
    px, py = to_px(cx, 3.24 + 54.108 / 2)
    text_outlined(dr, (px, py), lab, (255, 255, 255), font_m)

img.save(OUT)
print('saved', OUT, img.size, {GROUPS[g][1]: len(v) for g, v in sorted(pts.items())})
