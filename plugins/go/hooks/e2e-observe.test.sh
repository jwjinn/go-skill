#!/usr/bin/env bash
# e2e/observe.py 시험. 가짜 관찰 명령(sleep · printf · exit)만 쓴다.
SELF=$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)
O="$SELF/../skills/start/e2e/observe.py"
F="$SELF/../skills/start/e2e/fixtures"
PY=${PYTHON:-$(command -v /opt/homebrew/bin/python3 || command -v python3)}
D=$(mktemp -d)
pass=0; fail=0
ok() { echo "  ok   $1"; pass=$((pass+1)); }
no() { echo "  FAIL $1"; fail=$((fail+1)); }
export E2E_OBS_SECRET='s3cr3t/v@lue'

"$PY" - "$F/valid.json" "$D/sc.json" "$D/res.jsonl" "$D/flag" <<'PY'
import copy, json, sys
doc = json.load(open(sys.argv[1], encoding="utf-8"))
base = doc["scenarios"][0]
doc["observe_commands"] = {
    "slow": "sleep 1; printf '%s\\n'",
    "hang": "sleep 5; printf '%s\\n'",
    "bad": "sh -c 'exit 3' --",
    "leak": "printf \"%s:$E2E_OBS_SECRET\\n\"",
    "leakerr": "echo \"${E2E_OBS_SECRET}\" >&2; false",
    "cat": "cat",
}
def row(sid, obs, **kw):
    r = copy.deepcopy(base); r["id"] = sid
    r.pop("expect_before"); r.pop("expect_after")
    r["expect"] = {"observe": [dict(zip(("kind", "via", "query", "expect"), o)) for o in obs]}
    for o, x in zip(r["expect"]["observe"], obs):
        if o["kind"] == "file":
            o["path"] = o.pop("query")
    r.update(kw)
    return r
rows = [
    row("P-01", [("sql", "slow", "a1", "a1"), ("sql", "slow", "a2", "a2"), ("sql", "slow", "a3", "a3")]),
    row("P-02", [("sql", "slow", "1", "2")]),
    row("T-01", [("sql", "hang", "x", "x")]),
    row("R-01", [("sql", "bad", "x", "")]),
    row("S-01", [("sql", "leak", "q", "q:")]),
    row("S-02", [("sql", "leakerr", "q", "q")]),
    row("F-01", [("file", "cat", sys.argv[4], "yes")]),
    row("N-01", [("sql", "slow", "n", "n")]),
]
rows[3]["expect"]["observe"][0]["expect"] = "x"
fix = copy.deepcopy(base); fix["id"] = "B-01"
fix["expect_before"] = {"observe": [{"kind": "sql", "via": "slow", "query": "before", "expect": "nope"}]}
fix["expect_after"] = {"observe": [{"kind": "sql", "via": "slow", "query": "after-ok", "expect": "after-ok"}]}
rows.append(fix)
doc["scenarios"] = rows
json.dump(doc, open(sys.argv[2], "w", encoding="utf-8"), ensure_ascii=False)
with open(sys.argv[3], "w", encoding="utf-8") as f:
    for r in rows:
        v = "N/A" if r["id"] == "N-01" else "PASS"
        f.write(json.dumps({"id": r["id"], "verdict": v, "reason": "화면 통과", "expect": "after", "ms": 100}, ensure_ascii=False) + "\n")
PY
echo no > "$D/flag"
"$PY" "$SELF/../skills/start/e2e/validate.py" "$D/sc.json" > "$D/val.out" && ok "시험 시나리오가 검사기를 통과한다" || no "검사기: $(cat "$D/val.out")"

# last <id> <python 식> — 그 id 의 마지막 줄 o 에 대해 식을 평가해 출력
last() {
  "$PY" - "$D/res.jsonl" "$1" "$2" <<'PY'
import json, sys
o = None
for line in open(sys.argv[1], encoding="utf-8"):
    d = json.loads(line)
    if d["id"] == sys.argv[2]:
        o = d
print(eval(sys.argv[3]))
PY
}

