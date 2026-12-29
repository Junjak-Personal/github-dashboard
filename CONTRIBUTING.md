# Contributing to GH Status

GH Status의 저장소 구조, 로컬 개발·테스트, 버전 관리, 플랫폼별 빌드·서명·공증·릴리스 절차를 정리한 문서입니다.

## 저장소 구조

- `VERSION`: 앱 전체(macOS · iOS · 위젯 · Windows)와 릴리스 태그의 단일 버전 원천(SemVer, 예: `1.1.0`)
- `Screen/index.html`: Mac(`WKWebView`)과 Windows(`WebView2`)가 공용으로 쓰는 단일 페이지 UI 및 캐시/동기화 로직
- `App/`: macOS 앱(창, 메뉴 막대 팝오버·빠른 메뉴, `gh` 실행 브리지, 위젯 스냅샷 동기화)
- `Widget/`, `PhoneWidget/`: macOS(Small~ExtraLarge) · iOS(Small~Large) 공용 WidgetKit 확장
- `Windows/`: Windows 앱(`.NET Framework 4.8`, WinForms + WebView2, 트레이, `gh.exe` 브리지)
- `Phone/`: iOS 앱(SwiftUI, 키체인 토큰 저장, `api.github.com` 직접 호출)
- `Core/`: 공용 Swift 모델(`WidgetStatus`, `Tag`, `Badge`, `Links`) 및 iOS 데이터 계층(`GitHub`, `Codex`, `SnapshotCache`, `Store`, `Config`, `Rows`, `Tags`)
- `tests/`: Core 단위 테스트(`main.swift`, `Transport.swift`), 화면 스모크용 가짜 `gh`(`fake_gh.py`, `FakeGh.cs`), 샘플 응답 JSON(`tests/data/`)
- `tools/make_project.py`: `VERSION`과 소스 파일 목록을 읽어 `GHStatus.xcodeproj/project.pbxproj`를 생성하는 스크립트
- `dmg.sh`: macOS Universal 빌드 · Developer ID Inside-Out 서명 · Apple 공증 · GitHub Release 업로드 스크립트
- `.github/workflows/`:
  - `core.yml`: Ubuntu(`ubuntu-24.04`)에서 Core Swift 단위 테스트 실행
  - `apple.yml`: macOS에서 `./dmg.sh` 빌드 · 번들/권한/AppIntents/Universal 아키텍처 검사 · `fake_gh.py` 7종 화면 캡처 · iOS 시뮬레이터 빌드 검증
  - `windows.yml`: `windows-latest`에서 빌드 · `GH-Status-windows.zip` 패키징 및 아키텍처 검증 · **압축 해제된 zip** 기준 7종 화면 캡처 · `main` 푸시 시 `v$(cat VERSION)` 릴리스 자동 생성/업로드

## 로컬 개발 및 테스트

### 1. Core 단위 테스트 (macOS / Linux)

```sh
swiftc Core/Codex.swift Core/Config.swift Core/GitHub.swift Core/Links.swift Core/ServiceHealth.swift Core/SnapshotCache.swift Core/Tags.swift Core/Tag.swift Core/WidgetStatus.swift tests/*.swift -o /tmp/core-test
/tmp/core-test
```

### 2. Xcode 프로젝트 재생성 (`tools/make_project.py`)

`App/`, `Core/`, `Phone/`, `Widget/`에 Swift 파일을 추가·삭제했거나 `VERSION`을 올렸을 때 저장소 루트에서 실행합니다.

```sh
python3 tools/make_project.py
```

- `VERSION` 파일 값을 읽어 모든 타깃(`GHStatus`, `GHStatusWidget`, `GHStatusPhone`, `GHStatusPhoneWidget`)의 `MARKETING_VERSION`에 반영합니다.
- 각 타깃의 `Info.plist`는 `$(MARKETING_VERSION)`을 참조합니다.

### 3. macOS 빌드 및 `fake_gh` 화면 스모크 테스트

```sh
# 로컬 빌드 및 서명 (공증·업로드 제외)
./dmg.sh

# 빌드된 앱 번들로 샘플 데이터 7종 화면 캡처 스모크
mkdir -p /tmp/ghstatus-shots
export FAKE_GH="$PWD/tests/fake_gh.py" FAKE_GH_DATA="$PWD/tests/data"
for kind in pr codex mile action proj deploy prefs; do
  "build/Release/GH Status.app/Contents/MacOS/GH Status" --capture "/tmp/ghstatus-shots/$kind.png" acme "$kind"
  head -n 1 "/tmp/ghstatus-shots/$kind.png.txt" # 0이면 가로 넘침 없음
done
```

### 4. Windows 빌드 (`dotnet build`)

`Windows/GHStatus.csproj`는 `.NET Framework 4.8`(`net48`) 타깃에 `Microsoft.NETFramework.ReferenceAssemblies`를 포함하므로, .NET SDK가 설치된 macOS/Linux에서도 컴파일 검증이 가능합니다. (실행 및 WebView2 화면 검증은 Windows에서 수행)

```sh
dotnet build Windows/GHStatus.csproj -c Release -o out
```

