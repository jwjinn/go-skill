#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""브라우저 밖 끝 관찰. 정본: ../e2e-format.md 「기대 블록」 observe.

  observe.py scenarios.json results.jsonl [--timeout 초] [--jobs N] [--ids id,id] [--mask-env 이름 ...]

결과 줄이 있는 id(마지막 줄이 PASS · FAIL)의 observe 항목을 스레드로 함께 돌린다. 명령은
`observe_commands[via]` 앞부분 + 따옴표 친 query · url · path 이다. 그 줄을 복사해 observe 를 바꾼 새 줄을 덧붙인다
(마지막 줄이 정본). 관찰이 하나라도 실패하면 verdict 는 FAIL 이다. 관찰 전 판정은 pre_observe 에 남겨 다시 돌릴 때 기준으로 쓴다.
기대 블록은 그 줄의 expect 칸(before · after)으로 고르고, 고르지 못하면 그 줄을 FAIL 로 덧붙인다.
비밀은 환경 변수로만 받는다. 앞부분이 참조하는 $NAME · ${NAME} 와 --mask-env 값은 out · err 에서 *** 로 가린다.
rc 0 관찰 모두 통과 · 1 실패 있음 · 2 인자.
"""
import argparse
import concurrent.futures
import datetime
import json
import os
import re
import shlex
import signal
import subprocess
import sys
import time
import urllib.parse

ARG = {"sql": "query", "http": "url", "file": "path"}
CAP = 4000


def secrets(prefixes, extra):
    names = set(extra)
    for p in prefixes:
        names |= set(re.findall(r"\$\{?([A-Za-z_][A-Za-z0-9_]*)", p))
    vals = set()
    for n in names:
        v = os.environ.get(n)
        if v:
            vals |= {v, urllib.parse.quote(v, safe=""), urllib.parse.quote_plus(v),
                     json.dumps(v)[1:-1], json.dumps(v, ensure_ascii=False)[1:-1]}
    return sorted(vals, key=len, reverse=True)


def mask(s, vals):
    for v in vals:
        s = s.replace(v, "***")
    return s


def run(cmd, timeout):
    t0 = time.monotonic()
    p = subprocess.Popen(["bash", "-c", cmd], stdout=subprocess.PIPE, stderr=subprocess.PIPE,
                         stdin=subprocess.DEVNULL, start_new_session=True)
    try:
        out, err = p.communicate(timeout=timeout)
        rc = p.returncode
    except subprocess.TimeoutExpired:
        os.killpg(p.pid, signal.SIGKILL)
        out, err = p.communicate()
        rc = None
    ms = int((time.monotonic() - t0) * 1000)
    return rc, out.decode("utf-8", "replace"), err.decode("utf-8", "replace"), ms


def observe_one(item, cmds, timeout, vals):
    via, kind = item.get("via"), item.get("kind")
    res = {"via": via, "kind": kind}
    if via not in cmds or kind not in ARG or not item.get(ARG[kind]):
        return dict(res, out="", ok=False, ms=0, reason="via · kind · 인자가 형식에 맞지 않는다(validate.py 를 먼저 돌린다)")
    rc, out, err, ms = run(f"{cmds[via]} {shlex.quote(item[ARG[kind]])}", timeout)
    expect = item.get("expect", "")
    if rc is None:
        reason = f"시간 초과 {timeout:g}초"
    elif rc != 0:
        reason = f"rc={rc}"
    elif expect and expect not in out.strip():
        reason = f"기대 「{expect}」 가 출력에 없다"
    else:
        reason = None
    out, err = mask(out.strip(), vals)[:CAP], mask(err.strip(), vals)[:CAP]
    res.update(out=out, ok=reason is None, ms=ms)
    if reason:
        res["reason"] = mask(reason, vals)
        if err:
            res["err"] = err
    return res


def block_for(row, line, builds):
    side = next((k for k in ("after", "before") if line.get("build") and line.get("build") == builds.get(k)), None)
    if side is None:
        return None
    if "expect" in row:
        return row["expect"]
    if line.get("expect") != side:
        return None
    return row.get(f"expect_{side}")


def main(argv):
    ap = argparse.ArgumentParser(add_help=True)
    ap.add_argument("scenarios")
    ap.add_argument("results")
    ap.add_argument("--timeout", type=float, default=30)
    ap.add_argument("--jobs", type=int, default=8)
    ap.add_argument("--ids", default="")
    ap.add_argument("--mask-env", action="append", default=[])
    a = ap.parse_args(argv[1:])

    doc = json.load(open(a.scenarios, encoding="utf-8"))
    cmds = doc.get("observe_commands") or {}
    vals = secrets(cmds.values(), a.mask_env)
    want = set(filter(None, a.ids.split(",")))

    last = {}
    with open(a.results, encoding="utf-8") as f:
        for line in f:
            try:
                o = json.loads(line)
            except ValueError:
                continue
            if isinstance(o, dict) and isinstance(o.get("id"), str):
                last[o["id"]] = o

    jobs, unchosen = [], []
    for row in doc.get("scenarios", []):
        sid = row.get("id")
        if want and sid not in want:
            continue
        line = last.get(sid)
        if line is None or line.get("verdict") not in ("PASS", "FAIL"):
            continue
        b = block_for(row, line, doc.get("builds") or {})
        if b is None:
            unchosen.append((sid, line))
            continue
        items = b.get("observe") or []
        if items:
            jobs.append((sid, line, items))

    with concurrent.futures.ThreadPoolExecutor(max_workers=max(1, a.jobs)) as ex:
        futs = {(sid, i): ex.submit(observe_one, it, cmds, a.timeout, vals)
                for sid, _, items in jobs for i, it in enumerate(items)}
        done = {k: f.result() for k, f in futs.items()}

    at = datetime.datetime.now().astimezone().isoformat(timespec="seconds")
    failed = 0
    with open(a.results, "rb") as f:
        cut = f.seek(0, os.SEEK_END) > 0
        if cut:
            f.seek(-1, os.SEEK_END)
            cut = f.read(1) != b"\n"
    with open(a.results, "a", encoding="utf-8") as f:
        if cut:
            f.write("\n")
        for sid, line in unchosen:
            new = dict(line)
            pre = new.setdefault("pre_observe", {"verdict": line.get("verdict"), "reason": line.get("reason")})
            new.update(at=at, verdict="FAIL", reason="끝 관찰 못 함: 결과 줄의 expect 가 before · after 가 아니라 기대 블록을 고르지 못했다")
            new.pop("observe", None)
            failed += 1
            f.write(json.dumps(new, ensure_ascii=False) + "\n")
            print(f"{sid}: FAIL · 기대 블록을 고르지 못했다")
        for sid, line, items in jobs:
            obs = [done[(sid, i)] for i in range(len(items))]
            new = dict(line)
            pre = new.setdefault("pre_observe", {"verdict": line.get("verdict"), "reason": line.get("reason")})
            bad = [o for o in obs if not o["ok"]]
            new.update(observe=obs, at=at, verdict=pre["verdict"], reason=pre["reason"])
            if bad:
                failed += 1
                new["verdict"] = "FAIL"
                why = " · ".join(f"{o['via']} {o.get('reason')}" for o in bad)
                new["reason"] = f"{pre['reason']} · 끝 관찰 실패: {why}" if pre.get("reason") else f"끝 관찰 실패: {why}"
            f.write(json.dumps(new, ensure_ascii=False) + "\n")
            print(f"{sid}: {new['verdict']} · 관찰 {len(obs)} · 실패 {len(bad)}")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