echo "=== 병렬 · 판정"
t0=$("$PY" -c 'import time; print(time.time())')
"$PY" "$O" "$D/sc.json" "$D/res.jsonl" --timeout 2 > "$D/run1.out"; rc=$?
wall=$("$PY" -c "import time; print(int((time.time()-$t0)*1000))")
[ "$rc" -eq 1 ] && ok "실패가 있으면 rc 1" || no "rc=$rc"
sum=$("$PY" - "$D/res.jsonl" <<'PY'
import json, sys
print(sum(o["ms"] for line in open(sys.argv[1], encoding="utf-8") for o in json.loads(line).get("observe", [])))
PY
)
[ "$sum" -ge 6000 ] && [ "$wall" -lt 4000 ] && ok "항목 합 ${sum}ms > 실제 ${wall}ms(병렬)" || no "병렬이 아니다: 합 ${sum}ms · 실제 ${wall}ms"
[ "$(last P-01 'o["verdict"], all(x["ok"] for x in o["observe"]), [x["out"] for x in o["observe"]]')" = "('PASS', True, ['a1', 'a2', 'a3'])" ] \
  && ok "P-01 관찰 셋 통과 · PASS 유지 · 순서대로" || no "P-01: $(last P-01 'o')"
case "$(last P-02 'o["verdict"], o["reason"]')" in *FAIL*"기대 「2」"*) ok "P-02 기대 불포함 → FAIL" ;; *) no "P-02: $(last P-02 'o')" ;; esac
case "$(last T-01 'o["verdict"], o["observe"][0]["ok"], o["observe"][0]["reason"], o["observe"][0]["ms"] < 3500')" in
  *FAIL*False*"시간 초과 2초"*True*) ok "T-01 시간 초과 → FAIL · 2초에서 끊음(sleep 5 를 기다리지 않음)" ;; *) no "T-01: $(last T-01 'o')" ;; esac
case "$(last R-01 'o["verdict"], o["observe"][0]["reason"]')" in *FAIL*"rc=3"*) ok "R-01 rc≠0 → FAIL" ;; *) no "R-01: $(last R-01 'o')" ;; esac
[ "$(last B-01 'o["verdict"], o["observe"][0]["out"]')" = "('PASS', 'after-ok')" ] && ok "B-01 결과 줄의 expect=after 로 expect_after 를 고른다" || no "B-01: $(last B-01 'o')"
[ "$(last N-01 '"observe" in o')" = False ] && ok "N/A 줄은 관찰하지 않는다" || no "N-01 을 관찰했다"
[ "$(last P-01 'o["pre_observe"]["verdict"], o["ms"]')" = "('PASS', 100)" ] && ok "새 줄은 원래 줄을 복사한다(pre_observe · ms 유지)" || no "P-01 복사: $(last P-01 'o')"

echo "=== 비밀"
raw=$(bash -c "printf \"%s:\$E2E_OBS_SECRET\\n\" q")
case "$raw" in *"$E2E_OBS_SECRET"*) ok "대조군: 가리지 않으면 명령 출력에 비밀이 있다" ;; *) no "대조군 명령이 비밀을 안 냈다: $raw" ;; esac
grep -qF "$E2E_OBS_SECRET" "$D/res.jsonl" "$D/run1.out" && no "결과 파일 · 출력에 비밀이 남았다" || ok "결과 파일 · 출력에 비밀 없음"
enc=$("$PY" -c 'import os,urllib.parse; print(urllib.parse.quote(os.environ["E2E_OBS_SECRET"], safe=""))')
grep -qF "$enc" "$D/res.jsonl" && no "URL 인코딩 비밀이 남았다" || ok "URL 인코딩 비밀 없음"
[ "$(last S-01 'o["verdict"], o["observe"][0]["out"]')" = "('PASS', 'q:***')" ] && ok "S-01 stdout 의 비밀을 *** 로" || no "S-01: $(last S-01 'o')"
[ "$(last S-02 'o["verdict"], o["observe"][0].get("err")')" = "('FAIL', '***')" ] && ok "S-02 stderr 의 비밀을 *** 로" || no "S-02: $(last S-02 'o')"

echo "=== 다시 돌리기 — 관찰 전 판정에서 다시 계산"
echo yes > "$D/flag"
"$PY" "$O" "$D/sc.json" "$D/res.jsonl" --timeout 2 --ids F-01,P-02 > /dev/null
[ "$(last F-01 'o["verdict"], o["reason"]')" = "('PASS', '화면 통과')" ] && ok "F-01 관찰이 고쳐지면 PASS 로 돌아온다" || no "F-01: $(last F-01 'o')"
[ "$(last P-02 'o["reason"].count("끝 관찰 실패")')" = 1 ] && ok "P-02 사유가 겹쳐 쌓이지 않는다" || no "P-02: $(last P-02 'o')"
[ "$(grep -c '"id": "T-01"' "$D/res.jsonl")" -eq 2 ] && ok "--ids 밖의 줄은 덧붙이지 않는다" || no "T-01 줄 수 $(grep -c '"id": "T-01"' "$D/res.jsonl")"

echo "pass=$pass fail=$fail"
rm -rf "$D"
[ "$fail" -eq 0 ]
