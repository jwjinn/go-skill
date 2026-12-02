<!-- render.py spec 가 scenarios.json 에서 만든다. 표를 고치려면 scenarios.json 을 고치고 다시 렌더한다. -->

## 실행 환경

- 계획: `20261202-example`
- 환경: QA 관제판 https://qa.example:32154
- 판 확인: `kubectl -n app get deploy web -o jsonpath='{.spec.template.spec.containers[0].image}'`
- 판: 수정 전 `web:v1.21.0` · 수정 후 `web:fs-abc1234`
- 시험 객체 접두: `e2e-full-` · 이름 규칙: role `^example-[a-z]{1,20}$`
- 계정: admin `genos.admin` · operator `genos.multi`, `genos.multi2` · viewer `rest.staff`
- 끝 관찰 명령: pg `kubectl -n app exec deploy/pg -- psql -At -c` · api `curl -sS -H "Authorization: Bearer $E2E_TOKEN"`

## 기능별 시나리오

| 기능 | 시나리오 | 역할 |
|---|---|---|
| C-2 알림 룰 목록 | C-2-01, C-2-DENY-viewer, SOAK-alerts | operator, viewer |
| C-3 보존 기간 | BUG-C-01 | admin |
| C-4 역할 만들기 | C-4-01 | admin |

## 시나리오

| 번호 | 기능 | 역할 | 경로 | 실행기 | 조작 순서 | 기대 화면 | 기대 요청 | 끝 관찰 | 전역 · 쓰기 · 데이터 |
|---|---|---|---|---|---|---|---|---|---|
| C-2-01 | C-2 알림 룰 목록 | operator | /alerts?tab=rules | aside | open /alerts?tab=rules → fill [label=이름 검색] = 「cpu」 → expect | testid=rule-count 「알림 룰 2」<br>role=row =2 | GET /api/v1/alerts/rules → 200 {rules} | — | 데이터: e2e-full-cpu-a, e2e-full-cpu-b |
| C-2-DENY-viewer | C-2 알림 룰 목록 | viewer | /alerts?tab=rules | aside | open /alerts?tab=rules → wait [role=heading 「알림」] → expect | testid=page-title 「알림」 ≥1<br>없음: role=button 「새 룰」 | — | — | — |
| BUG-C-01 | C-3 보존 기간 | admin | /settings/retention | aside | open /settings/retention → select [testid=retention-days] = 「30」 → click [role=button 「저장」] → reload → expect | **수정 전** testid=retention-days 「7」<br>**수정 후** testid=retention-days 「30」 | — | **수정 전** —<br>**수정 후** http@api: `https://qa.example:32154/api/v1/settings/retention` ⊇ 「"days":30」 | 전역: 읽기 `curl -sS https://qa.example:32154/api/v1/settings/retention` · 되돌리기 `curl -sS -X POST https://qa.example:32154/api/v1/settings/retention -d '{"days":7}'`<br>쓰기: retention |
| C-4-01 | C-4 역할 만들기 | admin | /iam/roles | llm(사유: 권한 행렬 칸 수가 판마다 달라 조작 낱말로 칸을 고정할 수 없다) | — | text=「example-efull」 ≥1 | — | sql@pg: `select name from role where name = 'example-efull'` ⊇ 「example-efull」 | 전역: 읽기 `examplectl role get example-efull` · 되돌리기 `examplectl role delete example-efull`<br>쓰기: role:example-efull |
| SOAK-alerts | C-2 알림 룰 목록 | operator | /alerts | llm(사유: 오래 띄우기 · 아무 데나 누르기 · 창 크기 바꾸기는 조작 낱말이 없다) | — | role=row ≥1 | — | — | — |
