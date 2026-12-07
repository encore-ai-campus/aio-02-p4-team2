# PolicyFlow RAG 아키텍처 설계서

**기준 버전** · 2026-12-07 · GitHub PR #16 「유사도 향상 작업」의 `dev` 병합본 · v1.0

| 구분 | 확인값 |
| --- | --- |
| 저장소와 작성자 | `poohoot-ai/policyflow-n8n` · `WithAndWithout0094` |
| 병합 시각 | 2026-12-07 10:26:07 KST |
| 분석 기준 커밋 | `bcf0fda649e6a87333c7173beca2ad434cb87682` |
| 기준 부모 / PR head | `ea6b3a5c5191801aa2bcf74e793bd5a76193f908` / `e1a7b7902ccf3f42d23577c23ac326a8723be788` |
| 병합본 Git tree | `3c275edcb46a3e1b73f653504b9823c8c73fbf23` |

PR #16의 부모와 병합 트리를 비교해 3개 변경 파일을 확인했습니다. 이 설계서는 병합 시점의 전체 RAG 구조와 이번 PR이 바꾼 부분을 함께 설명합니다. #12·#13의 변경은 선행 이력입니다. 사내 직원의 일반 규정 안내를 검색 범위로 하며, 개별 신청·증빙·승인은 별도 업무 흐름입니다. 가온워크는 가상 법인이고 시연용 승인 규정은 실제 회사의 지급 근거로 사용할 수 없습니다. [PR #16](https://github.com/poohoot-ai/policyflow-n8n/pull/16) · [병합본](https://github.com/poohoot-ai/policyflow-n8n/tree/bcf0fda649e6a87333c7173beca2ad434cb87682) · [가온워크 시연 범위](https://github.com/poohoot-ai/policyflow-n8n/blob/bcf0fda649e6a87333c7173beca2ad434cb87682/docs/workflows/RAG_가온워크_규정_시연.md)

## 1. 구성과 요청 흐름

```mermaid
flowchart LR
  U["직원 질의"] --> W0["WF-00 수신·인증·입력 정리"]
  W0 --> W1["WF-01 개인정보 검사·업무 분기"]
  W1 --> W2["WF-02 규정 검색"]
  W2 -->|"가온워크"| E["내부 KURE 임베딩 서비스"]
  E -->|"질의 벡터"| R["PostgreSQL·pgvector 승인 조항 검색"]
  W2 -->|"팀 시연"| D["승인 조항 지정 조회"]
  R --> C["선택 조항·후보 계약"]
  D --> C
  C --> A["WF-01 근거 확인·답변 초안"]
  A --> V["인용 코드 검사·별도 모델 검증"]
  V --> F["WF-00 답변·출처 또는 확인 안내"]
  P["승인 Markdown"] --> I["WF-05 적재·청킹"]
  I --> E
  E -->|"문서 벡터"| I
  I -->|"검증 후 저장·활성화"| R
```

| 구성 | 책임 |
| --- | --- |
| WF-00 수신 | Header Auth 시연 및 호환 웹훅, Telegram 개인 대화 수신. 입력 형식과 개인정보 패턴을 검사하고 일반 경로의 세션 HMAC·사용자와 이벤트 조회를 수행합니다. 회신 상태, 본문, 출처를 표준화합니다. |
| WF-01 업무 분기·답변 | Guardrails에서 개인정보와 비밀키 패턴을 처리합니다. 규정 문의만 WF-02로 보내며, 신청·상태 확인·사람 안내를 별도 분기합니다. 규정 답변 초안과 인용을 검증합니다. |
| WF-02 규정 검색 | 가온워크는 비식별 질의를 보정하고 KURE와 pgvector로 조회합니다. 팀 시연은 규정의 기준·제출·일정 목적에 따라 지정 조항을 조회합니다. |
| WF-05 문서 적재 | 승인 Markdown과 문서 메타데이터를 검증하고 조항을 나눕니다. 문서 임베딩과 검증을 끝낸 정책만 SQL 저장 단계로 보냅니다. |
| 실행 기반 | Docker Compose의 n8n `2.43.7`, PostgreSQL 17·pgvector `0.8.6`, 내부 `embedding-kure:8090`. 기본 구성에서 KURE는 n8n이 내부 네트워크로 호출합니다. |

