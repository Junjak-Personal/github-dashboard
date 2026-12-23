#!/bin/bash
# GH Status를 Xcode로 빌드해 dist/GH-Status.dmg를 만든다.
# 키체인에 Developer ID Application 인증서가 있으면 그걸로 서명하고,
# NOTARY=<notarytool 프로필 이름>을 주면 Apple 공증까지 받는다.
set -euo pipefail
cd "$(dirname "$0")"
APP="build/Release/GH Status.app"
DMG="dist/GH-Status.dmg"
stop() { printf '\n멈춤: %s\n' "$1" >&2; exit 1; }

xcodebuild -version >/dev/null 2>&1 || stop "Xcode가 필요합니다. 설치해 한 번 연 뒤 sudo xcode-select -s /Applications/Xcode.app 을 실행하고 다시 해 주세요."
echo "빌드하는 중"
if ! xcodebuild -project GHStatus.xcodeproj -target GHStatus -configuration Release \
  SYMROOT="$PWD/build" OBJROOT="$PWD/build/obj" build >build.log 2>&1; then
  grep -E 'error:' build.log | sort -u | head -20 >&2 || true
  stop "빌드하지 못했습니다. 전체 기록: $PWD/build.log"
fi

SIGN=$(security find-identity -v -p codesigning | grep -m1 -oE 'Developer ID Application: [^"]+' || true)
if [ -n "$SIGN" ]; then
  echo "서명: $SIGN"
  codesign --force --options runtime --timestamp --sign "$SIGN" "$APP"
else
  echo "Developer ID 인증서가 없어 임시 서명으로 만듭니다"
fi
codesign --verify --deep --strict "$APP"

ROOM=$(mktemp -d)
trap 'rm -rf "${ROOM:?}"' EXIT
ditto "$APP" "$ROOM/GH Status.app"
ln -s /Applications "$ROOM/Applications"
mkdir -p dist
hdiutil create -volname "GH Status" -srcfolder "$ROOM" -fs HFS+ -format UDZO -ov "$DMG" >/dev/null
if [ -n "$SIGN" ]; then codesign --timestamp --sign "$SIGN" "$DMG"; fi
if [ -n "${NOTARY:-}" ]; then
  [ -n "$SIGN" ] || stop "공증에는 Developer ID 인증서가 필요합니다."
  xcrun notarytool submit "$DMG" --keychain-profile "$NOTARY" --wait
  xcrun stapler staple "$DMG"
fi
echo "만들었습니다: $PWD/$DMG"
