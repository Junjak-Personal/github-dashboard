#!/bin/bash
# GH Status를 Xcode로 빌드해 /Applications에 넣는다. 관리자 암호를 묻지 않는다.
set -euo pipefail
cd "$(dirname "$0")"
NAME="GH Status"
APP="/Applications/$NAME.app"
stop() { printf '\n멈춤: %s\n' "$1" >&2; exit 1; }

[ "$(uname)" = "Darwin" ] || stop "Mac에서 실행해 주세요."
[ "$(sw_vers -productVersion | cut -d. -f1)" -ge 14 ] || stop "macOS 14 이상이 필요합니다."
xcodebuild -version >/dev/null 2>&1 || stop "Xcode가 필요합니다. App Store에서 설치해 한 번 연 뒤 sudo xcode-select -s /Applications/Xcode.app 을 실행하고 다시 해 주세요."
PATH="/opt/homebrew/bin:/usr/local/bin:$PATH"
command -v gh >/dev/null || stop "GitHub CLI가 없습니다. brew install gh 다음 gh auth login 을 실행해 주세요."
gh api user --jq '"gh 계정: " + .login' || stop "gh에 로그인되어 있지 않습니다. gh auth login 을 실행해 주세요."

if [ -e "$APP" ]; then
  id=$(/usr/libexec/PlistBuddy -c 'Print CFBundleIdentifier' "$APP/Contents/Info.plist" 2>/dev/null || true)
  [ "$id" = "dev.junjak.ghstatus" ] || stop "$APP 에 다른 앱이 있습니다."
fi

echo "빌드하는 중"
if ! xcodebuild -project GHStatus.xcodeproj -target GHStatus -configuration Release \
  SYMROOT="$PWD/build" OBJROOT="$PWD/build/obj" build >build.log 2>&1; then
  grep -E 'error:' build.log | sort -u | head -20 >&2 || true
  stop "빌드하지 못했습니다. 전체 기록: $PWD/build.log"
fi

osascript -e 'tell application id "dev.junjak.ghstatus" to quit' >/dev/null 2>&1 || true
sleep 1
rm -rf "/Applications/GH Status.app"
ditto "build/Release/$NAME.app" "$APP"
pluginkit -a "$APP/Contents/PlugIns/GHStatusWidget.appex" || true
open "$APP"
printf '\n설치했습니다. 메뉴 막대의 숫자를 눌러 조직 이름을 넣어 주세요.\n위젯은 바탕화면을 오른쪽 클릭하고 위젯 편집에서 "%s"를 찾으면 됩니다.\n' "$NAME"
