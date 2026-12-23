# GH Status

GitHub 조직의 열린 PR, 이슈, 마일스톤, 프로젝트, Actions, 배포, Codex 리뷰를 한 창에서 보는 앱입니다. Mac과 윈도우는 같은 화면을 쓰고, 아이폰은 간단한 목록을 보여 줍니다.

- 메뉴 막대(윈도우는 트레이)에 나에게 온 리뷰 요청 수가 보입니다. 창을 닫아도 남아서 계속 갱신합니다.
- PR 댓글로 남은 Codex 리뷰를 읽어 할 일로 나누고, 재리뷰를 요청할 수 있습니다.
- 조직 이름, 화면 이름, 테마, 보일 탭, 알림은 앱의 설정에서 정하고 그 기기에만 저장합니다. 태그 설명은 앱의 가이드에 있습니다.
- Mac과 윈도우 앱은 로그인된 [GitHub CLI](https://cli.github.com)로 읽고, 토큰을 따로 저장하지 않습니다. GitHub에 쓰는 것은 Codex 재리뷰 버튼뿐입니다.
- 프로젝트 탭은 `gh auth refresh -s read:project`를 한 번 실행해야 나옵니다.

## Mac에 설치

macOS 14 이상과 [GitHub CLI](https://cli.github.com)가 필요합니다. `brew install gh` 다음 `gh auth login`을 실행해 둡니다.

1. [GH-Status.dmg](https://github.com/Junjak-Personal/github-dashboard/releases/latest/download/GH-Status.dmg)를 내려받아 엽니다.
2. GH Status를 Applications로 끌어 놓고 실행합니다.

창이 열리면 설정에 조직 이름을 넣습니다. 메뉴 막대 아이콘을 **왼쪽 클릭**하면 PR 요약·4탭 전환·바로 열기가 가능한 미니 팝오버가 열리고, **오른쪽 클릭**하면 기존 빠른 메뉴(상위 PR 목록·창 열기·지금 갱신·로그인 시 자동 실행·종료)가 나옵니다. macOS 알림 센터·바탕화면 위젯(Small~ExtraLarge)도 추가할 수 있습니다.

### Mac 빌드 · 서명 · 공증 · 릴리스

Xcode가 설치된 Mac에서 `./dmg.sh`를 실행하면 Universal(Apple Silicon + Intel) 바이너리로 빌드해 `dist/GH-Status.dmg`를 만듭니다.

1. **인증서 확인**: 키체인에 `Developer ID Application` 인증서가 있으면 자동으로 찾아 Hardened Runtime과 타임스탬프를 붙여 서명합니다. 없으면 임시(ad-hoc) 서명으로 DMG만 만듭니다.

```sh
security find-identity -v -p codesigning
```

인증서가 여러 개라면 출력된 40자 해시를 `SIGN=<40자 해시>`로 지정할 수 있습니다.

2. **Apple 공증 프로필 등록 (최초 1회)**: App Store Connect API 키(`.p8`) 또는 Apple ID 앱 암호 방식으로 키체인에 프로필을 저장합니다.

```sh
# 방법 A: App Store Connect API 키 (.p8)
xcrun notarytool store-credentials gh-status \
  --key <path/to/AuthKey_KEYID.p8> \
  --key-id <KEY_ID> \
  --issuer <ISSUER_ID>

# 방법 B: Apple ID + Team ID + 앱 암호 (대화형 입력, account.apple.com에서 앱 암호 발급)
xcrun notarytool store-credentials gh-status

# 이미 등록됐는지 확인
xcrun notarytool history --keychain-profile gh-status
```

3. **빌드 · 공증 · 릴리스 업로드**:

```sh
# 로컬 빌드 및 서명만 (공증·업로드 없음)
./dmg.sh

# 빌드 · 서명 · Apple 공증 · 스테이플 · Gatekeeper(spctl) 검증까지
NOTARY=gh-status ./dmg.sh

# 공증된 DMG를 GitHub Release(v1.0)의 GH-Status.dmg로 덮어쓰기 업로드
NOTARY=gh-status ./dmg.sh upload
```

- `upload`는 `NOTARY`가 지정돼 공증을 통과한 DMG만 올리며, 현재 `gh` 계정에 저장소 push 권한이 있어야 합니다(`gh auth status` / `gh auth switch`로 확인).
- `.github/workflows/apple.yml`은 `main` 푸시 시 빌드·번들·샘플 데이터 화면 검증만 수행하며, 공증받지 않은 DMG로 릴리스를 덮어쓰지 않도록 자동 업로드는 하지 않습니다. Mac 릴리스(`GH-Status.dmg`) 갱신은 위 명령으로 직접 올립니다.

## 윈도우에 설치

윈도우 10 이상과 [GitHub CLI](https://cli.github.com)가 필요합니다. `winget install GitHub.cli` 다음 `gh auth login`을 실행해 둡니다.

1. [GH-Status-windows.zip](https://github.com/Junjak-Personal/github-dashboard/releases/latest/download/GH-Status-windows.zip)을 내려받아 원하는 폴더에 풉니다.
2. `GHStatus.exe`를 실행하고 조직 이름을 넣습니다. 현재 Authenticode 코드 서명이 적용되지 않아 처음 한 번 SmartScreen 경고가 나올 수 있습니다.

창을 닫으면 트레이로 숨고, 트레이 아이콘을 누르면 다시 열립니다.

### 윈도우 빌드 · 서명 · 릴리스

- **빌드 도구체인**: `Windows/GHStatus.csproj`는 `.NET Framework 4.8`(`net48`, WinForms + WebView2) 타깃이며 `Microsoft.NETFramework.ReferenceAssemblies`를 포함합니다. .NET SDK가 있으면 Windows는 물론 macOS/Linux에서도 컴파일할 수 있지만, 실행과 WebView2 화면 검증은 Windows에서 이뤄집니다.

```sh
dotnet build Windows/GHStatus.csproj -c Release -o out
```

- **자동 빌드 · 릴리스 (`.github/workflows/windows.yml`)**: `Windows/**`, `Screen/**` 등이 `main`에 푸시되거나 수동 실행(`workflow_dispatch`)되면 `windows-latest` 러너에서 빌드와 샘플 데이터 화면 6종 검증을 수행한 뒤, 통과하면 `GH-Status-windows.zip`을 만들어 `v1.0` 릴리스에 자동 덮어쓰기(`--clobber`) 업로드합니다.
- **코드 서명 현황**: `Windows/GHStatus.csproj`와 `.github/workflows/windows.yml`에는 현재 Windows 코드 서명(Authenticode)이 구현되어 있지 않아 미서명 바이너리로 배포됩니다.

## 아이폰에 설치

iOS 17 이상이 필요합니다. Mac의 Xcode에서 `GHStatus.xcodeproj`를 열고 다음 순서로 합니다.

1. `GHStatusPhone`과 `GHStatusPhoneWidget` 타깃의 Signing & Capabilities에서 자기 Team을 고릅니다. 번들 ID나 App Group(`group.dev.junjak.ghstatus`)이 겹친다고 나오면 두 타깃과 각 `Info.plist`의 `AppGroupId`를 같은 값으로 맞춥니다.
2. 아이폰을 연결하고 실행합니다.
3. 앱 설정에 조직 이름과 읽기 전용 GitHub 토큰을 넣습니다. 토큰은 아이폰 키체인에만 저장됩니다.
4. 아이폰 홈 화면에서 GH Status 위젯(Small·Medium·Large)을 추가하면 앱과 같은 PR 요약을 볼 수 있습니다.

## 구조

- `Screen/index.html`: Mac과 윈도우가 함께 쓰는 화면
- `App`: Mac 앱. 큰 창, 메뉴 막대 팝오버·빠른 메뉴, gh 실행, 위젯 스냅샷 동기화를 맡습니다.
- `Widget`, `PhoneWidget`: Mac(Small~ExtraLarge)·iPhone(Small~Large) 공용 WidgetKit 위젯과 확장 설정
- `Windows`: 윈도우 앱. 창과 트레이, gh 실행을 맡습니다.
- `Phone`, `Core`: 아이폰 앱과 공용 모델(`WidgetStatus`, `Tag`, `Badge`, `Links`)·조회 코드
- `dmg.sh`: Mac 앱 빌드·서명·공증·릴리스 업로드 스크립트
- `.github/workflows/`: CI 검증(`apple.yml`, `core.yml`) 및 Windows 자동 빌드·릴리스(`windows.yml`)
- `tools/make_project.py`: Swift 파일을 더하거나 뺐을 때 Xcode 프로젝트를 다시 만듭니다.
