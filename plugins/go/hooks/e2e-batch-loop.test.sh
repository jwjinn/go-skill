#!/usr/bin/env bash
SELF=$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)
L="$SELF/../skills/start/e2e/batch-loop.sh"
F="$SELF/../skills/start/e2e/fixtures"
export PYTHON=${PYTHON:-$(command -v /opt/homebrew/bin/python3 || command -v python3)}
D=$(mktemp -d)
pass=0; fail=0
ok() { echo "  ok   $1"; pass=$((pass+1)); }
no() { echo "  FAIL $1"; fail=$((fail+1)); }

mksc() {
  "$PYTHON" - "$F/valid.json" "$1" "$2" "$D/build.txt" <<'PY'
import copy, json, sys
doc = json.load(open(sys.argv[1], encoding="utf-8"))
row = doc["scenarios"][0]
doc["scenarios"] = [dict(copy.deepcopy(row), id=f"S-{i:02d}") for i in range(1, int(sys.argv[3]) + 1)]
doc["build_probe"] = f"cat '{sys.argv[4]}'"
json.dump(doc, open(sys.argv[2], "w", encoding="utf-8"), ensure_ascii=False)
PY
}
count() { grep -c "$2" "$1" 2>/dev/null || true; }

cat > "$D/half.sh" <<'SH'
n=$(wc -l < "$2" | tr -d ' ')
echo "$n $1" >> "$3/calls"
head -n $(( (n + 1) / 2 )) "$2" | while IFS= read -r i; do
  printf '{"id":"%s","verdict":"PASS","reason":"가짜 실행기","build":"web:fs-abc1234","expect":"after","visible":{"rule-count":1,"row":2},"requests":[{"method":"GET","path":"/api/v1/alerts/rules","status":200}]}\n' "$i" >> "$3/results.jsonl"
done
[ -n "${AFTER:-}" ] && eval "$AFTER"
exit 0
SH
cat > "$D/none.sh" <<'SH'
echo "$(wc -l < "$2" | tr -d ' ') $1" >> "$3/calls"
exit 7
SH
cat > "$D/junk.sh" <<'SH'
echo x >> "$3/calls"
while IFS= read -r i; do
  for l in '"verdict":"OK","reason":"r","build":"web:fs-abc1234"' '"verdict":"N/A","build":"web:fs-abc1234"' \
           '"verdict":"NOT_RUN","reason":"실행기가 적음","build":"web:fs-abc1234"' '"verdict":"PASS"' \
           '"verdict":"PASS","reason":"이전 판","build":"web:v1.21.0"' '"verdict":"PASS","reason":"","build":"web:fs-abc1234"'; do
    printf '{"id":"%s",%s}\n' "$i" "$l" >> "$3/results.jsonl"
  done
  printf '{"id":"%s",\n' "$i" >> "$3/results.jsonl"
done < "$2"
SH
echo "web:fs-abc1234" > "$D/build.txt"

echo "=== (a) 배치마다 절반만 적는 실행기 → 남은 id 0"
mksc "$D/a.json" 7; echo "지시서" > "$D/brief.md"
o=$(bash "$L" "$D/a.json" "bash $D/half.sh" "$D/a" --batch 3 --brief "$D/brief.md"); rc=$?
[ "$rc" -eq 0 ] && ok "rc 0" || no "rc=$rc $o"
[ "$(count "$D/a/results.jsonl" '"verdict":"PASS"')" -eq 7 ] && ok "7 개 모두 PASS 줄" || no "PASS 줄 $(count "$D/a/results.jsonl" PASS)"
[ "$(cut -d' ' -f1 "$D/a/calls" | tr '\n' ' ')" = "3 3 3 1 " ] && ok "배치 크기 3 3 3 1(빠진 것만 다시 넣는다)" || no "배치 크기: $(cut -d' ' -f1 "$D/a/calls" | tr '\n' ' ')"
[ "$(cut -d' ' -f2 "$D/a/calls" | sort -u)" = "$D/brief.md" ] && ok "지시서 · id 목록 · 결과 폴더를 넘긴다" || no "지시서 인자: $(cut -d' ' -f2 "$D/a/calls" | sort -u)"
grep -q NOT_RUN "$D/a/results.jsonl" && no "NOT_RUN 을 적었다" || ok "NOT_RUN 없음"

