"""Writes WordFlow's logo files to brand/ as SVG. Then: swift tools/render-svg.swift
The lettering is drawn here, so there is no font to license or install."""
from pathlib import Path

OUT = Path(__file__).resolve().parent.parent / "brand"
CREAM, AMBER, INK, TOP, BOTTOM = "#f4f1e6", "#f2c14e", "#123a35", "#1f5c50", "#0c2b29"
# On white the icon's amber is too pale for a thin stroke.
AMBER_ON_LIGHT = "#d99a1c"


def mark(bars, cursor, x=0, y=0, scale=1.0):
    """The voice and the cursor, on a 1024 grid."""
    shapes = [
        f'<rect x="{cx - 29}" y="{512 - h / 2:g}" width="58" height="{h}" rx="29" fill="{bars}"/>'
        for cx, h in [(250, 130), (352, 300), (454, 430), (556, 220)]
    ]
    shapes += [
        f'<rect x="702" y="292" width="44" height="440" rx="22" fill="{cursor}"/>',
        f'<rect x="658" y="270" width="132" height="40" rx="20" fill="{cursor}"/>',
        f'<rect x="658" y="714" width="132" height="40" rx="20" fill="{cursor}"/>',
    ]
    return f'<g transform="translate({x} {y}) scale({scale})">' + "".join(shapes) + "</g>"


def tile(x=0, y=0, scale=1.0):
    return (
        f'<g transform="translate({x} {y}) scale({scale})">'
        f'<rect x="100" y="100" width="824" height="824" rx="185" fill="url(#ground)"/></g>' + mark(CREAM, AMBER, x, y, scale)
    )


GROUND = (
    '<defs><linearGradient id="ground" x1="0" y1="0" x2="0" y2="1">'
    f'<stop offset="0" stop-color="{TOP}"/><stop offset="1" stop-color="{BOTTOM}"/></linearGradient></defs>'
)


def wordmark(ink, cursor, x=0, y=0, scale=1.0):
    """"wordflow" on an x-height of 100, baseline at 100, ascenders to -50."""
    w = "M{0} 0L{1} 100L{2} 12L{3} 100L{4} 0"
    letters = [
        w.format(0, 28, 56, 84, 112),
        "M138 50a50 50 0 1 0 100 0a50 50 0 1 0 -100 0",
        "M274 100V0M274 46C274 16 292 0 318 0",
        "M338 50a50 50 0 1 0 100 0a50 50 0 1 0 -100 0M438 -50V100",
        "M494 100V-18C494 -40 504 -50 522 -50M472 0H514",
        "M610 50a50 50 0 1 0 100 0a50 50 0 1 0 -100 0",
        w.format(738, 766, 794, 822, 850),
    ]
    return (
        f'<g transform="translate({x} {y}) scale({scale})" fill="none" stroke-width="20" '
        f'stroke-linecap="round" stroke-linejoin="round"><path stroke="{ink}" d="{"".join(letters)}"/>'
        f'<path stroke="{cursor}" d="M569 -50V100M554 -50H584M554 100H584"/></g>'
    )


def svg(name, width, height, body, title="WordFlow"):
    (OUT / f"{name}.svg").write_text(
        f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 {width} {height}" width="{width}" height="{height}" '
        f'role="img" aria-label="{title}">{GROUND}{body}</svg>\n'
    )


OUT.mkdir(exist_ok=True)
svg("icon", 1024, 1024, tile())
svg("icon-ios", 1024, 1024, '<rect width="1024" height="1024" fill="url(#ground)"/>' + mark(CREAM, AMBER, -96, -82, 1.16))
svg("mark-light", 1024, 1024, mark(INK, AMBER_ON_LIGHT))
svg("mark-dark", 1024, 1024, mark(CREAM, AMBER))
lockup = lambda ink, cursor, x=0, y=0, s=1.0: tile(x - 24 * s, y - 24 * s, 0.24 * s) + wordmark(ink, cursor, x + 252 * s, y + 74 * s, s)
svg("logo-light", 1114, 198, lockup(INK, AMBER_ON_LIGHT))
svg("logo-dark", 1114, 198, lockup(CREAM, AMBER))
faint = "".join(
    f'<rect x="{40 + i * 50}" y="{560 - h}" width="16" height="{2 * h}" rx="8" fill="{CREAM}" opacity="0.07"/>'
    for i, h in enumerate([20, 44, 80, 52, 96, 140, 90, 60, 30, 56, 100, 150, 170, 120, 70, 40, 64, 110, 84, 46, 24, 50, 70, 36, 18])
)
svg(
    "social", 1280, 640,
    f'<rect width="1280" height="640" fill="url(#ground)"/>{faint}' + mark(CREAM, AMBER, 98, 95, 0.3)
    + wordmark(CREAM, AMBER, 384, 225, 0.92),
)
