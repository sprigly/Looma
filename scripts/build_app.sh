#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT_DIR"

APP_VERSION="$(tr -d '[:space:]' < "$ROOT_DIR/VERSION")"
APP_VERSION="${APP_VERSION#v}"
APP_BUILD="${APP_BUILD:-38}"
[[ "$APP_VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo "VERSION 应为主版本.次版本.补丁版本" >&2; exit 1; }

echo "▶ Building 拾光 · Looma v${APP_VERSION} (native SwiftUI macOS app)..."
swift build -c release

BIN_PATH="$(swift build -c release --show-bin-path)/Looma"
APP_DIR="$ROOT_DIR/build/拾光 · Looma.app"
CONTENTS="$APP_DIR/Contents"
MACOS_DIR="$CONTENTS/MacOS"
RES_DIR="$CONTENTS/Resources"

rm -rf "$ROOT_DIR/build/ShiNian.app" "$APP_DIR"
mkdir -p "$MACOS_DIR" "$RES_DIR"
cp "$BIN_PATH" "$MACOS_DIR/Looma"

# Generate bespoke macOS AppIcon.icns using built-in Swift + CoreGraphics + iconutil
ICONSET_DIR="$ROOT_DIR/build/AppIcon.iconset"
rm -rf "$ICONSET_DIR"
mkdir -p "$ICONSET_DIR"

swift - "$ICONSET_DIR" << 'SWIFT_EOF'
import AppKit
import CoreGraphics
import Foundation

let outDir = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)

func renderIcon(px: Int) -> NSBitmapImageRep {
    let size = CGSize(width: px, height: px)
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: px,
        pixelsHigh: px,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    )!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let ctx = NSGraphicsContext.current!.cgContext

    let rect = CGRect(origin: .zero, size: size)
    let inset = CGFloat(px) * 0.08
    let cardRect = rect.insetBy(dx: inset, dy: inset)
    let radius = cardRect.width * 0.225

    let path = CGPath(roundedRect: cardRect, cornerWidth: radius, cornerHeight: radius, transform: nil)
    ctx.saveGState()
    ctx.addPath(path)
    ctx.clip()

    let colors = [
        CGColor(srgbRed: 0.16, green: 0.22, blue: 0.54, alpha: 1.0),
        CGColor(srgbRed: 0.29, green: 0.34, blue: 0.85, alpha: 1.0),
        CGColor(srgbRed: 0.48, green: 0.28, blue: 0.86, alpha: 1.0)
    ] as CFArray
    let space = CGColorSpaceCreateDeviceRGB()
    let grad = CGGradient(colorsSpace: space, colors: colors, locations: [0.0, 0.55, 1.0])!
    ctx.drawLinearGradient(
        grad,
        start: CGPoint(x: cardRect.minX, y: cardRect.maxY),
        end: CGPoint(x: cardRect.maxX, y: cardRect.minY),
        options: []
    )

    let glowColors = [
        CGColor(srgbRed: 0.99, green: 0.78, blue: 0.42, alpha: 0.46),
        CGColor(srgbRed: 0.99, green: 0.78, blue: 0.42, alpha: 0.0)
    ] as CFArray
    let glow = CGGradient(colorsSpace: space, colors: glowColors, locations: [0.0, 1.0])!
    ctx.drawRadialGradient(
        glow,
        startCenter: CGPoint(x: cardRect.maxX * 0.82, y: cardRect.maxY * 0.82),
        startRadius: 0,
        endCenter: CGPoint(x: cardRect.maxX * 0.82, y: cardRect.maxY * 0.82),
        endRadius: cardRect.width * 0.65,
        options: []
    )
    ctx.restoreGState()

    ctx.addPath(path)
    ctx.setStrokeColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.24))
    ctx.setLineWidth(max(1.0, CGFloat(px) * 0.012))
    ctx.strokePath()

    let cx = rect.midX
    let cy = rect.midY
    let outerR = cardRect.width * 0.31
    let innerR = cardRect.width * 0.105

    let star = CGMutablePath()
    star.move(to: CGPoint(x: cx, y: cy + outerR))
    star.addQuadCurve(to: CGPoint(x: cx + outerR, y: cy), control: CGPoint(x: cx + innerR, y: cy + innerR))
    star.addQuadCurve(to: CGPoint(x: cx, y: cy - outerR), control: CGPoint(x: cx + innerR, y: cy - innerR))
    star.addQuadCurve(to: CGPoint(x: cx - outerR, y: cy), control: CGPoint(x: cx - innerR, y: cy - innerR))
    star.addQuadCurve(to: CGPoint(x: cx, y: cy + outerR), control: CGPoint(x: cx - innerR, y: cy + innerR))
    star.closeSubpath()

    ctx.setShadow(offset: CGSize(width: 0, height: -CGFloat(px) * 0.015), blur: CGFloat(px) * 0.06, color: CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.28))
    ctx.addPath(star)
    ctx.setFillColor(CGColor(srgbRed: 1.0, green: 0.99, blue: 0.96, alpha: 0.97))
    ctx.fillPath()

    let dotR = cardRect.width * 0.055
    let dotRect = CGRect(
        x: cx + outerR * 0.68 - dotR,
        y: cy + outerR * 0.66 - dotR,
        width: dotR * 2,
        height: dotR * 2
    )
    ctx.setFillColor(CGColor(srgbRed: 0.99, green: 0.80, blue: 0.38, alpha: 1.0))
    ctx.fillEllipse(in: dotRect)

    NSGraphicsContext.restoreGraphicsState()
    return rep
}

let sizes: [(Int, String)] = [
    (16, "icon_16x16.png"),
    (32, "icon_16x16@2x.png"),
    (32, "icon_32x32.png"),
    (64, "icon_32x32@2x.png"),
    (128, "icon_128x128.png"),
    (256, "icon_128x128@2x.png"),
    (256, "icon_256x256.png"),
    (512, "icon_256x256@2x.png"),
    (512, "icon_512x512.png"),
    (1024, "icon_512x512@2x.png")
]

for (px, name) in sizes {
    let rep = renderIcon(px: px)
    if let data = rep.representation(using: .png, properties: [:]) {
        try data.write(to: outDir.appendingPathComponent(name))
    }
}
SWIFT_EOF

iconutil -c icns "$ICONSET_DIR" -o "$RES_DIR/AppIcon.icns"
rm -rf "$ICONSET_DIR"

cat > "$CONTENTS/Info.plist" << PLIST_EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key>
    <string>拾光 · Looma</string>
    <key>CFBundleDisplayName</key>
    <string>拾光 · Looma</string>
    <key>CFBundleIdentifier</key>
    <string>com.looma.macos</string>
    <key>CFBundleVersion</key>
    <string>${APP_BUILD}</string>
    <key>CFBundleShortVersionString</key>
    <string>${APP_VERSION}</string>
    <key>CFBundleExecutable</key>
    <string>Looma</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSSupportsAutomaticGraphicsSwitching</key>
    <true/>
</dict>
</plist>
PLIST_EOF

codesign --force --sign - "$APP_DIR"
codesign --verify --deep --strict "$APP_DIR"
echo "✅ Built native macOS app: $APP_DIR"
