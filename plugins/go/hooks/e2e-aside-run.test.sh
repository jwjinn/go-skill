#!/usr/bin/env bash
SELF=$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)
E2E="$SELF/../skills/start/e2e"
RUN="$E2E/aside-run.py"
FIX="$E2E/fixtures-aside"
PY=${PYTHON:-python3}
D=$(mktemp -d)
trap 'rm -rf "$D"' EXIT
pass=0; fail=0
ok() { echo "  ok   $1"; pass=$((pass+1)); }
no() { echo "  FAIL $1"; fail=$((fail+1)); }

mkdir -p "$D/bin"
printf '#!/usr/bin/env bash\nexec %s "%s" "$@"\n' "$PY" "$FIX/fake_aside.py" > "$D/bin/aside"
chmod +x "$D/bin/aside"
SECRET='pw-Zq9!x&y="1\\'
export PATH="$D/bin:$PATH" E2E_SECRET_REST_STAFF="$SECRET" E2E_SECRET_GENOS_MULTI="$SECRET" FAKE_PASSWORD="$SECRET"

fresh() {
  S="$D/$1/state"; O="$D/$1/out"; mkdir -p "$S"
  printf '%s' "$2" > "$S/build"
  export FAKE_ASIDE_STATE="$S"
}
verdict() { "$PY" -c 'import json,sys
rows={}
for l in open(sys.argv[1]): r=json.loads(l); rows[r["id"]]=r
r=rows.get(sys.argv[2]); print(r["verdict"]+"\t"+r["reason"] if r else "없음")' "$O/results.jsonl" "$1"; }
ids() { printf '%s\n' "$@" > "$D/ids.txt"; }

echo "=== ① 스크립트 생성 고정 출력"
"$PY" "$RUN" "$FIX/scenarios.json" --emit-script T-1-01 --emit-whoami /api/v1/auth/me --emit-account rest.staff > "$D/a.js"
cmp -s "$D/a.js" "$FIX/T-1-01.expected.js" && ok "T-1-01 스크립트가 고정 출력과 같다" || no "T-1-01 스크립트가 다르다: $(diff "$FIX/T-1-01.expected.js" "$D/a.js" | head -5)"
"$PY" "$RUN" "$FIX/scenarios.json" --emit-script BUG-T-2 --emit-build before > "$D/b.js"
cmp -s "$D/b.js" "$FIX/BUG-T-2.before.expected.js" && ok "BUG-T-2 수정 전 블록 스크립트가 고정 출력과 같다" || no "BUG-T-2 스크립트가 다르다"
grep -q '"items": \[\["visible", {"testid": "bug-banner"}\]\]' "$D/b.js" && ok "수정 전 판이면 expect_before 항목을 싣는다" || no "expect_before 를 안 실었다"

echo "=== ② 가짜 aside 로 PASS · FAIL · 시간 초과"
fresh run1 'web:fs-abc1234'
ids T-1-01 BUG-T-2 CTRL-V T-1-03 T-1-04 T-1-05 T-1-06 T-1-07 T-1-08 T-1-09 T-1-10 T-1-11 T-2-01 T-2-02
out=$(FAKE_LEAK_NET=1 "$PY" "$RUN" "$FIX/scenarios.json" "$D/ids.txt" "$O" --login "$FIX/login.json" --row-timeout 3 2>&1); rc=$?
[ "$rc" -eq 0 ] && ok "rc 0" || no "rc $rc: $out"
case "$(verdict T-1-01)" in PASS*) ok "T-1-01 PASS(보이는 수 · 없음 · GET 재확인 필드)" ;; *) no "T-1-01: $(verdict T-1-01)" ;; esac
case "$(verdict BUG-T-2)" in PASS*) ok "BUG-T-2 수정 후 판에서 expect_after 로 PASS" ;; *) no "BUG-T-2: $(verdict BUG-T-2)" ;; esac
case "$(verdict T-1-03)" in FAIL*시간\ 초과*) ok "T-1-03 시간 초과 FAIL" ;; *) no "T-1-03: $(verdict T-1-03)" ;; esac
case "$(verdict T-1-07)" in FAIL*'보임 0 / DOM 1'*) ok "DOM 에만 있으면 FAIL" ;; *) no "T-1-07: $(verdict T-1-07)" ;; esac
case "$(verdict T-2-01)" in PASS*'POST /api/v1/reports/preview 403'*) ok "POST 요청은 메서드 · 상태로 맞춘다" ;; *) no "T-2-01: $(verdict T-2-01)" ;; esac
case "$(verdict T-2-02)" in PASS*) ok "observe 만 남은 줄도 화면 판정은 한다" ;; *) no "T-2-02: $(verdict T-2-02)" ;; esac
grep '"id": "T-2-02"' "$O/results.jsonl" | grep -q '"observe": \[\]' && ok "끝 관찰은 돌리지 않는다(observe.py 몫)" || no "observe 를 채웠다"
grep '"id": "T-1-01"' "$O/results.jsonl" | grep -q '"expect": ""' && ok "expect 하나뿐인 줄은 expect 칸을 비운다" || no "T-1-01 expect 칸"
"$PY" -c 'import json,sys
r=[json.loads(l) for l in open(sys.argv[1])]
need={"id","verdict","reason","build","expect","visible","dom","requests","observe","ms","capture","runner","at"}
bad=[x["id"] for x in r if set(x)!=need]
sys.exit(1 if bad else 0)' "$O/results.jsonl" && ok "results.jsonl 칸이 형식 문서와 같다" || no "결과 칸이 다르다"
grep -q '"body": "evidence/T-1-01/refetch-0.json"' "$O/results.jsonl" && [ -s "$O/evidence/T-1-01/refetch-0.json" ] && ok "응답 본문을 파일로 남기고 경로를 적는다" || no "본문 파일 없음"
[ -s "$O/evidence/T-1-01/final.png" ] && grep -q '"capture": "evidence/T-1-01/final.png"' "$O/results.jsonl" && ok "캡처 경로" || no "캡처 없음"