- `PlatformTarget=AnyCPU`, `Prefer32Bit=false`를 명시해 Windows SDK의 암묵적 `win-x86` RID 추론과 루트 `WebView2Loader.dll` 복사를 방지합니다.
- 정상 출력물에는 루트 `WebView2Loader.dll`이 없어야 하며, `runtimes/win-{x86,x64,arm64}/native/WebView2Loader.dll` 3종이 모두 포함되어야 합니다.

### 5. iOS 빌드 (Xcode)

```sh
xcodebuild -project GHStatus.xcodeproj -target GHStatusPhone -configuration Release \
  -destination 'generic/platform=iOS' CODE_SIGNING_ALLOWED=NO \
  SYMROOT="$PWD/build" OBJROOT="$PWD/build/obj" build
```

빌드 후 `build/Release-iphoneos/GH Status Phone.app/PlugIns/GHStatusPhoneWidget.appex`가 임베드되었는지 확인합니다.

## 버전 올리기 및 SemVer 릴리스 절차

1. 루트 `VERSION` 파일을 새 SemVer 값(예: `1.1.0`)으로 수정합니다.
2. `python3 tools/make_project.py`를 실행해 `GHStatus.xcodeproj`의 `MARKETING_VERSION`을 동기화합니다. (`Windows/GHStatus.csproj`는 빌드 시 `VERSION`을 직접 읽습니다.)
3. PR을 열어 `core`, `apple`, `windows` CI가 모두 통과하는지 확인한 뒤 `main`에 머지합니다.
4. `main`에 머지되면 `.github/workflows/windows.yml`이 `v$(cat VERSION)` 릴리스를 자동 생성(이미 있으면 갱신)하고 `GH-Status-windows.zip`을 업로드합니다.
5. Mac 공증 DMG(`GH-Status.dmg`)는 아래 절차로 로컬에서 공증 후 같은 태그에 업로드합니다.
6. 에셋 파일명(`GH-Status.dmg`, `GH-Status-windows.zip`)을 고정하고 릴리스를 최신(`--latest`)으로 유지하므로 `/releases/latest/download/...` 링크가 항상 최신 버전을 가리킵니다.

## Mac 서명 · Apple 공증 · 릴리스 업로드

Xcode가 설치된 Mac에서 `./dmg.sh`를 실행하면 Universal(Apple Silicon + Intel) 바이너리로 빌드해 `dist/GH-Status.dmg`를 만듭니다.

1. **인증서 확인**: 키체인에 `Developer ID Application` 인증서가 있으면 자동으로 찾아 `GHStatusWidget.appex` → `GH Status.app` 순서(Inside-Out, `--deep` 미사용)로 Hardened Runtime + 타임스탬프 서명을 적용합니다. 인증서가 없으면 임시(ad-hoc) 서명으로 DMG만 생성합니다.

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

# 등록 확인
xcrun notarytool history --keychain-profile gh-status
```

3. **빌드 · 공증 · 릴리스 업로드**:

```sh
# 로컬 빌드 및 서명만 (공증·업로드 없음)
./dmg.sh

# 빌드 · 서명 · Apple 공증 · 스테이플 · Gatekeeper(spctl) 검증까지
NOTARY=gh-status ./dmg.sh

# 공증된 DMG를 v$(cat VERSION) 릴리스에 업로드 (태그가 없으면 자동 생성, TAG=vX.Y.Z로 오버라이드 가능)
NOTARY=gh-status ./dmg.sh upload
```

- `upload`는 `NOTARY`가 지정돼 공증을 통과한 DMG만 올리며, 현재 `gh` 계정에 저장소 push 권한이 있어야 합니다(`gh auth status` / `gh auth switch`로 확인).
- `.github/workflows/apple.yml`은 공증받지 않은 DMG가 릴리스를 덮어쓰지 않도록 검증만 수행하고 자동 업로드는 하지 않습니다.

## Windows 자동 빌드 · 검증 · 릴리스

- `.github/workflows/windows.yml`은 `VERSION`, `Windows/**`, `Screen/**` 등이 변경된 PR과 `main` 푸시(및 `workflow_dispatch`)에서 실행됩니다.
- `windows` 잡은 다음을 순서대로 검증합니다.
  1. `dotnet build Windows/GHStatus.csproj -c Release -o out`
  2. `.pdb`/`.xml`을 제외한 `GH-Status` 스테이징 후 루트 `WebView2Loader.dll` 부재, `runtimes/win-{x86,x64,arm64}/native/WebView2Loader.dll` PE Machine 헤더 일치, `GHStatus.exe` AnyCPU(`Prefer32Bit=false`) `CORFlags` 및 `FileVersion` 일치 확인
  3. `GH-Status-windows.zip` 생성 후 **새 임시 폴더에 압축 해제**해 그 안의 `GHStatus.exe`로 7종 화면(`pr`, `mile`, `proj`, `deploy`, `codex`, `action`, `prefs`) 캡처 스모크 실행
- `main` 푸시(또는 수동 실행)에서 `windows` 잡이 통과하면 `release` 잡이 검증 완료된 동일한 `GH-Status-windows.zip`을 `v$(cat VERSION)` 릴리스에 업로드합니다.
- **코드 서명 현황**: 현재 Windows Authenticode 코드 서명은 적용되어 있지 않아 미서명 바이너리로 배포됩니다.
