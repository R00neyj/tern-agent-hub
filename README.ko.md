# Agent Hub

[English](README.md) | 한국어

Tern 터미널에서 모든 세션의 에이전트를 사이드 패널이나 pane 하나에 모아 보는 플러그인

<img src="docs/panel-ko.png" width="324" alt="응답 필요, 작업 중, 완료, 대기 중으로 묶인 에이전트 5개와 할 일 진행률을 보여주는 사이드 패널">

(예시 데이터)

## 기능

- 응답 필요 / 작업 중 / 완료 / 대기 중 / 종료됨 순서로 묶어서 표시
- 에이전트별 제목, 마지막 메시지, 모델, 경과 시간, 탭 번호 표시
- 항목을 클릭하면 해당 pane으로 이동
- 일반 셸에서 직접 실행한 `claude`, `codex`, `agy`, `omp`, `gemini`, `opencode`도 표시
- 서브에이전트 목록을 접고 펼 수 있음
- 에이전트가 할 일 목록을 만들면 `3/7 · 지금 하는 항목`과 진행 막대 표시
- 연필 버튼으로 이름 변경. Claude Code와 omp는 대기 중이고 입력칸이 비었을 때 `/rename`을 보내 세션의 실제 이름도 바꿈. 다른 에이전트는 목록에 보이는 이름만 바뀜
- 카드를 끌어서 같은 상태 안에서 순서 변경
- 위쪽 막대나 상태 글자에 마우스를 올리면 그 상태의 에이전트만 강조
- 한국어와 영어 지원. Tern의 언어 설정을 따름

## 설치

```sh
tern plugin install github.com/R00neyj/tern-agent-hub
```

## 사용법

창 위쪽 알림 벨 옆의 별 모양 버튼으로 사이드 패널을 여닫음. 명령 팔레트(`Ctrl+Shift+P`)에서도 실행할 수 있음

| 명령 | 동작 |
|---|---|
| `Agent Hub 사이드 패널 열기/닫기` | 탭을 옮겨도 그대로 있는 패널. 단축키 `Ctrl+Alt+A` |
| `Agent Hub 사이드 패널 왼쪽/오른쪽 전환` | 패널 위치 변경 |
| `Agent Hub pane으로 열기` | pane으로 열기. 이미 열려 있으면 그 pane으로 이동 |

## 읽는 파일

Claude Code 정보를 표시하려고 `~/.claude`(또는 `CLAUDE_CONFIG_DIR`)에서 아래 파일을 읽음. 파일을 고치거나 밖으로 보내지 않음

- `sessions/*.json`: 세션 이름과 ID
- `tasks/<세션>/*.json`: 할 일 목록
- `projects/<프로젝트>/<세션>/subagents/*.meta.json`: 서브에이전트 이름과 완료 여부

## 참고

- Tern 1.0.5, Windows 11에서 만들었고 다른 환경에서는 확인하지 않음
- `Ctrl+Alt+A` 단축키와 왼쪽 패널은 동작을 확인하지 못함
- 상단 버튼, 터미널 폭 조절, 알림 위치는 Tern 내부 CSS 이름에 맞춘 것이라 Tern이 업데이트되면 어긋날 수 있음
- Tern 채팅의 서브에이전트는 입력창 위 카드를 읽어서 표시함. agy로 확인했음
- 일반 셸에서 실행한 CLI 중 서브에이전트가 표시되는 것은 Claude Code뿐임
- 진행률은 끝난 항목 수이고 남은 시간이 아님. Claude Code, omp, agy에서 확인했고 Codex는 확인하지 못함
- 일반 셸에서 실행한 agy의 할 일 목록은 확인하지 못함
- Claude Code 세션은 pane 제목에 든 세션 이름으로 찾으므로, 이름이 같은 세션이 여럿이면 가장 최근 것을 표시함
- 일반 셸에서 실행한 CLI는 모델이 표시되지 않음

## 개발

```sh
tern plugin link .
tern plugin types .
tern plugin test .
```