fresh split 'web:fs-abc1234'
ids T-1-01
FAKE_SPLIT=1 "$PY" "$RUN" "$FIX/scenarios.json" "$D/ids.txt" "$O" --login "$FIX/login.json" >/dev/null 2>&1
case "$(verdict T-1-01)" in PASS*) ok "aside 가 긴 줄을 둘로 쪼개도 조각을 이어 붙인다" ;; *) no "쪼갠 줄: $(verdict T-1-01)" ;; esac
[ -s "$O/evidence/T-1-01/final.png" ] && ok "쪼갠 줄에서도 캡처를 복원한다" || no "쪼갠 줄에서 캡처를 잃었다"
O="$D/run1/out"; S="$D/run1/state"; export FAKE_ASIDE_STATE="$S"

case "$(verdict T-1-01)" in *'메서드 미관찰'*) ok "메서드를 못 본 요청은 근거에 그렇게 적는다" ;; *) no "T-1-01 근거에 메서드 미관찰 표시 없음" ;; esac
case "$(verdict T-1-11)" in FAIL*'GET /api/v1/x 200'*) ok "POST 만 관찰되면 GET 재조회가 성공해도 GET 기대는 FAIL" ;; *) no "T-1-11: $(verdict T-1-11)" ;; esac
case "$(verdict T-1-10)" in FAIL*'인증 확인 불가'*) ok "whoami 503 은 세션 끊김이 아니라 확인 불가 FAIL" ;; *) no "T-1-10: $(verdict T-1-10)" ;; esac
[ ! -e "$O/evidence/T-1-09/final.png" ] && grep '"id": "T-1-09"' "$O/results.jsonl" | grep -q '"capture": null' && ok "비밀을 입력한 줄은 캡처하지 않는다" || no "T-1-09 캡처가 남았다"

