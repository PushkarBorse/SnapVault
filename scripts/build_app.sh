#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
APP_NAME="SnapperVault"
APP_VERSION="${APP_VERSION:-0.4.1}"
APP_BUILD="${APP_BUILD:-5}"
BUILD_DIR="$ROOT_DIR/dist"
APP_BUNDLE="$BUILD_DIR/$APP_NAME.app"
INSTALL_TO_APPS=false
BUILD_DMG=false

for arg in "$@"; do
  case "$arg" in
    --install) INSTALL_TO_APPS=true ;;
    --dmg) BUILD_DMG=true ;;
    *)
      echo "Unknown option: $arg (supported: --install, --dmg)" >&2
      exit 1
      ;;
  esac
done

echo "==> Building $APP_NAME (release)..."
cd "$ROOT_DIR"
swift build -c release

BIN_PATH="$(swift build -c release --show-bin-path)/$APP_NAME"
if [[ ! -f "$BIN_PATH" ]]; then
  echo "Error: built binary not found at $BIN_PATH" >&2
  exit 1
fi

echo "==> Packaging $APP_BUNDLE..."
rm -rf "$APP_BUNDLE"
mkdir -p "$APP_BUNDLE/Contents/MacOS" "$APP_BUNDLE/Contents/Resources"
cp "$BIN_PATH" "$APP_BUNDLE/Contents/MacOS/$APP_NAME"

echo "==> Generating AppIcon.icns..."
ICON_TMP="$(mktemp -d)"
ICONSET_DIR="$ICON_TMP/AppIcon.iconset"
mkdir -p "$ICONSET_DIR"

swift - "$ICON_TMP/icon_1024.png" <<'SWIFT'
import AppKit
import CoreGraphics
import Foundation

let outPath = CommandLine.arguments[1]
let size = 1024
let cs = CGColorSpace(name: CGColorSpace.sRGB)!
let ctx = CGContext(
    data: nil,
    width: size,
    height: size,
    bitsPerComponent: 8,
    bytesPerRow: 0,
    space: cs,
    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
)!

let rect = CGRect(x: 0, y: 0, width: size, height: size)
let insetRect = rect.insetBy(dx: 84, dy: 84)
let cornerRadius: CGFloat = 196

// Clip to macOS squircle-like rounded rect
let bgPath = CGPath(roundedRect: insetRect, cornerWidth: cornerRadius, cornerHeight: cornerRadius, transform: nil)
ctx.saveGState()
ctx.addPath(bgPath)
ctx.clip()

// Rich deep indigo -> vibrant blue gradient
let gradColors = [
    CGColor(srgbRed: 0.09, green: 0.12, blue: 0.28, alpha: 1.0),
    CGColor(srgbRed: 0.14, green: 0.36, blue: 0.86, alpha: 1.0)
] as CFArray
let grad = CGGradient(colorsSpace: cs, colors: gradColors, locations: [0.0, 1.0])!
ctx.drawLinearGradient(
    grad,
    start: CGPoint(x: insetRect.minX, y: insetRect.minY),
    end: CGPoint(x: insetRect.maxX, y: insetRect.maxY),
    options: []
)

// Subtle inner selection frame
let innerFrame = CGRect(x: 260, y: 270, width: 470, height: 470)
let innerPath = CGPath(roundedRect: innerFrame, cornerWidth: 36, cornerHeight: 36, transform: nil)
ctx.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.12))
ctx.addPath(innerPath)
ctx.fillPath()
ctx.setStrokeColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.45))
ctx.setLineWidth(10)
ctx.setLineDash(phase: 0, lengths: [24, 18])
ctx.addPath(innerPath)
ctx.strokePath()
ctx.setLineDash(phase: 0, lengths: [])

// Crisp white viewfinder corner brackets
ctx.setStrokeColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.96))
ctx.setLineWidth(38)
ctx.setLineCap(.round)
ctx.setLineJoin(.round)

