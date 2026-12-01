# policyflow-n8n

n8n과 PostgreSQL(pgvector)을 Docker Compose로 띄운다. 요구사항은 [docs/PRD.md](docs/PRD.md)에 있다.

## 준비

- Docker Desktop(Docker Compose 포함)
- 비어 있는 포트 `5432`(PostgreSQL), `5678`(n8n)

## 실행

1. `.env.example`을 복사해 `.env`를 만들고 값을 채운다.

   ```powershell
   Copy-Item .env.example .env
   ```

   | 변수 | 설명 |
   | --- | --- |
   | `POSTGRES_USER` | Postgres 사용자 이름 |
   | `POSTGRES_PASSWORD` | Postgres 비밀번호 |
   | `N8N_ENCRYPTION_KEY` | n8n이 자격 증명을 암호화하는 키. 처음 올린 뒤에는 바꾸지 않는다. |
   | `TIMEZONE` | 시간대(예: `Asia/Seoul`) |
   | `N8N_WEBHOOK_URL` | 외부에서 접근하는 주소(예: ngrok 도메인) |

2. 정책 파일 폴더를 만든다. n8n 안에서는 `/files/policies`로 읽기 전용으로 보인다.

   ```powershell
   New-Item -ItemType Directory -Force policies
   ```

3. 컨테이너를 올린다.

   ```powershell
   docker compose up -d
   ```

4. `db`가 `healthy` 상태가 되면 n8n이 시작된다. 상태를 확인한 뒤 http://localhost:5678 에 접속한다.

   ```powershell
   docker compose ps
   ```

## 자주 쓰는 명령

```powershell
docker compose logs -f n8n   # n8n 로그 보기
docker compose down          # 중지(데이터는 볼륨에 남는다)
docker compose down -v       # 중지하고 데이터 볼륨까지 삭제
```

## 포트를 바꿀 때

`5432`나 `5678`을 이미 쓰고 있으면 `compose.yml`의 `ports`에서 왼쪽 숫자만 바꾼다(예: `"15678:5678"`). n8n 포트를 바꾸면 `N8N_EDITOR_BASE_URL`의 포트 번호도 같이 바꾼다.
