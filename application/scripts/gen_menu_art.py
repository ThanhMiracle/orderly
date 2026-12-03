"""Generate the flat SVG illustrations used as demo menu photos.

The files go to backend/seed_images; the seed step uploads them to the media bucket.
A few are copied to frontend/public/img/hero as decoration for the home and login pages.
"""
import pathlib
import shutil

ROOT = pathlib.Path(__file__).resolve().parent.parent
OUT = ROOT / "backend" / "seed_images"
HERO = ROOT / "frontend" / "public" / "img" / "hero"

def cup(bg, bottom, top=None, top_ratio=0.0, garnish="", cream=False, boba=False, straw="#2b1a12", blended=False):
    # Clear cup: trapezoid from (130,120)-(270,120) to (150,330)-(250,330)
    clip = '<clipPath id="c"><path d="M128 118 L272 118 L252 332 Q250 340 242 340 L158 340 Q150 340 148 332 Z"/></clipPath>'
    liquid_top = 150
    parts = [f'<rect x="100" y="{liquid_top}" width="200" height="200" fill="{bottom}"/>']
    if top:
        h = (340 - liquid_top) * top_ratio
        parts.append(f'<rect x="100" y="{liquid_top}" width="200" height="{h:.0f}" fill="{top}"/>')
        parts.append(f'<path d="M100 {liquid_top + h:.0f} q25 10 50 0 t50 0 t50 0 t50 0 v14 h-200z" fill="{top}" opacity=".7"/>')
    if blended:
        parts.append(''.join(f'<circle cx="{x}" cy="{y}" r="3" fill="#fff" opacity=".35"/>' for x, y in [(160,200),(200,240),(230,190),(180,280),(220,300),(170,320),(240,260)]))
    else:
        parts.append(''.join(f'<rect x="{x}" y="{y}" width="34" height="30" rx="7" fill="#fff" opacity=".38" transform="rotate({a} {x+17} {y+15})"/>' for x, y, a in [(150,160,-12),(200,150,10),(225,195,-6),(160,215,14)]))
    if boba:
        parts.append(''.join(f'<circle cx="{x}" cy="{y}" r="9" fill="#2a1408"/>' for x, y in [(165,318),(185,325),(205,320),(225,324),(240,312),(175,302),(198,305),(220,300)]))
    body = f'<g clip-path="url(#c)">{"".join(parts)}</g>'
    glass = ('<path d="M128 118 L272 118 L252 332 Q250 340 242 340 L158 340 Q150 340 148 332 Z" fill="#fff" fill-opacity=".14" stroke="#fff" stroke-opacity=".9" stroke-width="5"/>'
             '<path d="M146 135 L162 320" stroke="#fff" stroke-opacity=".55" stroke-width="7" stroke-linecap="round"/>')
    lid = '<rect x="118" y="106" width="164" height="16" rx="8" fill="#fff" fill-opacity=".9"/>'
    top_extra = ""
    if cream:
        top_extra = '<path d="M132 118 q10 -34 40 -30 q14 -26 42 -12 q30 -10 38 20 q22 6 18 22 z" fill="#fff8ee"/><path d="M175 100 q20 -8 40 4" stroke="#e9d6bd" stroke-width="4" fill="none"/>'
    straw_svg = f'<path d="M222 340 L236 60 L268 40" stroke="{straw}" stroke-width="14" fill="none" stroke-linecap="round" stroke-linejoin="round"/>'
    return (f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 400 400"><defs>{clip}'
            f'<radialGradient id="g" cx=".5" cy=".42" r=".65"><stop offset="0" stop-color="#fff" stop-opacity=".55"/><stop offset="1" stop-color="#fff" stop-opacity="0"/></radialGradient></defs>'
            f'<rect width="400" height="400" fill="{bg}"/><circle cx="200" cy="215" r="165" fill="url(#g)"/>'
            f'<ellipse cx="200" cy="352" rx="92" ry="12" fill="#000" opacity=".12"/>'
            f'{straw_svg}{body}{glass}{top_extra}{lid if not cream else ""}{garnish}</svg>')

