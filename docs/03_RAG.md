# PolicyFlow 3. RAG 적재와 검색

> 이 문서는 이전 단계의 기준을 보존합니다. 현재 두 워크플로의 가온워크 시연 범위와 KURE 저장·검색 계약은 [통합 설계](가온워크_통합_설계.md)와 [실행 결과](가온워크_실행_검증.md)를 따릅니다.

승인된 Markdown 정책을 조항 단위로 분할하고 OpenAI 임베딩 API와 PostgreSQL로 적재합니다.  
검색은 권한과 시행일을 확인한 뒤 코사인 유사도 기준 0.55 이상인 근거를 최대 4개 반환합니다.  
답변은 검색 근거의 인용 일치 검사와 LLM 근거 검증을 모두 거칩니다. [RAG 아키텍처 설계서](RAG_아키텍처_설계서.md)

## 1. 정책 원본과 저장

| 무엇 | 어떻게 | 왜 | 확인 |
| --- | --- | --- | --- |
| 정책 원본 | `/data/policies/*.md`의 승인 문서를 읽습니다. | 조항·버전·권한이 출처와 연결됩니다. | 제목과 필수 메타데이터를 확인합니다. |
| 조항 분할 | `cl100k_base`로 약 350, 최대 600토큰을 적용합니다. | 같은 조항의 문맥을 유지합니다. | 분할 시 같은 조항의 겹침을 최대 60토큰으로 검사합니다. |
| 임베딩 | `HTTP Request`에서 `text-embedding-3-large`와 `dimensions: 1536`을 사용합니다. | 문서·질의를 같은 벡터 공간에서 비교합니다. | 응답 개수·순서·차원을 검사하고 벡터 길이를 1로 맞춥니다. |
| DB 저장 | `Postgres`에서 `policyflow.replace_policy_document`를 실행합니다. | 문서 단위 저장·활성화를 한 트랜잭션으로 처리합니다. | 상태 `active`와 저장 청크 수를 확인합니다. |