echo "=== 쓰기 단추 · llm 줄"
case "$(verdict T-1-04)" in FAIL*'쓰기 대상 미선언'*) ok "write_targets 없이 「삭제」 click 은 FAIL" ;; *) no "T-1-04: $(verdict T-1-04)" ;; esac
grep -qx 'T-1-04' "$S/invocations" && no "T-1-04 를 aside 로 돌렸다(눌렀을 수 있다)" || ok "T-1-04 는 aside 를 부르지 않았다"
case "$(verdict T-1-05)" in FAIL*'쓰기 대상 미선언: 삭제'*) ok "실행 중 쓰기 단추 감지도 FAIL" ;; *) no "T-1-05: $(verdict T-1-05)" ;; esac
case "$(verdict T-1-08)" in PASS*) ok "write_targets {kind,name} 에 있는 대상의 쓰기 단추는 누른다" ;; *) no "T-1-08: $(verdict T-1-08)" ;; esac
"$PY" "$RUN" "$FIX/scenarios.json" --emit-script T-1-08 | head -1 | grep -q '"writeTargets": \["e2e-t-r1"\]' && ok "write_targets 객체는 이름으로 넘긴다" || no "writeTargets 정규화"
[ "$(verdict T-1-06)" = "없음" ] && grep -qx 'T-1-06' "$O/llm-ids.txt" && ok "runner: llm 줄은 건너뛰고 llm-ids.txt 로 넘긴다" || no "llm 줄 처리: $(verdict T-1-06)"

echo "=== 같은 갈래는 세션을 잇는다"
[ "$(grep -cx rest.staff "$S/logins")" -eq 1 ] && ok "viewer 갈래 로그인 1 번(줄 12개)" || no "viewer 로그인 $(grep -cx rest.staff "$S/logins") 번"
[ "$(grep -cx genos.multi "$S/logins")" -eq 1 ] && ok "operator 갈래 로그인 1 번" || no "operator 로그인 $(grep -cx genos.multi "$S/logins") 번"
[ "$(cat "$S/broker-second")" = "404" ] && ok "비밀번호 주소는 두 번째 요청에 404" || no "두 번째 요청: $(cat "$S/broker-second")"

echo "=== ③ 대조군: 틀린 기대는 FAIL"
case "$(verdict CTRL-V)" in FAIL*'row 보임 2 / DOM 2 (기대 5)'*) ok "CTRL-V FAIL" ;; *) no "CTRL-V: $(verdict CTRL-V)" ;; esac
fresh run2 'web:v1.0.0'
ids BUG-T-2
"$PY" "$RUN" "$FIX/scenarios.json" "$D/ids.txt" "$O" --login "$FIX/login.json" >/dev/null 2>&1
case "$(verdict BUG-T-2)" in FAIL*'bug-banner 보임 0'*) ok "수정 전 판이면 expect_before 로 판정(같은 화면이 FAIL)" ;; *) no "BUG-T-2 before: $(verdict BUG-T-2)" ;; esac
grep -q '"expect": "before"' "$O/results.jsonl" && ok "결과에 고른 블록(before)을 적는다" || no "expect 칸"

if command -v node >/dev/null 2>&1; then
  "$PY" "$RUN" "$FIX/scenarios.json" --emit-script T-1-08 | sed -n '/^function writeAllowed/,/^}/p' > "$D/wa.js"
  printf '%s\n' 'const t=["e2e-t-r1"]; const c=[["e2e-t-r1 삭제",true],["e2e-t-r10 삭제",false],["xe2e-t-r1 삭제",false],["행 e2e-t-r1 · 삭제",true],["https://a/x/e2e-t-r1",true],["e2e-t-r1.bak 삭제",false]];' \
    'const bad=c.filter(([s,w])=>writeAllowed(s,t)!==w); if(bad.length){console.log(JSON.stringify(bad));process.exit(1)}' >> "$D/wa.js"
  [ -s "$D/wa.js" ] && node "$D/wa.js" && ok "쓰기 대상 이름은 낱말 경계로만 맞춘다(e2e-t-r10 은 e2e-t-r1 이 아니다)" || no "writeAllowed 가 비슷한 이름을 허용한다"
