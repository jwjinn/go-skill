#!/usr/bin/env bash
# rulefile-check.sh 시험. 픽스처는 임시 디렉토리에만 만든다.
SELF=$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)
H="$SELF/rulefile-check.sh"
D=$(mktemp -d)
pass=0; fail=0
ok() { echo "  ok   $1"; pass=$((pass+1)); }
no() { echo "  FAIL $1"; fail=$((fail+1)); }
warns() { printf '%s\n' "$1" | grep -vc '^검사 ' ; }

mkdir -p "$D/a/scripts" "$D/a/src" "$D/a/sub"
printf '#!/bin/sh\n' > "$D/a/scripts/ok.sh"; : > "$D/a/src/app.py"

echo "=== (a) 있는 경로 · 있는 스크립트"
printf '# 규칙\n\n- 시험: `bash scripts/ok.sh`\n- 진입: `src/app.py` · `scripts/`\n' > "$D/a/AGENTS.md"
o=$(bash "$H" "$D/a"); rc=$?
[ "$(warns "$o")" -eq 0 ] && ok "경고 0" || no "경고가 나왔다: $o"
case "$o" in *"검사 0개"*) no "검사 0개 · 탐지기가 아무것도 안 봤다" ;; *"검사 "*) ok "검사 수를 센다(탐지기 생존)" ;; *) no "요약 줄 없음" ;; esac
[ "$rc" -eq 0 ] && ok "exit 0" || no "exit $rc"
[ -z "$(bash "$H" --hook "$D/a")" ] && ok "--hook 은 어긋남이 없으면 조용" || no "--hook 이 말했다"

echo "=== (b) 없는 경로"
printf -- '- 진입: `src/does-not-exist/foo.py`\n' > "$D/a/CLAUDE.md"
o=$(bash "$H" "$D/a"); rc=$?
printf '%s' "$o" | grep -q '경로 없음: src/does-not-exist/foo.py' && ok "경고 1 이상" || no "못 잡았다: $o"
[ "$rc" -eq 0 ] && ok "exit 0(차단하지 않는다)" || no "exit $rc"
h=$(bash "$H" --hook "$D/a"); rc=$?
case "$h" in *"고치지 않는다"*) ok "--hook 짧은 경고" ;; *) no "--hook 경고 없음: $h" ;; esac
[ "$rc" -eq 0 ] && ok "--hook 도 exit 0" || no "--hook exit $rc"
rm -f "$D/a/CLAUDE.md"

echo "=== (c) 없는 테스트 디렉토리를 가리키는 명령"
printf -- '- 시험: `pytest tests/removed`\n' > "$D/a/CLAUDE.md"
o=$(bash "$H" "$D/a")
printf '%s' "$o" | grep -q 'tests/removed' && ok "경고" || no "못 잡았다: $o"
case "$o" in *"어긋남 0개"*) no "성공으로 표시했다" ;; *) ok "성공으로 표시하지 않는다" ;; esac
rm -f "$D/a/CLAUDE.md"

echo "=== (d) 본문의 일반 단어"
printf 'run the test and check it. `and` `test` `and/or`\n' > "$D/a/CLAUDE.md"
o=$(bash "$H" "$D/a")
[ "$(warns "$o")" -eq 0 ] && ok "and · test 를 경로로 보지 않는다" || no "오인: $o"
rm -f "$D/a/CLAUDE.md"

echo "=== 한 단계 아래는 읽고 펜스 안은 읽지 않는다"
printf -- '- `src/gone.py`\n' > "$D/a/sub/AGENTS.md"
printf '```\nbash scripts/missing.sh\n```\n' > "$D/a/CLAUDE.md"
o=$(bash "$H" "$D/a")
printf '%s' "$o" | grep -q 'sub/AGENTS.md:1: 경로 없음: src/gone.py' && ok "하위 AGENTS.md 를 읽는다" || no "하위를 못 읽었다: $o"
printf '%s' "$o" | grep -q 'missing.sh' && no "펜스 안을 읽었다" || ok "펜스 안은 보지 않는다(못 보는 것)"

echo "=== 대조군: 판정을 끄면 (b) 가 조용해진다"
printf -- '- 진입: `src/does-not-exist/foo.py`\n' > "$D/a/CLAUDE.md"
sed 's/^found() {$/found() { return 0/' "$H" > "$D/sab.sh"
o=$(bash "$D/sab.sh" "$D/a")
printf '%s' "$o" | grep -q '경로 없음' && no "사보타주가 발화하지 않았다" || ok "found 를 끄면 (b) 경고가 사라진다(시험이 판정을 지킨다)"

echo "=== 플러그인 자신의 SKILL.md"
# 거짓 양성: 스킬이 가리키는 대상 저장소의 경로다. 플러그인 트리에는 없는 것이 맞다.
#   .claude/review-rules.md · .claude/rules/       대상 저장소의 리뷰 규칙 · 경로별 규칙
#   web/ · .claude/skills/kill-ai-slop/scripts/scan.mjs   대상 저장소의 web 과 슬롭 스캐너
#   scripts/pre-merge-check.sh                     대상 저장소의 머지 전 검사
known='.claude/review-rules.md
.claude/rules/
web/
.claude/skills/kill-ai-slop/scripts/scan.mjs
scripts/pre-merge-check.sh'
o=$(bash "$H" --skills "$SELF/.."); rc=$?
[ "$rc" -eq 0 ] && ok "exit 0" || no "exit $rc"
case "$o" in *"검사 0개"*) no "검사 0개 · SKILL.md 를 못 읽었다" ;; *) ok "SKILL.md 를 읽는다" ;; esac
new=$(printf '%s\n' "$o" | grep -v '^검사 ' | sed 's/.* //' | sort -u | grep -vxF "$known")
[ -z "$new" ] && ok "알려진 거짓 양성 밖의 경고 0" || no "새 경고(경로를 고치거나 위 목록에 이유와 함께 더한다): $new"

echo "pass=$pass fail=$fail"
rm -rf "$D"
[ "$fail" -eq 0 ]
