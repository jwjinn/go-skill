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

echo "pass=$pass fail=$fail"
[ "$fail" -eq 0 ]