else
  echo "  skip node 없음 — writeAllowed 시험 생략"
fi

echo "=== 판(build_probe)"
fresh run3 'web:unknown'
ids T-1-01
"$PY" "$RUN" "$FIX/scenarios.json" "$D/ids.txt" "$O" --login "$FIX/login.json" >/dev/null 2>&1; rc=$?
[ "$rc" -eq 2 ] && [ ! -e "$O/results.jsonl" ] && [ ! -e "$S/invocations" ] && ok "판이 둘 다 아니면 돌리지 않고 rc 2" || no "판 불일치 rc $rc"
fresh run4 'web:fs-abc1234'
ids T-9-01
"$PY" "$RUN" "$FIX/scenarios.json" "$D/ids.txt" "$O" --login "$FIX/login.json" >/dev/null 2>&1; rc=$?
[ "$rc" -eq 2 ] && ! grep -q T-9-01 "$O/results.jsonl" 2>/dev/null && ok "도중에 판이 바뀌면 그 갈래 결과를 적지 않고 rc 2" || no "판 바뀜 rc $rc"

fresh run7 'web:fs-abc1234'
: > "$S/probe-fail"
ids T-1-01
"$PY" "$RUN" "$FIX/scenarios.json" "$D/ids.txt" "$O" --login "$FIX/login.json" >/dev/null 2>&1; rc=$?
[ "$rc" -eq 2 ] && [ ! -e "$S/invocations" ] && [ ! -e "$O/results.jsonl" ] && ok "판 문자열을 내도 build_probe 가 실패하면 돌리지 않고 rc 2" || no "probe 실패 rc $rc"

echo "=== ⑤ 전역 줄 · id · select 쓰기"
mkg() {
  "$PY" - "$FIX/scenarios.json" "$D/g.json" "$1" <<'PY'
import copy, json, sys
d = json.load(open(sys.argv[1], encoding="utf-8"))
r = next(x for x in d["scenarios"] if x["id"] == "T-1-01")
r["global"] = {"read": 'cat "$GSTATE"', "restore": sys.argv[3]}
s = copy.deepcopy(r); s["id"] = "S-1"; s["global"] = None; s["write_targets"] = []
s["steps"] = [{"do": "open", "path": "/x"}, {"do": "select", "target": {"label": "동작"}, "value": "삭제"}, {"do": "expect"}]
u = copy.deepcopy(s); u["id"] = "../x"
d["scenarios"] += [s, u]
json.dump(d, open(sys.argv[2], "w", encoding="utf-8"), ensure_ascii=False)
PY
}
export GSTATE="$D/gstate"; echo 30 > "$GSTATE"
fresh run8 'web:fs-abc1234'; mkg 'echo 30 > "$GSTATE"'; ids T-1-01
"$PY" "$RUN" "$D/g.json" "$D/ids.txt" "$O" >/dev/null 2>&1; rc=$?
[ "$rc" -eq 2 ] && [ ! -s "$O/results.jsonl" ] && ok "전역 줄은 --global-ok 없이 돌지 않는다" || no "전역 줄 rc $rc"
"$PY" "$RUN" "$D/g.json" "$D/ids.txt" "$O" --global-ok >/dev/null 2>&1
case "$(verdict T-1-01)" in PASS*) ok "--global-ok · 되돌린 값이 같으면 PASS" ;; *) no "T-1-01: $(verdict T-1-01)" ;; esac
fresh run9 'web:fs-abc1234'; mkg 'echo 99 > "$GSTATE"'; echo 30 > "$GSTATE"
"$PY" "$RUN" "$D/g.json" "$D/ids.txt" "$O" --global-ok >/dev/null 2>&1
case "$(verdict T-1-01)" in FAIL*'복구 대조'*) ok "되읽은 전역 값이 다르면 FAIL" ;; *) no "T-1-01: $(verdict T-1-01)" ;; esac
ids S-1; "$PY" "$RUN" "$D/g.json" "$D/ids.txt" "$O" >/dev/null 2>&1
case "$(verdict S-1)" in FAIL*'쓰기 대상 미선언'*) ok "select 로 고르는 「삭제」도 write_targets 없으면 FAIL" ;; *) no "S-1: $(verdict S-1)" ;; esac
ids '../x'; "$PY" "$RUN" "$D/g.json" "$D/ids.txt" "$O" >/dev/null 2>&1; rc=$?
[ "$rc" -eq 2 ] && [ ! -e "$D/run9/x" ] && ok "경로를 벗어나는 id 는 멈춘다" || no "id 경로 rc $rc"

