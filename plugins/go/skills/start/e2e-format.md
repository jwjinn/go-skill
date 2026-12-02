# E2E 시나리오 형식 — 명세 · 실행 · 판정이 함께 읽는 한 파일

`/go:plan` 「E2E 시나리오」 · `/go:start` 2-c · `e2e-rules.md` · `/go:review` 의 E2E 증적 확인이 이 형식 하나를 쓴다. 이 파일을 고치면
`plugins/go/MAINTENANCE.md` 를 따른다.

## 파일 둘

- `scenarios.json` — 정본. 명세 작성 · 실행기 · 판정이 이것만 읽는다. 사람이 읽는 표(`docs/E2E-<slug>.md` 의 명세 · 시나리오 표)는
  `e2e/render.py` 가 이 파일에서 만든다. 표를 손으로 고치지 않는다. 명세 오류를 고칠 때도 이 파일을 고치고 다시 렌더한다.
- `results.jsonl` — 실행 결과. 한 줄이 시나리오 하나이고 `id` 가 `scenarios.json` 과 같다. 같은 `id` 가 여러 번 나오면 마지막 줄이 정본이다.

실행 전에 `python3 <이 스킬 폴더>/e2e/validate.py scenarios.json` 이 rc 0 이어야 한다(2-c 1). 검사기가 막는 것은 아래 「검사기가 막는 것」.

## `scenarios.json`

```json
{
  "format": 1,
  "plan": "20261202-example",
  "environment": "QA 관제판 https://qa.example:32154",
  "build_probe": "kubectl -n app get pods -l app=web --field-selector=status.phase=Running -o jsonpath='{range .items[*]}{.status.containerStatuses[0].image}{\"\\n\"}{end}' | sort -u",
  "builds": { "before": "web:v1.21.0", "after": "web:fs-abc1234" },
  "name_rules": { "prefix": "e2e-full-", "patterns": { "role": "^example-[a-z]{1,20}$" } },
  "accounts": { "admin": ["genos.admin"], "operator": ["genos.multi"], "viewer": ["rest.staff"] },
  "observe_commands": { "pg": "kubectl -n app exec deploy/pg -- psql -At -c" },
  "scenarios": [
    {
      "id": "C-2-01",
      "feature": "C-2 알림 룰 목록",
      "role": "operator",
      "path": "/alerts?tab=rules",
      "runner": "aside",
      "steps": [
        { "do": "open", "path": "/alerts?tab=rules" },
        { "do": "fill", "target": { "label": "이름 검색" }, "value": "cpu" },
        { "do": "expect" }
      ],
      "expect_before": {
        "visible": [ { "testid": "rule-count", "text": "알림 룰 6" } ]
      },
      "expect_after": {
        "visible": [ { "testid": "rule-count", "text": "알림 룰 2" }, { "role": "row", "count": 2 } ],
        "requests": [ { "method": "GET", "path": "/api/v1/alerts/rules", "status": 200, "fields": ["rules"] } ],
        "observe": [ { "kind": "sql", "via": "pg", "query": "select count(*) from alert_rule where name like '%cpu%'", "expect": "2" } ]
      },
      "global": null,
      "fixtures": [],
      "write_targets": []
    }
  ]
}
```

### 머리 칸

| 칸 | 뜻 |
|---|---|
| `format` | 형식 판. 지금 1 |
| `build_probe` | 시험 서버에서 실제로 요청을 받는 파드의 판을 읽는 명령(Deployment 의 원하는 이미지가 아니라 떠 있는 파드의 이미지 · 롤아웃 중이면 두 판이 함께 나온다). 실행기와 바깥 루프가 시작 · 배치마다 돌려 출력이 바뀌거나 명령이 실패하면 멈춘다 |
| `builds.before` · `builds.after` | `build_probe` 출력에 이 문자열이 있으면 그 판이다. 실행기는 `after` 판이면 `expect_after`, `before` 판이면 `expect_before` 로 판정한다. 둘 다 없거나 둘 다 있으면(롤아웃 중) 멈춘다 |
| `name_rules` | 시험이 만드는 객체의 접두(`prefix`) · 종류별 접두(`prefixes` · 선택 · 종류 → 접두)와 제품 이름 규칙(`patterns` · 종류 → 정규식). `write_targets` · `fixtures` 의 이름이 여기에 맞아야 한다. 제품 규칙이 공통 접두를 받지 못하면(예: 역할 이름은 `example-` 로 시작하고 소문자만) 그 종류의 접두를 `prefixes` 에 둔다(`{"role": "example-eefull"}`) |
| `accounts` | 역할 → 시험 계정 목록. 계정마다 갈래 하나(계정당 동시 세션 하나) |
| `observe_commands` | 끝 관찰 명령 틀(이름 → 앞부분). 비밀은 환경 변수로만 넘기고 이 파일에 적지 않는다 |

