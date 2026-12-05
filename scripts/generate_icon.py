"""Draws the PoseGrab app icon (4:5 selfie frame with a head and shoulders) -> AppIcon-1024.png."""
import os
from PIL import Image, ImageDraw, ImageFilter

OUT = os.path.join(os.path.dirname(__file__), "..", "PoseGrab", "Assets.xcassets", "AppIcon.appiconset", "AppIcon-1024.png")
S = 2048
top, bot = (150, 90, 255), (60, 40, 200)
grad = Image.linear_gradient("L").resize((S, S))
img = Image.composite(Image.new("RGB", (S, S), bot), Image.new("RGB", (S, S), top), grad).convert("RGBA")
glow = Image.new("RGBA", (S, S), (0, 0, 0, 0))
ImageDraw.Draw(glow).ellipse([S * .05, 0, S * .85, S * .6], fill=(255, 255, 255, 60))
img = Image.alpha_composite(img, glow.filter(ImageFilter.GaussianBlur(200)))
# back frames (poses)
d = ImageDraw.Draw(img)
for dx, a in ((-.17, 120), (.17, 120)):
    x0 = S * (.5 + dx) - S * .17
    d.rounded_rectangle([x0, S * .27, x0 + S * .34, S * .27 + S * .425], int(S * .04), fill=(255, 255, 255, a))
# main 4:5 frame
shadow = Image.new("RGBA", (S, S), (0, 0, 0, 0))
fr = [S * .3, S * .2, S * .7, S * .7]
ImageDraw.Draw(shadow).rounded_rectangle([fr[0], fr[1] + S * .03, fr[2], fr[3] + S * .03], int(S * .05), fill=(20, 10, 80, 130))
img = Image.alpha_composite(img, shadow.filter(ImageFilter.GaussianBlur(50)))
d = ImageDraw.Draw(img)
d.rounded_rectangle(fr, int(S * .05), fill=(255, 255, 255, 255))
d.rounded_rectangle([fr[0] + S * .015, fr[1] + S * .015, fr[2] - S * .015, fr[3] - S * .015], int(S * .04), fill=(225, 215, 255, 255))
cx = S * .5
d.ellipse([cx - S * .075, S * .3, cx + S * .075, S * .3 + S * .17], fill=(110, 70, 220, 255))
d.pieslice([cx - S * .17, S * .5, cx + S * .17, S * .5 + S * .3], 180, 360, fill=(110, 70, 220, 255))
# numbered badge
bx, by, r = S * .72, S * .72, S * .12
d.ellipse([bx - r, by - r, bx + r, by + r], fill=(255, 190, 40, 255), outline=(255, 255, 255, 255), width=int(S * .02))
d.rectangle([bx - r * .12, by - r * .5, bx + r * .12, by + r * .5], fill=(255, 255, 255, 255))
d.polygon([(bx - r * .12, by - r * .5), (bx - r * .45, by - r * .3), (bx - r * .12, by - r * .2)], fill=(255, 255, 255, 255))
img = img.convert("RGB").resize((1024, 1024), Image.LANCZOS)
os.makedirs(os.path.dirname(OUT), exist_ok=True)
img.save(OUT, "PNG")
print("wrote", OUT)
