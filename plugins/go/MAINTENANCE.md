# go 플러그인 유지 규칙

확인: 2026-12-02 (Asia/Seoul) · go 1.19.1

`plugins/go` 를 고칠 때 이 파일이 정본이다. SKILL.md · 루트 README · 훅 머리 주석에는 이 파일을 가리키는 한 줄만 둔다.

1. **같은 커밋에서 맞춘다.** 훅 · 스크립트 · 스킬 명령 · 경로를 바꾸면 같은 커밋에서 아래도 고친다. 어긋난 채로 머지하지 않는다.
   - `plugins/go/skills/*/SKILL.md`
   - 루트 `README.md`(소개 · 설치 · 명령), `docs/GUIDE.md` 의 해당 절(훅 · plan-gate · 검증), `CHANGELOG.md`(이력)
   - `plugins/go/hooks/hooks.json` 과 관련 `*.test.sh`
   - `plugins/go` 안에 `AGENTS.md` · `CLAUDE.md` 가 생기면 그 파일. 대상 저장소의 규칙 파일은 go 가 고치지 않는다. 경고와 보고만 한다.
2. **불필요한 규칙과 절을 점검하고, 지우면 이유를 남긴다.** 스킬을 고치는 PR 마다, 그리고 공식 Claude Code 기능이 바뀐 것을 알았을 때 아래를 찾아 지우거나 한 곳으로 모은다.
   - 더 이상 트리거되지 않는 규칙(부르지 않는 명령 · 없는 경로 · 죽은 분기)
   - 다른 파일과 같은 말을 반복하는 절
   - 공식 기능으로 대체되어 go 에 둘 이유가 사라진 절

   점검할 공식 문서: [skills](https://code.claude.com/docs/en/skills.md) · [hooks](https://code.claude.com/docs/en/hooks.md) ·
   [hooks-guide](https://code.claude.com/docs/en/hooks-guide.md) · [permission-modes](https://code.claude.com/docs/en/permission-modes.md) ·
   [agent-teams](https://code.claude.com/docs/en/agent-teams.md) · [code-review-local](https://code.claude.com/docs/en/code-review-local.md) ·
   [ultrareview](https://code.claude.com/docs/en/ultrareview.md) · [changelog](https://code.claude.com/docs/en/changelog).
   지우거나 남긴 이유는 PR 본문이나 `CHANGELOG.md` 한 줄에 적는다.

   대체하지 않고 유지하는 것(이유가 바뀌기 전까지):
   - `/go:review` 를 `/code-review` · `/ultrareview` 로 바꾸지 않는다. 교차 모델 리뷰가 설계의 핵심이다.
   - 병렬 워커를 Agent teams 로 바꾸지 않는다. 실험 기능이고 기본으로 꺼져 있다.
   - `/go:plan` 을 내장 plan mode 로 바꾸지 않는다. 내장 plan mode 는 승인하면 그 세션에서 바로 구현을 시작해 초안과 확정이 갈리지 않는다.
   - 화면 도구는 Playwright(구현 중 로컬 mock 확인)와 Aside(E2E 판정)로 나눠 둔다.
   - plan-gate 의 `CLAUDE_PLAN_GATE_MAX`(8) · `CLAUDE_PLAN_GATE_STALL`(3) 은 공식 연속 상한과 따로 둔다(`docs/GUIDE.md` 「plan-gate 가 판정하는 방식」 표).
   - 보관 플러그인(go-review · go-tester · go-fanout)의 파일을 활성 플러그인에 복사하지 않는다.
   - codex 동반 스크립트(`codex-companion.mjs`)를 포크해 기본 프롬프트를 바꾸지 않는다. 넣을 말은 집중 영역 문장이나 스킬에 둔다.
3. **정책 문장은 직접 명령으로 쓴다.** 「~한다 / ~하지 않는다」로 쓰고 「만약 ~하면」으로 시작하지 않는다. 이유는 한 구절 붙여도 된다.
   선택 기능의 분기(「파일이 있으면 그 도구를 쓴다」)는 분기로 남긴다.
4. **반드시 지켜야 하는 규칙은 훅이나 테스트로 옮긴다.** 스킬 문장만으로 강제하지 않는다. 예: `hooks/plan-file-gate.sh`(계획 체크박스).
5. **정본은 하나다.** 같은 절차를 SKILL.md · README · 훅 주석에 길게 반복하지 않는다. 한 파일을 정본으로 두고 나머지는 포인터로 한다.
6. **확인일과 버전을 기록한다.** 이 파일을 고친 커밋에서 맨 위 「확인:」 줄의 날짜(Asia/Seoul)와 그때의 `plugins/go` 버전을 갱신한다.
7. **플러그인 자신의 SKILL.md 도 `rulefile-check.sh` 로 검사한다.** `bash plugins/go/hooks/rulefile-check.sh --skills plugins/go` 를 돌린다.
   경고가 나면 같은 커밋에서 경로 · 명령을 고친다. 거짓 양성이면 `hooks/rulefile-check.test.sh` 의 목록에 그 문자열과 제외 이유를 적는다.
   이 검사는 차단하지 않는다(exit 0).

시험: `plugins/go/hooks/*.test.sh` 를 모두 돌린다.
