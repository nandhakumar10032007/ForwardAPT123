from PIL import Image, ImageOps, ImageDraw
from pathlib import Path

BASE_DIR = Path(__file__).resolve().parent
AVATAR_DIR = BASE_DIR / "assets" / "Avatars"

OUTPUT_SIZE = 512
QUALITY = 90

# Individual crop settings
# (horizontal center, vertical center, crop width)
# Centers are relative to the original image dimensions.
# Crop width is relative to the original image width.

CROP_SETTINGS = {
    1:  (0.46, 0.66, 0.98),
    2:  (0.56, 0.77, 1.00),
    3:  (0.43, 0.65, 1.00),
    4:  (0.51, 0.50, 1.00),
    5:  (0.50, 0.78, 0.98),
    6:  (0.53, 0.52, 0.48),
    7:  (0.50, 0.56, 0.80),
    8:  (0.51, 0.46, 0.85),
    9:  (0.53, 0.55, 0.55),
    10: (0.50, 0.49, 0.82),
}

# Create circular preview sheet
CELL_SIZE = 200
CIRCLE_SIZE = 170

preview = Image.new(
    "RGB",
    (CELL_SIZE * 5, CELL_SIZE * 2),
    "#F7F8FC"
)

draw = ImageDraw.Draw(preview)

for i in range(1, 11):

    name = f"Avatar_{i:02d}"
    source = AVATAR_DIR / f"{name}.jfif"
    destination = AVATAR_DIR / f"{name}.webp"

    if not source.exists():
        print(f"Missing: {source.name}")
        continue

    with Image.open(source) as original:

        image = ImageOps.exif_transpose(
            original
        ).convert("RGB")

        width, height = image.size

        cx, cy, scale = CROP_SETTINGS[i]

        crop_size = min(
            int(width * scale),
            width,
            height
        )

        center_x = int(width * cx)
        center_y = int(height * cy)

        left = center_x - crop_size // 2
        top = center_y - crop_size // 2

        # Keep the crop inside the original image
        left = max(0, min(left, width - crop_size))
        top = max(0, min(top, height - crop_size))

        cropped = image.crop((
            left,
            top,
            left + crop_size,
            top + crop_size
        ))

        avatar = cropped.resize(
            (OUTPUT_SIZE, OUTPUT_SIZE),
            Image.Resampling.LANCZOS
        )

        # Save optimized square avatar
        avatar.save(
            destination,
            "WEBP",
            quality=QUALITY,
            method=6
        )

        # Generate circular preview
        thumbnail = avatar.resize(
            (CIRCLE_SIZE, CIRCLE_SIZE),
            Image.Resampling.LANCZOS
        )

        mask = Image.new(
            "L",
            (CIRCLE_SIZE, CIRCLE_SIZE),
            0
        )

        mask_draw = ImageDraw.Draw(mask)

        mask_draw.ellipse(
            (0, 0, CIRCLE_SIZE - 1, CIRCLE_SIZE - 1),
            fill=255
        )

        col = (i - 1) % 5
        row = (i - 1) // 5

        x = col * CELL_SIZE + 15
        y = row * CELL_SIZE + 5

        preview.paste(thumbnail, (x, y), mask)

        draw.text(
            (col * CELL_SIZE + 100,
             row * CELL_SIZE + 185),
            name,
            fill="#171923",
            anchor="mm"
        )

        size_kb = destination.stat().st_size / 1024

        print(
            f"{name}.webp created | "
            f"512 x 512 | {size_kb:.1f} KB"
        )

preview_path = BASE_DIR / "avatar_final_preview.png"
preview.save(preview_path)

total_size = sum(
    path.stat().st_size
    for path in AVATAR_DIR.glob("Avatar_*.webp")
)

print("\n====================================")
print("Avatar processing completed!")
print(f"Total size: {total_size / 1024:.1f} KB")
print(f"Preview: {preview_path}")
print("Original JFIF images preserved.")
print("====================================")