#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""scenarios.json 형식 검사기. 정본: ../e2e-format.md 「검사기가 막는 것」. 위반이면 `<id>: <규칙> <사유>` 줄과 rc 1."""
import json
import re
import sys

HEAD = "(머리)"
HEAD_REQUIRED = {"format", "build_probe", "builds", "name_rules", "accounts", "scenarios"}
HEAD_KNOWN = HEAD_REQUIRED | {"plan", "environment", "observe_commands"}
ROW_REQUIRED = {"id", "feature", "role", "path", "runner", "global", "fixtures", "write_targets"}
ROW_KNOWN = ROW_REQUIRED | {"why", "steps", "expect", "expect_before", "expect_after"}
STEPS = {
    "open": ({"path"}, set()),
    "click": ({"target"}, set()),
    "fill": ({"target"}, {"value", "secret"}),
    "select": ({"target", "value"}, set()),
    "reload": (set(), set()),
    "wait": (set(), {"ms", "target"}),
    "expect": (set(), set()),
}
PRIMARY = ("testid", "role", "label", "text")
TARGET_KEYS = set(PRIMARY) | {"name"}
BLOCK_KEYS = {"visible", "absent", "requests", "observe"}
OBSERVE_ARG = {"sql": "query", "http": "url", "file": "path"}

out = []


def err(sid, rule, msg):
    out.append(f"{sid}: {rule} {msg}")


def text(v):
    return isinstance(v, str) and v.strip() != ""


def check_target(sid, where, t, extra=frozenset()):
    if not isinstance(t, dict):
        err(sid, 2, f"{where}: target 은 객체여야 한다")
        return
    bad = set(t) - TARGET_KEYS - set(extra)
    if bad:
        err(sid, 2, f"{where}: target 에 쓸 수 없는 칸 {sorted(bad)}(testid · role+name · label · text 중 하나)")
    prim = [k for k in PRIMARY if k in t]
    if "text" in extra and len(prim) > 1 and "text" in prim:
        prim.remove("text")
    if len(prim) != 1:
        err(sid, 2, f"{where}: target 은 testid · role · label · text 중 하나만 둔다(지금 {prim})")
    if "name" in t and "role" not in t:
        err(sid, 2, f"{where}: name 은 role 과 함께만 쓴다")
    for k in prim + (["name"] if "name" in t else []):
        if not text(t.get(k)):
            err(sid, 2, f"{where}: target.{k} 가 비었다")


def check_names(sid, field, items, rules, has_global):
    if not isinstance(items, list):
        err(sid, 1, f"{field} 는 목록이어야 한다")
        return
    prefix = rules.get("prefix") if isinstance(rules, dict) else None
    patterns = rules.get("patterns", {}) if isinstance(rules, dict) else {}
    patterns = patterns if isinstance(patterns, dict) else {}
    prefixes = rules.get("prefixes", {}) if isinstance(rules, dict) else {}
    prefixes = prefixes if isinstance(prefixes, dict) else {}
    for i, it in enumerate(items):
        if isinstance(it, str):
            kind, name = None, it
        elif isinstance(it, dict) and set(it) == {"kind", "name"} and isinstance(it["name"], str):
            kind, name = it["kind"], it["name"]
        else:
            err(sid, 5, f"{field}[{i}]: 이름 문자열 또는 {{\"kind\", \"name\"}} 이어야 한다")
            continue
        if not text(name):
            err(sid, 5, f"{field}[{i}]: 이름이 비었다")
            continue
        p = prefixes.get(kind, prefix) if kind is not None else prefix
        if isinstance(p, str) and p and not name.startswith(p) and not has_global:
            err(sid, 5, f"{field} 「{name}」 이 시험 접두 「{p}」 밖인데 global 이 없다")
        if kind is not None:
            pat = patterns.get(kind)
            if not isinstance(pat, str):
                err(sid, 5, f"{field} 「{name}」: name_rules.patterns 에 없는 종류 「{kind}」")
            else:
                try:
                    if not re.fullmatch(pat, name):
                        err(sid, 5, f"{field} 「{name}」 이 {kind} 이름 규칙 {pat} 를 어긴다")
                except re.error:
                    pass


