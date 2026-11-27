#!/usr/bin/env python3
"""Builds Spotter's app icon as a layered Icon Composer document: App/Sources/AppIcon.icon.

The mark: a lifter at the top of an overhead press, cropped bold, with the head as an orange "spot".
Chalk background in light mode, near-black in dark; the system adds the Liquid Glass. Tinted and clear
modes recolour the figure and spot white so they read in mono.

    python3 App/Icon/make-icon.py            # writes the .icon
    python3 App/Icon/make-icon.py --preview  # also renders every appearance to App/Icon/preview.png (needs Xcode + ImageMagick)

Edit the shapes below (a 1024 × 1024 canvas, no mask: the system rounds the corners), or open the .icon
in Icon Composer to fine-tune glass, shadow and specular settings.
"""
import json, os, shutil, subprocess, sys, tempfile

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), "../.."))
ICON = os.path.join(ROOT, "App/Sources/AppIcon.icon")

# Colours: (light, dark, tinted). Chalk and ink match the app's Theme; orange is Theme.signal.
CHALK, NIGHT = "srgb:0.957,0.949,0.929,1.0", "srgb:0.110,0.115,0.130,1.0"
INK = ("srgb:0.090,0.094,0.106,1.0", "srgb:0.957,0.949,0.929,1.0", "srgb:1,1,1,1.0")
ORANGE = ("srgb:0.933,0.294,0.078,1.0", "srgb:1.0,0.38,0.14,1.0", "srgb:1,1,1,1.0")

# Shapes (fills are replaced by the colours above).
FIGURE = ('<path d="M262 724 Q512 668 762 724 L736 1024 L288 1024 Z" stroke="#000" stroke-width="34" stroke-linejoin="round"/>'  # shoulders and chest, cropped
          '<g fill="none" stroke="#000" stroke-linecap="round">'
          '<path d="M318 752 L262 330" stroke-width="136"/><path d="M706 752 L762 330" stroke-width="136"/></g>'               # arms
          '<rect x="70" y="290" width="884" height="70" rx="35"/>'                                                              # bar
          '<rect x="84" y="150" width="132" height="350" rx="46"/><rect x="808" y="150" width="132" height="350" rx="46"/>')   # plates
SPOT = '<circle cx="512" cy="574" r="100"/>'                                                                                    # the head

def svg(body):
    return f'<svg xmlns="http://www.w3.org/2000/svg" width="1024" height="1024" viewBox="0 0 1024 1024"><g fill="#000">{body}</g></svg>'

def fills(c):
    return [{"value": {"solid": c[0]}}, {"appearance": "dark", "value": {"solid": c[1]}},
            {"appearance": "tinted", "value": {"solid": c[2]}}]

def write():
    shutil.rmtree(ICON, ignore_errors=True)
    os.makedirs(os.path.join(ICON, "Assets"))
    # Groups are listed front to back. Opaque (no translucency) so the spot and plates stay solid.
    groups = []
    for name, colour, body in [("spot", ORANGE, SPOT), ("figure", INK, FIGURE)]:
        open(os.path.join(ICON, "Assets", f"{name}.svg"), "w").write(svg(body))
        groups.append({"layers": [{"image-name": f"{name}.svg", "name": name, "fill-specializations": fills(colour)}],
                       "translucency": {"enabled": False, "value": 0}})
    icon = {"fill-specializations": [{"value": {"automatic-gradient": CHALK}},
                                     {"appearance": "dark", "value": {"automatic-gradient": NIGHT}}],
            "groups": groups, "supported-platforms": {"squares": "shared"}}
    json.dump(icon, open(os.path.join(ICON, "icon.json"), "w"), indent=2)
    print("wrote", ICON)

def preview():
    ictool = "/Applications/Xcode.app/Contents/Applications/Icon Composer.app/Contents/Executables/ictool"
    renditions = ["Default", "Dark", "TintedLight", "TintedDark", "ClearLight", "ClearDark"]
    with tempfile.TemporaryDirectory() as work:
        files = []
        for r in renditions:
            path = os.path.join(work, f"{r}.png")
            subprocess.run([ictool, ICON, "--export-image", "--output-file", path, "--platform", "iOS", "--rendition", r,
                            "--width", "256", "--height", "256", "--scale", "1"], check=True, capture_output=True)
            files.append(path)
        out = os.path.join(ROOT, "App/Icon/preview.png")
        subprocess.run(["magick", *files, "-background", "#8f9298", "+smush", "16", out], check=True)
        print("wrote", out)

write()
if "--preview" in sys.argv:
    preview()
