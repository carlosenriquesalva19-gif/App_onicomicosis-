from pathlib import Path
import re

from PIL import Image


root = Path(__file__).resolve().parents[1]
source = Image.open(root / "assets" / "app_logo.jpg").convert("RGB")
width, height = source.size
crop_size = round(height * 0.586)
crop_x = round(width * 0.092)
crop_y = round(height * 0.19)
square = source.crop((crop_x, crop_y, crop_x + crop_size, crop_y + crop_size))
master = square.resize((1024, 1024), Image.Resampling.LANCZOS)
maskable = Image.new("RGB", (1024, 1024), (250, 252, 247))
maskable_mark = master.resize((720, 720), Image.Resampling.LANCZOS)
maskable.paste(maskable_mark, (152, 152))


def write_icon(relative_path: str, size: int, artwork: Image.Image = master) -> None:
    destination = root / relative_path
    destination.parent.mkdir(parents=True, exist_ok=True)
    artwork.resize((size, size), Image.Resampling.LANCZOS).save(destination, "PNG")


master.save(root / "assets" / "app_icon.png", "PNG")

android_sizes = {
    "mdpi": 48,
    "hdpi": 72,
    "xhdpi": 96,
    "xxhdpi": 144,
    "xxxhdpi": 192,
}
for density, size in android_sizes.items():
    write_icon(
        f"android/app/src/main/res/mipmap-{density}/ic_launcher.png", size
    )
    foreground_size = round(size * 2.25)
    adaptive_foreground = Image.new(
        "RGB", (foreground_size, foreground_size), (250, 252, 247)
    )
    mark_size = round(foreground_size * 0.64)
    mark = master.resize((mark_size, mark_size), Image.Resampling.LANCZOS)
    adaptive_foreground.paste(
        mark,
        ((foreground_size - mark_size) // 2, (foreground_size - mark_size) // 2),
    )
    adaptive_foreground.save(
        root
        / f"android/app/src/main/res/mipmap-{density}/ic_launcher_foreground.png",
        "PNG",
    )

for filename, size in (
    ("Icon-192.png", 192),
    ("Icon-512.png", 512),
):
    write_icon(f"web/icons/{filename}", size)
write_icon("web/icons/Icon-maskable-192.png", 192, maskable)
write_icon("web/icons/Icon-maskable-512.png", 512, maskable)
write_icon("web/favicon.png", 64)

ios_icons = root / "ios/Runner/Assets.xcassets/AppIcon.appiconset"
pattern = re.compile(r"Icon-App-(\d+(?:\.\d+)?)x\d+(?:\.\d+)?@(\d+)x\.png$")
for filename in ios_icons.iterdir():
    match = pattern.fullmatch(filename.name)
    if match:
        size = round(float(match.group(1)) * int(match.group(2)))
        write_icon(str(filename.relative_to(root)), size)

print("Generated Android, iOS, and web app icons.")
