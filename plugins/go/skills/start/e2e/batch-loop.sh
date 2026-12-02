#!/usr/bin/env bash
# 바깥 루프. 정본: ../e2e-format.md. 결과 폴더의 results.jsonl 에 끝난 줄(지금 판의 build · 사유가 있는 PASS · FAIL · N/A)이 없는 id 를
# N 개씩 실행기에 주고, 돌아온 뒤 그 배치에서 끝난 id 를 센다. 끝난 것이 없는 배치가 두 번 이어지면 남은 id 를 NOT_RUN 으로 적는다.
#
#   batch-loop.sh <scenarios.json> <실행기 명령> <결과 폴더> [--batch N] [--brief <지시서>] [--only <id 목록 파일>] [--runner aside|llm] [--global]
#   실행기 호출: <실행기 명령> <지시서> <id 목록 파일> <결과 폴더>
#   --only: 그 id 만, 이번 실행 전에 적힌 결과는 보지 않고 다시 돈다 · --global: global 줄만(없으면 global 줄을 뺀다)
#
# 지금 판은 build_probe 출력에 builds.after(먼저) · builds.before 중 어느 것이 들어 있나로 정한다.
# rc 0 남은 id 없음 · 1 인자 · 판 확인 실패(둘 다 없음 포함) · 2 진척 없음(NOT_RUN 적음) · 3 결과 폴더에 pause 가 있어 멈춤 · 4 판이 바뀌어 멈춤
# pause 는 기다리지 않고 멈춘다. 지우고 같은 명령을 다시 돌리면 남은 id 부터 잇는다.
set -u
PY=${PYTHON:-python3}
usage() { echo "사용: batch-loop.sh <scenarios.json> <실행기 명령> <결과 폴더> [--batch N] [--brief <지시서>] [--only <id 목록 파일>] [--runner aside|llm] [--global]" >&2; exit 1; }
[ $# -ge 3 ] || usage
SC=$1; RUNNER=$2; OUT=$3; shift 3
N=25; BRIEF=/dev/null; ONLY=; KIND=; GLOBAL=
while [ $# -gt 0 ]; do
  case "$1" in
    --global) GLOBAL=1; shift; continue ;;
  esac
  [ $# -ge 2 ] || usage
  case "$1" in
    --batch) N=${2:-}; shift 2 ;;
    --brief) BRIEF=${2:-}; shift 2 ;;
    --only) ONLY=${2:-}; [ -f "$ONLY" ] || usage; shift 2 ;;
    --runner) KIND=${2:-}; case "$KIND" in aside|llm) ;; *) usage ;; esac; shift 2 ;;
    *) usage ;;
  esac
done
case "$N" in ''|*[!0-9]*|0) usage ;; esac
[ -f "$SC" ] || { echo "시나리오 파일 없음: $SC" >&2; exit 1; }
mkdir -p "$OUT" || exit 1
RES="$OUT/results.jsonl"; touch "$RES"
START=$(wc -l < "$RES" | tr -d ' ')

pending() {
  "$PY" - "$SC" "$RES" "$BUILD" "$ONLY" "$KIND" "$GLOBAL" "$START" <<'PY'
import json, sys
doc = json.load(open(sys.argv[1], encoding="utf-8"))
rows = {r["id"]: r for r in doc["scenarios"]}
ids = [i for i in rows if (not sys.argv[5] or rows[i].get("runner") == sys.argv[5])
       and bool(rows[i].get("global")) == bool(sys.argv[6])]
skip = 0
if sys.argv[4]:
    only = set(open(sys.argv[4], encoding="utf-8").read().split())
    ids = [i for i in ids if i in only]
    skip = int(sys.argv[7])
side = "after" if sys.argv[3] == doc["builds"]["after"] else "before"
last = {}
for n, line in enumerate(open(sys.argv[2], encoding="utf-8")):
    if n < skip:
        continue
    try:
        o = json.loads(line)
    except ValueError:
        continue
    if isinstance(o, dict) and isinstance(o.get("id"), str):
        last[o["id"]] = o
def evidenced(o):
    row = rows[o["id"]]
    if "expect" not in row and o.get("expect") != side:
        return False
    if o.get("verdict") != "PASS":
        return True
    block = row.get("expect_" + side, row.get("expect")) or {}
    vis = o.get("visible")
    if block.get("visible") and not (isinstance(vis, dict) and len(vis) >= len(block["visible"]) + len(block.get("absent", []))):
        return False
    got = [r for r in o.get("requests") or [] if isinstance(r, dict)]
    for w in block.get("requests", []):
        if not any(str(r.get("method", "")).upper() == w.get("method", "GET").upper() and str(r.get("path", "")).startswith(w["path"])
                   and r.get("status") == w.get("status") for r in got):
            return False
    return True
def done(o):
    r = o.get("reason")
    return (o.get("verdict") in ("PASS", "FAIL", "N/A") and o.get("build") == sys.argv[3]
            and isinstance(r, str) and r.strip() != "" and evidenced(o))
for i in ids:
    if not (i in last and done(last[i])):
        print(i)
PY
}