def check_block(sid, label, b, doc):
    if not isinstance(b, dict) or not b:
        err(sid, 1, f"{label} 가 비었거나 객체가 아니다")
        return
    bad = set(b) - BLOCK_KEYS
    if bad:
        err(sid, 1, f"{label}: 알 수 없는 칸 {sorted(bad)}")
    if not any(isinstance(b.get(k), list) and b.get(k) for k in BLOCK_KEYS):
        err(sid, 1, f"{label}: visible · absent · requests · observe 가 모두 비었다")
    vis = b.get("visible") if isinstance(b.get("visible"), list) else []
    if b.get("absent") and not any(isinstance(it, dict) and it.get("count", it.get("min", 1)) > 0 for it in vis):
        err(sid, 1, f"{label}: absent 에는 1 개 이상 보여야 할 visible 을 함께 둔다(화면이 떴다는 근거)")
    for k in ("visible", "absent"):
        v = b.get(k, [])
        if not isinstance(v, list):
            err(sid, 1, f"{label}.{k} 는 목록이어야 한다")
            continue
        for i, e in enumerate(v):
            extra = {"text", "count", "min"} if k == "visible" else {"text"}
            check_target(sid, f"{label}.{k}[{i}]", e, extra)
            if isinstance(e, dict):
                if "count" in e and "min" in e:
                    err(sid, 2, f"{label}.{k}[{i}]: count 와 min 은 하나만 둔다")
                for n in ("count", "min"):
                    if n in e and not (isinstance(e[n], int) and not isinstance(e[n], bool) and e[n] >= 0):
                        err(sid, 2, f"{label}.{k}[{i}]: {n} 는 0 이상 정수다")
    reqs = b.get("requests", [])
    if not isinstance(reqs, list):
        err(sid, 1, f"{label}.requests 는 목록이어야 한다")
        reqs = []
    for i, r in enumerate(reqs):
        w = f"{label}.requests[{i}]"
        if not isinstance(r, dict):
            err(sid, 1, f"{w}: 객체여야 한다")
            continue
        bad = set(r) - {"method", "path", "status", "fields"}
        if bad:
            err(sid, 1, f"{w}: 알 수 없는 칸 {sorted(bad)}")
        for n in ("method", "path"):
            if not text(r.get(n)):
                err(sid, 1, f"{w}: {n} 가 비었다")
        if not (isinstance(r.get("status"), int) and not isinstance(r.get("status"), bool)):
            err(sid, 1, f"{w}: status 는 정수다(필수)")
        if "fields" in r and not (isinstance(r["fields"], list) and all(text(f) for f in r["fields"])):
            err(sid, 1, f"{w}: fields 는 문자열 목록이다")
    obs = b.get("observe", [])
    if not isinstance(obs, list):
        err(sid, 1, f"{label}.observe 는 목록이어야 한다")
        obs = []
    cmds = doc.get("observe_commands") if isinstance(doc.get("observe_commands"), dict) else {}
    for i, o in enumerate(obs):
        w = f"{label}.observe[{i}]"
        if not isinstance(o, dict):
            err(sid, 1, f"{w}: 객체여야 한다")
            continue
        bad = set(o) - {"kind", "via", "query", "url", "path", "expect"}
        if bad:
            err(sid, 1, f"{w}: 알 수 없는 칸 {sorted(bad)}")
        kind = o.get("kind")
        if kind not in OBSERVE_ARG:
            err(sid, 1, f"{w}: kind 는 sql · http · file 중 하나다(지금 {kind!r})")
        elif not text(o.get(OBSERVE_ARG[kind])):
            err(sid, 1, f"{w}: kind {kind} 는 {OBSERVE_ARG[kind]} 가 있어야 한다")
        else:
            other = sorted(set(OBSERVE_ARG.values()) - {OBSERVE_ARG[kind]} & set(o))
            if other:
                err(sid, 1, f"{w}: kind {kind} 는 {OBSERVE_ARG[kind]} 만 둔다({other} 를 지운다)")
        if o.get("via") not in cmds:
            err(sid, 1, f"{w}: via {o.get('via')!r} 가 observe_commands 에 없다")
        if not text(o.get("expect")):
            err(sid, 1, f"{w}: expect 가 비었다")