가온워크 호환 웹훅은 날짜·UUID·개인정보·세션 해시 패턴을 포함한 질문을 거절하며 질문은 최대 450자로 검사합니다. 업무 경로는 인증 후 서버가 받은 법인·대상 문맥을 사용합니다. 가온워크 검색 입력은 시연 조건 `SME-01 / employee / 2027-01-01`로 설정합니다. 팀 시연의 조항 조회는 `policyflow_demo / employee / 2026-12-01`을 사용합니다. [WF-00](https://github.com/poohoot-ai/policyflow-n8n/blob/bcf0fda649e6a87333c7173beca2ad434cb87682/workspaces/WF-00_복지_챗봇.json) · [WF-01](https://github.com/poohoot-ai/policyflow-n8n/blob/bcf0fda649e6a87333c7173beca2ad434cb87682/workspaces/WF-01_메인_분기.json) · [WF-02](https://github.com/poohoot-ai/policyflow-n8n/blob/bcf0fda649e6a87333c7173beca2ad434cb87682/workspaces/WF-02_규정_검색_답변.json) · [Compose](https://github.com/poohoot-ai/policyflow-n8n/blob/bcf0fda649e6a87333c7173beca2ad434cb87682/compose.yml)

## 2. 사용 모델과 선정 근거

| 모델 | 이 버전에서의 역할 | 근거 수준 |
| --- | --- | --- |
| `nlpai-lab/KURE-v1` 리비전 `713cb98d202144a8b153da9fe023a4304a7fd097` | 가온워크 문서·질의 임베딩. API와 DB는 고정 ID `kure-v1@713cb98d202144a8b153da9fe023a4304a7fd097`를 확인합니다. 단위 벡터의 원래 1,024차원 뒤에 0을 512개 붙여 1,536차원 계약을 유지합니다. | 한국어 가상 규정의 고정 대표 비교에서 일반 문의 14건 모두 정답 조항이 0.55를 통과했습니다. OpenAI 비교는 5/14였습니다. KURE도 책상 원문 문의의 정답 조항은 Top-4 밖이어서 업무 대상 확인과 승인 조항 선택을 함께 사용합니다. |
| OpenAI `gpt-6-luna` | 일반 질문 분류에 연결된 모델, 가온워크 의미 근거 선택, 답변 초안, 최종 답변의 근거·충돌 검증. 인용 유효성의 일부는 별도 코드가 판단합니다. | WF-01의 실제 설정입니다. 이 PR에 별도 모델 선정 비교는 기록되어 있지 않습니다. |
| OpenAI `text-embedding-3-large` | 기존 `policy_chunks` 저장 및 `find_policy_evidence` 계약에 남아 있는 1,536차원 임베딩 모델. 동일 입력에 대한 비교에도 사용됐습니다. | 기존 팀 벡터와 재현 경로를 보존합니다. 가온워크 WF-02·WF-05의 활성 로컬 임베딩은 KURE입니다. |

가온워크 검색에는 별도 리랭킹 모델이 없습니다. 코사인 순위와 승인 조항 지정을 합치고, WF-01에 연결된 모델은 그 후보에서 답변에 직접 관련된 근거를 선택하는 역할을 합니다. 같은 저장 차원이어도 KURE와 OpenAI 벡터는 각각의 임베딩 공간을 쓰므로 저장 테이블과 모델 식별자로 구분합니다. [KURE 서비스·대표 비교](https://github.com/poohoot-ai/policyflow-n8n/blob/bcf0fda649e6a87333c7173beca2ad434cb87682/embedding-service/README.md) · [WF-01 모델 설정](https://github.com/poohoot-ai/policyflow-n8n/blob/bcf0fda649e6a87333c7173beca2ad434cb87682/workspaces/WF-01_메인_분기.json) · [벡터 저장과 조회](https://github.com/poohoot-ai/policyflow-n8n/blob/bcf0fda649e6a87333c7173beca2ad434cb87682/db/rag.sql)

## 3. 검색과 답변 검증

1. WF-02는 사용자의 질문과 실제 임베딩에 보낼 문자열을 각각 유지합니다. 한국어 표현을 정규화하고 요청 유형에 따라 승인 조항 ID인 `requested`를 구성합니다. 개인 신청 상태나 근거가 없는 조건을 판단해야 하는 경우 보류 또는 확인 요청으로 갈 수 있습니다.
2. 내부 KURE 서비스가 반환한 지정 모델·HTTP 상태·벡터 수·인덱스·유한한 값·차원·제로 패딩을 확인합니다. 유효 벡터만 정규화해 SQL 파라미터로 전달합니다.
3. `find_gaonwork_evidence`는 활성·승인·법인·열람 대상·시행일과 모델이 일치하는 조각만 비교합니다. `1 - (embedding <=> query_vector)`로 코사인 원점수를 계산하고 문서·조항별 최고점 조각을 대표로 삼아 Top-4를 정합니다. 지정된 승인 조항은 Top-4 밖이어도 후보에 합칩니다. 지정 근거가 하나 이상이거나 의미 검색 1위가 0.55 이상이면 SQL 상태는 `ok`입니다. 그래서 **지정 근거가 있는 경로의 0.55는 모든 조항에 적용되는 필터가 아닙니다.** 반환 시 원문 조각을 순서대로 합쳐 조항을 복원합니다.
4. WF-02는 가온워크에서 `mode: gaonwork_bundle`, 검색 요청, 승인 조항 및 순위, 전달 상태를 WF-01로 넘깁니다. 팀 시연은 목적·경조 유형에 대응하는 지정 조항의 본문과 버전을 반환하며, 규정과 업무 규칙의 버전이 어긋나면 충돌로 처리합니다.
5. WF-01은 시설·공용품 등 지정 표현을 원문에서 추출합니다. 가온워크의 모호·복합 문의나 순위/지정 조항 불일치 등에는 `gpt-6-luna`가 후보에서 근거를 고릅니다. 선택 ID의 존재와 중복, 원문에 실제로 포함된 인용, 문서 ID·출처 경로·조항 형식을 코드로 확인합니다. 답변 초안은 결론·조건·다음 행동과 인용을 구조화합니다.
6. 인용 코드 검사와 별도 근거 검증 노드를 둘 다 통과해야 직원에게 답변을 보냅니다. 가온워크 회신은 검증한 최종 표시 본문과 출처 집합의 일치도 확인합니다. WF-00에서 공개 응답의 출처를 제목·버전·조항·원문 경로로 정리합니다.

코사인 점수가 높아도 질문의 조건과 답변이 승인 조항에 의해 지지되는지 확인해야 합니다. 팀 시연의 별도 SQL 경로는 자체 시연 날짜를 적용하고, 질의 임베딩 호출 없이 지정 조항을 읽습니다. [질의 전처리](https://github.com/poohoot-ai/policyflow-n8n/blob/bcf0fda649e6a87333c7173beca2ad434cb87682/n8n-code/rag/gaonwork-query.js) · [조회·정렬 SQL](https://github.com/poohoot-ai/policyflow-n8n/blob/bcf0fda649e6a87333c7173beca2ad434cb87682/db/rag.sql) · [실행 및 답변 검증 노드](https://github.com/poohoot-ai/policyflow-n8n/blob/bcf0fda649e6a87333c7173beca2ad434cb87682/workspaces/WF-01_메인_분기.json)

## 4. 승인 문서 적재와 권한

1. WF-05는 수동 실행으로 `/data/policies/*.md`를 읽습니다. 필수 문서 속성, 승인 상태, 날짜, 개인정보 형식과 조항 번호를 검사하고 부적합 파일은 사유를 기록합니다. 제목과 조항 본문에 `cl100k_base`를 쓰며 조각 목표는 350토큰, 상한은 600토큰, 겹침 상한은 60토큰입니다. 나뉜 조항에는 복원용 표시 텍스트를 전달합니다.
2. 임베딩 입력은 최대 32개와 약 255,000바이트 기준으로 배치합니다. 모델·응답 건수·조각 순서·유한 값·차원·제로 패딩이 맞는지 확인한 후 원래 조각과 벡터를 연결합니다. 문서 벡터 응답이 불완전하면 그 문서를 저장 흐름으로 넘기지 않습니다.
3. `replace_policy_document`는 문서 단위 트랜잭션 잠금을 사용합니다. 같은 버전에 원문이나 검증 대상 메타데이터가 바뀌었거나 대응 업무 규칙 버전이 빠졌으면 충돌을 반환합니다. 모델별 테이블에서 해당 버전 조각을 교체한 뒤 예정된 개수와 일치하는지 검사합니다. 시행일과 버전 순서에 따라 활성화하거나 `staged`로 보관합니다. 이전 승인 버전이 더 최신 활성 버전을 덮지 않도록 확인합니다.

| 저장 객체·역할 | 계약 |
| --- | --- |
| `policy_documents` | `(doc_id, version)`이 기본 키입니다. 승인·유효 기간·법인·대상·원본 경로를 보유하며 문서별 활성 버전은 하나입니다. |
| `policyflow_vectors.kure_chunks` / `policy_chunks` | 모델별 별도 테이블입니다. 원래 조각 본문, 메타데이터, `vector(1536)`과 문서·버전·조항·조각 번호를 저장합니다. 검색 모델과 읽을 테이블을 일치시킵니다. |
| `policy_rules` | 문서 버전을 참조하는 구조화된 지급 규칙입니다. 적재와 팀 시연 조회에서 규정 버전 정합성을 확인합니다. |
| `policyflow_search` / `policyflow_ingest` | 검색 역할은 조회 함수·테이블 읽기, 적재 역할은 저장 함수·대상 테이블 변경 권한을 사용합니다. 주요 함수의 PUBLIC 실행 권한은 회수합니다. 업무 법인·대상·시행일은 조회 SQL에서도 필터링합니다. |

승인 원문과 신청 기록은 별도 수명주기를 갖습니다. 정책 변경은 승인된 새 버전을 준비하고 반복 적재 결과와 활성 상태를 확인하는 흐름입니다. [WF-05](https://github.com/poohoot-ai/policyflow-n8n/blob/bcf0fda649e6a87333c7173beca2ad434cb87682/workspaces/WF-05_정책_적재.json) · [DB 스키마](https://github.com/poohoot-ai/policyflow-n8n/blob/bcf0fda649e6a87333c7173beca2ad434cb87682/db/schema.sql) · [트랜잭션과 권한](https://github.com/poohoot-ai/policyflow-n8n/blob/bcf0fda649e6a87333c7173beca2ad434cb87682/db/rag.sql)

## 5. PR #16에서 바뀐 부분

| 수정 대상 | PR #16 내용 |
| --- | --- |
| WF-02 검색 입력과 `gaonwork-query.js` | 야간 식사비 질문의 접수 기한·증빙·다른 비용과 중복 청구 표현을 좁은 문형에서 복구합니다. 회사가 지급·대여한 업무용 키보드·마우스·트랙패드의 반납 표현은 조건을 충족할 때 임베딩에서 ‘업무용 입력장치’로 정규화합니다. 직원이 묻는 대상을 보존하고 제외·복합 등 다른 요청의 경계는 따로 처리합니다. |
| WF-02 규정 종류·복지포인트 | 규정 종류·질문 가능 범위를 물으면 가온워크 운영 담당 제1조에서 확인할 수 있는 대표 문의 범위를 지정합니다. 승인된 표 전체를 전체 규정 목록으로 해석하지 않습니다. 명시적으로 복지포인트 배정 기준과 사용 기한을 함께 묻는 허용 문형은 임베딩 질의에 두 개념을 함께 명시합니다. |
| WF-05 문서 임베딩 배치 준비 | `gaonwork_admin`, `gaonwork_family_events`, `gaonwork_service_awards`의 `v1.0-sim` 제1조 첫 조각에 한해 지정 Markdown 표의 셀을 탭으로 구분하고 구분선을 제거합니다. 문서 ID·승인·법인·대상·시행 기간·출처·원본 조각이 고정 조건과 다르면 오류를 냅니다. 이 변환은 임베딩 입력에 적용하며 저장·인용에는 원래 승인 텍스트를 사용합니다. |

PR이 바꾼 파일은 질의 JavaScript와 WF-02·WF-05 워크플로 JSON입니다. 합쳐진 트리에서 WF-00·WF-01, SQL, 모델 서비스 설정, 승인 Markdown은 PR 전 부모와 같습니다. #13이 제거한 문장 수·항목당 180자 제한은 #16이 다시 넣지 않았으며, WF-01 공통 회신의 1,600자 유효성 검사는 남아 있습니다. [PR 변경 파일](https://github.com/poohoot-ai/policyflow-n8n/pull/16/files) · [선행 PR #13](https://github.com/poohoot-ai/policyflow-n8n/pull/13)

### 지난 금요일 실제 동기화본과 비교

2026-12-04 금요일 `policyflow-welfare-rag-latest`의 HEAD 기록에서 두 번의 `merge origin/dev: Fast-forward`를 확인했습니다. 16:27:49 KST에는 `26f3f367572657063318b5269e05e1f10167aef3`, 마지막 반영인 **16:57:10 KST**에는 `aaec47d97e00d0872ea08b212c6eb742c517933e`였습니다. 마지막 반영 직전, 16:57:09에 원격 추적 브랜치가 갱신되었습니다. 이후의 로컬 커밋과 GitHub 병합은 별도입니다. 이 문서는 마지막으로 확인된 금요일 작업 브랜치 반영본 `aaec47d`를 비교 기준으로 사용합니다. 두 금요일 반영 사이에는 #11로 WF-00이 바뀌어, 등록된 시연 직원의 일반 복지 문의를 가온워크 경로로 전달하게 됐습니다. [금요일 두 반영본 비교](https://github.com/poohoot-ai/policyflow-n8n/compare/26f3f367572657063318b5269e05e1f10167aef3...aaec47d97e00d0872ea08b212c6eb742c517933e) · [금요일 기준에서 #16 병합본까지](https://github.com/poohoot-ai/policyflow-n8n/compare/aaec47d97e00d0872ea08b212c6eb742c517933e...bcf0fda649e6a87333c7173beca2ad434cb87682)

| 금요일 기준 이후 병합 | RAG와 운영에 생긴 차이 |
| --- | --- |
| #12 · 12월 4일 `8074a2d` | 이미 배정된 복지포인트의 사용 기한에서 제2조를 우선하도록 수정했습니다. WF-01에 근거 기반 자연어 답변의 문장 수·길이 제한을 도입했습니다. |
| #13 · 12월 4일 `2bfc48f` | 문장 수·항목당 180자 제한과 이에 따른 보류를 제거했습니다. 자연어 초안·인용·근거 검증 흐름은 이어집니다. |
| #14 · 12월 4일 `f30d354` | 로컬 설정·메일 승인과 신청·증빙 업무 관련 변경이 합쳐졌습니다. WF-02에서 확인한 변경 노드는 위치가 조정됐습니다. |
| #15 · 12월 7일 `ea6b3a5` | 회의록을 추가했습니다. 이 커밋이 #16 병합의 첫 번째 부모입니다. |
| #16 · 12월 7일 `bcf0fda` | 야간 식사비·입력장치 반납·규정 종류·복지포인트 복합 검색과 승인 표 3개의 임베딩 입력을 수정했습니다. |

금요일 마지막 반영본부터 오늘 #16까지 전체 Git diff는 18개 파일입니다. 그중 규정 검색·답변·적재의 직접 변경은 WF-01·02·05와 질의 JavaScript에 있습니다. 두 버전의 WF-00, 검색·적재 SQL인 `db/rag.sql`, 임베딩 서비스, 승인 정책 원문은 동일합니다. 18개 파일에는 #14의 업무/설정 변경과 #15 회의록이 포함되며, **오늘 PR 자체의 변경은 3파일**입니다. 금요일 실제 동기화본과 오늘 병합본을 같은 데이터로 다시 실행한 정면 비교 수치는 이 설계서의 확인 범위에 없습니다. [#12](https://github.com/poohoot-ai/policyflow-n8n/pull/12) · [#13](https://github.com/poohoot-ai/policyflow-n8n/pull/13) · [#14](https://github.com/poohoot-ai/policyflow-n8n/pull/14) · [#15](https://github.com/poohoot-ai/policyflow-n8n/pull/15) · [#16](https://github.com/poohoot-ai/policyflow-n8n/pull/16)

## 6. 실패 처리와 운영 확인

| 상황 | 처리 |
| --- | --- |
| 비정상 형식·민감 데이터 | 형식 오류 응답 또는 업무 경로에서 마스킹/차단합니다. 익숙한 키워드가 있어도 사용자·환경 범위를 우회하지 않습니다. |
| 근거 없음·질문 불명확 | `no_evidence` 또는 `clarify` 안내로 종료합니다. 승인 규정으로 확인되는 범위를 넘어 개별 지급·승인·재고·처리 상태를 확정하지 않습니다. |
| 버전 또는 근거 충돌 | 팀 시연 DB에서 버전 충돌을 반환하거나 최종 근거 검사에서 충돌을 판단하면 인사팀 확인을 안내합니다. |
| 임베딩·DB·모델 장애 | 임베딩 HTTP/형식 실패, DB 조회 실패, 근거 선택 모델의 응답 오류를 각 단계에서 구분합니다. 채널 정규화 과정에서 내부 오류를 이용자용 안내로 매핑하며 성공 출처를 비웁니다. WF-02 질의 임베딩은 15초, WF-05 문서 임베딩은 요청당 60초 설정입니다. 이 값은 서비스 전체 응답 시간 보장이 아닙니다. |
| 인용 불일치·검증 실패 | 잘못된 ID·인용이나 근거가 확인되지 않은 답변은 보류합니다. `ok` 응답에는 검증된 본문과 출처가 필요합니다. |
| 적재 실패 | 임베딩 실패는 해당 문서를 저장으로 보내지 않습니다. 고정 표 검증이 깨지면 배치 준비 단계가 실패합니다. 동일 버전의 원문 변경이나 지급 규칙 충돌은 저장에서 보호합니다. |

재현할 때는 병합 SHA를 체크아웃한 별도 환경에서 n8n·DB·KURE 준비 상태를 확인한 뒤, 승인 데이터만 넣은 시연 DB에서 WF-05와 WF-02를 검증합니다. 실제 질의 검증 전에는 모의 개인 데이터, 읽기 전용 검색 역할, 고정 시연 날짜를 사용합니다. 확인 순서는 대상별 문서 수 → 조각 수와 모델 태그 → 승인 범위 양성·음성 → 인용 실패 보류 → 응답 시간입니다. 비공개 환경 설정과 키는 로컬에서만 관리합니다. [Compose와 실행 안내](https://github.com/poohoot-ai/policyflow-n8n/blob/bcf0fda649e6a87333c7173beca2ad434cb87682/README.md) · [외부 노출 설정](https://github.com/poohoot-ai/policyflow-n8n/blob/bcf0fda649e6a87333c7173beca2ad434cb87682/ngrok/traffic-policy.yml)

## 7. 측정 근거와 해석 범위

- 병합본에 보존된 모델 비교는 가온워크 46개 조항·47개 조각과 17개 대표 질문의 원점수 실험입니다. 일반 질문 14건의 KURE와 OpenAI raw Top-4는 각 14/14, raw Top-1은 각각 13/14와 11/14입니다. 0.55 통과는 14/14와 5/14입니다. 답변 검증이나 실시간 전체 지연의 결과로 사용할 수 없습니다. [대표 임베딩 결과](https://github.com/poohoot-ai/policyflow-n8n/blob/bcf0fda649e6a87333c7173beca2ad434cb87682/data/rag_gaonwork/representative_embedding_comparison.json)
- 병합 트리와 같은 PR head로 보존된 로컬 확인에서 복합 검색의 기준 근거 회수는 18/20 → 19/20이었으며 WF-01 답변 준비는 13/20 그대로였습니다. 이 값은 전체 직원 문의의 개선율이나 전체 모델 지표가 아닙니다. 근거는 당시 복합 검색의 로컬 격리 평가와 동일 트리의 통합 검수 기록입니다.
- 이 문서 작성에서 실행한 검증은 GitHub PR 메타데이터 확인, 해당 커밋 취득, 부모 대비 차이와 코드·설정 읽기입니다. 이번에 새 팀 적재, 실서비스 외부 요청, 제공자 호출이나 실직원 답변 검증을 실행하지 않았습니다. 작성 근거의 팀 전체 정확도·이용자 체감 지연·운영 SLA는 미확정입니다.

## 증거 재확인

병합 SHA와 비교 대상을 고정하려면 해당 저장소의 읽기 전용 복제본에서 아래를 확인합니다.

```powershell
gh pr view 16 -R poohoot-ai/policyflow-n8n --json author,headRefOid,baseRefName,mergeCommit,mergedAt,files
git show -s --format='%H%n%T%n%P' bcf0fda649e6a87333c7173beca2ad434cb87682
git diff --name-status ea6b3a5c5191801aa2bcf74e793bd5a76193f908 bcf0fda649e6a87333c7173beca2ad434cb87682
git diff --stat aaec47d97e00d0872ea08b212c6eb742c517933e bcf0fda649e6a87333c7173beca2ad434cb87682
```

금요일의 로컬 반영 시각은 개발 당시 사용한 `policyflow-welfare-rag-latest`에서 `git reflog show HEAD --date=iso-strict`로 확인할 수 있습니다.
