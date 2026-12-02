# PolicyFlow RAG 아키텍처 설계서

**버전:** v0.1  
**작성일:** 2026-12-02  
**기준:** [PRD.md](PRD.md) · [노코드 워크플로우 설계서](노코드_워크플로우_설계서.md)

## 1. 지식 범위 및 원본

모든 시연 세션에 공통으로 적용되는 승인 복지 정책만 검색한다. 신청 자격과 금액은 구조화 규칙으로 판정하고, 증빙·승인·일정은 업무 DB 및 mock API에서 확인한다.

| 정책 원본 파일 | 내용 |
|---|---|
| `data/policies/benefit_policy.md` | 부모 칠순·자녀 첫돌 대상 연도, 정액 지급, 신청 기간, 동일 신청번호 중복 처리 제한 |
| `data/policies/benefit_claim_guide.md` | 가족관계증명서, 제출 절차, 인사팀 검토, 지급 일정 기준 |

위 파일은 PRD §4의 가상 승인 정책을 반영한다. PRD의 시연 규정을 동일하게 반영하며 PRD 자체를 정책 지식으로 적재하지 않는다.

## 2. Docker Compose 및 수동 적재

```text
project/
├── compose.yml
└── data/
    └── policies/
        ├── benefit_policy.md
        └── benefit_claim_guide.md
```

compose.yml의 n8n 서비스는 다음 볼륨을 읽기 전용으로 사용한다.

```yaml
services:
  n8n:
    volumes:
      - ./data/policies:/data/policies:ro
```

Compose 파일 기준 상대 경로를 사용한다. 컨테이너에서 `/data/policies/*.md`를 읽을 수 있도록 파일 읽기 권한 및 n8n 파일 접근 허용 경로를 확인한다. 사용 중인 n8n 설정에 파일 접근 제한이 있으면 `/data/policies`를 허용 목록에 추가한다.

WF-05 수동 적재는 `Manual Trigger` → `Read/Write Files from Disk` → `Extract From File` → `Code` → `Loop Over Items` → `HTTP Request` → `Postgres` 순서로 실행한다. 문서별 임베딩 응답의 차원·개수를 검증한 후 `policyflow.replace_policy_document`가 저장과 활성 버전 전환을 한 트랜잭션으로 처리한다. [WF-05 임포트 초안](../workspaces/WF-05_정책_적재.json) · [적재 SQL](../db/rag.sql)

## 3. 아키텍처

```mermaid
flowchart LR
    A[Markdown 정책 파일] --> B[n8n 수동 적재]
    B --> C[조항 단위 청킹]
    C --> D[임베딩]
    D --> E[(PostgreSQL / pgvector)]
    Q[비식별 질의] --> R[질의 임베딩]
    R --> S[승인·시행일 필터 검색]
    E --> S
    S --> T[근거 검증]
    T --> U[LLM 답변 또는 규칙 판정]
```

## 4. 전처리 및 저장

- Markdown의 제목·조항·표·예외 조건을 보존한다. 조항별 청킹은 `cl100k_base` 기준 약 350토큰, 최대 600토큰이며 같은 조항의 겹침을 최대 60토큰으로 제한한다.
- 원본 메타데이터(문서 ID, 제목, 버전, 시행일, 승인 상태)는 Markdown YAML front matter에 기록한다. 누락 또는 미승인 문서는 적재하지 않는다.
- 임베딩: OpenAI `text-embedding-3-large`, 1536차원. 문서와 질의 모두 `POST https://api.openai.com/v1/embeddings`에 `model`, `input`, `dimensions: 1536`을 전달한다. API 키는 n8n 자격 증명으로 관리한다. LLM `gpt-6-luna`와 별도 구성한다.
- 기존 다른 모델·차원의 벡터는 재사용하지 않고 전체 정책을 재적재한다. 동일 모델·차원의 벡터만 비교하고 L2 정규화 및 차원 검증을 수행한다. 소규모 MVP는 벡터 인덱스 없이 정확 코사인 검색(`<=>`)을 사용한다.