echo "=== (b) 아무것도 안 적는 실행기 → 진척 없음 종료 · NOT_RUN · 기본 배치 25"
mksc "$D/b.json" 30
o=$(bash "$L" "$D/b.json" "bash $D/none.sh" "$D/b"); rc=$?
[ "$rc" -eq 2 ] && ok "rc 2" || no "rc=$rc $o"
[ "$(wc -l < "$D/b/calls" | tr -d ' ')" -eq 2 ] && ok "실행기를 두 번만 불렀다" || no "실행기 $(wc -l < "$D/b/calls") 번"
[ "$(head -1 "$D/b/calls" | cut -d' ' -f1)" -eq 25 ] && ok "첫 배치 25 개" || no "첫 배치 $(head -1 "$D/b/calls")"
[ "$(head -1 "$D/b/calls" | cut -d' ' -f2)" = /dev/null ] && ok "--brief 없으면 /dev/null" || no "지시서 기본값 $(head -1 "$D/b/calls")"
[ "$(count "$D/b/results.jsonl" '"verdict": "NOT_RUN", "reason": "진척 없음 · 배치 2회 연속"')" -eq 30 ] && ok "남은 30 개 모두 NOT_RUN · 사유" || no "NOT_RUN 줄 $(count "$D/b/results.jsonl" NOT_RUN): $(head -2 "$D/b/results.jsonl")"
"$PYTHON" "$SELF/../skills/start/e2e/render.py" results "$D/b.json" "$D/b/results.jsonl" | grep -q '^PASS 0 · FAIL 0 · N/A 0 · NOT_RUN 30 · 미실행 0' \
  && ok "렌더 요약 NOT_RUN 30 · 미실행 0" || no "렌더 요약이 다르다"

echo "=== (c) 형식에 맞지 않는 줄만 적는 실행기 → 진척으로 세지 않는다"
mksc "$D/c.json" 4
o=$(bash "$L" "$D/c.json" "bash $D/junk.sh" "$D/c" --batch 2); rc=$?
[ "$rc" -eq 2 ] && ok "rc 2(OK 판정 · 사유 없는 N/A · 실행기가 쓴 NOT_RUN · build 없는 PASS · 이전 판 PASS · 사유 빈 PASS · 깨진 JSON 은 끝난 줄이 아니다)" || no "rc=$rc $o"
[ "$(wc -l < "$D/c/calls" | tr -d ' ')" -eq 2 ] && ok "두 번 뒤 멈춤" || no "실행기 $(wc -l < "$D/c/calls") 번"

sed 's/return (o.get("verdict") in/return True or (o.get("verdict") in/' "$L" > "$D/sab.sh"
cmp -s "$L" "$D/sab.sh" && no "사보타주 치환이 안 됐다"
o=$(bash "$D/sab.sh" "$D/c.json" "bash $D/junk.sh" "$D/c2" --batch 2); rc=$?
[ "$rc" -eq 0 ] && ok "대조군: 끝난 줄 판정을 끄면 같은 실행기가 rc 0(위 시험이 그 판정을 지킨다)" || no "사보타주 판 rc=$rc"