orange = '<g transform="translate(262 150)"><circle r="38" fill="#f59e0b"/><circle r="31" fill="#fcd34d"/>' + ''.join(f'<path d="M0 0 L{int(29*__import__("math").cos(a*0.785))} {int(29*__import__("math").sin(a*0.785))}" stroke="#f59e0b" stroke-width="3"/>' for a in range(8)) + '</g>'
peach = '<g transform="translate(118 300)"><path d="M0 -34 C30 -34 40 0 26 22 C14 38 -14 38 -26 22 C-40 0 -30 -34 0 -34Z" fill="#fb923c"/><path d="M0 -34 C-6 -10 -4 10 0 30" stroke="#ea580c" stroke-width="3" fill="none"/><path d="M2 -36 q14 -18 30 -10 q-12 14 -30 10" fill="#65a30d"/></g>'
lotus = '<g transform="translate(118 305)">' + ''.join(f'<ellipse rx="14" ry="34" fill="#f9a8d4" transform="rotate({a}) translate(0 -20)"/>' for a in (-50, -25, 0, 25, 50)) + '<circle r="12" fill="#facc15"/></g>'
lychee = '<g transform="translate(120 305)"><circle r="28" fill="#e11d48"/><circle cx="-6" cy="-8" r="8" fill="#fb7185"/><circle cx="34" cy="14" r="22" fill="#fff1f2"/><path d="M-2 -28 q10 -18 26 -14" stroke="#65a30d" stroke-width="5" fill="none"/></g>'
rose = '<g transform="translate(275 150)"><circle r="26" fill="#f43f5e"/><path d="M-14 0 a14 14 0 1 1 28 0 a10 10 0 1 1 -20 0" stroke="#be123c" stroke-width="4" fill="none"/></g>'
mint = '<g transform="translate(272 150)"><ellipse rx="14" ry="26" fill="#22c55e" transform="rotate(-30)"/><ellipse rx="14" ry="26" fill="#16a34a" transform="rotate(30) translate(10 0)"/></g>'
mango = '<g transform="translate(275 300)"><path d="M-30 0 C-30 -40 30 -44 34 -6 C38 30 -30 40 -30 0Z" fill="#fbbf24"/><path d="M20 -30 q14 -10 24 -2" stroke="#65a30d" stroke-width="6" fill="none"/></g>'
choco = '<g transform="translate(276 300)"><rect x="-30" y="-22" width="60" height="44" rx="5" fill="#5b3420"/>' + ''.join(f'<rect x="{x}" y="{y}" width="17" height="17" rx="3" fill="#7a4a2e"/>' for x in (-26,-7,12) for y in (-18,2)) + '</g>'
beans = '<g transform="translate(118 318)">' + ''.join(f'<g transform="translate({x} {y}) rotate({a})"><ellipse rx="14" ry="19" fill="#4a2c1a"/><path d="M0 -16 q-6 16 0 32" stroke="#2a170c" stroke-width="3" fill="none"/></g>' for x, y, a in [(0,0,-20),(26,8,25),(10,-26,10)]) + '</g>'
salt = '<g transform="translate(275 150)">' + ''.join(f'<rect x="{x}" y="{y}" width="9" height="9" fill="#fff" transform="rotate(30 {x} {y})"/>' for x, y in [(0,0),(16,10),(-12,14),(6,24)]) + '</g>'

def plate(bg, food):
    return (f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 400 400"><defs><radialGradient id="g" cx=".5" cy=".42" r=".65"><stop offset="0" stop-color="#fff" stop-opacity=".55"/><stop offset="1" stop-color="#fff" stop-opacity="0"/></radialGradient></defs>'
            f'<rect width="400" height="400" fill="{bg}"/><circle cx="200" cy="215" r="165" fill="url(#g)"/>'
            f'<ellipse cx="200" cy="270" rx="150" ry="52" fill="#fff"/><ellipse cx="200" cy="262" rx="124" ry="38" fill="#f6efe6"/>{food}</svg>')

