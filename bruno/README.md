# PolicyFlow Bruno 로컬 연결

프로젝트의 **루트 `.env`**에서 `POLICYFLOW_N8N_PORT`와 `POLICYFLOW_MOCK_PORT`를 확인합니다. Docker와 Bruno가 이 두 포트를 공유합니다. Bruno의 `Local` 환경에서 포트 번호를 따로 입력할 필요는 없습니다.

## 데스크톱 앱

1. PolicyFlow 폴더에서 `./scripts/Start-PolicyFlowBruno.ps1`을 PowerShell로 실행합니다. Bruno가 이미 열려 있다면 앱을 종료한 뒤 이 스크립트로 다시 엽니다. `.env`의 포트를 바꾼 후에도 이 절차로 앱을 다시 엽니다.
2. Bruno에서 이 프로젝트의 `bruno` 폴더를 컬렉션으로 열고, 우측 상단 환경에서 **Local**을 선택합니다.
3. `health` 아래의 두 요청으로 n8n과 모의 API가 응답하는지 확인합니다. 이 요청은 웹훅 호출이나 상태 변경 없이 GET으로 연결만 확인합니다.

질문 요청은 Bruno 비밀 변수 `webhookKey`를 사용합니다. 키를 설정한 방법과 입력 위치는 [n8n 연결](../docs/SETUP.md#23-n8n-연결)를 참고합니다. Local 환경은 이 PC의 루프백 주소용이고, Telegram 공개 웹훅 주소는 별도 설정입니다.

## 명령줄 연결 확인

프로젝트 루트의 PowerShell에서 다음을 실행합니다.

```powershell
./scripts/Start-PolicyFlowBruno.ps1 -Mode Cli -Request 'health/n8n.bru','health/mock.bru'
```

설치된 `bru` 명령을 사용합니다. 명령이 설치돼 있지 않으면 로컬 npm 캐시의 Bruno CLI 4.3.0을 사용합니다. 둘 다 없으면 [Bruno CLI 설치 안내](https://docs.usebruno.com/bru-cli/overview)를 참고합니다.

스크립트는 루트 파일에서 숫자 포트 두 개만 읽어 Bruno 프로세스에 전달합니다. 별도 `.env` 파일이나 비밀 값 복사본을 만들지 않습니다. [Bruno 환경 변수 문서](https://docs.usebruno.com/secrets-management/dotenv-file)

Compose와 마찬가지로 현재 PowerShell에서 같은 포트를 명시적으로 설정했다면 그 값이 우선합니다. 설정값이 비어 있거나 없으면 팀 기본값 n8n 15678, 모의 API 18000을 사용합니다.

Bruno의 컬렉션·워크스페이스 `.env`에 같은 포트 키가 있으면 앱의 우선순위에 따라 그 값이 앞설 수 있습니다. 포트 키는 이 프로젝트의 루트 `.env` 한 곳에서 관리합니다. [Bruno 4.3.0 데스크톱 환경 변수 처리](https://github.com/usebruno/bruno/blob/v4.3.0/packages/bruno-electron/src/store/process-env.js)