echo "=== (c2) 줄바꿈 없이 잘린 마지막 줄 뒤에도 NOT_RUN 을 모두 적는다"
mksc "$D/c3.json" 3; mkdir -p "$D/c3"; printf '{"id":"S-01","verd' > "$D/c3/results.jsonl"
o=$(bash "$L" "$D/c3.json" "bash $D/none.sh" "$D/c3"); rc=$?
"$PYTHON" "$SELF/../skills/start/e2e/render.py" results "$D/c3.json" "$D/c3/results.jsonl" | grep -q '^PASS 0 · FAIL 0 · N/A 0 · NOT_RUN 3 · 미실행 0' \
  && [ "$rc" -eq 2 ] && ok "rc 2 · NOT_RUN 3(잘린 줄과 붙지 않는다)" || no "rc=$rc $(tail -3 "$D/c3/results.jsonl")"

echo "=== (f) 이전 판 결과는 재사용하지 않는다 · 판을 모르면 멈춘다"
mksc "$D/f.json" 4; mkdir -p "$D/f"
for i in S-01 S-02 S-03 S-04; do printf '{"id":"%s","verdict":"PASS","reason":"수정 전 기대","build":"web:v1.21.0","expect":"before"}\n' "$i" >> "$D/f/results.jsonl"; done
o=$(bash "$L" "$D/f.json" "bash $D/half.sh" "$D/f" --batch 4); rc=$?
[ "$rc" -eq 0 ] && [ "$(head -1 "$D/f/calls" | cut -d' ' -f1)" -eq 4 ] && ok "수정 전 판 PASS 4 개가 있어도 수정 후 판에서 4 개 모두 다시 준다" || no "rc=$rc calls=$(cat "$D/f/calls" 2>/dev/null) $o"
echo "web:unknown" > "$D/build.txt"
o=$(bash "$L" "$D/f.json" "bash $D/half.sh" "$D/g" 2>&1); rc=$?
[ "$rc" -eq 1 ] && [ ! -e "$D/g/calls" ] && ok "build_probe 에 before · after 가 없으면 rc 1 · 실행기 0 번" || no "rc=$rc $o"
echo "web:fs-abc1234" > "$D/build.txt"

echo "=== (h) 기대 블록의 visible · requests 근거가 없는 PASS 는 끝난 줄이 아니다"
cat > "$D/bare.sh" <<'SH'
echo x >> "$3/calls"
while IFS= read -r i; do
  printf '{"id":"%s","verdict":"PASS","reason":"근거 없음","build":"web:fs-abc1234","expect":"after","visible":{"rule-count":1,"row":2}}\n' "$i" >> "$3/results.jsonl"
done < "$2"
SH
mksc "$D/h.json" 2
o=$(bash "$L" "$D/h.json" "bash $D/bare.sh" "$D/h"); rc=$?
[ "$rc" -eq 2 ] && ok "requests 없는 PASS 만 적는 실행기 → rc 2" || no "rc=$rc $o"

echo "=== (i) --only 는 그 id 만 돈다(고친 줄만 다시 돌기)"
mksc "$D/i.json" 5; printf 'S-02\nS-04\n' > "$D/i.only"
o=$(bash "$L" "$D/i.json" "bash $D/half.sh" "$D/i" --only "$D/i.only"); rc=$?
[ "$rc" -eq 0 ] && [ "$(count "$D/i/results.jsonl" PASS)" -eq 2 ] && ! grep -q '"S-01"' "$D/i/results.jsonl" \
  && ok "rc 0 · S-02 · S-04 만" || no "rc=$rc $(cat "$D/i/results.jsonl" 2>/dev/null)"

echo "=== (j) --runner 는 그 실행기 종류의 줄만 넘긴다(llm 줄이 aside 루프에서 NOT_RUN 이 되지 않는다)"
mksc "$D/j.json" 4
"$PYTHON" - "$D/j.json" <<'PY'
import json, sys
d = json.load(open(sys.argv[1], encoding="utf-8"))
for r in d["scenarios"][2:]:
    r["runner"] = "llm"; r["why"] = "시험"
