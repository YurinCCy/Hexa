"""Generate missing formula glyphs from the bundled application typeface."""

from pathlib import Path

from fontTools.fontBuilder import FontBuilder
from fontTools.pens.cu2quPen import Cu2QuPen
from fontTools.pens.transformPen import TransformPen
from fontTools.pens.ttGlyphPen import TTGlyphPen
from fontTools.ttLib import TTFont


FONT_DIR = Path(__file__).resolve().parents[2] / "assets" / "fonts"
SUBSCRIPT = dict(zip("₀₁₂₃₄₅₆₇₈₉₊₋₌₍₎ₐₑₕᵢⱼₖₗₘₙₒₚᵣₛₜᵤᵥₓ", "0123456789+−=()aehijklmnop rstuvx".replace(" ", "")))
SUPERSCRIPT = dict(zip("⁰¹²³⁴⁵⁶⁷⁸⁹⁺⁻⁼⁽⁾ⁱⁿ", "0123456789+−=()in"))


def build():
    source = TTFont(FONT_DIR / "ChillDuanHeiSongRegular.otf")
    cmap = source.getBestCmap()
    outlines = source.getGlyphSet()
    em = source["head"].unitsPerEm
    glyphs = {".notdef": TTGlyphPen(None).glyph()}
    metrics = {".notdef": (0, 0)}
    missing = {}
    for mapping, baseline in [(SUBSCRIPT, -0.14), (SUPERSCRIPT, 0.35)]:
        for script, normal in mapping.items():
            codepoint = ord(script)
            if codepoint in cmap:
                continue
            original = cmap[ord(normal)]
            name = f"uni{codepoint:04X}"
            pen = TTGlyphPen(None)
            scale = 0.65
            outlines[original].draw(TransformPen(
                Cu2QuPen(pen, 1.0, reverse_direction=True),
                (scale, 0, 0, scale, 0, em * baseline),
            ))
            glyph = pen.glyph()
            glyph.recalcBounds(None)
            glyphs[name] = glyph
            metrics[name] = (round(outlines[original].width * scale), glyph.xMin)
            missing[codepoint] = name

    font = FontBuilder(em, isTTF=True)
    font.setupGlyphOrder(list(glyphs))
    font.setupCharacterMap(missing)
    font.setupGlyf(glyphs)
    font.setupHorizontalMetrics(metrics)
    font.setupHorizontalHeader(
        ascent=source["hhea"].ascent,
        descent=source["hhea"].descent,
    )
    font.setupNameTable({
        "familyName": "Hexa Formula",
        "styleName": "Regular",
        "uniqueFontIdentifier": "HexaFormula-Regular-1.0",
        "fullName": "Hexa Formula Regular",
        "psName": "HexaFormula-Regular",
        "copyright": "ChillDuanHeiSong 2023. Supplemental glyphs derived for Hexa.",
        "licenseDescription": "SIL Open Font License, Version 1.1",
        "licenseInfoURL": "https://openfontlicense.org/",
    })
    font.setupOS2(
        sTypoAscender=source["OS/2"].sTypoAscender,
        sTypoDescender=source["OS/2"].sTypoDescender,
        usWinAscent=source["OS/2"].usWinAscent,
        usWinDescent=source["OS/2"].usWinDescent,
    )
    font.setupPost()
    font.save(FONT_DIR / "HexaFormula-Regular.ttf")


if __name__ == "__main__":
    build()
