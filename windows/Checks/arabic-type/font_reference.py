"""Prepare local-only SF Arabic reference faces for the Windows rendering check."""
from pathlib import Path
import sys

from fontTools.ttLib import TTFont
from fontTools.varLib.instancer import instantiateVariableFont

root = Path(sys.argv[1])
font = TTFont(root / "variable" / "SF-Arabic.ttf")
for style, weight in [("Regular", 400), ("Semibold", 600)]:
    face = instantiateVariableFont(font, {"wght": weight, "opsz": 17})
    names = face["name"]
    family = "SF Arabic Text"
    for name_id in (1, 2, 3, 4, 6, 16, 17):
        names.removeNames(nameID=name_id)
    for name_id, value in {
        1: family if weight == 400 else family + " Semibold", 2: "Regular",
        3: family + "-" + style, 4: family + " " + style,
        6: "SFArabicText-" + style, 16: family, 17: style,
    }.items():
        names.setName(value, name_id, 3, 1, 0x409)
    folder = root / "static"
    folder.mkdir(exist_ok=True)
    face.save(folder / (style + ".ttf"))
