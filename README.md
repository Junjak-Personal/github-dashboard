# GH Status

GitHub 조직의 열린 PR, 이슈, 마일스톤, 프로젝트, Actions, 배포, Codex 리뷰를 한 창에서 보는 앱입니다. Mac과 윈도우는 같은 화면을 쓰고, 아이폰은 간단한 목록을 보여 줍니다.

- 메뉴 막대(윈도우는 트레이)에 나에게 온 리뷰 요청 수가 보입니다. 창을 닫아도 남아서 계속 갱신합니다.
- PR 댓글로 남은 Codex 리뷰를 읽어 할 일로 나누고, 재리뷰를 요청할 수 있습니다.
- 조직 이름, 화면 이름, 테마, 보일 탭, 알림은 앱의 설정에서 정하고 그 기기에만 저장합니다. 태그 설명은 앱의 가이드에 있습니다.
- Mac과 윈도우 앱은 로그인된 [GitHub CLI](https://cli.github.com)로 읽고, 토큰을 따로 저장하지 않습니다. GitHub에 쓰는 것은 Codex 재리뷰 버튼뿐입니다.
- 프로젝트 탭은 `gh auth refresh -s read:project`를 한 번 실행해야 나옵니다.

## Mac에 설치

macOS 14.5 이상과 [GitHub CLI](https://cli.github.com)가 필요합니다. `brew install gh` 다음 `gh auth login`을 실행해 둡니다.

1. [GH-Status.dmg](https://github.com/Junjak-Personal/github-dashboard/releases/latest/download/GH-Status.dmg)를 내려받아 엽니다.
2. GH Status를 Applications로 끌어 놓고 실행합니다.

창이 열리면 설정에 조직 이름을 넣습니다. 메뉴 막대 아이콘을 누르면 창이 열리고 닫히며, 오른쪽 클릭하면 리뷰 요청 목록, 로그인할 때 자동 실행, 종료가 나옵니다.

### DMG 만들기

Xcode가 있는 Mac에서 `./dmg.sh`를 실행하면 `dist/GH-Status.dmg`가 나옵니다. 서명하고 공증받아 릴리스에 올리려면 Developer ID Application 인증서가 키체인에 있어야 하고, 처음 한 번 공증 계정을 저장해 둡니다.

```sh
xcrun notarytool store-credentials gh-status
NOTARY=gh-status ./dmg.sh upload
```

## 윈도우에 설치

윈도우 10 이상과 [GitHub CLI](https://cli.github.com)가 필요합니다. `winget install GitHub.cli` 다음 `gh auth login`을 실행해 둡니다.

1. [GH-Status-windows.zip](https://github.com/Junjak-Personal/github-dashboard/releases/latest/download/GH-Status-windows.zip)을 내려받아 원하는 폴더에 풉니다.
2. `GHStatus.exe`를 실행하고 조직 이름을 넣습니다. 서명이 없는 앱이라 처음 한 번 SmartScreen 경고가 나올 수 있습니다.

창을 닫으면 트레이로 숨고, 트레이 아이콘을 누르면 다시 열립니다. 직접 빌드하려면 `dotnet build Windows/GHStatus.csproj -c Release`를 실행합니다.

## 아이폰에 설치

iOS 17 이상이 필요합니다. Mac의 Xcode에서 `GHStatus.xcodeproj`를 열고 다음 순서로 합니다.

1. GHStatusPhone 타깃의 Signing & Capabilities에서 자기 Team을 고릅니다. 번들 ID가 겹친다고 나오면 바꿉니다.
2. 아이폰을 연결하고 실행합니다.
3. 앱 설정에 조직 이름과 읽기 전용 GitHub 토큰을 넣습니다. 토큰은 아이폰 키체인에만 저장됩니다.

## 구조

- `Screen/index.html`: Mac과 윈도우가 함께 쓰는 화면
- `App`: Mac 앱. 창과 메뉴 막대, gh 실행을 맡습니다.
- `Windows`: 윈도우 앱. 창과 트레이, gh 실행을 맡습니다.
- `Phone`, `Core`: 아이폰 앱과 그 조회 코드
- `tools/make_project.py`: Swift 파일을 더하거나 뺐을 때 Xcode 프로젝트를 다시 만듭니다.