json.dump(d, open(sys.argv[1], "w", encoding="utf-8"), ensure_ascii=False)
PY
o=$(bash "$L" "$D/j.json" "bash $D/half.sh" "$D/j" --runner aside); rc=$?
[ "$rc" -eq 0 ] && [ "$(count "$D/j/results.jsonl" PASS)" -eq 2 ] && ! grep -q 'S-03\|S-04\|NOT_RUN' "$D/j/results.jsonl" \
  && ok "rc 0 · aside 줄 S-01 · S-02 만" || no "rc=$rc $(cat "$D/j/results.jsonl" 2>/dev/null)"

echo "=== (k) 엉뚱한 근거(다른 판의 기대 · 다른 요청)는 끝난 줄이 아니다"
cat > "$D/wrong.sh" <<'SH'
echo x >> "$3/calls"
while IFS= read -r i; do
  printf '{"id":"%s","verdict":"PASS","reason":"r","build":"web:fs-abc1234","expect":"before","visible":{"a":0,"b":0},"requests":[{"method":"GET","path":"/api/v1/alerts/rules","status":200}]}\n' "$i" >> "$3/results.jsonl"
  printf '{"id":"%s","verdict":"PASS","reason":"r","build":"web:fs-abc1234","expect":"after","visible":{"a":0,"b":0},"requests":[{"method":"GET","path":"/api/wrong","status":500}]}\n' "$i" >> "$3/results.jsonl"
done < "$2"
SH
mksc "$D/k.json" 2
o=$(bash "$L" "$D/k.json" "bash $D/wrong.sh" "$D/k"); rc=$?
[ "$rc" -eq 2 ] && ok "expect before 인 수정 후 판 PASS · 다른 경로 500 요청 → rc 2" || no "rc=$rc $o"

echo "=== (l) --only 는 같은 판의 앞선 결과가 있어도 다시 돈다(기대를 고친 뒤)"
mksc "$D/l.json" 3; mkdir -p "$D/l"
printf '{"id":"S-02","verdict":"FAIL","reason":"옛 기대","build":"web:fs-abc1234","expect":"after"}\n' > "$D/l/results.jsonl"
printf 'S-02\n' > "$D/l.only"
o=$(bash "$L" "$D/l.json" "bash $D/half.sh" "$D/l" --only "$D/l.only"); rc=$?
[ "$rc" -eq 0 ] && [ "$(wc -l < "$D/l/calls" | tr -d ' ')" -eq 1 ] && tail -1 "$D/l/results.jsonl" | grep -q '"S-02","verdict":"PASS"' \
  && ok "S-02 를 다시 줬다" || no "rc=$rc $(cat "$D/l/calls" 2>/dev/null)"

echo "=== (m) global 줄은 --global 에서만"
mksc "$D/m.json" 3
"$PYTHON" - "$D/m.json" <<'PY'
import json, sys
d = json.load(open(sys.argv[1], encoding="utf-8"))
d["scenarios"][0]["global"] = {"read": "r", "restore": "w"}
json.dump(d, open(sys.argv[1], "w", encoding="utf-8"), ensure_ascii=False)
PY
o=$(bash "$L" "$D/m.json" "bash $D/half.sh" "$D/m"); rc=$?
[ "$rc" -eq 0 ] && ! grep -q '"S-01"' "$D/m/results.jsonl" && ok "기본은 global 줄(S-01)을 뺀다" || no "rc=$rc"
o=$(bash "$L" "$D/m.json" "bash $D/half.sh" "$D/m" --global); rc=$?
[ "$rc" -eq 0 ] && grep -q '"S-01"' "$D/m/results.jsonl" && [ "$(tail -1 "$D/m/calls" | cut -d' ' -f1)" -eq 1 ] && ok "--global 은 S-01 만" || no "rc=$rc"