[시연 경조사비 규정](../data/policies/benefit_policy.md)과 [시연 신청 안내](../data/policies/benefit_claim_guide.md)는 PRD §4·§7의 가상 정책입니다. 문서 메타데이터와 조항은 `policy_documents`, `policy_chunks`에, 유형별 업무 규칙은 `policy_rules`에 연결됩니다. 유효성을 통과한 파일은 하나씩 처리하며 연락처·주민번호 형식이 있는 문서는 적재 전에 건너뜁니다. [OpenAI 임베딩 문서](https://developers.openai.com/api/docs/guides/embeddings) · [DB SQL](../db/rag.sql)

## 2. WF-05 수동 적재

| 순서 | 노드 | 확인 |
| --- | --- | --- |
| 1 | `Manual Trigger` → `Read/Write Files from Disk` → `Extract From File` | Markdown 텍스트와 파일명을 확인합니다. |
| 2 | `Code` → `Loop Over Items` | 메타데이터·조항·토큰 수 기준을 충족한 문서를 하나씩 보냅니다. |
| 3 | `HTTP Request` → `Code` | OpenAI 자격 증명을 붙이고 임베딩 수와 차원을 확인합니다. |
| 4 | `Postgres` → 합계 | `policyflow_ingest` 자격 증명으로 저장하고 문서별 건수를 확인합니다. |

[WF-05 임포트 초안](../workspaces/WF-05_정책_적재.json)을 불러온 뒤 문서 임베딩에 n8n OpenAI 자격 증명을 설정합니다. 정책 저장에는 [2단계의 업무 DB](02_환경과_데이터.md#2-업무-db-초기화)에서 만든 `policyflow_ingest` 계정을 선택합니다. 원본 처리 실행은 결과 코드와 집계를 화면에서 확인합니다.

정책을 바꿀 때 문서와 규칙 버전을 맞추고 `data/policies`에 각 문서 ID의 최신 파일 한 개를 둡니다. 부모 칠순과 자녀 첫돌의 필수 조항 ID는 각각 제1조와 제2조입니다. WF-05를 다시 실행해 파일별 `active`와 청크 수를 확인합니다. 기준일 밖의 승인 버전은 `staged`로 남기며, 중간 실패는 활성 버전 전환 전에 종료합니다. 원본 복구에는 저장소의 파일 이력을 사용합니다.

## 3. WF-02 검색

[WF-02 임포트 초안](../workspaces/WF-02_규정_검색.json)의 질의 임베딩과 승인 규정 검색에 OpenAI와 `policyflow_search` 자격 증명을 설정합니다. WF-02를 게시한 뒤 호출 워크플로우에 연결합니다. WF-01은 비식별 질의와 매핑에서 확인한 `legal_entity`·`audience`, DB의 시연 기준일을 고정 입력으로 전달합니다. WF-03은 `mode: required`와 `benefit_type`으로 동일 저장소의 필수 조항을 확인합니다.

```json
{
  "mode": "semantic",
  "query": "칠순 지급 기준",
  "as_of": "2026-12-01",
  "legal_entity": "policyflow_demo",
  "audience": "employee"
}
```

의미 검색은 승인·시행일·권한 필터를 먼저 적용합니다. 벡터 인덱스 없이 `<=>`로 후보 10개를 고르고, 같은 조항과 같은 본문을 제거합니다. 유사도 0.55 이상에서 최대 4개를 반환합니다. 질의 모델과 저장 모델·차원을 동일하게 사용합니다.

| `status` | 의미 | 다음 처리 |
| --- | --- | --- |
| `ok` | 승인 근거를 반환했습니다. | 근거와 버전을 후속 노드에 전달합니다. |
| `no_evidence` | 조건에 맞는 근거가 없습니다. | 인사팀 확인을 안내합니다. |
| `conflict` | 활성 규정과 업무 규칙 버전이 달라 확인이 필요합니다. | 판정을 보류합니다. |
| `unavailable` | 입력 범위, 임베딩 또는 DB 처리를 확인해야 합니다. | 오류 코드를 기록하고 인사팀 확인을 안내합니다. |

결과는 `status`, `data`, `evidence`, `message`와 `policy_version`을 반환합니다. 각 근거에는 문서 ID·제목·버전·조항·본문·원본 참조와 유사도가 들어갑니다.

## 4. 답변과 독립 검증

WF-01 규정 문의에서 WF-02가 `ok`를 반환할 때만 `Basic LLM Chain`으로 이어갑니다. `Guardrails`를 통과한 질의와 이번 실행에서 반환한 근거를 입력으로 연결합니다. 모델에게 결론, 기준, 공란이 가능한 다음 행동, 인용 목록, `insufficient`를 반환하도록 설정합니다.

```text
질의와 제공된 근거를 구분하여 읽으세요. 근거에 적힌 사실만 답변에 사용하세요.
conclusion, criteria, next_action은 각각 한 줄이며 인용은 doc_id, version, clause로 지정하세요.
필수 근거를 확인하기 어렵거나 서로 충돌하면 insufficient를 true로 표시하세요.
```

| 분기 | 설정 | 반환 |
| --- | --- | --- |
| 인용 검사 | [check-citations.js](../n8n-code/rag/check-citations.js)에 `{ search, answer }`를 전달합니다. | `citation_ok`와 실제 검색 결과의 출처 |
| LLM 근거 검증 | 별도의 `Basic LLM Chain`에 동일 근거와 답변을 보냅니다. | `{ verdict: { grounded, conflict } }` |
| 최종 결합 | `Merge → Combine → Position`에 각각 한 항목을 반환합니다. | [format-verified-reply.js](../n8n-code/rag/format-verified-reply.js)의 답변 또는 인사팀 안내 |

근거 검증 모델은 결론·기준·다음 행동을 인용된 조항과 대조합니다. 미확인 주장, 다른 버전의 인용, 결론을 바꾸는 예외 누락은 `grounded: false`로 반환합니다. 서로 모순되는 조항으로 확정이 불가능하면 `conflict: true`를 반환합니다. 결합 결과는 결론부터 안내하고 출처는 마지막 줄에 둡니다. [Basic LLM Chain](https://docs.n8n.io/integrations/builtin/cluster-nodes/root-nodes/n8n-nodes-langchain.chainllm/) · [Merge](https://docs.n8n.io/integrations/builtin/core-nodes/n8n-nodes-base.merge.md)

| 호출 | 입력 상한 기준 | 기억 |
| --- | --- | --- |
| 문서 임베딩 | 문서 한 건의 조항 청크, 청크당 600토큰 | 해당 없음 |
| 질의 임베딩 | 비식별 질의 450자 | 해당 없음 |
| 답변 생성 | 질의, 최대 4개 근거, 정형 응답 지시 | 해당 실행만 사용 |
| 근거 검증 | 최대 4개 근거와 동일 실행의 답변 | 해당 실행만 사용 |

## 5. 평가 기록

[실행 결과서 §4](워크플로우_실행_결과서.md#4-rag-품질-평가)에 조정용 질의와 최종 시연 질의를 준비했습니다. RAG-V01·02에서 조정 방향을 확인하고, TC-07·08은 고정한 구성으로 실행합니다. 각 행에 실제 상위 4개 근거, 필수 조항의 포함 비율, 주장·인용 일치 여부를 적습니다.

기준은 Recall@4 90% 이상과 주장·인용 일치율 95% 이상입니다. 실제 OpenAI 요청 결과로 평가합니다. TEI 비교는 청크 증가로 Recall@4가 90% 아래로 내려갈 때 검토합니다. [RAG 확장 기준](RAG_아키텍처_설계서.md#7-청크가-증가할-때의-확장-기준)

## 6. 포트 변경 확인

README의 ngrok 명령 대상은 15678입니다. `.env.example`의 `POLICYFLOW_N8N_PORT=15678`을 읽은 Docker Compose 설정에서 `N8N_EDITOR_BASE_URL=http://localhost:15678`과 포트 15678을 확인했습니다. [README](../README.md#시연-자격-증명과-telegram) · [환경 변수 예시](../.env.example) · [Compose](../compose.yml)

## 7. HMAC 비밀키 확인

고정 이미지 `n8nio/n8n:2.43.7`의 `Crypto` v2에 합성 `Hmac Secret` 자격 증명을 붙여 내보내기를 검사했습니다. JSON에는 자격 증명 참조가 포함됐으며 비밀값은 포함되지 않았습니다. `N8N_BLOCK_ENV_ACCESS_IN_NODE=true`인 상태에서 HMAC-SHA256 결과도 별도 계산과 일치했습니다. WF-00에는 같은 방식으로 자격 증명을 연결하고, 공유본은 자격 증명 참조도 지운 뒤 검사합니다. [Crypto 자격 증명](https://docs.n8n.io/integrations/builtin/credentials/crypto.md) · [공유용 JSON 검사](../scripts/Test-WorkflowExport.ps1)
