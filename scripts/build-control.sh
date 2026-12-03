#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
# Build to a directory supplied by the installer, or to the local build tree.
output_dir="${1:-$ROOT_DIR/build}"
mkdir -p "$output_dir"
stage="$(mktemp -d "$output_dir/.control.XXXXXX")"
trap 'rm -rf "$stage"' EXIT
bundle="$stage/Yogo75Control.app"
contents="$bundle/Contents"
mkdir -p "$contents/MacOS" "$contents/Resources"

MACOSX_DEPLOYMENT_TARGET=13.0 /usr/bin/swiftc -O -warnings-as-errors \
  -target "$(uname -m)-apple-macosx13.0" \
  -framework SwiftUI -framework AppKit -framework ApplicationServices \
  "$ROOT_DIR"/Sources/Yogo75Control/*.swift -o "$contents/MacOS/Yogo75Control"

/usr/bin/ditto "$ROOT_DIR/browser-extension" "$contents/Resources/browser-extension"
cp "$ROOT_DIR/hooks/claude-led-hook.py" "$contents/Resources/"
cat > "$contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>Yogo75Control</string>
<key>CFBundleIdentifier</key><string>io.github.zhouguangyu123.yogo75.control</string>
<key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
<key>CFBundleName</key><string>Yogo75Control</string>
<key>CFBundleDisplayName</key><string>YOGO 75 AI 控制台</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>2.0.0</string>
<key>CFBundleVersion</key><string>200</string>
<key>CFBundleDevelopmentRegion</key><string>zh_CN</string>
<key>CFBundleLocalizations</key><array><string>zh-Hans</string><string>en</string></array>
<key>LSMinimumSystemVersion</key><string>13.0</string>
<key>NSHighResolutionCapable</key><true/>
</dict></plist>
PLIST
/usr/bin/plutil -lint "$contents/Info.plist" >/dev/null
/usr/bin/codesign --force --deep --sign - "$bundle"
/usr/bin/codesign --verify --deep --strict "$bundle"
if [[ -e "$output_dir/Yogo75Control.app" ]]; then
  mv "$output_dir/Yogo75Control.app" "$stage/previous.app"
fi
if ! mv "$bundle" "$output_dir/Yogo75Control.app"; then
  if [[ -d "$stage/previous.app" ]]; then mv "$stage/previous.app" "$output_dir/Yogo75Control.app"; fi
  exit 1
fi
echo "Built $output_dir/Yogo75Control.app"
