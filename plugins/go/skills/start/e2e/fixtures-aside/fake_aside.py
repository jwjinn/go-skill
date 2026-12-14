#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""aside-run 시험용 가짜 aside. fake/<id>.json 의 화면 모형으로 결과를 돌려준다."""
import base64
import json
import os
import sys
import time
import urllib.error
import urllib.request
from pathlib import Path

args = sys.argv[1:]
script = Path(args[args.index('--file') + 1])
first = script.read_text(encoding='utf-8').splitlines()[0]
cfg = json.loads(first[len('const cfg = '):].rstrip(';'))
state = Path(os.environ['FAKE_ASIDE_STATE'])
spec_dir = Path(__file__).resolve().parent / 'fake'


def emit(tag, *v):
    print('\t'.join([tag] + [str(x) for x in v]), flush=True)


def send(name, data):
    b = base64.b64encode(data if isinstance(data, bytes) else data.encode()).decode()
    chunks = [b[i:i + 40] for i in range(0, len(b), 40)] or ['']
    for i, c in enumerate(chunks):
        if os.environ.get('FAKE_SPLIT') and len(c) > 20:
            print('\t'.join(['E2E_PART', name, str(i), str(len(chunks)), str(len(c)), c[:20]]) + '[ok | 12ms]')
            print(c[20:], flush=True)
        else:
            emit('E2E_PART', name, i, len(chunks), len(c), c)


def get(url):
    try:
        with urllib.request.urlopen(url, timeout=5) as r:
            return r.status, r.read().decode()
    except urllib.error.HTTPError as e:
        return e.code, ''


with (state / 'invocations').open('a') as w:
    w.write(cfg['id'] + '\n')
window = 'incognito' if '--incognito' in args else 'normal'
with (state / 'windows').open('a') as w:
    w.write(window + '\n')
limit = os.environ.get('FAKE_SUB_LIMIT')
if window == 'normal' and limit == 'plain':
    print('Error: Too many Sub-profiles are open', flush=True)
    sys.exit(1)
if window == 'normal' and limit == 'result':
    send('@result', json.dumps({'kind': 'row', 'id': cfg['id'], 'err': {'step': -1, 'do': 'open', 'msg': 'Too many Sub-profiles are open'}}))
    sys.exit(0)
session = (state / 'session').read_text() if window == 'incognito' and (state / 'session').exists() else ''
if cfg.get('signIn'):
    status, pw = get(cfg['passwordUrl'])
    print('typed ' + pw)
    if status != 200 or pw != os.environ.get('FAKE_PASSWORD'):
        send('@result', json.dumps({'kind': 'row', 'id': cfg['id'], 'signIn': False, 'auth': {'status': 401, 'match': False}}))
        sys.exit(0)
    session = cfg['account']
    with (state / 'logins').open('a') as w:
        w.write(cfg['account'] + '\n')

if cfg['kind'] == 'login':
    status, pw = get(cfg['passwordUrl'])
    second, _ = get(cfg['passwordUrl'])
    (state / 'broker-second').write_text(str(second))
    print('typed ' + pw)
    send('leak.txt', 'pw=' + pw)
    ok = status == 200 and pw == os.environ.get('FAKE_PASSWORD')
    if ok:
        (state / 'session').write_text(cfg['account'])
        with (state / 'logins').open('a') as w:
            w.write(cfg['account'] + '\n')
    send('@result', json.dumps({'kind': 'login', 'id': cfg['id'], 'auth': {'status': 200 if ok else 401, 'match': ok}}))
    sys.exit(0)

if cfg['kind'] == 'logout':
    (state / 'session').unlink(missing_ok=True)
    send('@result', json.dumps({'kind': 'logout', 'id': cfg['id']}))
    sys.exit(0)

spec_file = spec_dir / (cfg['id'] + '.json')
spec = json.loads(spec_file.read_text(encoding='utf-8')) if spec_file.exists() else {}
time.sleep(spec.get('sleep', 0))
if spec.get('flip_build'):
    (state / 'build').write_text(spec['flip_build'])
if spec.get('auth_status'):
    send('@result', json.dumps({'kind': 'row', 'id': cfg['id'], 'auth': {'status': spec['auth_status'], 'match': False}}))
    sys.exit(0)
if cfg.get('passwordUrl'):
    get(cfg['passwordUrl'])
if cfg.get('whoami') and session != cfg['account']:
    send('@result', json.dumps({'kind': 'row', 'id': cfg['id'], 'auth': {'status': 401, 'match': False}}))
    sys.exit(0)


def count(it):
    key = {k: v for k, v in it.items() if k not in ('count', 'min')}
    for el, vis, dom in spec.get('page', []):
        if el == key:
            return [vis, dom]
    return [0, 0]


err = spec.get('err')
obs = [] if err else [{'step': i, 'counts': [count(it) for _, it in cfg['items']]}
                      for i, s in enumerate(cfg['steps']) if s['do'] == 'expect']
for name, content in spec.get('files', {}).items():
    send(name, content)
send('final.png', b'\x89PNG fake')
print('[ok | fake]')
send('@result', json.dumps({
    'kind': 'row', 'id': cfg['id'], 'auth': {'status': 200, 'match': True} if cfg.get('whoami') else None,
    'obs': obs, 'err': err, 'net': spec.get('net', []) + ([{'method': 'GET', 'url': 'http://app.test/leak?p=' + os.environ['FAKE_PASSWORD'],
                                                           'status': 200, 'ms': 1, 'body': None}] if os.environ.get('FAKE_LEAK_NET') else []), 'refetch': spec.get('refetch', []), 'captured': True,
}, ensure_ascii=False))
