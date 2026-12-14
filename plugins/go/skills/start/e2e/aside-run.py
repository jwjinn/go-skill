#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""scenarios.json 의 runner: aside 줄을 Aside REPL 로 LLM 없이 돌리고 results.jsonl 에 적는다.

aside-run.py <scenarios.json | 지시서> <id 목록 파일> <결과 폴더> [--scenarios F] [--login F] ...
형식은 ../e2e-format.md, 비밀번호 전달은 ../e2e-rules.md 2절이 정본이다. 끝 관찰(observe)은 observe.py 가 뒤에서 붙인다.
rc: 0 끝(FAIL 포함) · 2 멈춤(판 불일치 · 판 바뀜 · 입력 오류) · 3 로그인 멈춤 · Aside 하위 프로필 한도
"""
import argparse
import base64
import fcntl
import json
import os
import re
import secrets
import shlex
import subprocess
import sys
import tempfile
import threading
import time
import urllib.parse
from datetime import datetime, timezone
from http.server import BaseHTTPRequestHandler, HTTPServer
from pathlib import Path

WRITE_RE = re.compile(r'저장|적용|삭제|공개|발송|지우기|제거|복원|되돌리기|\b(?:save|apply|delete|remove|publish|send)\b', re.I)
LOGIN_FAIL_LIMIT = 2
# aside CLI 는 스크립트 출력 도중에 「[ok | 1481ms]」 같은 상태 줄을 끼워 넣어 긴 줄을 둘로 자른다.
STATUS_RE = re.compile(r'\[(?:ok|error)[^\]\n]*\]')
SUB_LIMIT = 'Too many Sub-profiles are open'

LIB = r"""
const WRITE_RE = /저장|적용|삭제|공개|발송|지우기|제거|복원|되돌리기|\b(?:save|apply|delete|remove|publish|send)\b/i;
let P = null, cur = -1;
const NET = [];
const tab = (url) => cfg.subProfile ? openTab(url, {subProfile: cfg.subProfile}) : openTab(url);
const emit = (tag, ...v) => console.log([tag, ...v].join('\t'));
const sendFile = (name, data) => {
  const b = Buffer.from(data).toString('base64'), n = Math.max(1, Math.ceil(b.length / 16000));
  for (let i = 0; i < n; i++) { const c = b.slice(i * 16000, (i + 1) * 16000); emit('E2E_PART', name, i, n, c.length, c); }
};
function loc(t) {
  if (t.testid !== undefined) return P.getByTestId(t.testid);
  if (t.role !== undefined) return P.getByRole(t.role, t.name === undefined ? {includeHidden: true} : {name: t.name, exact: true, includeHidden: true});
  if (t.label !== undefined) return P.getByLabel(t.label, {exact: true});
  return P.getByText(t.text);
}
function itemLoc(it) {
  const l = loc(it);
  return it.text !== undefined && (it.testid !== undefined || it.role !== undefined || it.label !== undefined) ? l.filter({hasText: it.text}) : l;
}
const counts = (l) => l.evaluateAll(es => [es.filter(e => {
  const r = e.getBoundingClientRect();
  if (!(r.width > 0 && r.height > 0)) return false;
  if (e.checkVisibility) return e.checkVisibility({opacityProperty: true, visibilityProperty: true, contentVisibilityAuto: true});
  for (let n = e; n; n = n.parentElement) { const st = getComputedStyle(n); if (st.opacity === '0' || st.visibility === 'hidden') return false; }
  return true;
}).length, es.length]);
async function hook() {
  await P.evaluate(() => {
    performance.setResourceTimingBufferSize(5000);
    if (window.__e2eNet) return;
    window.__e2eNet = [];
    const orig = window.fetch;
    window.__e2eFetch = orig;
    window.fetch = function (input, init) {
      const t = performance.now();
      const method = String((init && init.method) || (input && input.method) || 'GET').toUpperCase();
      const url = new URL(typeof input === 'string' || input instanceof URL ? String(input) : input.url, location.href).href;
      return orig.apply(this, arguments).then(r => {
        const e = {method, url, status: r.status, ms: Math.round(performance.now() - t), body: null};
        window.__e2eNet.push(e);
        r.clone().text().then(b => { e.body = b.slice(0, 262144); }, () => {});
        return r;
      });
    };
  }).catch(() => {});
}
async function takeNet() {
  const got = await P.evaluate(() => {
    const own = window.__e2eNet || [];
    const left = own.map(e => e.url);
    const perf = [];
    for (const e of performance.getEntriesByType('resource')) {
      if (!['fetch', 'xmlhttprequest'].includes(e.initiatorType) || !(e.responseStatus > 0)) continue;
      if (new URL(e.name).origin !== location.origin) continue;
      const k = left.indexOf(e.name);
      if (k >= 0) { left.splice(k, 1); continue; }
      perf.push({method: null, url: e.name, status: e.responseStatus, ms: Math.round(e.duration), body: null});
    }
    window.__e2eNet = [];
    performance.clearResourceTimings();
    return own.map(e => ({method: e.method, url: e.url, status: e.status, ms: e.ms, body: e.body})).concat(perf);
  }).catch(() => []);
  NET.push(...got);
}
async function quiet(maxMs = 3000) {
  const n = () => P.evaluate(() => performance.getEntriesByType('resource').length + (window.__e2eNet || []).length).catch(() => 0);
  const end = Date.now() + maxMs;
  let last = await n(), since = Date.now();
  while (Date.now() < end) {
    await sleep(200);
    const k = await n();
    if (k !== last) { last = k; since = Date.now(); } else if (Date.now() - since >= 600) return;
  }
}
async function look() {
  const meets = (c) => cfg.items.every(([k, it], i) => k === 'absent' ? c[i][0] === 0 : it.count !== undefined ? c[i][0] === it.count : c[i][0] >= (it.min ?? 1));
  const measure = () => Promise.all(cfg.items.map(([, it]) => counts(itemLoc(it)).catch(() => [-1, -1])));
  const end = Date.now() + cfg.settleMs;
  while (!meets(await measure()) && Date.now() < end) await sleep(250);
  await quiet();
  return measure();
}
async function whoami() {
  return P.evaluate(async ([path, account]) => {
    const r = await (window.__e2eFetch || fetch)(path, {cache: 'no-store', credentials: 'same-origin'});
    let b = null;
    try { b = await r.json(); } catch {}
    return {status: r.status, match: r.status === 200 && !!b && typeof b === 'object' && Object.values(b).some(v => v === account)};
  }, [cfg.whoami, cfg.account]).catch(() => ({status: -1, match: false}));
}
async function signIn(res) {
  res.signIn = false;
  for (const s of cfg.signIn) await act(s);
  const end = Date.now() + cfg.loginMs;
  while (!(await whoami()).match) { if (Date.now() > end) return; await sleep(500); }
  res.signIn = true;
  await takeNet();
  NET.length = 0;
  await go(cfg.path);
}
async function secret() {
  const r = await fetch(cfg.passwordUrl);
  if (!r.ok) throw new Error('비밀 전달 실패 ' + r.status);
  return r.text();
}
function writeAllowed(text, targets) {
  return targets.some(w => new RegExp('(^|[^A-Za-z0-9_.-])' + w.replace(/[.*+?^${}()|[\]\\]/g, '\\$&') + '($|[^A-Za-z0-9_.-])').test(text));
}
async function guard(l) {
  await l.waitFor({state: 'attached', timeout: cfg.actMs});
  const [own, ctx] = await l.evaluate(e => {
    const c = e.closest('[role=row],tr,li,[role=dialog],dialog,form');
    return [[e.innerText, e.getAttribute('aria-label'), e.getAttribute('title'), e.value].filter(Boolean).join(' '), c ? c.innerText : ''];
  });
  if (WRITE_RE.test(own) && !writeAllowed(own + ' ' + ctx, cfg.writeTargets)) throw new Error('WRITE_UNDECLARED ' + own.slice(0, 80));
}
async function choose(l, value) {
  const [tag, role] = await l.evaluate(e => [e.tagName, e.getAttribute('role')]);
  if (tag === 'SELECT') {
    if (WRITE_RE.test(value) && !writeAllowed(value, cfg.writeTargets)) throw new Error('WRITE_UNDECLARED ' + value.slice(0, 80));
    try { await l.selectOption({label: value}, {timeout: cfg.actMs}); } catch { await l.selectOption(value, {timeout: cfg.actMs}); }
    return;
  }
  if (role === 'combobox' || role === 'listbox') {
    if (role === 'combobox') await l.click({timeout: cfg.actMs});
    const o = P.getByRole('option', {name: value, exact: true}).first();
    await guard(o);
    return o.click({timeout: cfg.actMs});
  }
  const o = l.getByText(value, {exact: true}).first();
  await guard(o);
  return o.click({timeout: cfg.actMs});
}
async function go(path) {
  await takeNet();
  await P.goto(cfg.base + path, {waitUntil: 'domcontentloaded', timeout: cfg.navMs});
  await hook();
}
async function act(s) {
  if (s.do === 'open') return go(s.path);
  if (s.do === 'reload') { await takeNet(); await P.reload({waitUntil: 'domcontentloaded', timeout: cfg.navMs}); return hook(); }
  if (s.do === 'wait') return s.ms !== undefined ? sleep(s.ms) : loc(s.target).first().waitFor({state: 'visible', timeout: cfg.waitMs});
  if (s.do === 'click') {
    const l = loc(s.target).first();
    await guard(l);
    await takeNet();
    await l.click({timeout: cfg.actMs});
    return hook();
  }
  if (s.do === 'fill') return loc(s.target).first().fill(s.secret !== undefined ? await secret() : String(s.value), {timeout: cfg.actMs});
  if (s.do === 'select') return choose(loc(s.target).first(), String(s.value));
  throw new Error('모르는 조작 ' + s.do);
}
async function refetchAll() {
  const got = [], seen = new Set();
  for (const e of NET) {
    if (e.method !== null || seen.has(e.url)) continue;
    const u = new URL(e.url);
    if (!cfg.refetchPaths.some(p => (u.pathname + u.search).startsWith(p))) continue;
    seen.add(e.url);
    const r = await P.evaluate(async (url) => {
      const t = performance.now();
      const x = await (window.__e2eFetch || fetch)(url, {cache: 'no-store', credentials: 'same-origin'});
      const b = await x.text();
      return {status: x.status, ms: Math.round(performance.now() - t), body: b.slice(0, 262144)};
    }, e.url).catch(err => ({status: -1, ms: 0, body: null}));
    got.push({url: e.url, ...r});
  }
  return got;
}
async function capture() {
  if ((cfg.passwordUrl && !cfg.signIn) || await P.locator('input[type=password]').count().catch(() => 1)) return false;
  sendFile('final.png', await P.screenshot());
  sendFile('final.snap.txt', (await snapshot(P)).tree);
  return true;
}
const wanted = (url) => { const u = new URL(url); return cfg.reqPaths.some(p => (u.pathname + u.search).startsWith(p)); };
function bodies(list, prefix) {
  return list.map((e, i) => {
    const {body, ...rest} = e;
    if (body === null || body === undefined || !wanted(e.url)) return {...rest, body: null};
    sendFile(prefix + i + '.json', body);
    return {...rest, body: prefix + i + '.json'};
  });
}
async function steps(res) {
  for (cur = 0; cur < cfg.steps.length; cur++) {
    const s = cfg.steps[cur];
    if (cur === 0 && s.do === 'open' && s.path === cfg.path) continue;
    if (s.do === 'expect') { const c = await look(); await takeNet(); res.obs.push({step: cur, counts: c}); continue; }
    await act(s);
  }
}
const fail = (e) => ({step: cur, do: cfg.steps[cur] ? cfg.steps[cur].do : 'open', msg: String(e && e.message || e).split('\n')[0].slice(0, 300)});
async function main() {
  const res = {kind: cfg.kind, id: cfg.id, auth: null, obs: [], err: null, net: [], refetch: [], captured: false};
  try {
    P = await tab(cfg.base + cfg.path);
    if (cfg.signIn) await signIn(res);
    if (cfg.kind === 'row' && cfg.whoami) {
      res.auth = await whoami();
      if (!res.auth.match) { sendFile('@result', JSON.stringify(res)); return; }
    }
    await hook();
    await steps(res);
    if (cfg.kind === 'login') {
      const end = Date.now() + cfg.loginMs;
      do { res.auth = await whoami(); if (res.auth.match) break; await sleep(500); } while (Date.now() < end);
    }
  } catch (e) { res.err = fail(e); }
  if (P && cfg.kind === 'row') {
    try { await takeNet(); } catch {}
    try { res.refetch = bodies(await refetchAll(), 'refetch-'); } catch {}
    try { res.captured = await capture(); } catch {}
    res.net = bodies(NET, 'req-');
  }
  sendFile('@result', JSON.stringify(res));
}
if (cfg.subProfile) await subProfiles.create(cfg.subProfile);
try {
  await main();
} finally {
  if (cfg.subProfile) {
    try { if (P && cfg.signOut) for (const s of cfg.signOut) await act(s); } catch {}
    try { if (P) await closeTab(P); } catch {}
    emit('E2E_CLEAN', cfg.subProfile, await subProfiles.remove(cfg.subProfile));
  }
}
"""


def secret_forms(s):
    return sorted({s, urllib.parse.quote(s, safe=''), urllib.parse.quote_plus(s), json.dumps(s)[1:-1],
                   json.dumps(s, ensure_ascii=False)[1:-1]}, key=len, reverse=True)


def die(msg, rc=2):
    print('멈춤: ' + msg, file=sys.stderr)
    sys.exit(rc)


def now():
    return datetime.now(timezone.utc).astimezone().isoformat(timespec='seconds')


def target_values(t):
    return [str(v) for v in (t or {}).values()]


def item_key(it):
    if 'testid' in it:
        k = it['testid']
    elif 'role' in it:
        k = it['role'] + (':' + it['name'] if 'name' in it else '')
    elif 'label' in it:
        k = it['label']
    else:
        return it.get('text', '?')
    return k + ('「%s」' % it['text'] if 'text' in it else '')


def block_items(block):
    return [['visible', it] for it in block.get('visible', [])] + [['absent', it] for it in block.get('absent', [])]


def pathq(url):
    u = urllib.parse.urlsplit(url)
    return u.path + ('?' + u.query if u.query else '')


def pick_block(scn, build_key):
    if 'expect' in scn:
        return '', scn['expect']
    return build_key, scn.get('expect_' + build_key)


def base_url(doc, override):
    if override:
        return override.rstrip('/')
    m = re.search(r'https?://[^\s)\]]+', doc.get('environment', ''))
    if not m:
        die('environment 에 주소가 없다 — --base 로 준다')
    return m.group(0).rstrip('/')


def write_names(scn):
    return [w['name'] if isinstance(w, dict) else str(w) for w in scn.get('write_targets', [])]


def write_undeclared(scn):
    if scn.get('write_targets'):
        return None
    for s in scn.get('steps', []):
        vals = target_values(s.get('target')) if s.get('do') == 'click' else [str(s.get('value', ''))] if s.get('do') == 'select' else []
        for v in vals:
            if WRITE_RE.search(v):
                return v
    return None


def render(cfg):
    return 'const cfg = ' + json.dumps(cfg, ensure_ascii=False) + ';\n' + LIB.lstrip('\n')


def row_cfg(scn, block, opts):
    reqs = block.get('requests', [])
    cfg = {
        'kind': 'row', 'id': scn['id'], 'base': opts['base'], 'path': scn['path'], 'steps': scn['steps'],
        'items': block_items(block),
        'reqPaths': [r['path'] for r in reqs],
        'refetchPaths': [r['path'] for r in reqs if r.get('method', 'GET') == 'GET'],
        'writeTargets': write_names(scn),
        'whoami': opts.get('whoami'), 'account': opts.get('account'),
        'settleMs': opts['settle_ms'], 'actMs': opts['act_ms'], 'waitMs': opts['wait_ms'], 'navMs': opts['nav_ms'],
    }
    if opts.get('sub'):
        cfg['subProfile'] = opts['sub']
        # 하위 프로필은 repl 세션마다 따로라 앞 스크립트의 로그인이 이어지지 않는다 — 줄 스크립트 안에서 로그인한다.
        if opts.get('login'):
            if any('secret' in s for s in scn['steps']):
                raise ValueError('하위 프로필 갈래는 비밀을 입력하는 줄을 돌지 않는다 — --subprofile 없이 돈다')
            cfg['signIn'] = fill_account(opts['login']['steps'], opts['account'])
            cfg['signOut'] = fill_account(opts['login'].get('logout') or [], opts['account'])
            cfg['loginMs'] = opts['login_ms']
    add_secret(cfg, scn['steps'] + cfg.get('signIn', []), opts)
    return cfg


def add_secret(cfg, steps, opts):
    names = {str(s['secret']) for s in steps if 'secret' in s}
    if len(names) > 1:
        raise ValueError('한 줄에 비밀 계정이 둘 이상이다: ' + ', '.join(sorted(names)))
    if names:
        cfg['passwordUrl'] = opts.get('password_url', 'http://127.0.0.1:0/-')
        cfg['secretAccount'] = names.pop()


def fill_account(steps, account):
    text = json.dumps(steps, ensure_ascii=False).replace('{account}', account)
    return json.loads(text)


def session_cfg(kind, steps, opts):
    first = steps[0].get('path', '/') if steps and steps[0].get('do') == 'open' else '/'
    cfg = {
        'kind': kind, 'id': kind + ':' + opts['account'], 'base': opts['base'], 'path': first, 'steps': steps,
        'items': [], 'reqPaths': [], 'refetchPaths': [], 'writeTargets': [],
        'whoami': opts.get('whoami'), 'account': opts['account'],
        'settleMs': opts['settle_ms'], 'actMs': opts['act_ms'], 'waitMs': opts['wait_ms'], 'navMs': opts['nav_ms'],
        'loginMs': opts['login_ms'],
    }
    add_secret(cfg, steps, opts)
    return cfg


class AsideLimit(Exception):
    pass


class Broker:
    """127.0.0.1 무작위 포트 · 무작위 경로로 비밀번호를 한 번만 내준다(e2e-rules.md 2절)."""

    def __init__(self, value):
        nonce = '/' + secrets.token_urlsafe(25)
        state = {'used': False}

        class H(BaseHTTPRequestHandler):
            def log_message(self, *a):
                pass

            def do_GET(self):
                host_ok = self.headers.get('Host') == '127.0.0.1:%d' % self.server.server_port
                browserish = any(k in self.headers for k in ('Origin', 'Referer', 'Sec-Fetch-Site'))
                if self.path != nonce or state['used'] or not host_ok or browserish:
                    self.send_error(404)
                    return
                state['used'] = True
                body = value.encode()
                self.send_response(200)
                self.send_header('Cache-Control', 'no-store')
                self.send_header('Content-Length', str(len(body)))
                self.end_headers()
                self.wfile.write(body)

        self.server = HTTPServer(('127.0.0.1', 0), H)
        self.url = 'http://127.0.0.1:%d%s' % (self.server.server_port, nonce)
        threading.Thread(target=self.server.serve_forever, daemon=True).start()

    def close(self):
        self.server.shutdown()
        self.server.server_close()


class Runner:
    def __init__(self, args, doc, out):
        self.args, self.doc, self.out = args, doc, out
        self.secrets = []
        self.fail_file = out / '.login-failures.json'
        self.login = json.loads(Path(args.login).read_text(encoding='utf-8')) if args.login else None
        self.opts = {
            'base': base_url(doc, args.base), 'whoami': self.login.get('whoami') if self.login else None,
            'settle_ms': args.settle_ms, 'act_ms': args.act_ms, 'wait_ms': args.wait_ms, 'nav_ms': args.nav_ms,
            'login_ms': args.login_ms, 'sub': args.subprofile, 'login': self.login,
        }

    def scrub_text(self, text):
        for s in self.secrets:
            for form in secret_forms(s):
                text = text.replace(form, '[redacted]')
        return re.sub(r'http://127\.0\.0\.1:\d+/[A-Za-z0-9_-]{20,}', '[local relay]', text)

    def secret_for(self, account):
        env = 'E2E_SECRET_' + re.sub(r'[^A-Za-z0-9]', '_', account).upper()
        if os.environ.get(env):
            value = os.environ[env]
        elif self.args.secret_cmd:
            cmd = [a.replace('{account}', account) for a in shlex.split(self.args.secret_cmd)]
            p = subprocess.run(cmd, capture_output=True, text=True, timeout=30)
            value = p.stdout.rstrip('\r\n') if p.returncode == 0 else ''
        else:
            value = ''
        if not value:
            die('계정 %s 의 비밀 원천이 없다(%s 또는 --secret-cmd)' % (account, env), 3)
        if value not in self.secrets:
            self.secrets.append(value)
        return value

    def run_script(self, cfg, ev_dir, log_name):
        broker = None
        if 'passwordUrl' in cfg:
            broker = Broker(self.secret_for(cfg.get('secretAccount') or cfg['account']))
            cfg = dict(cfg, passwordUrl=broker.url)
        tmp = Path(tempfile.mkdtemp(prefix='aside-run-'))
        script = tmp / 'run.js'
        script.write_text(render(cfg), encoding='utf-8')
        script.chmod(0o600)
        cmd = ['aside', 'repl', '--incognito', '--file', str(script)]
        if self.args.subprofile:
            cmd.remove('--incognito')
        if self.args.profile:
            cmd[2:2] = ['--profile', self.args.profile]
        t0 = time.monotonic()
        timed_out = False
        try:
            p = subprocess.Popen(cmd, stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
            try:
                raw, _ = p.communicate(timeout=self.args.row_timeout)
            except subprocess.TimeoutExpired:
                p.kill()
                raw, _ = p.communicate()
                timed_out = True
        finally:
            ms = int((time.monotonic() - t0) * 1000)
            if broker:
                broker.close()
            script.unlink(missing_ok=True)
            tmp.rmdir()
        result, log = None, []
        ev_dir.mkdir(parents=True, exist_ok=True)
        parts, last = {}, None
        for line in raw.decode('utf-8', 'replace').split('\n'):
            f = line.split('\t')
            if f[0] == 'E2E_PART' and len(f) == 6 and f[2].isdigit() and f[3].isdigit() and f[4].isdigit():
                last = [int(f[4]), STATUS_RE.sub('', f[5])]
                parts.setdefault(f[1], [int(f[3]), {}])[1][int(f[2])] = last
            elif last is not None and len(last[1]) < last[0] and re.fullmatch(r'[A-Za-z0-9+/=]*', STATUS_RE.sub('', line)):
                last[1] += STATUS_RE.sub('', line)
            else:
                last = None
                log.append(line)
        for name, (n, chunks) in parts.items():
            got = {i: c for i, (want, c) in chunks.items() if len(c) == want}
            if len(got) != n or not (name == '@result' or re.fullmatch(r'[A-Za-z0-9][A-Za-z0-9._-]*', name)):
                log.append('조각 빠짐 · 버림: %s %d/%d' % (name, len(got), n))
                continue
            try:
                data = base64.b64decode(''.join(got[i] for i in range(n)), validate=True)
            except (ValueError, KeyError):
                log.append('조각 해석 실패: ' + name)
                continue
            if name == '@result':
                try:
                    result = json.loads(data.decode('utf-8'))
                except ValueError:
                    log.append('결과 해석 실패')
            elif 'passwordUrl' in cfg and 'signIn' not in cfg and name.startswith('final.'):
                log.append('비밀을 입력한 줄이라 캡처를 버림: ' + name)
            else:
                self.write_clean(ev_dir / name, data)
        text = re.sub(r'(https?://[^\s?]+)\?[^\s"\]]*', r'\1?[redacted]', self.scrub_text('\n'.join(log) + '\n'))
        (ev_dir / log_name).write_text(text, encoding='utf-8')
        if SUB_LIMIT in text + json.dumps(result):
            raise AsideLimit()
        return result, ms, timed_out

    def failures(self):
        try:
            return json.loads(self.fail_file.read_text())
        except (OSError, ValueError):
            return {}

    def login_gate(self, account):
        counts = self.failures()
        if counts.get(account, 0) >= LOGIN_FAIL_LIMIT:
            die('계정 %s 로그인 실패가 %d 번 쌓였다 — 잠금 전에 멈춘다(%s 를 사람이 확인)' % (account, counts[account], self.fail_file), 3)
        return counts

    def login_failed(self, account, counts, why):
        counts[account] = counts.get(account, 0) + 1
        self.fail_file.write_text(json.dumps(counts))
        print('로그인 실패 %s: %s' % (account, self.scrub_text(json.dumps(why, ensure_ascii=False))), file=sys.stderr)
        if counts[account] >= LOGIN_FAIL_LIMIT:
            die('계정 %s 로그인 실패 %d 번 — 멈춘다' % (account, counts[account]), 3)

    def do_login(self, account):
        counts = self.login_gate(account)
        steps = fill_account(self.login['steps'], account)
        res, ms, timed_out = self.run_script(session_cfg('login', steps, dict(self.opts, account=account)),
                                             self.out / 'logs', 'login-%s-%d.log' % (account, int(time.time())))
        ok = bool(res and res.get('auth') and res['auth'].get('match'))
        if not ok:
            self.login_failed(account, counts, '시간 초과' if timed_out else (res or {}).get('err') or (res or {}).get('auth'))
        else:
            print('로그인 %s (%dms)' % (account, ms))
        return ok

    def do_logout(self, account):
        steps = self.login.get('logout') if self.login else None
        if steps:
            self.run_script(session_cfg('logout', fill_account(steps, account), dict(self.opts, account=account)),
                            self.out / 'logs', 'logout-%s-%d.log' % (account, int(time.time())))

    def write_clean(self, path, data):
        forms = [f.encode() for s in self.secrets for f in secret_forms(s)]
        if not any(x in data for x in forms):
            path.write_bytes(data)
            return
        try:
            path.write_text(self.scrub_text(data.decode('utf-8')), encoding='utf-8')
            action = 'redacted'
        except UnicodeDecodeError:
            path = path.with_name(path.name + '.withheld')
            path.write_text('비밀이 든 바이너리라 버림\n', encoding='utf-8')
            action = 'withheld'
        with (self.out / 'redactions.tsv').open('a', encoding='utf-8') as w:
            w.write('%s\t%s\n' % (path.relative_to(self.out), action))

    def scrub_dir(self):
        hits = []
        forms = [f.encode() for s in self.secrets for f in secret_forms(s)]
        for f in sorted(self.out.rglob('*')):
            if not f.is_file() or f.is_symlink():
                continue
            raw = f.read_bytes()
            if not any(x in raw for x in forms):
                continue
            try:
                f.write_text(self.scrub_text(raw.decode('utf-8')), encoding='utf-8')
                hits.append((f, 'redacted'))
            except UnicodeDecodeError:
                f.unlink()
                hits.append((f, 'withheld'))
        if hits:
            with (self.out / 'redactions.tsv').open('a', encoding='utf-8') as w:
                for f, action in hits:
                    w.write('%s\t%s\n' % (f.relative_to(self.out), action))
        return len(hits)


def judge(scn, block, res, ev_dir):
    fails, notes = [], []
    items = block_items(block)
    if not items and not block.get('requests') and not block.get('observe'):
        fails.append('기대 블록이 비었다')
    if items and not any(kind == 'visible' and it.get('count', it.get('min', 1)) > 0 for kind, it in items):
        fails.append('1 개 이상 보여야 할 visible 이 없다(absent · count 0 만) — 화면이 떴다는 근거가 없다')
    err = res.get('err')
    if err:
        msg = err.get('msg', '')
        if msg.startswith('WRITE_UNDECLARED'):
            fails.append('쓰기 대상 미선언: ' + msg[len('WRITE_UNDECLARED '):])
        else:
            fails.append('단계 %s %s: %s' % (int(err.get('step', -1)) + 1, err.get('do'), msg))
    obs = res.get('obs') or []
    expect_steps = sum(1 for s in scn.get('steps', []) if s.get('do') == 'expect')
    if len(obs) < expect_steps and not err:
        fails.append('expect 단계 %d 중 %d 만 판정했다' % (expect_steps, len(obs)))
    visible, dom = {}, {}
    for o in obs:
        c = o.get('counts') or []
        if len(c) != len(items):
            fails.append('세기 결과 수 %d ≠ 기대 항목 %d' % (len(c), len(items)))
            continue
        for (kind, it), (v, d) in zip(items, c):
            k = item_key(it)
            visible[k], dom[k] = v, d
            if v < 0:
                fails.append('%s 세기 실패' % k)
            elif kind == 'absent':
                if v != 0:
                    fails.append('%s 보임 %d (기대 0)' % (k, v))
            elif 'count' in it:
                if v != it['count']:
                    fails.append('%s 보임 %d / DOM %d (기대 %d)' % (k, v, d, it['count']))
            elif v < it.get('min', 1):
                fails.append('%s 보임 %d / DOM %d (기대 %d 이상)' % (k, v, d, it.get('min', 1)))
    for o in obs[-1:]:
        notes += ['%s %d' % (item_key(it), v) for (_, it), (v, _) in zip(items, o.get('counts') or [])]
    refetch = {r['url']: r for r in res.get('refetch') or []}
    requests = []
    for r in block.get('requests', []):
        want_m, why, hit = r.get('method', 'GET').upper(), '요청 없음', None
        for e in res.get('net') or []:
            if not pathq(e['url']).startswith(r['path']):
                continue
            body = e.get('body')
            if e.get('method') is None:
                if want_m != 'GET':
                    continue
                rf = refetch.get(e['url'])
                if not rf or rf.get('status') != r.get('status'):
                    why = 'GET 재확인 %s' % (rf or {}).get('status')
                    continue
                body = rf.get('body')
            elif e['method'].upper() != want_m:
                continue
            if e['status'] != r.get('status'):
                why = '상태 %s' % e['status']
                continue
            missing = []
            if r.get('fields'):
                try:
                    data = json.loads((ev_dir / body).read_text(encoding='utf-8')) if body else None
                except (OSError, ValueError):
                    data = None
                missing = [f for f in r['fields'] if not isinstance(data, dict) or f not in data]
            if missing:
                why = '필드 없음 ' + ','.join(missing)
                continue
            hit = {'method': want_m, 'path': pathq(e['url']), 'status': e['status'], 'ms': e.get('ms'),
                   'body': ('evidence/%s/%s' % (scn['id'], body)) if body else None, 'method_seen': e.get('method') is not None}
            break
        if hit:
            requests.append(hit)
            notes.append('%s %s %s%s' % (want_m, r['path'], r['status'], '' if hit['method_seen'] else '(메서드 미관찰 · GET 재조회로 확인)'))
        else:
            fails.append('%s %s %s — %s' % (want_m, r['path'], r['status'], why))
    if fails:
        return 'FAIL', ' · '.join(fails[:6]), visible, dom, requests
    return 'PASS', ' · '.join(notes) or '화면 기대 충족(끝 관찰은 observe.py)', visible, dom, requests


def run_probe(doc):
    try:
        p = subprocess.run(doc['build_probe'], shell=True, capture_output=True, text=True, timeout=120)
    except subprocess.TimeoutExpired:
        die('build_probe 시간 초과')
    if p.returncode != 0:
        die('build_probe 실패(rc %d) — 판을 확인하지 못했다' % p.returncode)
    return p.stdout


def global_cmd(cmd, path):
    try:
        p = subprocess.run(cmd, shell=True, capture_output=True, text=True, timeout=120)
    except subprocess.TimeoutExpired:
        return None
    path.write_text(p.stdout, encoding='utf-8')
    return p.stdout if p.returncode == 0 else None


def build_of(doc, probe):
    builds = doc.get('builds') or {}
    hit = [k for k in ('after', 'before') if builds.get(k) and builds[k] in probe]
    return hit[0] if len(hit) == 1 else None


def load_doc(args):
    src = Path(args.scenarios or args.instructions)
    if src.suffix != '.json':
        die('첫 인자가 scenarios.json 이 아니면 --scenarios 로 시나리오 파일을 준다')
    return json.loads(src.read_text(encoding='utf-8'))


def opts_for_emit(args, doc):
    return {'base': base_url(doc, args.base), 'whoami': args.emit_whoami, 'account': args.emit_account,
            'settle_ms': args.settle_ms, 'act_ms': args.act_ms, 'wait_ms': args.wait_ms, 'nav_ms': args.nav_ms,
            'login_ms': args.login_ms, 'sub': args.subprofile,
            'login': json.loads(Path(args.login).read_text(encoding='utf-8')) if args.login else None}


def main():
    ap = argparse.ArgumentParser(description='scenarios.json 의 runner: aside 줄을 LLM 없이 돈다')
    ap.add_argument('instructions')
    ap.add_argument('ids', nargs='?')
    ap.add_argument('out', nargs='?')
    ap.add_argument('--scenarios')
    ap.add_argument('--base')
    ap.add_argument('--login', help='로그인 · 로그아웃 단계 JSON({"steps":[...],"whoami":"/path","logout":[...]})')
    ap.add_argument('--secret-cmd', help='계정 비밀번호를 표준 출력으로 내는 명령({account} 자리 바꿈)')
    ap.add_argument('--account', action='append', default=[], help='role=계정(기본은 accounts[role][0])')
    ap.add_argument('--profile')
    ap.add_argument('--subprofile', metavar='이름', help='시크릿 창 대신 일반 창 하위 프로필로 돈다 — 계정 갈래를 동시에 돌릴 때 갈래마다 다른 이름(e2e-rules.md 2절)')
    ap.add_argument('--global-ok', action='store_true', help='global 줄을 돈다 — 줄마다 read → 실행 → restore → read 대조')
    ap.add_argument('--row-timeout', type=float, default=115)
    ap.add_argument('--settle-ms', type=int, default=6000)
    ap.add_argument('--act-ms', type=int, default=5000)
    ap.add_argument('--wait-ms', type=int, default=10000)
    ap.add_argument('--nav-ms', type=int, default=20000)
    ap.add_argument('--login-ms', type=int, default=15000)
    ap.add_argument('--emit-script', metavar='ID', help='그 줄의 REPL 스크립트만 출력한다(고정 출력 시험용)')
    ap.add_argument('--emit-build', default='after')
    ap.add_argument('--emit-whoami')
    ap.add_argument('--emit-account')
    args = ap.parse_args()
    doc = load_doc(args)
    by_id = {s['id']: s for s in doc['scenarios']}

    if args.emit_script:
        scn = by_id.get(args.emit_script) or die('id 없음: ' + args.emit_script)
        _, block = pick_block(scn, args.emit_build)
        sys.stdout.write(render(row_cfg(scn, block, opts_for_emit(args, doc))))
        return 0

    if not args.ids or not args.out:
        die('인자: <scenarios.json | 지시서> <id 목록 파일> <결과 폴더>')
    ids = [x.strip() for x in Path(args.ids).read_text(encoding='utf-8').splitlines() if x.strip() and not x.startswith('#')]
    unknown = [i for i in ids if i not in by_id]
    if unknown:
        die('scenarios.json 에 없는 id: ' + ', '.join(unknown))
    unsafe = [i for i in ids if not re.fullmatch(r'[A-Za-z0-9][A-Za-z0-9._-]*', i)]
    if unsafe:
        die('증적 폴더 이름으로 쓸 수 없는 id: ' + ', '.join(unsafe))
    glob = [i for i in ids if by_id[i].get('global')]
    if glob and not args.global_ok:
        die('전역 줄은 --global-ok 로만 돈다(다른 갈래가 모두 끝난 뒤 한 갈래에서): ' + ', '.join(glob))
    if args.subprofile and not re.fullmatch(r'[A-Za-z0-9][A-Za-z0-9._-]*', args.subprofile):
        die('하위 프로필 이름으로 쓸 수 없다: ' + args.subprofile)
    out = Path(args.out)
    out.mkdir(parents=True, exist_ok=True)
    key = (args.profile or 'default') + '-sub-' + args.subprofile if args.subprofile else args.profile or 'incognito'
    lock_path = Path(tempfile.gettempdir()) / ('aside-run-%s.lock' % re.sub(r'[^A-Za-z0-9_-]', '_', key))
    lock = open(lock_path, 'w')
    try:
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
    except BlockingIOError:
        held = '하위 프로필 이름 %s 로 도는 중' % args.subprofile if args.subprofile else 'Aside 프로필의 시크릿 쿠키를 쓰는 중'
        print('기다림: 다른 aside-run 이 같은 %s(%s)' % (held, lock_path), file=sys.stderr)
        fcntl.flock(lock, fcntl.LOCK_EX)
    probe0 = run_probe(doc)
    build_key = build_of(doc, probe0)
    if build_key is None:
        die('build_probe 출력에 builds.after · builds.before 중 하나만 있어야 한다(없음 · 둘 다 = 판이 다르거나 롤아웃 중)')
    build = doc['builds'][build_key]
    rows = [by_id[i] for i in ids]
    llm = [s['id'] for s in rows if s.get('runner') == 'llm']
    if llm:
        (out / 'llm-ids.txt').write_text('\n'.join(llm) + '\n', encoding='utf-8')
    picked = dict(a.split('=', 1) for a in args.account)
    groups = {}
    for s in rows:
        if s.get('runner') != 'llm':
            groups.setdefault(s['role'], []).append(s)

    runner = Runner(args, doc, out)
    if runner.login:
        for role in groups:
            runner.secret_for(picked.get(role) or (doc.get('accounts', {}).get(role) or [None])[0])
    rc, total = 0, {'PASS': 0, 'FAIL': 0}
    try:
        for role, group in groups.items():
            account = picked.get(role) or (doc.get('accounts', {}).get(role) or [None])[0]
            if not account:
                die('역할 %s 의 계정이 없다' % role)
            opts = dict(runner.opts, account=account)
            lines, logins, stopped = [], 0, None
            if args.subprofile and runner.login:
                runner.login_gate(account)
            for scn in group:
                kind, block = pick_block(scn, build_key)
                ev_dir = out / 'evidence' / scn['id']
                ev_dir.mkdir(parents=True, exist_ok=True)
                bad = write_undeclared(scn)
                if bad:
                    lines.append({'id': scn['id'], 'verdict': 'FAIL', 'reason': '쓰기 대상 미선언: click 「%s」 · 누르지 않음' % bad,
                                  'build': build, 'expect': kind, 'visible': {}, 'dom': {}, 'requests': [], 'observe': [],
                                  'ms': 0, 'capture': None, 'runner': 'aside', 'at': now()})
                    continue
                try:
                    cfg = row_cfg(scn, block, opts)
                except ValueError as e:
                    lines.append({'id': scn['id'], 'verdict': 'FAIL', 'reason': str(e), 'build': build, 'expect': kind,
                                  'visible': {}, 'dom': {}, 'requests': [], 'observe': [], 'ms': 0, 'capture': None,
                                  'runner': 'aside', 'at': now()})
                    continue
                g = scn.get('global')
                if g:
                    before = global_cmd(g['read'], ev_dir / 'global-before.txt')
                    if before is None:
                        lines.append({'id': scn['id'], 'verdict': 'FAIL', 'reason': '전역 값 읽기 실패 · 실행하지 않음', 'build': build,
                                      'expect': kind, 'visible': {}, 'dom': {}, 'requests': [], 'observe': [], 'ms': 0,
                                      'capture': None, 'runner': 'aside', 'at': now()})
                        continue
                while True:
                    try:
                        res, ms, timed_out = runner.run_script(cfg, ev_dir, 'repl.log')
                    except AsideLimit:
                        lines.append({'id': scn['id'], 'verdict': 'N/A', 'reason': 'Aside 한도 — ' + SUB_LIMIT, 'build': build,
                                      'expect': kind, 'visible': {}, 'dom': {}, 'requests': [], 'observe': [], 'ms': 0,
                                      'capture': None, 'runner': 'aside', 'at': now()})
                        stopped = ('Aside 하위 프로필 한도(%s) — 지우지 않은 하위 프로필이 남았다. 재시도하지 않는다 · '
                                   'Aside 를 재시작하거나 1시간 뒤 %s 를 지우고 잇는다' % (SUB_LIMIT, out / 'pause'))
                        (out / 'pause').write_text(stopped + '\n', encoding='utf-8')
                        break
                    if (res or {}).get('signIn') is False:
                        runner.login_failed(account, runner.failures(), (res or {}).get('err') or (res or {}).get('auth'))
                        stopped = '로그인 실패(%s)' % account
                        break
                    auth = (res or {}).get('auth')
                    lost = auth is not None and not auth.get('match') and auth.get('status') in (200, 401, 403)
                    if not lost:
                        break
                    if not runner.login or logins >= 2 or args.subprofile:
                        stopped = '세션 유지 안 됨(%s · 로그인 %d 번)' % (scn['id'], logins)
                        break
                    logins += 1
                    if not runner.do_login(account):
                        stopped = '로그인 실패(%s)' % account
                        break
                if stopped:
                    break
                if timed_out:
                    verdict, reason, vis, dom, reqs = 'FAIL', '시간 초과(%ds)' % args.row_timeout, {}, {}, []
                elif res is None:
                    verdict, reason, vis, dom, reqs = 'FAIL', 'aside 결과 없음(repl.log 참고)', {}, {}, []
                elif res.get('auth') is not None and not res['auth'].get('match'):
                    verdict, reason, vis, dom, reqs = 'FAIL', '인증 확인 불가(%s %s) · 다시 로그인하지 않음' % (
                        runner.opts.get('whoami'), res['auth'].get('status')), {}, {}, []
                else:
                    verdict, reason, vis, dom, reqs = judge(scn, block, res, ev_dir)
                if g:
                    restored = global_cmd(g['restore'], ev_dir / 'global-restore.txt') is not None
                    after = global_cmd(g['read'], ev_dir / 'global-after.txt')
                    if not restored or after != before:
                        verdict, reason = 'FAIL', '전역 값 복구 대조 실패(%s) · ' % ('restore 실패' if not restored else '되읽은 값이 다름') + reason
                cap = 'evidence/%s/final.png' % scn['id'] if (ev_dir / 'final.png').exists() else None
                (ev_dir / 'net.json').write_text(runner.scrub_text(json.dumps((res or {}).get('net', []), ensure_ascii=False, indent=1)), encoding='utf-8')
                lines.append({'id': scn['id'], 'verdict': verdict, 'reason': runner.scrub_text(reason), 'build': build, 'expect': kind,
                              'visible': vis, 'dom': dom, 'requests': reqs, 'observe': [], 'ms': ms, 'capture': cap,
                              'runner': 'aside', 'at': now()})
                print('%s\t%s\t%dms\t%s' % (scn['id'], verdict, ms, runner.scrub_text(reason)[:160]))
            if runner.login and logins:
                runner.do_logout(account)
            if run_probe(doc) != probe0:
                runner.scrub_dir()
                die('build_probe 출력이 시작과 달라졌다 — 이 갈래(%s) 결과를 적지 않는다' % role)
            with (out / 'results.jsonl').open('a', encoding='utf-8') as w:
                for ln in lines:
                    w.write(json.dumps(ln, ensure_ascii=False) + '\n')
                    total[ln['verdict']] = total.get(ln['verdict'], 0) + 1
            if stopped:
                print('갈래 멈춤 %s: %s — 남은 줄은 적지 않는다' % (role, stopped), file=sys.stderr)
                rc = 3
                break
    finally:
        n = runner.scrub_dir()
        print('가림 파일 %d' % n)
        lock.close()
    print('합계 PASS %d · FAIL %d · llm 넘김 %d' % (total.get('PASS', 0), total.get('FAIL', 0), len(llm)))
    return rc


if __name__ == '__main__':
    sys.exit(main())