def check_steps(sid, steps, accounts):
    if not isinstance(steps, list):
        err(sid, 1, "steps 는 목록이어야 한다")
        return
    all_accounts = {a for v in accounts.values() if isinstance(v, list) for a in v}
    for i, s in enumerate(steps):
        w = f"steps[{i}]"
        if not isinstance(s, dict):
            err(sid, 2, f"{w}: 객체여야 한다")
            continue
        do = s.get("do")
        if do not in STEPS:
            err(sid, 2, f"{w}: 알 수 없는 조작 낱말 {do!r}(open · click · fill · select · reload · wait · expect)")
            continue
        need, one_of = STEPS[do]
        bad = set(s) - {"do"} - need - one_of
        if bad:
            err(sid, 2, f"{w} {do}: 쓸 수 없는 칸 {sorted(bad)}")
        for n in need - {"target"}:
            if not text(s.get(n)):
                err(sid, 2, f"{w} {do}: {n} 가 비었다")
        if one_of and len(one_of & set(s)) != 1:
            err(sid, 2, f"{w} {do}: {' · '.join(sorted(one_of))} 중 하나만 둔다")
        if "target" in s or "target" in need:
            check_target(sid, f"{w} {do}", s.get("target"))
        if do == "fill" and "value" in s and not isinstance(s["value"], str):
            err(sid, 2, f"{w} fill: value 는 문자열이다")
        if do == "wait" and "ms" in s and not (isinstance(s["ms"], int) and not isinstance(s["ms"], bool) and s["ms"] > 0):
            err(sid, 2, f"{w} wait: ms 는 양의 정수다")
        if do == "fill" and "secret" in s and s["secret"] not in all_accounts:
            err(sid, 4, f"{w} fill: secret 계정 {s['secret']!r} 가 accounts 에 없다")


def check_row(idx, row, doc, seen):
    sid = row.get("id") if isinstance(row, dict) and text(row.get("id")) else f"#{idx}"
    if not isinstance(row, dict):
        err(sid, 1, "시나리오는 객체여야 한다")
        return
    missing = ROW_REQUIRED - set(row)
    if missing:
        err(sid, 1, f"빠진 칸 {sorted(missing)}")
    unknown = set(row) - ROW_KNOWN
    if unknown:
        err(sid, 1, f"알 수 없는 칸 {sorted(unknown)}")
    if sid.startswith("#"):
        err(sid, 1, "id 가 비었다")
    elif not re.fullmatch(r"[A-Za-z0-9][A-Za-z0-9._-]*", sid):
        err(sid, 1, "id 는 영문 · 숫자로 시작하고 영문 · 숫자 · . _ - 만 쓴다(증적 폴더 이름이 된다)")
    elif sid in seen:
        err(sid, 3, f"id 중복(#{seen[sid]} 과 같다)")
    else:
        seen[sid] = idx
    for n in ("feature", "path"):
        if n in row and not text(row[n]):
            err(sid, 1, f"{n} 가 비었다")

    accounts = doc.get("accounts") if isinstance(doc.get("accounts"), dict) else {}
    if "role" in row and row["role"] not in accounts:
        err(sid, 4, f"역할 {row['role']!r} 가 accounts 에 없다")

    has_e, has_b, has_a = "expect" in row, "expect_before" in row, "expect_after" in row
    if not (has_e and not has_b and not has_a) and not (has_b and has_a and not has_e):
        if not (has_e or has_b or has_a):
            err(sid, 1, "기대가 없다(expect 또는 expect_before · expect_after)")
        elif has_e:
            err(sid, 1, "expect 와 expect_before · expect_after 를 함께 쓰지 않는다")
        else:
            err(sid, 1, f"고칠 줄은 expect_before · expect_after 둘 다 둔다({'expect_after' if has_b else 'expect_before'} 없음)")
    for k in ("expect", "expect_before", "expect_after"):
        if k in row:
            check_block(sid, k, row[k], doc)
    if sid.startswith("BUG-") and not (has_b and has_a and not has_e):
        err(sid, 7, "BUG- 줄은 expect_before · expect_after 둘로 나눈다")

    g = row.get("global")
    if g is not None and "global" in row:
        if not isinstance(g, dict):
            err(sid, 6, "global 은 null 또는 {read, restore} 다")
            g = {}
        else:
            bad = set(g) - {"read", "restore"}
            if bad:
                err(sid, 1, f"global: 알 수 없는 칸 {sorted(bad)}")
            for n in ("read", "restore"):
                if not text(g.get(n)):
                    err(sid, 6, f"global 의 {n} 가 비었다")
    has_global = isinstance(row.get("global"), dict)
    for f in ("write_targets", "fixtures"):
        if f in row:
            check_names(sid, f, row[f], doc.get("name_rules"), has_global)

    runner = row.get("runner")
    if "runner" in row and runner not in ("aside", "llm"):
        err(sid, 8, f"runner 는 aside · llm 중 하나다(지금 {runner!r})")
    if runner == "llm" and not text(row.get("why")):
        err(sid, 8, "runner llm 인데 why 가 비었다")
    if runner == "aside":
        steps = row.get("steps")
        if not isinstance(steps, list) or not steps:
            err(sid, 8, "runner aside 인데 steps 가 비었다")
        elif not any(isinstance(s, dict) and s.get("do") == "expect" for s in steps):
            err(sid, 8, "runner aside 인데 steps 에 expect 낱말이 없다")
    if "steps" in row:
        check_steps(sid, row["steps"], accounts)


