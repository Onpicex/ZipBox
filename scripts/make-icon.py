#!/usr/bin/env python3
"""用 PIL 基础图元画 ZipBox 图标:纸箱 + 拉链。输出 .iconset 各尺寸 PNG。"""
import os
import sys

from PIL import Image, ImageDraw


def draw_icon(size):
    img = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    d = ImageDraw.Draw(img)
    s = size / 1024.0  # 以 1024 为基准设计

    def px(v):
        return v * s

    # 纸箱主体(圆角矩形,留出 macOS 图标安全边距)
    box = [px(120), px(160), px(904), px(880)]
    radius = px(120)
    d.rounded_rectangle(box, radius=radius, fill=(222, 168, 86, 255),
                        outline=(150, 102, 40, 255), width=max(1, int(px(20))))
    # 箱盖折线
    d.rectangle([px(120), px(300), px(904), px(330)], fill=(150, 102, 40, 255))

    # 中缝拉链:布带
    d.rectangle([px(462), px(330), px(562), px(880)], fill=(78, 60, 38, 255))
    # 拉链齿(交错)
    tooth_h = px(46)
    y = px(350)
    left = True
    while y + tooth_h < px(820):
        if left:
            d.rectangle([px(472), y, px(512), y + tooth_h], fill=(235, 226, 205, 255))
        else:
            d.rectangle([px(512), y, px(552), y + tooth_h], fill=(235, 226, 205, 255))
        left = not left
        y += tooth_h + px(8)
    # 拉头
    d.rounded_rectangle([px(478), px(800), px(546), px(872)], radius=px(16),
                        fill=(235, 226, 205, 255), outline=(78, 60, 38, 255),
                        width=max(1, int(px(10))))
    d.ellipse([px(496), px(856), px(528), px(900)], fill=(78, 60, 38, 255))

    return img


def main(out_dir):
    os.makedirs(out_dir, exist_ok=True)
    base = draw_icon(1024)
    sizes = {
        "icon_16x16.png": 16, "icon_16x16@2x.png": 32,
        "icon_32x32.png": 32, "icon_32x32@2x.png": 64,
        "icon_128x128.png": 128, "icon_128x128@2x.png": 256,
        "icon_256x256.png": 256, "icon_256x256@2x.png": 512,
        "icon_512x512.png": 512, "icon_512x512@2x.png": 1024,
    }
    for name, sz in sizes.items():
        im = base if sz == 1024 else base.resize((sz, sz), Image.LANCZOS)
        im.save(os.path.join(out_dir, name))
    print(f"iconset 写入 {out_dir}")


if __name__ == "__main__":
    main(sys.argv[1] if len(sys.argv) > 1 else "ZipBox.iconset")
