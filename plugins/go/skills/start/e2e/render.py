#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""scenarios.json · results.jsonl → docs/E2E-<slug>.md 의 표. 정본: ../e2e-format.md.

  render.py spec scenarios.json
  render.py results scenarios.json results.jsonl [--build before]   (기본 after · 그 판의 결과만 센다)
"""
import json
import re
import sys

VERDICTS = ("PASS", "FAIL", "N/A", "NOT_RUN")


def code(s):
    s = str(s)
    run = max((len(m) for m in re.findall(r"`+", s)), default=0)
    fence = "`" * (run + 1)
    pad = " " if s.startswith("`") or s.endswith("`") else ""
    return f"{fence}{pad}{s}{pad}{fence}"


def cell(s):
    return str(s).replace("|", "\\|").replace("\n", "<br>") if s not in (None, "") else "—"


def target(t):
    if not isinstance(t, dict):
        return "?"
    if "testid" in t:
        return f"testid={t['testid']}"
    if "role" in t:
        return f"role={t['role']}" + (f" 「{t['name']}」" if "name" in t else "")
    if "label" in t:
        return f"label={t['label']}"
    return f"text=「{t.get('text', '')}」"


def step(s):
    do = s.get("do")
    if do == "open":
        return f"open {s.get('path')}"
    if do in ("click",):
        return f"click [{target(s.get('target'))}]"
    if do in ("fill", "select"):
        val = f"비밀({s['secret']})" if "secret" in s else f"「{s.get('value')}」"
        return f"{do} [{target(s.get('target'))}] = {val}"
    if do == "wait":
        return f"wait {s['ms']}ms" if "ms" in s else f"wait [{target(s.get('target'))}]"
    return str(do)


def seen(e):
    t = dict(e)
    contains = t.pop("text") if "text" in t and len(set(t) & {"testid", "role", "label"}) else None
    n = f" ={t.pop('count')}" if "count" in t else (f" ≥{t.pop('min')}" if "min" in t else "")
    return target(t) + (f" 「{contains}」" if contains is not None else "") + n


def block(b):
    parts = {"screen": [], "req": [], "obs": []}
    for e in b.get("visible", []):
        parts["screen"].append(seen(e))
    for e in b.get("absent", []):
        parts["screen"].append(f"없음: {seen(e)}")
    for r in b.get("requests", []):
        f = f" {{{', '.join(r['fields'])}}}" if r.get("fields") else ""
        st = f" → {r['status']}" if "status" in r else ""
        parts["req"].append(f"{r.get('method')} {r.get('path')}{st}{f}")
    for o in b.get("observe", []):
        arg = o.get({"sql": "query", "http": "url", "file": "path"}.get(o.get("kind"), ""))
        parts["obs"].append(f"{o.get('kind')}@{o.get('via')}: {code(arg)} ⊇ 「{o.get('expect')}」")
    return {k: "<br>".join(v) for k, v in parts.items()}


def expects(row):
    if "expect" in row:
        return block(row["expect"])
    b, a = block(row.get("expect_before", {})), block(row.get("expect_after", {}))
    return {k: f"**수정 전** {b[k] or '—'}<br>**수정 후** {a[k] or '—'}" if (b[k] or a[k]) else "" for k in b}


def names(items):
    return ", ".join(i if isinstance(i, str) else f"{i.get('kind')}:{i.get('name')}" for i in items)


def side(row):
    out = []
    g = row.get("global")
    if isinstance(g, dict):
        out.append(f"전역: 읽기 {code(g.get('read'))} · 되돌리기 {code(g.get('restore'))}")
    if row.get("write_targets"):
        out.append(f"쓰기: {names(row['write_targets'])}")
    if row.get("fixtures"):
        out.append(f"데이터: {names(row['fixtures'])}")
    return "<br>".join(out)


def spec(doc):
    L = ["<!-- render.py spec 가 scenarios.json 에서 만든다. 표를 고치려면 scenarios.json 을 고치고 다시 렌더한다. -->", "", "## 실행 환경", ""]
    if doc.get("plan"):
        L.append(f"- 계획: {code(doc['plan'])}")
    if doc.get("environment"):
        L.append(f"- 환경: {doc['environment']}")
    L.append(f"- 판 확인: {code(doc.get('build_probe', ''))}")
    b = doc.get("builds", {})
    L.append(f"- 판: 수정 전 {code(b.get('before', ''))} · 수정 후 {code(b.get('after', ''))}")
    nr = doc.get("name_rules", {})
    pats = " · ".join(f"{k} {code(v)}" for k, v in nr.get("patterns", {}).items())
    L.append(f"- 시험 객체 접두: {code(nr.get('prefix', ''))}" + (f" · 이름 규칙: {pats}" if pats else ""))
    L.append("- 계정: " + " · ".join(f"{r} {', '.join(code(a) for a in accs)}" for r, accs in doc.get("accounts", {}).items()))
    oc = doc.get("observe_commands", {})
    if oc:
        L.append("- 끝 관찰 명령: " + " · ".join(f"{k} {code(v)}" for k, v in oc.items()))

    rows = doc.get("scenarios", [])
    L += ["", "## 기능별 시나리오", "", "| 기능 | 시나리오 | 역할 |", "|---|---|---|"]
    feats = {}
    for r in rows:
        feats.setdefault(r.get("feature"), []).append(r)
    for f, rs in feats.items():
        roles = []
        for r in rs:
            if r.get("role") not in roles:
                roles.append(r.get("role"))
        L.append(f"| {cell(f)} | {cell(', '.join(r.get('id') for r in rs))} | {cell(', '.join(roles))} |")

    L += ["", "## 시나리오", "",
          "| 번호 | 기능 | 역할 | 경로 | 실행기 | 조작 순서 | 기대 화면 | 기대 요청 | 끝 관찰 | 전역 · 쓰기 · 데이터 |",
          "|---|---|---|---|---|---|---|---|---|---|"]
    for r in rows:
        e = expects(r)
        runner = r.get("runner", "")
        if runner == "llm":
            runner += f"(사유: {r.get('why', '')})"
        ops = " → ".join(step(s) for s in r.get("steps", []))
        L.append("| " + " | ".join(cell(x) for x in (
            r.get("id"), r.get("feature"), r.get("role"), r.get("path"), runner, ops,
            e["screen"], e["req"], e["obs"], side(r))) + " |")
    return "\n".join(L) + "\n"


def last_lines(path):
    last, bad = {}, 0
    with open(path, encoding="utf-8") as f:
        for line in f:
            if not line.strip():
                continue
            try:
                o = json.loads(line)
            except ValueError:
                bad += 1
                continue
            if isinstance(o, dict) and isinstance(o.get("id"), str):
                last.pop(o["id"], None)
                last[o["id"]] = o
            else:
                bad += 1
    return last, bad


def evidenced(o, block):
    vis = o.get("visible")
    if block.get("visible") and not (isinstance(vis, dict) and vis):
        return False
    got = [r for r in o.get("requests") or [] if isinstance(r, dict)]
    for w in block.get("requests", []):
        if not any(str(r.get("method", "")).upper() == w.get("method", "GET").upper()
                   and str(r.get("path", "")).startswith(w.get("path", "")) and r.get("status") == w.get("status") for r in got):
            return False
    obs = [x for x in o.get("observe") or [] if isinstance(x, dict)]
    if block.get("observe") and not (len(obs) >= len(block["observe"]) and all(x.get("ok") is True for x in obs)):
        return False
    return True


def results(doc, path, side="after"):
    last, bad = last_lines(path)
    target = (doc.get("builds") or {}).get(side)
    scen = {r.get("id"): r for r in doc.get("scenarios", [])}
    ids = list(scen)
    count = {v: 0 for v in VERDICTS}
    other = missing = stale = weak = ctrl_ok = ctrl_bad = 0
    rows = []
    for i in ids:
        o = last.get(i)
        if o is None:
            missing += 1
            rows.append((i, "미실행", "결과 줄 없음", "", "", ""))
            continue
        v = o.get("verdict")
        if v in ("PASS", "FAIL", "N/A") and o.get("build") != target:
            missing += 1
            stale += 1
            rows.append((i, "미실행", f"다른 판의 결과({o.get('build')}) · 이 판({target})에서 돌지 않았다", o.get("build"), o.get("ms"), o.get("capture")))
            continue
        row = scen[i]
        block = row.get("expect") if "expect" in row else row.get(f"expect_{side}") or {}
        shown = v
        if v == "PASS" and not evidenced(o, block):
            weak += 1
            v = shown = "FAIL"
            o = dict(o, reason="근거 빠진 PASS(기대 블록의 visible · requests · observe 기록이 없다) · " + str(o.get("reason")))
        if str(i).startswith("CTRL-"):
            if v == "FAIL":
                ctrl_ok += 1
                shown = "FAIL(대조군 · 정상)"
            else:
                ctrl_bad += 1
                count["FAIL"] += 1
                shown = f"{v}(대조군이 FAIL 하지 않았다 · 판정기 고장)"
        elif v in count:
            count[v] += 1
        else:
            other += 1
        rows.append((i, shown, o.get("reason"), o.get("build"), o.get("ms"), o.get("capture")))
    extra = [k for k in last if k not in scen]
    for k in extra:
        o = last[k]
        rows.append((k, f"{o.get('verdict')}(시나리오에 없음)", o.get("reason"), o.get("build"), o.get("ms"), o.get("capture")))

    summary = [f"{v} {count[v]}" for v in VERDICTS] + [f"미실행 {missing}", f"합계 {len(ids)}"]
    if ctrl_ok or ctrl_bad:
        summary.append(f"대조군 FAIL {ctrl_ok}(정상) · 대조군 FAIL 아님 {ctrl_bad}")
    if weak:
        summary.append(f"근거 빠진 PASS {weak}(FAIL 로 셈)")
    if stale:
        summary.append(f"다른 판 결과 {stale}(미실행으로 셈)")
    if other:
        summary.append(f"형식 밖 판정 {other}")
    if extra:
        summary.append(f"시나리오에 없는 결과 {len(extra)}")
    if bad:
        summary.append(f"읽지 못한 줄 {bad}")
    L = ["## 결과", "", f"판 {side}: {target}", "", " · ".join(summary), "",
         "| 번호 | 판정 | 근거 | 판 | 소요 ms | 캡처 |", "|---|---|---|---|---|---|"]
    for r in rows:
        L.append("| " + " | ".join(cell(x) for x in r) + " |")
    return "\n".join(L) + "\n"


def main(argv):
    if len(argv) == 3 and argv[1] == "spec":
        with open(argv[2], encoding="utf-8") as f:
            sys.stdout.write(spec(json.load(f)))
        return 0
    if argv[1:2] == ["results"] and (len(argv) == 4 or (len(argv) == 6 and argv[4] == "--build" and argv[5] in ("before", "after"))):
        with open(argv[2], encoding="utf-8") as f:
            sys.stdout.write(results(json.load(f), argv[3], argv[5] if len(argv) == 6 else "after"))
        return 0
    print(__doc__.strip(), file=sys.stderr)
    return 2


if __name__ == "__main__":
    sys.exit(main(sys.argv))
