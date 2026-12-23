# GH Status

GitHub 조직의 열린 PR, 이슈, Actions를 보는 macOS 메뉴 막대 앱, 바탕화면 위젯, 아이폰 앱, 윈도우 트레이 앱입니다.

- 메뉴 막대에 나에게 온 리뷰 요청 수가 보이고, 누르면 PR·이슈·Actions 목록이 뜹니다.
- Actions는 돌고 있는 작업과 지금 단계까지 보여 줍니다.
- PR 댓글로 남은 Codex 리뷰를 읽어 처리 필요, 재리뷰 대기, 지적 없음, 리뷰 전으로 나눠 보여 줍니다. 읽는 댓글 형식은 `Core/Codex.swift`에 있습니다.
- 위젯보다 크게 쓰려면 ⋯ 메뉴에서 바탕화면에 크게 고정을 켭니다. 다른 창 뒤에 깔리고, 끌어서 옮기거나 크기를 바꿀 수 있습니다.
- 불러올 저장소를 클릭하거나 드래그해서 고를 수 있습니다.
- Mac 앱은 데이터를 이 Mac의 [GitHub CLI](https://cli.github.com)로 읽고, 토큰을 따로 저장하지 않습니다. GitHub에 쓰는 것은 윈도우 앱의 Codex 재리뷰 버튼뿐입니다.

## Mac에 설치

macOS 14 이상, Xcode, `gh auth login`이 필요합니다.

```sh
./install.sh
```

메뉴 막대의 숫자를 눌러 조직 이름을 넣으면 시작합니다. 조직 이름과 고른 저장소는 이 Mac에만 저장됩니다.

## 아이폰에 설치

iOS 17 이상이 필요합니다. Mac의 Xcode에서 `GHStatus.xcodeproj`를 열고 다음 순서로 합니다.

1. GHStatusPhone 타깃의 Signing & Capabilities에서 자기 Team을 고릅니다. 번들 ID가 겹친다고 나오면 바꿉니다.
2. 아이폰을 연결하고 실행합니다.
3. 앱 설정에 조직 이름과 읽기 전용 GitHub 토큰을 넣습니다. 토큰은 아이폰 키체인에만 저장됩니다.

## 윈도우에 설치

윈도우 10 이상과 [GitHub CLI](https://cli.github.com)가 필요합니다. `winget install GitHub.cli` 다음 `gh auth login`을 실행해 둡니다.

1. 이 저장소의 Actions에서 최근 windows 실행을 열고 `GHStatus-windows`를 내려받아 원하는 폴더에 풉니다.
2. `GHStatus.exe`를 실행하고 조직 이름을 넣습니다. 서명이 없는 앱이라 처음 한 번 SmartScreen 경고가 나올 수 있습니다.

창을 닫으면 트레이로 숨고, 트레이 아이콘을 누르면 다시 열립니다. 직접 빌드하려면 `dotnet build Windows/GHStatus.csproj -c Release`를 실행합니다.

## 구조

- `App`: 메뉴 막대 앱
- `Phone`: 아이폰 앱
- `Windows`: 윈도우 트레이 앱. 화면은 `ui/index.html`, gh 실행과 트레이는 C#이 맡습니다.
- `Core`: Mac과 아이폰이 함께 쓰는 조회와 목록
- `Widget`: 바탕화면 위젯. 앱이 `~/Library/Application Support/GHStatus/status.json`에 쓴 요약만 읽습니다.
- `Shared`: 앱과 위젯이 함께 쓰는 코드
- `tools/make_project.py`: Swift 파일을 더하거나 뺐을 때 Xcode 프로젝트를 다시 만듭니다.