### 시나리오 칸

| 칸 | 필수 | 뜻 |
|---|---|---|
| `id` | 예 | 영문 · 숫자로 시작하고 영문 · 숫자 · `.` `_` `-` 만(증적 폴더 이름이 된다). `<묶음>-<기능>-<옵션>` · `<묶음>-<기능>-DENY-<역할>` · `<묶음>-<기능>-EMPTY` · `BUG-<묶음>-<번호>` · `SOAK-<화면>` · `CTRL-<갈래>`. 파일 안에서 하나 |
| `feature` | 예 | 기능 명세 표의 행 |
| `role` | 예 | `accounts` 의 키 |
| `path` | 예 | 처음 여는 경로 |
| `runner` | 예 | `aside`(공용 실행기가 LLM 없이 돈다) · `llm`(조작 낱말로 못 쓰는 줄 · codex 실행기로 넘긴다 · `why` 칸에 사유) |
| `steps` | `runner: aside` 이면 예 | 조작 낱말 목록(아래) |
| `expect` 또는 `expect_before` · `expect_after` | 예 | 고칠 계획이 없는 줄은 `expect` 하나. 고칠 줄(BUG- · 이번 계획이 바꾸는 동작)은 둘로 나눈다 |
| `global` | 예(`null` 가능) | 전역 설정을 바꾸는 줄이면 `{ "read": "<지금 값 읽는 명령>", "restore": "<되돌리는 명령>" }`. 실행기는 줄마다 read → 실행 → restore → read 를 돌려 처음 값과 다르면 FAIL 로 적는다. 바깥 루프는 `--global` 에서만 이 줄을 넘긴다 |
| `fixtures` | 예(빈 목록 가능) | 미리 있어야 하는 시험 데이터(이름은 `name_rules` 를 따른다) |
| `write_targets` | 예(빈 목록 가능) | 이 줄이 「저장 · 적용 · 삭제 · 공개 · 발송」을 누르는 대상. 이름 문자열(공통 접두만 본다) 또는 `{ "kind", "name" }`(그 종류의 접두와 `patterns` 정규식 전체 일치를 본다). 시험 접두 밖이면 `global` 이 있어야 한다 |

### 조작 낱말(`steps[].do`)

| 낱말 | 칸 | 하는 일 |
|---|---|---|
| `open` | `path` | 주소로 연다 |
| `click` | `target` | 누른다. 쓰기 단추면 그 대상이 `write_targets` 에 있어야 한다 |
| `fill` | `target` · `value` | 입력란에 쓴다. 비밀번호는 `value` 대신 `secret: "<계정>"`(루프백 실행기에서 받는다) |
| `select` | `target` · `value` | 고르기 상자 · 탭 · 칩에서 고른다 |
| `reload` | — | 같은 주소로 새로 읽는다(F5). 쿼리 없는 주소로 다시 들어가는 것과 다르다 |
| `wait` | `ms` 또는 `target` | 시간 또는 요소가 보일 때까지 |
| `expect` | — | 이 자리에서 판정한다(기대 블록을 본다). 여러 번 둘 수 있다 |

`target` 은 `{ "testid": … }` · `{ "role": …, "name": … }` · `{ "label": … }` · `{ "text": … }` 중 하나다(앞쪽일수록 우선). CSS 선택자는 쓰지 않는다.
「모든 단추를 차례로 누른다」 같은 일괄 조작은 낱말이 없다 — 누를 단추를 하나씩 적는다.

### 기대 블록(`expect` · `expect_before` · `expect_after`)