probe() {
  local cmd
  cmd=$("$PY" -c 'import json,sys; print(json.load(open(sys.argv[1], encoding="utf-8"))["build_probe"])' "$SC") || return 1
  bash -c "$cmd" 2>&1
}

B0=$(probe) || { echo "판 확인 실패: $B0" >&2; exit 1; }
BUILD=$("$PY" - "$SC" "$B0" <<'PY'
import json, sys
b = json.load(open(sys.argv[1], encoding="utf-8"))["builds"]
hit = [b[k] for k in ("after", "before") if b[k] in sys.argv[2]]
if len(hit) == 1:
    print(hit[0])
PY
)
[ -n "$BUILD" ] || { echo "판 확인 실패: build_probe 출력에 builds.before · builds.after 중 하나만 있어야 한다(없음 · 둘 다 = 다른 판 · 롤아웃 중): $B0" >&2; exit 1; }
echo "판 $BUILD"
stall=0; round=0
while :; do
  todo=$(pending) || exit 1
  [ -z "$todo" ] && { echo "남은 id 없음 · 배치 $round 회"; exit 0; }
  if [ -e "$OUT/pause" ]; then
    echo "pause 표식 · 남은 $(printf '%s\n' "$todo" | wc -l | tr -d ' ') 개 · 지우고 다시 돌리면 잇는다"; exit 3
  fi
  round=$((round+1))
  ids="$OUT/batch-$round.ids"
  printf '%s\n' "$todo" | head -n "$N" > "$ids"
  echo "배치 $round · $(wc -l < "$ids" | tr -d ' ') 개"
  bash -c "$RUNNER \"\$@\"" _ "$BRIEF" "$ids" "$OUT"
  rc=$?
  [ "$rc" -eq 0 ] || echo "  실행기 rc=$rc"
  left=$(pending) || exit 1
  got=0
  while IFS= read -r i; do
    printf '%s\n' "$left" | grep -qxF -- "$i" || got=$((got+1))
  done < "$ids"
  echo "  끝난 id $got"
  B1=$(probe); prc=$?
  if [ "$prc" -ne 0 ] || [ "$B1" != "$B0" ]; then
    echo "판이 바뀌었다 · 멈춤"; printf '  시작: %s\n  지금: %s\n' "$B0" "$B1"; exit 4
  fi
  if [ "$got" -eq 0 ]; then stall=$((stall+1)); else stall=0; fi
  if [ "$stall" -ge 2 ]; then
    printf '%s\n' "$left" > "$OUT/not-run.ids"
    [ -s "$RES" ] && [ -n "$(tail -c 1 "$RES")" ] && echo >> "$RES"
    "$PY" - "$RES" "$stall" "$OUT/not-run.ids" <<'PY'
import datetime, json, sys
at = datetime.datetime.now().astimezone().isoformat(timespec="seconds")
with open(sys.argv[1], "a", encoding="utf-8") as f:
    for i in open(sys.argv[3], encoding="utf-8").read().split("\n"):
        if i:
            f.write(json.dumps({"id": i, "verdict": "NOT_RUN", "reason": f"진척 없음 · 배치 {sys.argv[2]}회 연속",
                                "runner": "batch-loop", "at": at}, ensure_ascii=False) + "\n")
PY
    [ $? -eq 0 ] || { echo "NOT_RUN 기록 실패" >&2; exit 1; }
    echo "진척 없음 · 배치 $stall 회 연속 · NOT_RUN $(printf '%s\n' "$left" | wc -l | tr -d ' ') 개"; exit 2
  fi
done