| 테이블 | 주요 필드 |
|---|---|
| `policy_documents` | `doc_id`, `title`, `version`, `effective_from`, `effective_to`, `approval_status`, `source_ref` |
| `policy_chunks` | `id`, `doc_id`, `version`, `clause`, `part`, `text`, `metadata`, `embedding vector(1536)`, `content_hash` |
| `policy_rules` | `benefit_type`, `policy_id`, `version`, `year_offset`, `amount`, `required_evidence` |

문서 ID·버전·조항·부분 번호의 유일 제약으로 중복을 막는다. 조항이나 메타데이터가 바뀌면 버전을 올린다. 시행일과 규칙 버전이 일치하고 벡터 개수가 검증된 경우에 활성화한다. 적재 오류는 트랜잭션을 되돌린다. PostgreSQL에서 시행일과 승인 상태는 `policy_documents`를 조인해 적용한다.

## 5. 검색 및 답변 계약

1. n8n은 비식별 질의와 업무 기준일을 전달한다. 생년월일, 세션 ID, 증빙, 신청번호는 검색 입력에서 제외한다.
2. 활성 승인 버전과 시행일을 SQL로 먼저 필터링한다. 공통 승인 복지 규정을 적재하고 검색한다. 세션과 신청번호는 업무 DB에서만 사용한다.
3. WF-02는 정확 코사인 거리로 후보 10개를 가져온 뒤 같은 조항과 같은 본문을 중복 제거하고 유사도 0.55 이상을 최대 4개 반환한다. 0.55는 실행 결과서의 평가로 조정한다. 자격 판정에서는 활성 규칙과 유형별 필수 조항을 직접 대조한다.
4. 결과는 `status`, `policy_version`, `evidence[]`(문서 ID·제목·버전·조항·본문·원본 참조)를 반환한다. `ok`, `no_evidence`, `conflict`, `unavailable`을 구분한다.
5. 답변 생성에는 `gpt-6-luna`의 `Basic LLM Chain`을 사용한다. 인용 일치 검사와 LLM 근거 검증을 독립 분기로 실행하고 `Merge`에서 결합한다. 통과한 답변은 문서명·버전·조항으로 인용하며, 근거 누락이나 충돌은 인사팀 확인을 안내한다. [WF-02 임포트 초안](../workspaces/WF-02_규정_검색.json) · [답변 검증 설정](03_RAG.md#4-답변과-독립-검증)

## 6. 보안 및 품질 검증

개인정보·증빙·채팅 원문은 정책 저장소와 외부 모델로 전달하지 않는다. 실행 로그에는 실행 ID, 단계, 오류 코드, 처리시간 등 최소 정보만 기록한다.

| 평가 항목 | 목표 |
|---|---|
| Recall@4 | 90% 이상 |
| 답변 주장과 인용 근거 일치율 | 95% 이상 |
| 미승인·시행일 밖 규정 노출 | 0건 |
| 개인정보 RAG 적재 | 0건 |

검색 질의별 필수 조항을 사전 정의한다. Recall@4는 필수 조항 중 최종 상위 4개에 포함된 비율의 평균이며, 인용 일치율은 근거와 일치하는 주장 수 / 전체 검토 주장 수이다. PRD TC-01~08 중 규정 검색 및 EX-11~13을 중심으로 검증하고 실제 수치와 개선 결과는 실행 결과서에 기록한다.

## 7. 청크가 증가할 때의 확장 기준

청크 증가로 Recall@4 < 90%일 때 TEI 리랭커(후보 10 → 상위 4)를 도입하는 것이 확장 기준이다. `rerank` Compose 프로필로 켜고 같은 질의·정책·임베딩에서 끔과 켬의 Recall@4 및 요청 처리시간을 비교한다. 채택 여부는 [워크플로우 실행 결과서 §4](워크플로우_실행_결과서.md#4-rag-품질-평가)에 기록한다.
