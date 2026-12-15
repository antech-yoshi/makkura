#!/bin/zsh
# アプリを組み立てる（build/Makkura.app）
set -euo pipefail
cd "$(dirname "$0")/.."

swift build -c release

APP=build/Makkura.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources/ja.lproj"
cp .build/release/Makkura "$APP/Contents/MacOS/Makkura"
cp Resources/Info.plist "$APP/Contents/Info.plist"
cp Resources/ja.lproj/InfoPlist.strings "$APP/Contents/Resources/ja.lproj/InfoPlist.strings"
# 特別な許可（アクセシビリティなど）を使わないので、その場かぎりの署名で足りる
codesign --force --sign - "$APP"
echo "できました：$APP"
