# PolicyFlow RAG 아키텍처 설계서

**버전:** v0.1  
**작성일:** 2026-12-02  
**기준:** [PRD.md](PRD.md) · [노코드 워크플로우 설계서](노코드_워크플로우_설계서.md)

## 1. 지식 범위 및 원본

모든 시연 세션에 공통으로 적용되는 승인 복지 정책만 검색한다. 신청 자격과 금액은 구조화 규칙으로 판정하고, 증빙·승인·일정은 업무 DB 및 mock API에서 확인한다.

| 원본 파일 (제안) | 내용 |
|---|---|
| `data/policies/benefit_policy.md` | 부모 칠순·자녀 첫돌 대상 연도, 정액 지급, 신청 기간, 동일 신청번호 중복 처리 제한 |
| `data/policies/benefit_claim_guide.md` | 가족관계증명서, 제출 절차, 인사팀 검토, 지급 일정 기준 |

위 파일은 구현 시 작성할 가상 승인 정책이다. PRD의 시연 규정을 동일하게 반영하며 PRD 자체를 정책 지식으로 적재하지 않는다.

## 2. Docker Compose 및 수동 적재

```text
project/
├── compose.yaml
└── data/
    └── policies/
        ├── benefit_policy.md
        └── benefit_claim_guide.md
```

기존 compose.yaml의 n8n 서비스에 다음 볼륨을 추가한다(기존 볼륨은 유지).

```yaml
services:
  n8n:
    volumes:
      - ./data/policies:/data/policies:ro
```

Compose 파일 기준 상대 경로를 사용한다. 컨테이너에서 `/data/policies/*.md`를 읽을 수 있도록 파일 읽기 권한 및 n8n 파일 접근 허용 경로를 확인한다. 사용 중인 n8n 설정에 파일 접근 제한이 있으면 `/data/policies`를 허용 목록에 추가한다.

수동 적재 흐름: Manual Trigger → Read/Write Files from Disk(파일 선택 `/data/policies/*.md`) → Extract From File(텍스트) → Code(메타데이터 검증·청킹) → HTTP Request(OpenAI 임베딩) → Postgres(저장). 신규 버전의 적재와 검증이 완료된 뒤 활성 버전을 전환한다.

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

- Markdown의 제목·조항·표·예외 조건을 보존한다. 조항별 청킹을 기본으로 약 350토큰, 최대 600토큰, 같은 조항 내 겹침 최대 60토큰을 초기값으로 사용한다.
- 원본 메타데이터(문서 ID, 제목, 버전, 시행일, 승인 상태)는 Markdown YAML front matter에 기록한다. 누락 또는 미승인 문서는 적재하지 않는다.
- 임베딩: OpenAI `text-embedding-3-large`, 1536차원. 문서와 질의 모두 `POST https://api.openai.com/v1/embeddings`에 `model`, `input`, `dimensions: 1536`을 전달한다. API 키는 n8n 자격 증명으로 관리한다. LLM `gtp-6-luna`와 별도 구성한다.
- 기존 다른 모델·차원의 벡터는 재사용하지 않고 전체 정책을 재적재한다. 동일 모델·차원의 벡터만 비교하고 L2 정규화 및 차원 검증을 수행한다. 소규모 MVP는 정확 코사인 검색(`<=>`)을 사용한다.

| 테이블 | 주요 필드 |
|---|---|
| `policy_documents` | `document_id`, `title`, `version`, `effective_from`, `effective_to`, `approval_status`, `source_ref` |
| `policy_chunks` | `chunk_id`, `document_id`, `version`, `section`, `body`, `embedding vector(1536)`, `content_hash` |
| `policy_rules` | `benefit_type`, `policy_id`, `version`, `year_offset`, `amount`, 증빙·시행일·승인 상태 필드 |

문서 ID·버전·청크 ID에 유일 제약을 적용해 재적재 중복을 방지한다. 규칙과 문서 버전이 일치하고 필수 근거가 확인된 경우에만 활성화한다. 적재 실패 시 기존 활성본을 유지한다.

## 5. 검색 및 답변 계약

1. n8n은 비식별 질의와 업무 기준일을 전달한다. 생년월일, 세션 ID, 증빙, 신청번호는 검색 입력에서 제외한다.
2. 활성 승인 버전과 시행일을 SQL로 먼저 필터링한다. 공통 승인 복지 규정을 적재하고 검색한다. 세션과 신청번호는 업무 DB에서만 사용한다.
3. 코사인 유사도 상위 10개 후보에서 중복을 제외하고 필수 조항·예외를 확인하여 최대 4개 근거를 반환한다. 유사도 초기 기준 0.55는 평가로 조정한다. 같은 주제의 충돌 조항은 별도 대조한다.
4. 결과는 `status`, `policy_version`, `evidence[]`(문서 ID·제목·버전·조항·본문·원본 참조)를 반환한다. `ok`, `no_evidence`, `conflict`, `unavailable`을 구분한다.
5. LLM은 `gtp-6-luna` 지정 명칭을 사용한다. 실제 API 모델 ID는 구현 전 확인한다. 답변 주장과 반환 근거를 대조하고 문서명·버전·조항을 표시한다. 근거 부족·충돌·버전 불일치 시 인사팀 확인을 안내한다. 금액·자격·지급일을 생성 모델이 임의 확정하지 않는다.

## 6. 보안 및 품질 검증

개인정보·증빙·채팅 원문은 정책 저장소와 외부 모델로 전달하지 않는다. 실행 로그에는 실행 ID, 단계, 오류 코드, 처리시간 등 최소 정보만 기록한다.

| 평가 항목 | 목표 |
|---|---|
| Recall@4 | 90% 이상 |
| 답변 주장과 인용 근거 일치율 | 95% 이상 |
| 미승인·시행일 밖 규정 노출 | 0건 |
| 개인정보 RAG 적재 | 0건 |

검색 질의별 필수 조항을 사전 정의한다. Recall@4는 필수 조항 중 최종 상위 4개에 포함된 비율의 평균이며, 인용 일치율은 근거와 일치하는 주장 수 / 전체 검토 주장 수이다. PRD TC-01~08 중 규정 검색 및 EX-11~13을 중심으로 검증하고 실제 수치와 개선 결과는 실행 결과서에 기록한다.
