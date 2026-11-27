#!/usr/bin/env python3
"""Builds Spotter's app icon as a layered Icon Composer document: App/Sources/AppIcon.icon.

The mark: a barbell bent into an S: the bar is the letter, and each end carries two plates and a sleeve, so it
reads as both "Spotter" and lifting. It glows in an amber-to-orange gradient on near-black, in light and dark mode
alike. The system adds the Liquid Glass depth, specular edge and shadow, so the art itself stays flat. In tinted
and clear modes the mark is white so it reads in mono.

    python3 App/Icon/make-icon.py            # writes the .icon
    python3 App/Icon/make-icon.py --preview  # also renders every appearance to App/Icon/preview.png (needs Xcode + ImageMagick)

Edit the path below (a 1024 × 1024 canvas, no mask: the system rounds the corners), or open the .icon in
Icon Composer to fine-tune glass, shadow and specular settings. The design notes are in App/DESIGN.md.
"""
import json, os, shutil, subprocess, sys, tempfile

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), "../.."))
ICON = os.path.join(ROOT, "App/Sources/AppIcon.icon")

# Background: near-black, a touch lighter at the top. The mark: amber at the top into orange.
NIGHT = ["srgb:0.17,0.17,0.20,1.0", "srgb:0.05,0.05,0.06,1.0"]
EMBER = ["srgb:1.0,0.78,0.25,1.0", "srgb:1.0,0.36,0.08,1.0"]
WHITE = "srgb:1,1,1,1.0"
# Scale of the whole mark on the canvas.
SCALE = 1.05

# The bar: an S whose ends run straight out sideways, so plates can sit on them.
BAR = ('<path fill="none" stroke="#000" stroke-width="140" stroke-linecap="round" stroke-linejoin="round" '
       'd="M650 300 L512 300 C 404 300, 348 350, 348 424 C 348 500, 410 522, 512 532 '
       'C 614 542, 676 566, 676 640 C 676 716, 620 744, 512 744 L374 744"/>'
       # Sleeves: the bar showing past the outer plates.
       '<rect x="760" y="280" width="54" height="40" rx="16"/><rect x="210" y="724" width="54" height="40" rx="16"/>')
# Plates: a big and a small one on each end.
PLATES = ('<rect x="626" y="160" width="96" height="280" rx="36"/><rect x="734" y="204" width="60" height="192" rx="26"/>'
          '<rect x="302" y="604" width="96" height="280" rx="36"/><rect x="230" y="648" width="60" height="192" rx="26"/>')


def svg(body):
    return (f'<svg xmlns="http://www.w3.org/2000/svg" width="1024" height="1024" viewBox="0 0 1024 1024">'
            f'<g fill="#000" transform="translate(512 512) scale({SCALE}) translate(-512 -512)">{body}</g></svg>')


def gradient(colours):
    """Top to bottom, over the top three quarters."""
    return {"linear-gradient": colours, "orientation": {"start": {"x": 0.5, "y": 0}, "stop": {"x": 0.5, "y": 0.75}}}


def write():
    shutil.rmtree(ICON, ignore_errors=True)
    os.makedirs(os.path.join(ICON, "Assets"))
    open(os.path.join(ICON, "Assets", "bar.svg"), "w").write(svg(BAR))
    open(os.path.join(ICON, "Assets", "plates.svg"), "w").write(svg(PLATES))
    icon = {
        "fill": gradient(NIGHT),
        # Front to back: the plates sit on the bar, as separate glass so they read as their own pieces.
        "groups": [
            {"layers": [{"image-name": f"{name}.svg", "name": name,
                         "fill-specializations": [{"value": gradient(EMBER)},
                                                  {"appearance": "tinted", "value": {"solid": WHITE}}]}],
             "shadow": {"kind": "neutral", "opacity": 0.5},
             "translucency": {"enabled": False, "value": 0}}
            for name in ("plates", "bar")
        ],
        "supported-platforms": {"squares": "shared"},
    }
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
