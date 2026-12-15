"""A layout dump drawn by the design page, against a capture of the client.

    python -m rs3api.layout.pixcompare dump.json capture.png out_prefix [items.json]

Writes <out_prefix>.png: the client, our render and where they differ, side by side at 2x over the
panel's box, and prints how much of the box differs. Captures come from the scratchpad grab.ps1,
which takes the client window 1:1 with interface units, so the two line up pixel for pixel.
"""

import json
import os
import subprocess
import sys

from PIL import Image, ImageChops

from rs3api import designpage

BROWSERS = (r"C:\Program Files (x86)\Microsoft\Edge\Application\msedge.exe",
            r"C:\Program Files\Google\Chrome\Application\chrome.exe")

# a channel difference below this is antialiasing, not a fault
NOISE = 40


def shot(html_path, png_path, width=1920, height=1057):
    browser = next(b for b in BROWSERS if os.path.exists(b))
    url = "file:///" + os.path.abspath(html_path).replace("\\", "/")
    # greyscale text, as the client draws it
    # waits for script-loaded images and fonts
    subprocess.run([browser, "--headless=new", "--disable-gpu", "--disable-lcd-text", "--hide-scrollbars",
                    "--force-device-scale-factor=1", "--virtual-time-budget=5000", "--allow-file-access-from-files",
                    "--window-size=%d,%d" % (width, height), "--screenshot=" + os.path.abspath(png_path), url],
                   check=True, capture_output=True, timeout=120)
    return png_path


SANDBOX = os.path.join(os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__)))), "sandbox")


def js_page(dump, out, width=1920, height=1057):
    """The dump drawn by sandbox/render.js, the sandbox's own renderer, with assets off disk."""
    from rs3api.sandbox_assets import OUT as ASSETS
    icons = os.path.join(os.path.dirname(ASSETS), "icons")

    def file_url(p):
        return "file:///" + os.path.abspath(p).replace("\\", "/")
    tree = open(dump, encoding="utf-8").read()
    fonts = open(os.path.join(ASSETS, "fonts.json"), encoding="utf-8").read()
    items = open(os.path.join(ASSETS, "items.json"), encoding="utf-8").read()
    page = """<!doctype html><html><head><meta charset="utf-8"><style id="css"></style>
<style>html,body{margin:0;background:#000;width:%dpx;height:%dpx;overflow:hidden}</style></head>
<body><div id="screen" class="screen" style="width:%dpx;height:%dpx"></div>
<script src="%s"></script><script>
const dirs = {sprite: %s, icon: %s, font: %s};
const r = createRenderer({fonts: %s, items: %s, url: (kind, name) => dirs[kind] + "/" + (kind === "sprite" ? name + ".png" : name)});
document.getElementById("screen").innerHTML = r.html(%s);
document.getElementById("css").textContent = r.css();
</script></body></html>""" % (width, height, width, height, file_url(os.path.join(SANDBOX, "render.js")),
                              json.dumps(file_url(os.path.join(ASSETS, "sprites"))), json.dumps(file_url(icons)),
                              json.dumps(file_url(os.path.join(ASSETS, "fonts"))), fonts, items, tree)
    open(out, "w", encoding="utf-8").write(page)
    return out


def panel_box(dump):
    """The biggest top-level component, which is the panel."""
    tree = json.load(open(dump, encoding="utf-8"))
    x0, y0, x1, y1 = designpage._bounds(tree)
    # _bounds adds an 8px margin
    return x0 + 8, y0 + 8, x1 - 8, y1 - 8


def compare(dump, capture, prefix, items_json=None, js=False):
    page = prefix + ".html"
    render = prefix + "-render.png"
    if js:
        js_page(dump, page)
    else:
        designpage.screen(dump, page, items_json=items_json)
    shot(page, render)
    box = panel_box(dump)
    ours = Image.open(render).convert("RGB").crop(box)
    theirs = Image.open(capture).convert("RGB").crop(box)
    diff = ImageChops.difference(theirs, ours)
    grey = diff.convert("L")
    hot = grey.point(lambda v: 255 if v > NOISE else 0)
    bad = sum(1 for v in hot.get_flattened_data() if v)
    total = hot.width * hot.height
    heat = Image.merge("RGB", (hot, Image.new("L", hot.size, 0), Image.new("L", hot.size, 0)))
    w, h = ours.size
    sheet = Image.new("RGB", (w * 3 + 16, h), (40, 40, 40))
    sheet.paste(theirs, (0, 0))
    sheet.paste(ours, (w + 8, 0))
    sheet.paste(Image.blend(theirs, heat, 0.6), (2 * w + 16, 0))
    sheet = sheet.resize((sheet.width * 2, sheet.height * 2), Image.NEAREST)
    sheet.save(prefix + ".png")
    return {"box": box, "differs": bad, "pixels": total, "share": round(bad / total, 4)}


if __name__ == "__main__":
    args = [a for a in sys.argv[1:] if a != "--js"]
    print(compare(args[0], args[1], args[2], args[3] if len(args) > 3 else None, js="--js" in sys.argv))
