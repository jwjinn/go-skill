## 결과

판 after: web:fs-abc1234

PASS 1 · FAIL 1 · N/A 1 · NOT_RUN 1 · 미실행 1 · 합계 5 · 시나리오에 없는 결과 1 · 읽지 못한 줄 1

| 번호 | 판정 | 근거 | 판 | 소요 ms | 캡처 |
|---|---|---|---|---|---|
| C-2-01 | PASS | rule-count 「알림 룰 2」 · 행 2 · GET /alerts/rules 200 | web:fs-abc1234 | 4210 | evidence/C-2-01/final.png |
| C-2-DENY-viewer | 미실행 | 결과 줄 없음 | — | — | — |
| BUG-C-01 | FAIL | 새로 읽은 뒤 retention-days 「7」 \| 저장 요청 없음 | web:fs-abc1234 | 6120 | evidence/BUG-C-01/final.png |
| C-4-01 | N/A | 이 판에 역할 화면이 닫혀 있다(EXAMPLE_FEATURES) | web:fs-abc1234 | 800 | — |
| SOAK-alerts | NOT_RUN | 진척 없음 · 배치 2회 연속 | — | — | — |
| CTRL-operator | FAIL(시나리오에 없음) | 대조군: 일부러 틀린 기대 「알림 룰 99」 | — | 2100 | — |