| 칸 | 뜻 |
|---|---|
| `visible` | 보여야 할 요소: `target` 칸 + `count`(정확한 수) 또는 `min` · `text`(포함 문구). 보이는 것만 센다 — DOM 에만 있으면 0. `text` 가 유일한 키이면 그 문구를 가진 요소가 대상이고, 다른 대상 키와 함께 있으면 「그 요소가 이 문구를 포함」이다 |
| `absent` | 보이면 안 되는 요소. `absent` 만 있는 블록은 화면이 떴다는 근거가 없으므로 `visible` 을 하나 이상 함께 둔다(실행기는 없으면 FAIL) |
| `requests` | 기대 요청: `method` · `path`(접두 일치) · `status`(필수) · `fields`(응답 최상위에 있어야 할 키). 줄 전체에서 한 번이라도 나오면 맞는다 — `expect` 낱말 자리별로 나눠 보지 않는다. 새로 읽은 뒤에도 요청이 나가는지 보려면 줄을 나눈다 |
| `observe` | 끝 관찰: `kind`(`sql` · `http` · `file`) · `via`(`observe_commands` 이름) · `query` 또는 `url` 또는 `path` · `expect`(출력이 이 문자열을 포함) |

## `results.jsonl`

```json
{"id":"C-2-01","verdict":"PASS","reason":"rule-count 「알림 룰 2」 · 행 2 · GET /alerts/rules 200","build":"web:fs-abc1234","expect":"after","visible":{"rule-count":1,"row":2},"dom":{"rule-count":1,"row":2},"requests":[{"method":"GET","path":"/api/v1/alerts/rules","status":200,"ms":84,"body":"evidence/C-2-01/req-1.json"}],"observe":[{"via":"pg","out":"2","ok":true,"ms":310}],"ms":4210,"capture":"evidence/C-2-01/final.png","runner":"aside","at":"2026-12-02T10:20:00+09:00"}
```

- `verdict`: `PASS` · `FAIL` · `N/A`(사유 필수) · `NOT_RUN`(바깥 루프만 적는다 · 진척 없음으로 끝낼 때 · 사유 필수). `CTRL-` 줄은 FAIL 이 정상이다 — `render.py results` 가 따로 세고, FAIL 하지 않은 대조군을 FAIL 로 센다.
- 실행기가 반드시 적는 칸: `id` · `verdict` · `reason`(빈 값 아님) · `build`(`builds` 의 문자열 그대로) · `ms` · `runner` · `at`.
  고칠 줄이면 `expect`(`before` · `after`), `expect` 하나뿐인 줄은 비워도 된다. `PASS` 는 고른 기대 블록에 `visible` 이 있으면 `visible` 수를,
  `requests` 가 있으면 그 메서드 · 경로 · 상태에 맞는 `requests` 기록을 함께 적어야 한다(`observe` 는 `observe.py` 가 붙인다). 바깥 루프는 이 칸이 빠진 줄 ·
  지금 판이 아닌 줄 · `expect` 가 지금 판과 다른 줄을 끝난 줄로 세지 않는다. `render.py results` 는 `builds.after`(기본 · `--build before` 로 바꾼다)
  판의 줄만 세고, 근거(visible · requests · 모두 ok 인 observe)가 빠진 PASS 를 FAIL 로 센다.
- `requests[].body` 는 응답 본문을 저장한 파일 경로다(원인 추정 대신 본문을 본다). `ms` 는 요청 · 관찰 · 줄 전체 소요 시간이다.
- Aside 에는 네트워크 이벤트가 없어, 실행기는 페이지의 fetch 를 감싸 요청을 기록한다. 감싸기 전(페이지가 처음 뜰 때)의 요청은 메서드를 보지 못하고
  같은 경로를 GET 으로 다시 조회해 상태 · 필드를 확인한다. 그 요청은 `method_seen: false` 로 적는다. 같은 경로에 POST 만 관찰되면 GET 기대는 FAIL 이다.
- 판정 표(`e2e-rules.md` 3절)도 같은 `id` 로 쓴다.

## 검사기가 막는 것

`e2e/validate.py` 가 rc 1 로 막는다(`hooks/e2e-validate.test.sh` 가 대조군 픽스처로 잠근다):

1. 빠진 필수 칸 · 알 수 없는 칸 이름
2. 알 수 없는 조작 낱말 · `target` 형식
3. `id` 중복
4. `role` 이 `accounts` 에 없음 · 계정 목록이 빔
5. `write_targets` · `fixtures` 이름이 접두(`name_rules.prefixes` 의 그 종류 · 없으면 `prefix`)로 시작하지 않는데 `global` 이 없음 · `name_rules.patterns` 정규식 위반
6. `global` 이 있는데 `read` 나 `restore` 가 빔
7. `BUG-` 줄인데 `expect_before` · `expect_after` 둘이 아님
8. `runner: llm` 인데 `why` 가 빔 · `runner: aside` 인데 `steps` 가 빔 또는 `expect` 낱말이 없음
