# go-skill

에이전트에게 코드를 바로 맡기지 않고, **계획 → 승인 → 구현 → 교차 리뷰 → 화면 검증** 순서로 일하게 하는 Claude Code 플러그인 `go`.

사람은 **계획을 승인하는 자리**와 **머지하는 자리**에만 있다. 같은 주의를 대화마다 다시 말하는 대신 절차를 스킬로 한 번 묶어 두고,
반드시 지켜야 하는 것(「승인은 사람만」 · 「미완료 체크박스가 남으면 끝내지 못한다」)은 훅으로 강제한다.
정답이라고 주장하는 구성은 아니고, 한 사람이 쓰는 방식이라 자주 고친다.

## 한눈에 보기

```mermaid
flowchart TD
    U(["사람: /go:plan 요청"]) --> P["1 플래닝<br/>실측 · 초안 · 목업 4안 · 결정 닫기<br/>코드는 아직 고치지 않는다"]
    P --> AP{"사람이 /go:start 를 친다<br/>말로 「시작해」는 안 된다"}
    AP --> I["2 구현 · Claude<br/>겹치지 않는 배치는 동시에<br/>Stop 훅이 체크박스를 지킨다"]
    I --> R["3 리뷰 · Codex 적대적 리뷰"]
    R --> F["4 수정 구현<br/>코드를 열어 확인한 지적만"]
    F --> D["5 배포 · 계획의 한 단계"]
    D --> V["6 화면 리뷰<br/>Codex 가 Aside CLI 로 직접 누른다"]
    V -->|"FAIL"| X["7 수정<br/>고친 범위만 다시 배포 · 시험"]
    X --> D
    V -->|"통과"| M["합본 리뷰 · 확인된 것만 고친 뒤 PR"]
    M --> H(["사람이 머지"])
```

| 누가 | 하는 일 |
|---|---|
| 사람 | 무엇을 만들지 말하고, 초안을 고치고, `/go:start` 로 승인하고, PR 을 머지한다 |
| Claude | 실측하고, 구현하고, 리뷰 지적을 코드로 확인해 고친다 |
| Codex(다른 모델) | 적대적 리뷰와 화면 시험을 맡는다. 구현한 쪽과 문맥이 다른 리뷰어가 다른 결함을 찾게 하려는 설계다 |
| 훅 | 모델 밖에서 매번 같은 규칙으로 돈다 |

<table>
  <tr>
    <td><img src="docs/images/carousel-05-guide-vs-enforce.png" alt="AGENTS.md·스킬은 모델이 읽는 안내, 훅은 하네스가 실행하는 강제" width="400"></td>
    <td><img src="docs/images/carousel-02-rule-files.png" alt="클로드는 CLAUDE.md, 코덱스는 AGENTS.md를 씁니다 — 전역·프로젝트·하위 폴더 비교표" width="400"></td>
  </tr>
</table>

규칙 파일(`AGENTS.md` · `CLAUDE.md`)과 스킬은 모델이 따르는 **안내**이고, 훅은 하네스가 실행하는 **강제**다. 그래서 반드시 지킬 것만 훅으로 옮겼다.

## 설치

```
# go (명령 셋 + Stop 훅)
/plugin marketplace add jwjinn/go-skill
/plugin install go@jwjinn-go-skill

# 교차 모델 리뷰
/plugin marketplace add openai/codex-plugin-cc
/plugin install codex@openai-codex
/codex:setup                     # Review Gate 는 켜지 않는다
```

작업하는 저장소의 `.claude/settings.json` 에 계획 파일 자리를 둔다. 나머지 설정과 도구 목록은 [상세 가이드의 설치 절](docs/GUIDE.md#설치)에 있다.

```json
{ "plansDirectory": ".claude/plans" }
```

## 쓰는 법

```
1) /go:plan 대시보드 폴링을 줄이고 그 효과를 잰다     → 실측하고 초안을 보여 준다. 결정할 것은 한 자리에서 묻는다
2) 「이것도 넣어」 「저건 빼」                        → 말하면 초안만 바뀐다
3) /go:start                                        → plan.md 확정 → 구현 → (시험 서버 검증) → 리뷰 → PR
4) 사람이 PR 을 머지한다
```

| 명령 | 하는 일 | Claude 가 스스로 부르나 |
|---|---|---|
| `/go:plan <요청>` | 코드를 실측하고 초안을 쓴다. 코드는 고치지 않는다 | 예 |
| `/go:start` | **승인.** 초안을 확정하고 구현한다 | **아니오 — 사람만 친다** |
| `/go:review` | 교차 모델 리뷰 한 사이클 후 반영 · PR | 예 (`/go:start` 가 부른다) |
| Stop 훅 | 미완료 체크박스가 남았는데 끝내려 하면 거부한다 | 자동 |

## 필요한 것 · 주의

| 도구 | 없으면 |
|---|---|
| `bash` · `git` · `jq` | plan-gate 가 계획 파일을 찾지 못하거나 아무것도 보지 못한다 |
| `node` · `codex` CLI(ChatGPT 로그인) | 교차 리뷰가 돌지 않는다 |
| `gh` | `/go:review` 가 PR 을 만들지 못한다 |
| `aside` CLI | 화면 시험(시험 서버 검증)을 돌리지 못한다. 설치 방법은 이 저장소에 없다(미확인) |

- codex 플러그인은 마켓플레이스로 설치한다. `--plugin-dir` 이나 심링크로 건 codex 는 찾지 못해 리뷰가 멈춘다.
- `.claude/` 는 Claude Code 의 보호 경로다. `default` · `acceptEdits` 모드에서는 계획 파일을 쓸 때 확인창이 뜬다.
- 다른 모델이 리뷰한다고 항상 더 정확하지는 않고, 규칙 파일이 성공률을 올린다는 통제된 증거도 없다. 확인되지 않은 것은 [한계](docs/GUIDE.md#한계)에 따로 적었다.

## 더 보기

| 문서 | 내용 |
|---|---|
| [`docs/GUIDE.md`](docs/GUIDE.md) | 왜 만들었나 · 7단계 흐름 · 시험 서버 검증 · 사용법 · 화면 목업 루프 · plan-gate 판정 · 설치 상세 · 운영 규칙 · 검증 기록 · 한계 |
| [`CHANGELOG.md`](CHANGELOG.md) | 버전별 이력과 판단 기록 |
| [`plugins/go/MAINTENANCE.md`](plugins/go/MAINTENANCE.md) | 이 플러그인을 고칠 때 따르는 유지 규칙. 문서의 정본은 하나이고 다른 파일은 그것을 가리키는 포인터만 둔다 |

## 라이선스

[MIT](LICENSE)
