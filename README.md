# Agent Hub

Tern 터미널에서 모든 세션의 에이전트를 pane 하나에 모아 보는 플러그인

## 기능

- 응답 필요 / 작업 중 / 완료 / 대기 중 / 종료됨 순서로 묶어서 표시
- 에이전트별 제목, 마지막 메시지, 모델, 경과 시간, 탭 번호 표시
- 항목을 클릭하면 해당 pane으로 이동
- 일반 셸에서 직접 실행한 `claude`, `codex`, `agy`, `omp`, `gemini`, `opencode`도 표시

## 설치

```sh
tern plugin install github.com/R00neyj/tern-agent-hub
```

## 사용법

명령 팔레트(`Ctrl+Shift+P`)에서 `Agent Hub 열기` 실행. 이미 열려 있으면 그 pane으로 이동함

## 참고

- Tern 1.0.5, Windows 11에서 만들었고 다른 환경에서는 확인하지 않음
- `Ctrl+Alt+Shift+Z` 단축키도 등록하지만 동작이 확인되지 않음
- 경과 시간은 플러그인이 상태를 처음 본 때부터 계산함
- 일반 셸에서 실행한 CLI는 모델과 마지막 메시지가 표시되지 않음

## 개발

```sh
tern plugin link .
tern plugin types .
tern plugin test .
```