let bMinX: CGFloat = 228, bMaxX: CGFloat = 762
let bMinY: CGFloat = 238, bMaxY: CGFloat = 772
let arm: CGFloat = 104

let corners: [(CGPoint, CGPoint, CGPoint)] = [
    (CGPoint(x: bMinX, y: bMaxY - arm), CGPoint(x: bMinX, y: bMaxY), CGPoint(x: bMinX + arm, y: bMaxY)),
    (CGPoint(x: bMaxX - arm, y: bMaxY), CGPoint(x: bMaxX, y: bMaxY), CGPoint(x: bMaxX, y: bMaxY - arm)),
    (CGPoint(x: bMinX, y: bMinY + arm), CGPoint(x: bMinX, y: bMinY), CGPoint(x: bMinX + arm, y: bMinY)),
    (CGPoint(x: bMaxX - arm, y: bMinY), CGPoint(x: bMaxX, y: bMinY), CGPoint(x: bMaxX, y: bMinY + arm))
]
for (p1, p2, p3) in corners {
    ctx.move(to: p1)
    ctx.addLine(to: p2)
    ctx.addLine(to: p3)
    ctx.strokePath()
}

// Vibrant coral-red annotation pointer arrow pointing into the frame
let arrowStart = CGPoint(x: 780, y: 240)
let arrowEnd = CGPoint(x: 520, y: 500)
let dx = arrowEnd.x - arrowStart.x
let dy = arrowEnd.y - arrowStart.y
let angle = atan2(dy, dx)
let headLen: CGFloat = 128
let headAngle: CGFloat = .pi / 6.2
let shaftEnd = CGPoint(x: arrowEnd.x - cos(angle) * headLen * 0.68, y: arrowEnd.y - sin(angle) * headLen * 0.68)

ctx.setShadow(offset: CGSize(width: 0, height: -10), blur: 24, color: CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.35))
let coral = CGColor(srgbRed: 1.0, green: 0.32, blue: 0.28, alpha: 1.0)
ctx.setStrokeColor(coral)
ctx.setFillColor(coral)
ctx.setLineWidth(44)
ctx.setLineCap(.round)
ctx.move(to: arrowStart)
ctx.addLine(to: shaftEnd)
ctx.strokePath()

let leftWing = CGPoint(x: arrowEnd.x - headLen * cos(angle - headAngle), y: arrowEnd.y - headLen * sin(angle - headAngle))
let rightWing = CGPoint(x: arrowEnd.x - headLen * cos(angle + headAngle), y: arrowEnd.y - headLen * sin(angle + headAngle))
ctx.move(to: arrowEnd)
ctx.addLine(to: leftWing)
ctx.addLine(to: rightWing)
ctx.closePath()
ctx.fillPath()

ctx.restoreGState()

// Subtle outer border highlight
ctx.setStrokeColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.22))
ctx.setLineWidth(6)
ctx.addPath(bgPath)
ctx.strokePath()

let img = ctx.makeImage()!
let rep = NSBitmapImageRep(cgImage: img)
let data = rep.representation(using: .png, properties: [:])!
try data.write(to: URL(fileURLWithPath: outPath))
SWIFT

for px in 16 32 128 256 512; do
  sips -z $px $px "$ICON_TMP/icon_1024.png" --out "$ICONSET_DIR/icon_${px}x${px}.png" >/dev/null
  px2=$((px * 2))
  sips -z $px2 $px2 "$ICON_TMP/icon_1024.png" --out "$ICONSET_DIR/icon_${px}x${px}@2x.png" >/dev/null
done

iconutil -c icns "$ICONSET_DIR" -o "$APP_BUNDLE/Contents/Resources/AppIcon.icns"
rm -rf "$ICON_TMP"

