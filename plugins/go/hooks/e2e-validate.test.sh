#!/usr/bin/env bash
# e2e/validate.py · e2e/render.py 시험. 대조군 픽스처는 skills/start/e2e/fixtures/bad-<규칙>-*.json(파일 이름의 숫자가 기대 규칙).
SELF=$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)
E="$SELF/../skills/start/e2e"
F="$E/fixtures"
PY=${PYTHON:-$(command -v /opt/homebrew/bin/python3 || command -v python3)}
D=$(mktemp -d)
pass=0; fail=0
ok() { echo "  ok   $1"; pass=$((pass+1)); }
no() { echo "  FAIL $1"; fail=$((fail+1)); }

# red <검사기> <픽스처> <규칙> — rc 1 이고 모든 위반 줄이 그 규칙 번호일 때만 0
red() {
  local o rc
  o=$("$PY" "$1" "$2"); rc=$?
  [ "$rc" -eq 1 ] || return 1
  [ -n "$o" ] || return 1
  ! printf '%s\n' "$o" | grep -v ": $3 " | grep -q .
}

echo "=== 정상 픽스처 · 형식 문서의 예시"
o=$("$PY" "$E/validate.py" "$F/valid.json"); rc=$?
[ "$rc" -eq 0 ] && [ -z "$o" ] && ok "valid.json 초록" || no "valid.json rc=$rc $o"
o=$("$PY" "$E/validate.py" "$F/render.json"); rc=$?
[ "$rc" -eq 0 ] && [ -z "$o" ] && ok "render.json 초록(고칠 줄 · llm · 전역 · 이름 규칙에 맞는 role)" || no "render.json rc=$rc $o"
awk '/^```json$/{f=1;next} f&&/^```$/{exit} f' "$SELF/../skills/start/e2e-format.md" > "$D/doc.json"
[ -s "$D/doc.json" ] && ok "문서의 첫 json 블록을 뽑았다" || no "문서에서 json 블록을 못 뽑았다"
o=$("$PY" "$E/validate.py" "$D/doc.json"); rc=$?
[ "$rc" -eq 0 ] && ok "e2e-format.md 예시 초록" || no "e2e-format.md 예시가 막혔다: $o"
"$PY" -c 'import json,sys; sys.exit(json.load(open(sys.argv[1]))!=json.load(open(sys.argv[2])))' "$D/doc.json" "$F/valid.json" \
  && ok "valid.json 이 문서 예시와 같다" || no "valid.json 과 문서 예시가 어긋났다"

echo "=== 대조군 — 전부 붉고 기대한 규칙만"
n=0; rules=""
for f in "$F"/bad-*.json; do
  b=${f##*/}; r=${b#bad-}; r=${r%%-*}; n=$((n+1)); rules="$rules $r"
  red "$E/validate.py" "$f" "$r" && ok "$b → 규칙 $r" || no "$b → 규칙 $r 이 아니다: $("$PY" "$E/validate.py" "$f")"
done
[ "$n" -ge 8 ] && ok "대조군 $n 개" || no "대조군이 $n 개뿐"
for r in 1 2 3 4 5 6 7 8; do
  case " $rules " in *" $r "*) ;; *) no "규칙 $r 대조군 없음" ;; esac
done

echo "=== 규칙을 끄면 그 대조군이 통과한다(위 시험이 규칙을 지킨다)"
for r in 1 2 3 4 5 6 7 8; do
  "$PY" - "$E/validate.py" "$D/sab$r.py" "$r" <<'PY'
import sys
src = open(sys.argv[1], encoding="utf-8").read()
key = "def err(sid, rule, msg):\n"
assert key in src
open(sys.argv[2], "w", encoding="utf-8").write(src.replace(key, key + f"    if rule == {sys.argv[3]}: return\n", 1))
PY
  missed=0; total=0
  for f in "$F"/bad-"$r"-*.json; do
    total=$((total+1))
    red "$D/sab$r.py" "$f" "$r" || missed=$((missed+1))
  done
  [ "$total" -gt 0 ] && [ "$missed" -eq "$total" ] && ok "규칙 $r 을 끈 판: 대조군 $total 개 모두 놓침 → 시험이 붉어진다" \
    || no "규칙 $r 을 끈 판이 대조군을 여전히 잡는다($missed/$total 놓침)"
done

echo "=== 렌더 — 고정 출력"
"$PY" "$E/render.py" spec "$F/render.json" > "$D/spec.md"
diff -u "$F/render.spec.expected.md" "$D/spec.md" > "$D/spec.diff" && ok "spec 렌더가 고정 출력과 같다" || no "spec 렌더 어긋남: $(head -20 "$D/spec.diff")"
"$PY" "$E/render.py" results "$F/render.json" "$F/render.results.jsonl" > "$D/res.md"
diff -u "$F/render.results.expected.md" "$D/res.md" > "$D/res.diff" && ok "results 렌더가 고정 출력과 같다" || no "results 렌더 어긋남: $(head -20 "$D/res.diff")"
grep -q '^PASS 1 · FAIL 1 · N/A 1 · NOT_RUN 1 · 미실행 1 · 합계 5' "$D/res.md" && ok "요약 수(미실행 = 결과 줄 없는 id)" || no "요약 줄이 다르다"
tail -r "$F/render.results.jsonl" 2>/dev/null > "$D/rev.jsonl" || tac "$F/render.results.jsonl" > "$D/rev.jsonl"
"$PY" "$E/render.py" results "$F/render.json" "$D/rev.jsonl" | grep -q '^| C-2-01 | FAIL |' \
  && ok "대조군: 줄 순서를 뒤집으면 C-2-01 이 FAIL(마지막 줄이 정본)" || no "마지막 줄 규칙을 시험이 못 본다"

echo "pass=$pass fail=$fail"
rm -rf "$D"
[ "$fail" -eq 0 ]
