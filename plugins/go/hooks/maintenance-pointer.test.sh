#!/usr/bin/env bash
# MAINTENANCE.md 의 일곱 항목과 포인터 줄, 규칙 파일 읽기 지시가 있는지만 본다. 준수율은 재지 않는다.
SELF=$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)
G="$SELF/.."; R="$G/../.."
M="$G/MAINTENANCE.md"
pass=0; fail=0
has() { # $1=label $2=file $3=fixed string
  if grep -qF -- "$3" "$2" 2>/dev/null; then echo "  ok   $1"; pass=$((pass+1)); else echo "  FAIL $1 · '$3' 없음 ($2)"; fail=$((fail+1)); fi
}

echo "=== (a) MAINTENANCE.md 와 일곱 항목"
[ -f "$M" ] && { echo "  ok   MAINTENANCE.md 있음"; pass=$((pass+1)); } || { echo "  FAIL MAINTENANCE.md 없음"; fail=$((fail+1)); }
has "1 같은 커밋"        "$M" "같은 커밋에서 맞춘다"
has "2 불필요 규칙 점검" "$M" "불필요한 규칙과 절을 점검"
has "3 직접 명령"        "$M" "직접 명령으로 쓴다"
has "4 훅 · 테스트 강제" "$M" "훅이나 테스트로 옮긴다"
has "5 정본 하나"        "$M" "정본은 하나다"
has "6 확인일 · 버전"    "$M" "확인: "
has "7 rulefile-check"   "$M" "rulefile-check.sh"

echo "=== (b) 포인터"
for f in "$G"/skills/*/SKILL.md "$R/README.md"; do
  d=${f%/*}; has "포인터: ${d##*/}/${f##*/}" "$f" "MAINTENANCE.md"
done

echo "=== 규칙 파일을 먼저 읽는다(2-1)"
has "plan: AGENTS.md · CLAUDE.md 를 읽는다"  "$G/skills/plan/SKILL.md"  '`AGENTS.md` 와 `CLAUDE.md` 를 읽는다'
has "plan: 문서와 코드가 다르면 코드"       "$G/skills/plan/SKILL.md"  "문서와 코드가 다르면 코드를 따르고"
has "start 워커: 규칙 파일을 읽는다"        "$G/skills/start/SKILL.md" '`AGENTS.md` 와 `CLAUDE.md` 를 읽는다'
has "README: 정본 하나 · 포인터"            "$R/README.md"             "정본은 하나이고 다른 파일은 그것을 가리키는 포인터"

echo "=== E2E 정본 · 시험 서버 검증 단계"
for s in plan start; do
  has "$s: e2e-rules.md 를 가리킨다"   "$G/skills/$s/SKILL.md" "e2e-rules.md"
  has "$s: 「시험 서버 검증」 단계"     "$G/skills/$s/SKILL.md" "「시험 서버 검증」"
done
has "plan 템플릿: 시험 서버 검증 줄"   "$G/skills/plan/SKILL.md" "- [ ] 시험 서버 검증 — 이 브랜치를 시험 서버에 배포"
has "e2e-rules.md 있음"                "$G/skills/start/e2e-rules.md" "## 2. 실행"

echo "=== E2E 형식 · 도구 포인터"
for s in plan start review; do
  has "$s: e2e-format.md 를 가리킨다"  "$G/skills/$s/SKILL.md" "e2e-format.md"
done
has "e2e-rules: e2e-format.md 를 가리킨다" "$G/skills/start/e2e-rules.md" "e2e-format.md"
has "plan: 검사기"                     "$G/skills/plan/SKILL.md"  "e2e/validate.py"
has "start: 검사기 rc 0 이 실행 조건"  "$G/skills/start/SKILL.md" "rc 0 이 아니면 실행하지 않는다"
has "start: 기준선 패스"               "$G/skills/start/SKILL.md" "기준선 패스(배포 전)"
has "start: 바깥 루프"                 "$G/skills/start/SKILL.md" "e2e/batch-loop.sh"
has "start: 공용 실행기"               "$G/skills/start/SKILL.md" "e2e/aside-run.py"
has "start: 끝 관찰"                   "$G/skills/start/SKILL.md" "e2e/observe.py"
has "review: 결과를 render 로 센다"    "$G/skills/review/SKILL.md" "e2e/render.py results"
has "review: NOT_RUN 도 must_fix"      "$G/skills/review/SKILL.md" '`NOT_RUN`'
has "review: 다른 출구 집중 영역"      "$G/skills/review/SKILL.md" "같은 데이터가"
has "e2e-rules: 쓰기 단추 규칙"        "$G/skills/start/e2e-rules.md" "쓰기 단추는 하나씩 적은 대상에만 누른다"
has "e2e-rules: 응답 본문 · 소요 시간" "$G/skills/start/e2e-rules.md" "증적에 응답 본문과 소요 시간을 남긴다"
for t in validate.py render.py observe.py batch-loop.sh aside-run.py; do
  [ -f "$G/skills/start/e2e/$t" ] && { echo "  ok   e2e/$t 있음"; pass=$((pass+1)); } || { echo "  FAIL e2e/$t 없음"; fail=$((fail+1)); }
done

echo "pass=$pass fail=$fail"
[ "$fail" -eq 0 ]