echo "=== ⑥ 하위 프로필 갈래(--subprofile)"
"$PY" "$RUN" "$FIX/scenarios.json" --emit-script T-1-01 --subprofile lane-a --login "$FIX/login.json" --emit-whoami /api/v1/auth/me --emit-account rest.staff > "$D/sub.js"
head -1 "$D/sub.js" | grep -q '"subProfile": "lane-a"' && head -1 "$D/sub.js" | grep -q '"signIn": \[' && ok "하위 프로필 줄 스크립트는 하위 프로필 이름과 로그인 단계를 싣는다" || no "하위 프로필 cfg: $(head -c 200 "$D/sub.js")"
sed -n '/^} finally {/,/^}/p' "$D/sub.js" | awk '/closeTab\(/{c=NR} /subProfiles\.remove\(/{r=NR} END{exit !(c && r && c < r)}' && ok "finally 안에서 closeTab 뒤 subProfiles.remove 를 부른다" || no "finally 에 closeTab → subProfiles.remove 가 없다"
if command -v node >/dev/null 2>&1; then
  stub() {
    printf '%s\n' 'const calls = [], page = new Proxy({}, {get: (_, k) => k === "then" ? undefined : async () => { throw new Error("page gone"); }});' \
      'globalThis.subProfiles = {create: async n => calls.push("create:" + n), remove: async n => { calls.push("remove:" + n); return true; }};' \
      'globalThis.openTab = async (...a) => { calls.push("open:" + a.length + (a[1] ? ":" + a[1].subProfile : "")); return page; };' \
      'globalThis.closeTab = async () => calls.push("close");' \
      'globalThis.sleep = ms => new Promise(r => setTimeout(r, ms));' \
      'process.on("exit", () => console.log("CALLS " + calls.join(",")));'
    cat "$1"
  }
  stub "$D/sub.js" > "$D/sub.mjs"
  node "$D/sub.mjs" 2>&1 | grep -qx 'CALLS create:lane-a,open:2:lane-a,close,remove:lane-a' && ok "페이지가 예외를 던져도 closeTab 뒤 하위 프로필을 지운다(스크립트 실행)" || no "예외 경로 호출: $(node "$D/sub.mjs" 2>&1 | grep CALLS)"
  stub "$FIX/T-1-01.expected.js" > "$D/inc.mjs"
  node "$D/inc.mjs" 2>&1 | grep -qx 'CALLS open:1' && ok "시크릿 줄 스크립트는 하위 프로필을 만들지도 지우지도 않고 openTab 을 인자 하나로 부른다" || no "시크릿 호출: $(node "$D/inc.mjs" 2>&1 | grep CALLS)"
else
  echo "  skip node 없음 — 하위 프로필 스크립트 실행 시험 생략"
fi

