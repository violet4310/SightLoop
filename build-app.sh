#!/bin/sh
set -eu
cd "$(dirname "$0")"
./swift-local build -c release --product SightLoop
bin="$(./swift-local build -c release --show-bin-path)"
app="${APP_OUTPUT:-$PWD/dist/SightLoop.app}"
icons="$PWD/.build/SightLoop.iconset"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" "$icons"
# 各尺寸都从同一份透明原稿采样，避免多次缩放让小尺寸 Dock 图标变糊。
for size in 16 32 128 256 512; do
  sips -z "$size" "$size" Assets/SightLoop.png --out "$icons/icon_${size}x${size}.png" >/dev/null
  sips -z "$((size * 2))" "$((size * 2))" Assets/SightLoop.png --out "$icons/icon_${size}x${size}@2x.png" >/dev/null
done
iconutil -c icns "$icons" -o "$app/Contents/Resources/SightLoop.icns"
install -m 755 "$bin/SightLoop" "$app/Contents/MacOS/SightLoop"
# SwiftPM 的调试符号可能记录构建者的绝对路径，只剥离待分发的副本。
xcrun strip -S -x "$app/Contents/MacOS/SightLoop"
install -m 644 Info.plist "$app/Contents/Info.plist"
codesign --force --sign "${SIGN_IDENTITY:--}" "$app"
codesign --verify --strict "$app"
printf '%s\n' "$app"
