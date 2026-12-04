# RAG 핸드오프 (3단계 → RAG 담당)

> 이 문서는 이전 단계의 기준을 보존합니다. 현재 두 워크플로의 가온워크 시연 범위와 KURE 저장·검색 계약은 [통합 설계](../workflows/가온워크_통합_설계.md)와 [실행 결과](../workflows/가온워크_실행_검증.md)를 따릅니다.

3단계에서 기본 RAG(WF-05 적재, WF-02 검색, 답변 검증)가 동작하는 상태로 넘깁니다.
담당자는 **문서·청킹·검색 품질**을 맡고, **검색 계약과 보안 필터는 그대로** 둡니다.
상세 설계는 [03_RAG.md](../workflows/03_RAG.md), [RAG 아키텍처 설계서](../drafts/RAG_아키텍처_설계서.md)를 봅니다.

## 1. 수정해도 되는 부분

| 대상 | 내용 |
| --- | --- |
| `data/policies/*.md` | 샘플 2개를 실제 정책 문서로 교체 (front matter 형식 유지) |
| WF-05 `메타데이터 검사와 조항 청킹` | 청크 크기(약 350, 최대 600토큰), 겹침(최대 60토큰) 조정 |
| `db/rag.sql` `find_policy_evidence` 본문의 수치 | 후보 수(10), 유사도 기준(0.55), 반환 개수(4) 조정 |
| WF-02 질의 처리 | 질의 다시 쓰기(구어체·후속 질문 보정) 추가 |
| 평가 질의 | [가상 테스트 결과 §4](../workflows/가상_테스트_결과.md#4-rag-품질-평가)의 RAG-V01·02 조정용 질의 보강 |

수치를 바꿀 때는 한 번에 하나만 바꾸고, 바꾸기 전과 후의 Recall@4를 함께 기록합니다.

## 2. 고정하는 부분 (바꿀 일이 있으면 대협과 먼저 협의)

| 대상 | 이유 |
| --- | --- |
| WF-02 입력 `{mode, query, as_of, legal_entity, audience, benefit_type}` | WF-01·WF-03이 이 형식으로 호출함 |
| WF-02 출력 `{status, data, evidence, message, policy_version}` | WF-01의 답변 분기와 검증에 사용함 |
| `status` 값 `ok / no_evidence / conflict / unavailable` | 후속 분기 기준 |
| 승인·시행일·`legal_entity`·`audience` 필터 | 권한 위반 문서 0건이 평가 기준 |
| 테이블 `policy_documents`, `policy_chunks`, `policy_rules`와 메타데이터 키 | 적재와 검색이 같은 키를 씀 |
| 함수 이름·인자·반환 형식 (`replace_policy_document`, `find_policy_evidence`) | DB 권한이 함수 단위로 부여됨 |
| 필수 조항 매핑: 부모 칠순 = 제1조, 자녀 첫돌 = 제2조 | 업무 규칙(`policy_rules`)과 연결됨 |
| 임베딩 모델·차원 | 아래 3절 |

## 3. 임베딩

- 모델은 **OpenAI `text-embedding-3-large`, `dimensions: 1536` 고정**입니다.
- WF-05(문서)와 WF-02(질의), `rag.sql`의 `vector(1536)`과 `embedding_model` 필터가 모두 같은 값이어야 합니다.
- 모델이나 차원을 바꾸려면 대협과 협의한 뒤 네 곳을 함께 바꾸고 전체 문서를 다시 적재합니다.
- 다른 회사 임베딩(Gemini 등)은 차원과 Credential이 달라지므로 쓰지 않습니다.

## 4. 실행 준비

1. `sgh` 브랜치를 받습니다.
2. `.env.example`을 `.env`로 복사하고 빈 비밀값을 본인 값으로 채웁니다. (`.env`는 커밋하지 않음)
3. [README](../../legacy/README.md)의 순서대로 Docker를 띄웁니다. 기존 `db_data`가 있으면 README의 "기존 볼륨" 절차를 따릅니다.
4. n8n(`http://localhost:15678`)에서 Credentials를 만듭니다.
   - OpenAI API 키 (사용 한도 설정 권장)
   - Postgres `policyflow_ingest`, `policyflow_search` (호스트 `db`, 포트 `5432`, DB `policyflow`)
5. `legacy/workspaces/WF-05_정책_적재.json`, `WF-02_규정_검색.json`을 import하고 각 노드에 본인 Credential을 연결합니다.
6. WF-02는 publish(게시)합니다.

API 키는 `.env`가 아니라 **n8n Credentials에만** 넣습니다.

## 5. 문서 교체 순서

1. **문서 교체**: `data/policies`에 문서 ID별 최신 파일 1개만 둡니다. front matter 필수 필드는 아래와 같습니다.
   ```yaml
   doc_id, title, version, effective_from, effective_to,
   approval_status: approved, legal_entity: policyflow_demo, audience: employee, category
   ```
   조항은 `## 제N조 제목` 형식으로 씁니다. 연락처·주민번호 형식이 있으면 적재 시 건너뜁니다.
2. **WF-05 적재**: 수동 실행합니다.
3. **청크 수 확인**: `적재 합계`에서 파일별 `active`와 청크 수를 확인합니다. 기준일 밖 버전은 `staged`, 규칙 버전 불일치는 `conflict`입니다.
4. **평가**: WF-02를 조정용 질의로 실행해 Recall@4 90% 이상, 주장·인용 일치율 95% 이상인지 확인합니다.

## 6. 공유 전 점검

- 워크플로우를 다시 내보낼 때는 [워크플로우 내보내기](../../legacy/README.md#워크플로우-내보내기) 절차대로 `credentials`, `pinData`를 지우고 `scripts/Test-WorkflowExport.ps1`로 검사합니다.
- 실제 직원 정보, 실제 이메일·텔레그램 ID는 문서와 JSON에 넣지 않습니다. (예시는 `@example.com`)
