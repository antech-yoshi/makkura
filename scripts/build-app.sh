#!/bin/bash
# アプリを組み立てる（build/Makkura.app）
# 版の番号は、いまのコミットの日時（UTC、例 20261214.063012）にし、更新を探しに行く GitHub のリポジトリを
# origin の URL から入れる（scripts/app-version.sh）。GitHub の Release に上げるときは scripts/release.sh を使う。
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/app-version.sh

swift build -c release

APP=build/Makkura.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources/ja.lproj"
cp .build/release/Makkura "$APP/Contents/MacOS/Makkura"
cp Resources/Info.plist "$APP/Contents/Info.plist"
app_stamp_info "$APP/Contents/Info.plist"
cp Resources/ja.lproj/InfoPlist.strings "$APP/Contents/Resources/ja.lproj/InfoPlist.strings"
# 「アップデートを確認…」で入れ替えるときは、新しい版が、いま動いているまっくらと同じ証明書で署名されているかを確かめる。
# その場かぎりの署名だと、組み立てるたびに別のアプリの扱いになって更新できないので、手元の Apple Development の証明書で署名する
IDENTITY="${MAKKURA_SIGN_IDENTITY:-$(security find-identity -v -p codesigning | sed -n 's/.*"\(Apple Development: [^"]*\)".*/\1/p' | head -1)}"
if [[ -n "$IDENTITY" ]]; then
    codesign --force --timestamp=none --sign "$IDENTITY" "$APP"
    echo "署名：$IDENTITY"
else
    codesign --force --sign - "$APP"
    echo "注意：Apple Development の証明書が見つからないので、その場かぎりの署名にしました（この版は、アプリの中から更新できません）"
fi
echo "できました：$APP（版 $APP_BUILD${APP_COMMIT:+、コミット $APP_COMMIT}）"
[ -n "$APP_REPOSITORY" ] || echo "（origin が GitHub ではないため、このアプリは新しい版を探しません）"