fresh sub1 'web:fs-abc1234'
ids T-1-01 CTRL-V T-1-09
"$PY" "$RUN" "$FIX/scenarios.json" "$D/ids.txt" "$O" --login "$FIX/login.json" --subprofile lane-a >/dev/null 2>&1; rc=$?
[ "$rc" -eq 0 ] && ! grep -q incognito "$S/windows" && ok "하위 프로필 갈래는 --incognito 없이 돈다" || no "rc $rc · 창: $(sort "$S/windows" | uniq -c | tr '\n' ' ')"
case "$(verdict T-1-01)" in PASS*) ok "줄 스크립트 안에서 로그인하고 PASS" ;; *) no "sub T-1-01: $(verdict T-1-01)" ;; esac
case "$(verdict CTRL-V)" in FAIL*'기대 5'*) ok "하위 프로필 갈래에서도 대조군 FAIL" ;; *) no "sub CTRL-V: $(verdict CTRL-V)" ;; esac
[ "$(grep -cx rest.staff "$S/logins")" -eq 2 ] && ! grep -q '^login:' "$S/invocations" && ok "세션을 잇지 않고 줄마다 로그인한다(2 줄 · 2 번 · 따로 된 로그인 스크립트 없음)" || no "로그인 $(grep -cx rest.staff "$S/logins") 번"
[ -s "$O/evidence/T-1-01/final.png" ] && ok "로그인에만 비밀을 쓴 줄은 캡처를 남긴다" || no "하위 프로필 줄 캡처 없음"
case "$(verdict T-1-09)" in FAIL*'비밀을 입력하는 줄'*) ok "제 비밀을 입력하는 줄은 하위 프로필 갈래에서 돌지 않는다" ;; *) no "sub T-1-09: $(verdict T-1-09)" ;; esac
grep -qx T-1-09 "$S/invocations" && no "T-1-09 를 aside 로 돌렸다" || ok "T-1-09 는 aside 를 부르지 않았다"

for mode in plain result; do
  fresh "lim-$mode" 'web:fs-abc1234'
  ids T-1-01 CTRL-V
  out=$(FAKE_SUB_LIMIT=$mode "$PY" "$RUN" "$FIX/scenarios.json" "$D/ids.txt" "$O" --login "$FIX/login.json" --subprofile lane-a 2>&1); rc=$?
  n=$(grep -c . "$S/invocations")
  [ "$rc" -eq 3 ] && [ "$n" -eq 1 ] && ok "한도 오류($mode)는 재시도하지 않고 갈래를 멈춘다(aside 1 번 · rc 3)" || no "한도($mode) rc $rc · aside $n 번"
  case "$(verdict T-1-01)" in N/A*'Aside 한도'*) ok "그 줄은 N/A · Aside 한도로 적는다($mode)" ;; *) no "한도 줄($mode): $(verdict T-1-01)" ;; esac
  [ "$(verdict CTRL-V)" = "없음" ] && [ -e "$O/pause" ] && ok "남은 줄은 적지 않고 pause 로 바깥 루프를 세운다($mode)" || no "남은 줄 · pause($mode)"
  [ "$(printf '%s\n' "$out" | grep -c 'Aside 를 재시작하거나 1시간 뒤')" -eq 1 ] && ok "원인을 한 줄로 알린다($mode)" || no "원인 줄($mode): $out"
done

fresh sub3 'web:fs-abc1234'
ids T-1-01 CTRL-V
FAKE_PASSWORD=wrong "$PY" "$RUN" "$FIX/scenarios.json" "$D/ids.txt" "$O" --login "$FIX/login.json" --subprofile lane-a >/dev/null 2>&1; rc=$?
[ "$rc" -eq 3 ] && [ "$(grep -c . "$S/invocations")" -eq 1 ] && ok "하위 프로필 갈래의 로그인 실패는 첫 줄에서 멈춘다(rc 3 · aside 1 번)" || no "로그인 실패 rc $rc · aside $(grep -c . "$S/invocations") 번"
FAKE_PASSWORD=wrong "$PY" "$RUN" "$FIX/scenarios.json" "$D/ids.txt" "$O" --login "$FIX/login.json" --subprofile lane-a >/dev/null 2>&1
FAKE_PASSWORD=wrong "$PY" "$RUN" "$FIX/scenarios.json" "$D/ids.txt" "$O" --login "$FIX/login.json" --subprofile lane-a >/dev/null 2>&1; rc=$?
[ "$rc" -eq 3 ] && [ "$(grep -c . "$S/invocations")" -eq 2 ] && ok "실패 2 번이 쌓이면 다음 실행은 줄을 돌리지 않는다(잠금 방지)" || no "로그인 실패 누적 rc $rc · aside $(grep -c . "$S/invocations") 번"

