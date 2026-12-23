# GH Status

GitHub 조직의 열린 PR, 이슈, Actions를 보는 macOS 메뉴 막대 앱과 바탕화면 위젯입니다.

- 메뉴 막대에 나에게 온 리뷰 요청 수가 보이고, 누르면 PR·이슈·Actions 목록이 뜹니다.
- Actions는 돌고 있는 작업과 지금 단계까지 보여 줍니다.
- PR 댓글로 남은 Codex 리뷰를 읽어 처리 필요, 재리뷰 대기, 지적 없음, 리뷰 전으로 나눠 보여 줍니다. 읽는 댓글 형식은 `App/Codex.swift`에 있습니다.
- 불러올 저장소를 클릭하거나 드래그해서 고를 수 있습니다.
- 데이터는 이 Mac의 [GitHub CLI](https://cli.github.com)로 읽고, 조회만 합니다. 토큰을 따로 저장하지 않습니다.

## 설치

macOS 14 이상, Xcode, `gh auth login`이 필요합니다.

```sh
./install.sh
```

메뉴 막대의 숫자를 눌러 조직 이름을 넣으면 시작합니다. 조직 이름과 고른 저장소는 이 Mac에만 저장됩니다.

## 구조

- `App`: 메뉴 막대 앱
- `Widget`: 바탕화면 위젯. 앱이 `~/Library/Application Support/GHStatus/status.json`에 쓴 요약만 읽습니다.
- `Shared`: 둘이 함께 쓰는 코드
- `tools/make_project.py`: Swift 파일을 더하거나 뺐을 때 Xcode 프로젝트를 다시 만듭니다.