cat > "$APP_BUNDLE/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleDevelopmentRegion</key>
  <string>en</string>
  <key>CFBundleExecutable</key>
  <string>SnapperVault</string>
  <key>CFBundleIconFile</key>
  <string>AppIcon</string>
  <key>CFBundleIdentifier</key>
  <string>com.pushkar.snappervault</string>
  <key>CFBundleInfoDictionaryVersion</key>
  <string>6.0</string>
  <key>CFBundleName</key>
  <string>SnapperVault</string>
  <key>CFBundlePackageType</key>
  <string>APPL</string>
  <key>CFBundleShortVersionString</key>
  <string>${APP_VERSION}</string>
  <key>CFBundleVersion</key>
  <string>${APP_BUILD}</string>
  <key>LSMinimumSystemVersion</key>
  <string>14.0</string>
  <key>NSHighResolutionCapable</key>
  <true/>
  <key>NSScreenCaptureUsageDescription</key>
  <string>SnapperVault needs Screen Recording permission to capture regions, full screens, and scrolling pages.</string>
  <key>NSAccessibilityUsageDescription</key>
  <string>SnapperVault uses Accessibility to auto-scroll windows during Scroll Capture.</string>
</dict>
</plist>
PLIST

SIGN_IDENTITY="${CODESIGN_IDENTITY:-}"
HAS_PERSISTENT_CERT=false
if [[ -z "$SIGN_IDENTITY" ]]; then
  if security find-identity -p codesigning 2>/dev/null | grep -Fq "\"SnapperVault Local Signing\""; then
    SIGN_IDENTITY="SnapperVault Local Signing"
  elif security find-identity -p codesigning 2>/dev/null | grep -Fq "\"SnapVault Local Signing\""; then
    SIGN_IDENTITY="SnapVault Local Signing"
  else
    SIGN_IDENTITY="SnapperVault Local Signing"
  fi
fi

if security find-identity -p codesigning 2>/dev/null | grep -Fq "\"$SIGN_IDENTITY\""; then
  HAS_PERSISTENT_CERT=true
  echo "==> Code signing with persistent identity: $SIGN_IDENTITY..."
  codesign --force --deep --sign "$SIGN_IDENTITY" \
    --requirements "=designated => identifier \"com.pushkar.snappervault\" and certificate leaf[subject.CN] = \"$SIGN_IDENTITY\"" \
    "$APP_BUNDLE"
else
  echo "==> Ad-hoc code signing (create a '$SIGN_IDENTITY' Code Signing cert in Keychain Access to preserve macOS privacy permissions across updates)..."
  codesign --force --deep --sign - "$APP_BUNDLE"
fi

echo "==> Built: $APP_BUNDLE"

if [[ "$BUILD_DMG" == "true" ]]; then
  DMG_PATH="$BUILD_DIR/${APP_NAME}-${APP_VERSION}-macOS.dmg"
  DMG_STAGE="$(mktemp -d)"
  echo "==> Creating installer DMG: $DMG_PATH..."
  cp -R "$APP_BUNDLE" "$DMG_STAGE/"
  ln -s /Applications "$DMG_STAGE/Applications"
  rm -f "$DMG_PATH"
  hdiutil create \
    -volname "$APP_NAME $APP_VERSION" \
    -srcfolder "$DMG_STAGE" \
    -ov \
    -format UDZO \
    "$DMG_PATH" >/dev/null
  rm -rf "$DMG_STAGE"
  if [[ "$HAS_PERSISTENT_CERT" == "true" ]]; then
    codesign --force --sign "$SIGN_IDENTITY" "$DMG_PATH"
  fi
  echo "==> Created DMG: $DMG_PATH"
fi

if [[ "$INSTALL_TO_APPS" == "true" ]]; then
  echo "==> Installing to /Applications/$APP_NAME.app..."
  rm -rf "/Applications/$APP_NAME.app"
  cp -R "$APP_BUNDLE" "/Applications/$APP_NAME.app"
  echo "==> Installed! Launch with: open \"/Applications/$APP_NAME.app\""
else
  echo "Run with: open \"$APP_BUNDLE\"  (or pass --install to copy to /Applications, --dmg to package a .dmg)"
fi