echo "=== (n) 인자 · 판 확인"
mksc "$D/n.json" 2
o=$( (bash "$L" "$D/n.json" "bash $D/half.sh" "$D/n" --batch & p=$!; sleep 3; kill $p 2>/dev/null && echo HANG; wait $p) 2>&1); 
case "$o" in *HANG*) no "끝에 값 없는 --batch 가 멈추지 않는다" ;; *) ok "끝에 값 없는 --batch → 바로 끝남" ;; esac
echo "web:fs-abc1234 web:v1.21.0" > "$D/build.txt"
o=$(bash "$L" "$D/n.json" "bash $D/half.sh" "$D/n2" 2>&1); rc=$?
[ "$rc" -eq 1 ] && ok "build_probe 에 before · after 가 둘 다 보이면(롤아웃 중) rc 1" || no "rc=$rc $o"
echo "web:fs-abc1234" > "$D/build.txt"
mksc "$D/n3.json" 4
"$PYTHON" - "$D/n3.json" "$D/build.txt" "$D/flag" <<'PY'
import json, sys
d = json.load(open(sys.argv[1], encoding="utf-8"))
d["build_probe"] = f"cat '{sys.argv[2]}'; [ ! -e '{sys.argv[3]}' ]"
json.dump(d, open(sys.argv[1], "w", encoding="utf-8"), ensure_ascii=False)
PY
o=$(AFTER=": > $D/flag" bash "$L" "$D/n3.json" "bash $D/half.sh" "$D/n3" --batch 2); rc=$?
[ "$rc" -eq 4 ] && ok "배치 뒤 build_probe 가 실패하면(출력은 같아도) rc 4" || no "rc=$rc $o"

echo "=== (d) build_probe 출력이 중간에 바뀌면 멈춘다"
mksc "$D/d.json" 6
o=$(AFTER="echo web:other > $D/build.txt" bash "$L" "$D/d.json" "bash $D/half.sh" "$D/d" --batch 2); rc=$?
[ "$rc" -eq 4 ] && ok "rc 4" || no "rc=$rc $o"
[ "$(wc -l < "$D/d/calls" | tr -d ' ')" -eq 1 ] && ok "다음 배치를 띄우지 않았다" || no "실행기 $(wc -l < "$D/d/calls") 번"
echo "web:fs-abc1234" > "$D/build.txt"

echo "=== (e) pause"
mksc "$D/e.json" 5; mkdir -p "$D/e"; : > "$D/e/pause"
o=$(bash "$L" "$D/e.json" "bash $D/half.sh" "$D/e" --batch 2); rc=$?
[ "$rc" -eq 3 ] && [ ! -e "$D/e/calls" ] && ok "처음부터 pause → rc 3 · 실행기 0 번" || no "rc=$rc $o"
rm -f "$D/e/pause"
o=$(AFTER=": > $D/e/pause" bash "$L" "$D/e.json" "bash $D/half.sh" "$D/e" --batch 2); rc=$?
[ "$rc" -eq 3 ] && [ "$(wc -l < "$D/e/calls" | tr -d ' ')" -eq 1 ] && ok "배치 중에 생긴 pause → 그 배치 뒤 rc 3" || no "rc=$rc calls=$(cat "$D/e/calls" 2>/dev/null)"
rm -f "$D/e/pause"
o=$(bash "$L" "$D/e.json" "bash $D/half.sh" "$D/e" --batch 2); rc=$?
[ "$rc" -eq 0 ] && [ "$(count "$D/e/results.jsonl" PASS)" -eq 5 ] && ok "지우고 다시 돌리면 남은 id 부터 이어 끝난다" || no "rc=$rc $o"
[ "$(head -1 "$D/e/batch-1.ids")" = S-02 ] && ok "다시 돌린 첫 배치는 S-02 부터(끝난 S-01 은 다시 주지 않는다)" || no "다시 돌린 첫 배치: $(tr '\n' ' ' < "$D/e/batch-1.ids")"

echo "pass=$pass fail=$fail"
rm -rf "$D"
[ "$fail" -eq 0 ]