def check_head(doc):
    missing = HEAD_REQUIRED - set(doc)
    if missing:
        err(HEAD, 1, f"빠진 칸 {sorted(missing)}")
    unknown = set(doc) - HEAD_KNOWN
    if unknown:
        err(HEAD, 1, f"알 수 없는 칸 {sorted(unknown)}")
    if "format" in doc and doc["format"] != 1:
        err(HEAD, 1, f"format 은 1 이다(지금 {doc['format']!r})")
    if "build_probe" in doc and not text(doc["build_probe"]):
        err(HEAD, 1, "build_probe 가 비었다")
    b = doc.get("builds")
    if "builds" in doc and not (isinstance(b, dict) and set(b) == {"before", "after"} and text(b["before"]) and text(b["after"])):
        err(HEAD, 1, "builds 는 before · after 두 문자열이다")
    nr = doc.get("name_rules")
    if "name_rules" in doc:
        if not isinstance(nr, dict) or not text(nr.get("prefix")) or set(nr) - {"prefix", "prefixes", "patterns"}:
            err(HEAD, 5, "name_rules 는 prefix(빈 값 아님) · prefixes · patterns 다")
        elif not isinstance(nr.get("patterns", {}), dict):
            err(HEAD, 5, "name_rules.patterns 는 종류 → 정규식이다")
        elif not isinstance(nr.get("prefixes", {}), dict) or not all(text(v) for v in nr.get("prefixes", {}).values()):
            err(HEAD, 5, "name_rules.prefixes 는 종류 → 접두(빈 값 아님)다")
        else:
            for k, p in nr.get("patterns", {}).items():
                try:
                    re.compile(p)
                except (re.error, TypeError):
                    err(HEAD, 5, f"name_rules.patterns.{k} 정규식이 깨졌다")
    acc = doc.get("accounts")
    if "accounts" in doc:
        if not isinstance(acc, dict) or not acc:
            err(HEAD, 4, "accounts 는 역할 → 계정 목록이고 비면 안 된다")
        else:
            for role, lst in acc.items():
                if not isinstance(lst, list) or not lst or not all(text(a) for a in lst):
                    err(HEAD, 4, f"accounts.{role} 계정 목록이 비었다")
    oc = doc.get("observe_commands")
    if "observe_commands" in doc and not (isinstance(oc, dict) and all(text(v) for v in oc.values())):
        err(HEAD, 1, "observe_commands 는 이름 → 명령 앞부분이다")
    sc = doc.get("scenarios")
    if "scenarios" in doc and (not isinstance(sc, list) or not sc):
        err(HEAD, 1, "scenarios 가 비었다")


def validate(doc):
    out.clear()
    if not isinstance(doc, dict):
        err(HEAD, 1, "최상위는 객체여야 한다")
        return list(out)
    check_head(doc)
    seen = {}
    for i, row in enumerate(doc.get("scenarios") if isinstance(doc.get("scenarios"), list) else []):
        check_row(i, row, doc, seen)
    return list(out)


def main(argv):
    if len(argv) != 2:
        print("사용: validate.py scenarios.json", file=sys.stderr)
        return 2
    try:
        with open(argv[1], encoding="utf-8") as f:
            doc = json.load(f)
    except (OSError, ValueError) as e:
        print(f"{HEAD}: 1 파일을 읽지 못했다 · {e}")
        return 1
    lines = validate(doc)
    for line in lines:
        print(line)
    return 1 if lines else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
