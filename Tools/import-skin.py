#!/usr/bin/env python3
"""Turn a folder of raw skin art into a namespaced set in Skins.xcassets.

    python3 Tools/import-skin.py <skin-id> <folder-of-pngs>

Every PNG is matched to a part by filename (see PARTS). A part whose file
holds both button states stacked in one image is split first, but only when
no separate "<part>_pressed.png" sits beside it. Each part is scaled to its
intended @3x height and written at 1x, 2x and 3x so it stays sharp on every
phone.

Any part you leave out simply falls back to the drawn version in the app.
After running, add `Skin(id: "<skin-id>", name: "<Name>")` to Skin.all.
"""
import json, pathlib, shutil, sys
from PIL import Image

# part -> intended height in points (the catalog gets 3x this)
PARTS = {
    "wordmark": 86, "header": 140, "display": 50, "label_plate": 78,
    "key_blank": 62, "key_build": 62, "key_record": 62,
    "button_round": 84, "button_play": 50,
    "knob": 56, "screw": 16, "grille_dark": 40, "grille_bronze": 40,
    "cassette_stripe": 120, "cassette_cream": 120, "paper_strip": 200,
    "faceplate": 150,
}
# parts that may arrive as one image holding both states: axis to cut on
SPLITTABLE = {"key_blank": "v", "key_build": "v", "key_record": "v",
              "button_round": "h", "button_play": "h"}


# Soft drop shadows reach alpha 1, so getbbox() keeps them and the part
# renders smaller than its frame. Crop to where the art is actually solid.
SOLID = 120


def trim(im):
    if im.mode != "RGBA":
        box = im.getbbox()
        return im.crop(box) if box else im
    box = im.split()[-1].point(lambda a: 255 if a >= SOLID else 0).getbbox()
    return im.crop(box) if box else im


def brightness(im):
    px = [p for p in im.convert("RGBA").getdata() if p[3] > 200]
    return sum((p[0] + p[1] + p[2]) / 3 for p in px) / len(px) if px else 0


def emit(folder, name, art, target):
    out = art.resize(target, Image.LANCZOS)
    d = folder / f"{name}.imageset"
    d.mkdir(parents=True, exist_ok=True)
    images = []
    for scale, div in [(1, 3), (2, 1.5), (3, 1)]:
        fn = f"{name}@{scale}x.png"
        out.resize((max(1, round(target[0] / div)), max(1, round(target[1] / div))),
                   Image.LANCZOS).save(d / fn, optimize=True)
        images.append({"filename": fn, "idiom": "universal", "scale": f"{scale}x"})
    d.joinpath("Contents.json").write_text(json.dumps(
        {"images": images, "info": {"author": "xcode", "version": 1}}, indent=2))
    print(f"  {name}: {target[0] // 3}x{target[1] // 3} pt")


def main(skin_id, src_dir):
    src = pathlib.Path(src_dir)
    cat = pathlib.Path(__file__).parent.parent / "MixtapeBuilder/Skins.xcassets"
    folder = cat / skin_id
    if folder.exists():
        shutil.rmtree(folder)
    folder.mkdir(parents=True)
    cat.joinpath("Contents.json").write_text(
        json.dumps({"info": {"author": "xcode", "version": 1}}, indent=2))
    folder.joinpath("Contents.json").write_text(json.dumps(
        {"info": {"author": "xcode", "version": 1},
         "properties": {"provides-namespace": True}}, indent=2))

    for part, pt in PARTS.items():
        base = src / f"{part}.png"
        if not base.exists():
            hits = [h for h in sorted(src.glob(f"*{part}*.png"))
                    if "_pressed" not in h.stem]
            if not hits:
                print(f"  skip {part} (no file)")
                continue
            base = hits[0]
        im = trim(Image.open(base).convert("RGBA"))
        pressed_file = src / f"{part}_pressed.png"

        if pressed_file.exists():
            # Two files: the art is already one state each.
            target = (max(1, round(im.width * (pt * 3) / im.height)), pt * 3)
            emit(folder, part, im, target)
            emit(folder, f"{part}_pressed",
                 trim(Image.open(pressed_file).convert("RGBA")), target)
        elif part in SPLITTABLE:
            # One file holding both states: cut it, brighter half rests.
            w, h = im.size
            halves = ([im.crop((0, 0, w, h // 2)), im.crop((0, h // 2, w, h))]
                      if SPLITTABLE[part] == "v" else
                      [im.crop((0, 0, w // 2, h)), im.crop((w // 2, 0, w, h))])
            halves = [trim(x) for x in halves]
            b = [brightness(x) for x in halves]
            rest, press = (0, 1) if b[0] >= b[1] else (1, 0)
            target = (max(1, round(halves[rest].width * (pt * 3) / halves[rest].height)),
                      pt * 3)
            emit(folder, part, halves[rest], target)
            emit(folder, f"{part}_pressed", halves[press], target)
        else:
            target = (max(1, round(im.width * (pt * 3) / im.height)), pt * 3)
            emit(folder, part, im, target)

    print(f"\nDone. Add  Skin(id: \"{skin_id}\", name: \"...\")  to Skin.all, then rebuild.")


if __name__ == "__main__":
    if len(sys.argv) != 3:
        sys.exit(__doc__)
    main(sys.argv[1], sys.argv[2])
