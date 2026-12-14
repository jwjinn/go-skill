const cfg = {"kind": "row", "id": "T-1-01", "base": "http://app.test", "path": "/alerts", "steps": [{"do": "open", "path": "/alerts"}, {"do": "select", "target": {"role": "tablist", "name": "알림 하위 메뉴"}, "value": "룰"}, {"do": "fill", "target": {"label": "이름 검색"}, "value": "cpu"}, {"do": "expect"}], "items": [["visible", {"testid": "rule-count", "text": "알림 룰 2"}], ["visible", {"role": "row", "count": 2}], ["absent", {"role": "button", "name": "새 룰"}]], "reqPaths": ["/api/v1/alerts/rules"], "refetchPaths": ["/api/v1/alerts/rules"], "writeTargets": [], "whoami": "/api/v1/auth/me", "account": "rest.staff", "settleMs": 6000, "actMs": 5000, "waitMs": 10000, "navMs": 20000};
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
