# Telegram 웹훅 재등록

Telegram 봇이 응답하지 않고 WF-00의 Executions에도 새 실행이 나타나지 않으면 공개 주소와 웹훅 등록을 확인합니다. 기본 구성은 [README의 Telegram 시연](../../README.md#telegram-시연)을 따릅니다.

1. Docker Desktop에서 `n8n`과 `ngrok` 서비스가 실행 중인지 확인합니다. `.env`의 `NGROK_AUTHTOKEN`과 `N8N_WEBHOOK_URL`은 각자 사용하는 ngrok 설정으로 채웁니다. `N8N_WEBHOOK_URL`은 공개 HTTPS 주소여야 합니다. 값을 수정했다면 README의 tunnel 프로필로 서비스를 다시 올려 적용합니다.
2. n8n에서 **WF-00 입력·회신**을 열고 `Telegram Trigger`와 `Telegram 회신`에 같은 봇의 자격 증명이 연결되어 있는지 확인합니다. 게시 전에 편집 중인 변경 사항을 확인합니다.
3. WF-00이 게시 중이면 게시를 해제한 후 다시 게시합니다. 이 과정에서 n8n이 현재 공개 주소와 트리거 인증을 Telegram에 등록합니다. 대기 중인 메시지는 삭제될 수 있으므로 필요한 메시지는 다시 보냅니다.
4. Telegram 봇의 개인 대화에 합성 질문을 보내고 답변과 WF-00의 새 실행 기록을 확인합니다. 등록된 시연 사용자만 이용할 수 있다는 응답이 나오면 README의 사용자 등록을 확인합니다.

Telegram 봇 하나에는 웹훅 하나만 등록됩니다. 다른 팀원이 같은 봇으로 n8n을 게시하거나 테스트 트리거를 실행하면 연결 대상이 바뀔 수 있습니다. 동시에 시험할 때는 별도 봇을 사용합니다.

공개 주소가 바뀌면 `.env`에 반영하고 n8n을 다시 올린 뒤 WF-00을 다시 게시합니다. `localhost`는 Telegram에서 접근할 수 없습니다. Telegram Trigger 노드를 새로 만들면 `ngrok/traffic-policy.yml`의 허용 경로도 새 웹훅 경로와 일치시켜야 합니다. 봇 토큰과 ngrok 인증 값은 로컬 자격 증명과 `.env`에만 보관합니다.