croissant = ('<g transform="translate(200 238)"><path d="M-120 20 C-110 -40 -50 -70 0 -70 C50 -70 110 -40 120 20 C90 0 60 -8 0 -8 C-60 -8 -90 0 -120 20Z" fill="#d97706"/>'
             '<path d="M-70 -45 C-60 -10 -55 0 -50 -6 M-25 -66 C-20 -30 -18 -10 -12 -8 M25 -66 C20 -30 18 -10 12 -8 M70 -45 C60 -10 55 0 50 -6" stroke="#92400e" stroke-width="6" fill="none" stroke-linecap="round"/>'
             '<path d="M-90 -20 C-60 -50 60 -50 90 -20" stroke="#fbbf24" stroke-width="6" fill="none" opacity=".6"/></g>')
tiramisu = ('<g transform="translate(200 230)"><path d="M-90 30 L-60 -60 L100 -30 L100 40 Z" fill="#fde7c8"/>'
            '<path d="M-90 30 L100 40 L100 22 L-84 12Z" fill="#6b3f22"/><path d="M-78 -6 L100 6 L100 -10 L-73 -22Z" fill="#6b3f22"/>'
            '<path d="M-60 -60 L100 -30 L100 -38 L-58 -68Z" fill="#7c4a2a"/>' + ''.join(f'<circle cx="{x}" cy="{y}" r="3" fill="#3f2416"/>' for x, y in [(-30,-58),(0,-52),(30,-46),(60,-40),(-10,-60),(45,-50)]) + '</g>')
banhmi = ('<g transform="translate(200 240) rotate(-12)"><rect x="-130" y="-26" width="260" height="52" rx="26" fill="#d6893a"/>'
          '<path d="M-90 -18 l20 14 M-40 -18 l20 14 M10 -18 l20 14 M60 -18 l20 14" stroke="#f3c27b" stroke-width="7" stroke-linecap="round"/>'
          '<rect x="-120" y="14" width="240" height="10" rx="5" fill="#b45309" opacity=".5"/></g>'
          '<g transform="translate(300 175)"><path d="M0 0 q12 -24 4 -40" stroke="#16a34a" stroke-width="5" fill="none"/><path d="M-8 6 c-10 -10 -4 -26 8 -30 c12 4 18 20 8 30z" fill="#dc2626"/></g>')

ART = {
    "ca-phe-sua-da": cup("#f3e3cf", "#6b3f22", "#d9b48a", 0.35, beans),
    "bac-xiu": cup("#f6eadb", "#c89b6d", "#f3e2c7", 0.55, beans),
    "cold-brew-cam": cup("#fde6c8", "#3b2414", None, 0, orange),
    "americano": cup("#ece3d7", "#2f1c10", None, 0, beans),
    "latte-muoi": cup("#efe4d6", "#8a5a3a", "#fff8ee", 0.3, salt, cream=False),
    "tra-dao": cup("#ffe4cc", "#e8843a", "#f6b26b", 0.4, peach + orange),
    "tra-sen": cup("#fbf0d0", "#d6a84a", "#fff3d6", 0.3, lotus),
    "tra-vai": cup("#fde2e7", "#f0b9a0", "#fbd5c8", 0.5, lychee + rose),
    "tra-sua-o-long": cup("#efe2d2", "#b98a62", None, 0, "", boba=True),
    "matcha-latte": cup("#e3efd9", "#7fa65a", "#cfe3b8", 0.25, mint, cream=True, blended=True),
    "socola-da-xay": cup("#eadfd6", "#5b3420", "#8b5a3c", 0.3, choco, cream=True, blended=True),
    "xoai-da-xay": cup("#fff0c2", "#f6b32b", "#fde68a", 0.4, mango, cream=True, blended=True),
    "croissant": plate("#fbecd6", croissant),
    "tiramisu": plate("#f1e4d6", tiramisu),
    "banh-mi-que": plate("#fde8d0", banhmi),
}

OUT.mkdir(parents=True, exist_ok=True)
for name, svg in ART.items():
    (OUT / f"{name}.svg").write_text(svg)
HERO.mkdir(parents=True, exist_ok=True)
for name in ("tra-dao", "ca-phe-sua-da", "matcha-latte", "latte-muoi", "tra-vai"):
    shutil.copy(OUT / f"{name}.svg", HERO / f"{name}.svg")
print(f"wrote {len(ART)} images to {OUT}")
