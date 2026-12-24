# GH Status

GitHub 조직의 열린 PR, 이슈, 마일스톤, 프로젝트, Actions, 배포, Codex 리뷰를 한 창에서 모아 보는 앱입니다.

- **메뉴 막대 · 트레이 상주**: 나에게 온 리뷰 요청 수를 상시 보여 주며, 창을 닫아도 백그라운드에서 갱신을 이어 갑니다.
- **미니 팝오버 & 위젯**: Mac 메뉴 막대 왼쪽 클릭으로 PR 요약 팝오버를 열고, macOS·iOS 위젯으로 주요 목록을 바로 확인할 수 있습니다.
- **Codex 리뷰 대응**: PR 댓글의 Codex 판정을 정리하고, 버튼으로 재리뷰를 요청할 수 있습니다.
- **안전한 인증**: Mac과 Windows 앱은 이미 로그인된 [GitHub CLI (`gh`)](https://cli.github.com)를 그대로 쓰며 토큰을 따로 저장하지 않습니다.

## 다운로드 및 설치

### Mac

macOS 14 이상과 [GitHub CLI](https://cli.github.com)가 필요합니다.

1. 터미널에서 GitHub CLI를 설치하고 로그인합니다.
   ```sh
   brew install gh
   gh auth login
   ```
2. 최신 [GH-Status.dmg](https://github.com/Junjak-Personal/github-dashboard/releases/latest/download/GH-Status.dmg)를 내려받아 엽니다.
3. `GH Status`를 `Applications` 폴더로 끌어 놓고 실행합니다.

### Windows

Windows 10·11(64비트 x64 · ARM64 지원)과 [GitHub CLI](https://cli.github.com)가 필요합니다.

1. 터미널에서 GitHub CLI를 설치하고 로그인합니다.
   ```powershell
   winget install GitHub.cli
   gh auth login
   ```
2. 최신 [GH-Status-windows.zip](https://github.com/Junjak-Personal/github-dashboard/releases/latest/download/GH-Status-windows.zip)을 내려받아 원하는 폴더에 압축을 풉니다.
3. 폴더 안의 `GHStatus.exe`를 실행합니다.

### iPhone

iOS 17 이상이 필요합니다. App Store 배포 전까지는 Mac의 Xcode에서 `GHStatus.xcodeproj`를 열어 본인 Apple 계정의 Team으로 서명한 뒤 iPhone에 직접 설치해 사용합니다. 설치 후 앱 설정에서 조직 이름과 읽기 전용 GitHub 토큰을 입력하면 iPhone 키체인에만 저장됩니다.

## 빠른 시작

1. **조직 선택**: 앱을 처음 열면 설정 창이 뜹니다. 로그인된 `gh` 계정의 소속 조직 목록에서 고르거나 조직 이름을 직접 입력하세요.
2. **메뉴 막대 · 트레이 사용**:
   - **Mac**: 메뉴 막대 아이콘을 **왼쪽 클릭**하면 PR 요약·4탭 전환 팝오버가 열리고, **오른쪽 클릭**하면 빠른 메뉴(창 열기 · 지금 갱신 · 자동 실행 · 종료)가 나옵니다.
   - **Windows**: 창을 닫으면 트레이로 숨고, 트레이 아이콘을 클릭하면 다시 열립니다.
3. **위젯 추가**: macOS 알림 센터·바탕화면(Small~ExtraLarge) 또는 iPhone 홈 화면(Small~Large)에서 `GH Status` 위젯을 추가할 수 있습니다.
4. **맞춤 설정**: 상단 설정 버튼에서 화면 이름, 테마, 글자 크기, 보일 탭, 알림, 자동 갱신 주기를 바꿀 수 있으며 모든 설정은 이 기기에만 저장됩니다. 태그와 점의 뜻은 앱 안의 가이드(`?` 책 아이콘)에서 확인할 수 있습니다.

## 자주 묻는 질문

- **프로젝트 탭이 비어 있거나 권한 안내가 나옵니다.**
  터미널에서 `gh auth refresh -s read:project`를 한 번 실행한 뒤 앱에서 `지금 갱신`을 눌러 주세요.
- **Windows에서 처음 실행할 때 SmartScreen 경고가 뜹니다.**
  현재 Windows 앱에는 Authenticode 코드 서명이 적용되어 있지 않아 최초 실행 시 경고가 나올 수 있습니다. `추가 정보` → `실행`으로 열 수 있습니다.
- **GitHub에 무언가를 자동으로 수정하나요?**
  기본 동작은 모두 읽기 전용입니다. GitHub에 쓰기 요청을 보내는 기능은 사용자가 직접 두 번 눌러 확인하는 **Codex 재리뷰 요청 버튼**뿐입니다.
- **터미널에서 `gh auth switch`로 계정을 바꿨습니다.**
  앱이 다음 동기화 때 계정 변경을 감지해 기존 캐시와 위젯을 자동으로 비우고 새 계정 기준으로 다시 불러옵니다.

---

개발 및 배포에 참여하려면 [CONTRIBUTING.md](CONTRIBUTING.md)를 참고하세요.