echo "=== ④ 비밀 바이트가 결과 폴더 어디에도 없다"
ENC=$("$PY" -c 'import sys,urllib.parse;print(urllib.parse.quote(sys.argv[1],safe=""))' "$SECRET")
JENC=$("$PY" -c 'import sys,json;print(json.dumps(sys.argv[1])[1:-1])' "$SECRET")
for r in run1 run2 run4 sub1; do
  if grep -rqF -e "$SECRET" -e "$ENC" -e "$JENC" "$D/$r/out"; then no "$r 에 비밀 바이트가 남았다"; else ok "$r 에 비밀 원문 · URL 인코딩 · JSON 이스케이프 없음"; fi
done
[ -s "$D/run1/out/redactions.tsv" ] && ok "가림 기록이 남는다(가짜가 일부러 흘린 것을 잡았다)" || no "가림 기록 없음 — 탐지기가 안 돌았다"
grep -rq '127\.0\.0\.1:[0-9]*/[A-Za-z0-9_-]\{20,\}' "$D/run1/out" && no "비밀번호 주소가 남았다" || ok "비밀번호 주소 없음"

echo "=== 로그인 실패는 두 번에서 멈춘다"
fresh run5 'web:fs-abc1234'
ids T-1-01 CTRL-V
FAKE_PASSWORD=wrong "$PY" "$RUN" "$FIX/scenarios.json" "$D/ids.txt" "$O" --login "$FIX/login.json" >/dev/null 2>&1; rc=$?
n=$(grep -c '^login:' "$S/invocations")
[ "$rc" -eq 3 ] && [ "$n" -eq 1 ] && ok "rc 3 · 한 실행에서 로그인 시도 $n 번" || no "rc $rc · 로그인 $n 번"
FAKE_PASSWORD=wrong "$PY" "$RUN" "$FIX/scenarios.json" "$D/ids.txt" "$O" --login "$FIX/login.json" >/dev/null 2>&1
n=$(grep -c '^login:' "$S/invocations")
FAKE_PASSWORD=wrong "$PY" "$RUN" "$FIX/scenarios.json" "$D/ids.txt" "$O" --login "$FIX/login.json" >/dev/null 2>&1; rc=$?
[ "$rc" -eq 3 ] && [ "$n" -eq 2 ] && [ "$(grep -c '^login:' "$S/invocations")" -eq 2 ] && ok "실패 2 번이 쌓이면 다음 실행은 로그인을 시도하지 않는다(잠금 방지)" || no "로그인 시도 $(grep -c '^login:' "$S/invocations") 번 rc $rc"

echo "=== 비밀 원천이 없으면 로그인하지 않는다"
fresh run6 'web:fs-abc1234'
ids T-1-01
E2E_SECRET_REST_STAFF='' "$PY" "$RUN" "$FIX/scenarios.json" "$D/ids.txt" "$O" --login "$FIX/login.json" >/dev/null 2>&1; rc=$?
[ "$rc" -eq 3 ] && ! grep -q '^login:' "$S/invocations" && ok "rc 3 · 로그인 시도 0" || no "rc $rc"

echo
echo "결과: ok $pass · FAIL $fail"
[ "$fail" -eq 0 ]
