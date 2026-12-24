#!/bin/bash
# GH Status를 Xcode로 빌드해 dist/GH-Status.dmg를 만든다.
# 키체인에 Developer ID Application 인증서가 있으면 그걸로 Inside-Out 서명한다.
#   NOTARY=프로필이름 ./dmg.sh          Apple 공증까지 받는다
#   NOTARY=프로필이름 ./dmg.sh upload   공증받은 DMG를 릴리스에 올린다
# 인증서가 여러 개면 SIGN에 security find-identity가 보여 주는 40자 값을 넣어 고른다.
set -euo pipefail
cd "$(dirname "$0")"
APP="build/Release/GH Status.app"
WIDGET="$APP/Contents/PlugIns/GHStatusWidget.appex"
DMG="dist/GH-Status.dmg"
REPO="Junjak-Personal/github-dashboard"
UPLOAD="${1:-}"
stop() { printf '\n멈춤: %s\n' "$1" >&2; exit 1; }
VERSION=$(tr -d '[:space:]' < VERSION)
[ -n "$VERSION" ] || stop "VERSION 파일이 비어 있습니다."
TAG="${TAG:-v$VERSION}"

if [ "$UPLOAD" = upload ]; then
  [ -n "${NOTARY:-}" ] || stop "공증받은 것만 올립니다. NOTARY=프로필이름 ./dmg.sh upload 로 실행해 주세요."
  [ "$(gh api "repos/$REPO" --jq .permissions.push 2>/dev/null)" = true ] || stop "지금 gh 계정으로는 $REPO 에 올릴 수 없습니다. gh auth switch 로 계정을 바꿔 주세요."
fi
xcodebuild -version >/dev/null 2>&1 || stop "Xcode가 필요합니다. 설치해 한 번 연 뒤 sudo xcode-select -s /Applications/Xcode.app 을 실행하고 다시 해 주세요."
echo "빌드하는 중"
if ! xcodebuild -project GHStatus.xcodeproj -target GHStatus -configuration Release \
  SYMROOT="$PWD/build" OBJROOT="$PWD/build/obj" build >build.log 2>&1; then
  grep -E 'error:' build.log | sort -u | head -20 >&2 || true
  stop "빌드하지 못했습니다. 전체 기록: $PWD/build.log"
fi

SIGN="${SIGN:-$(security find-identity -v -p codesigning | grep -m1 'Developer ID Application' | awk '{print $2}' || true)}"
[ -n "$SIGN" ] || [ -z "${NOTARY:-}" ] || stop "키체인에 Developer ID Application 인증서가 없습니다. Xcode 설정의 Accounts에서 Manage Certificates로 만들어 주세요."
if [ -n "$SIGN" ]; then
  # 중첩 번들은 반드시 Inside-Out 순서로 서명한다(--deep 금지)
  if [ -d "$WIDGET" ]; then
    codesign --force --options runtime --timestamp --entitlements Widget/Widget.entitlements --sign "$SIGN" "$WIDGET"
  fi
  codesign --force --options runtime --timestamp --entitlements App/App.entitlements --sign "$SIGN" "$APP"
  codesign -dv "$APP" 2>&1 | grep -E '^(TeamIdentifier|Timestamp)=' || true
else
  echo "Developer ID 인증서가 없어 임시 서명으로 만듭니다"
fi
codesign --verify --deep --strict "$APP"
if [ -d "$WIDGET" ]; then
  ENT=$(codesign -d --entitlements - "$WIDGET" 2>&1 || true)
  grep -q 'com.apple.security.app-sandbox' <<<"$ENT" || stop "위젯 서명에 App Sandbox 권한이 없습니다."
  grep -q 'com.apple.security.application-groups' <<<"$ENT" || stop "위젯 서명에 App Group 권한이 없습니다."
fi

ROOM=$(mktemp -d)
trap 'rm -rf "${ROOM:?}"' EXIT
ditto "$APP" "$ROOM/GH Status.app"
ln -s /Applications "$ROOM/Applications"
mkdir -p dist
hdiutil create -volname "GH Status" -srcfolder "$ROOM" -fs HFS+ -format UDZO -ov "$DMG" >/dev/null
if [ -n "$SIGN" ]; then codesign --timestamp --sign "$SIGN" "$DMG"; fi
if [ -n "${NOTARY:-}" ]; then
  echo "공증받는 중"
  xcrun notarytool submit "$DMG" --keychain-profile "$NOTARY" --wait | tee build/notary.log || true
  if ! grep -q 'status: Accepted' build/notary.log; then
    ID=$(awk '/^ *id:/ {print $2; exit}' build/notary.log)
    [ -z "$ID" ] || xcrun notarytool log "$ID" --keychain-profile "$NOTARY" || true
    stop "공증이 거절됐습니다. 위 기록에 이유가 있습니다."
  fi
  xcrun stapler staple "$DMG"
  spctl -a -t open --context context:primary-signature -v "$DMG"
fi
echo "만들었습니다: $PWD/$DMG"
if [ "$UPLOAD" = upload ]; then
  if ! gh release view "$TAG" --repo "$REPO" >/dev/null 2>&1; then
    gh release create "$TAG" --title "GH Status $TAG" --generate-notes --latest --repo "$REPO"
  fi
  gh release upload "$TAG" "$DMG" --clobber --repo "$REPO"
  gh release edit "$TAG" --latest --repo "$REPO"
  echo "올렸습니다 ($TAG): https://github.com/$REPO/releases/latest"
fi
