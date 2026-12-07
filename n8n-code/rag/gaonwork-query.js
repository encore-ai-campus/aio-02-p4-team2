// Source-linked topic and action vocabulary. IDs select clauses; no benefit facts are stored here.
const topics = [
  { id: 'application', subject: /복지.{0,10}(?:접수|신청|보완|정산|취소)|임시\s*저장|이중\s*청구|중복\s*청구|수습|기간제|계약직|협력\s*업체|피플운영과 재무|신청.{0,12}(?:접수|상태|어디서확인)|접수.{0,8}확인/u, defaultClause: 2, actions: [
    [5, /중복|같이 올|같이 신청|이중|취소|환불|환급/u],
    [3, /기한|보완|마감|며칠/u],
    [4, /승인.{0,12}(?:입금|정산)|정산\s*회차|지급\s*회차/u],
    [1, /수습|기간제|계약직|협력\s*업체|재직|기준일/u],
    [2, /임시\s*저장|접수(?:됐|된|여부|상태|확인)|신청.{0,12}상태확인|포털\s*장애|신청번호/u]
  ] },
  { id: 'family_events', subject: /칠순|고희|일흔|첫\s*돌|돌잔치|(?:아이|자녀|아기|애).{0,8}첫\s*생일|경조(?:금|사|비)|축의금|출산|출생|결혼|장례|사망|가족상|첫생일|첫번째생일|아기돌|아버지.{0,4}칠순|출산축하/u, defaultClause: 1, actions: [
    [2, /칠순|고희|일흔|첫\s*돌|돌잔치|첫생일|첫번째생일|아기돌/u],
    [3, /사내\s*부부|부부.{0,12}둘\s*다|(?:결혼|출산|출생|사망|가족상).{0,40}(?:언제|마감|까지|기한)|신청\s*(?:마감|기간)|부부|둘다.{0,8}(?:다니|직원)|각자신청/u],
    [4, /가족관계|접수처|업로드|보완|제출\s*방법|증빙\s*서류/u],
    [5, /입금|지급\s*일|심사|진행\s*상태|승인.{0,12}(?:후|지급)/u],
    [1, /결혼|출생|출산|장례|사망|가족상|정액|경조금\s*종류/u]
  ] },
  { id: 'childcare', subject: /아이\s*(?:를\s*)?봐|돌봄|휴원|휴교|어린이집|학교.{0,10}(?:갑자기|쉬었|쉬어서)|시차\s*(?:출근|출퇴근)|아이가\s*아파.{0,20}출근|(?:아이|애가|자녀).{0,14}(?:아파|아픈|아프|돌보)|등원|등교/u, defaultClause: 1, actions: [
    [3, /시차|집\s*근무|재택|근무\s*조정|교대|출근.{0,12}(?:시간|늦)|출근시간|늦(?:게|추)|근무시간|유연근무/u],
    [2, /증빙|자료|서류|영수증|의료\s*기록|기한|며칠/u],
    [1, /한도|금액|부부|지원액|둘\s*다|이용일|일수/u]
  ] },
  { id: 'health', subject: /검진|건검|상담|마음\s*건강|계약\s*병원|비제휴\s*병원|정신건강|심리지원/u, defaultClause: 1, actions: [
    [4, /상담|마음\s*건강/u],
    [3, /대체|비제휴|병원.{0,8}(?:없|막)|예약이\s*막/u],
    [2, /결과\s*지|결과|예약\s*(?:변경|취소)|의료기관.{0,8}공식/u],
    [1, /기본\s*제휴|배우자|가족\s*검진|연간|횟수/u]
  ] },
  { id: 'learning', subject: /자기\s*[계개]발|(?:직무|업무)\s*(?:온라인\s*)?(?:강의|교육|자격)|교육비|수강료|응시료|자격시험|회사\s*지정\s*교육|취미\s*(?:강의|과정)|교육비|강의|강좌|교육과정/u, defaultClause: 1, actions: [
    [4, /지정\s*교육|부서\s*(?:교육|예산)|외부.{0,8}(?:기관|지원)|제휴\s*할인/u],
    [3, /환불|실부담|본인\s*부담액|교재|미응시|취미|취소|돌려받|반환/u],
    [2, /사전|먼저\s*접수|일단\s*넣|나오는디|기한|며칠|관리자|수강\s*완료|응시\s*증명|점수|영수증/u],
    [1, /연\s*한도|연간|계약직|수습|지원\s*대상|직무\s*자격/u]
  ] },
  { id: 'service_awards', subject: /근속|장기\s*재직|근무기간.{0,12}(?:합산|인정)|\d+년.{0,12}(?:포상|채우면)/u, defaultClause: 1, actions: [
    [3, /못\s*받|미수신|재발급|분실|안\s*왔|오지않|도착하지|미도착/u],
    [2, /재입사|휴직|복직|합산|산정|전환|근무기간/u],
    [1, /\d+\s*년|포상\s*금액|얼마|액수/u]
  ] },
  { id: 'work_support', subject: /식대|식사비|밥값|저녁\s*값|야간.{0,12}저녁|야근.{0,8}(?:밥|택시|정산)|안전\s*귀가|택시|모니터|업무\s*(?:장비|기기|용\s*화면)|탕비실|간식|공용\s*음료|귀가비|커피|원두|대여장비|업무기기|차비|먹거리/u, defaultClause: 0, actions: [
    [5, /탕비실|간식|음료|커피|원두|먹거리/u],
    [4, /모니터|업무\s*(?:장비|기기|용\s*화면)|입력\s*장치/u],
    [3, /정산.{0,18}(?:며칠|기한|자료)|영수증.*(?:정산|며칠|승인|언제)|승인\s*기록/u],
    [2, /택시|귀가|합승|교통비/u],
    [1, /식대|밥값|식사비|저녁|야근\s*밥/u]
  ] },
  { id: 'celebrations', subject: /명절|설날|추석|설\s*(?:선물|상품권|지원)|생일|창립\s*(?:일|기념)|창립기념/u, defaultClause: 0, actions: [
    [3, /못\s*받|미수신|수신\s*실패|재발급|안\s*왔|번호|문자.{0,6}(?:안|못)|미도착/u],
    [2, /생일|창립\s*(?:일|기념)/u],
    [1, /명절|설날|추석|설\s*(?:선물|지원|상품권)/u]
  ] },
  { id: 'partners', subject: /동호회|동아리|사내\s*모임|헬스|운동시설|제휴\s*(?:할인|체육|시설|헬스)|할인.{0,8}차액|사내동아리/u, defaultClause: 0, actions: [
    [3, /증빙|영수증|주류|장비\s*구매|개인\s*장비|활동\s*일|정산|행사.{0,15}(?:끝|마치)|활동비.{0,10}누구/u],
    [2, /동호회|동아리|사내\s*모임/u],
    [1, /제휴|할인|헬스|운동시설/u]
  ] },
  { id: 'points', subject: /복포|복지\s*포인[트뜨]|복지몰|포인트\s*(?:배정|양도|잔액|결제)|포인트.{0,12}(?:월별|월\s*단가|시작\s*월)|입사.{0,22}포인트|복포|포인투/u, defaultClause: 2, actions: [
    [3, /취소|반환|퇴사|퇴직/u],
    [1, /입사|배정|연초|적립|월별/u],
    [2, /잔액|조회|남았|현금|양도|사용\s*기한|구매\s*내역|내년|이월|소멸|연말|12월/u]
  ] },
  { id: 'privacy', subject: /개인\s*정보|주민\s*번호|생년월일|증빙.{0,25}(?:보관|저장|채팅|삭제)|가족.{0,8}(?:자료|서류)|복지\s*문서\s*링크|원문\s*링크|규정.{0,4}(?:개정|정정|버전|바뀔)|(?:증빙|서류|파일).{0,28}(?:삭제|지워|파기|폐기|보관|보존)/u, defaultClause: 0, actions: [
    [4, /복원|개정|정정|버전|규정 바/u],
    [3, /링크|검색\s*(?:저장|서비스)|회사\s*계정|생년월일/u],
    [2, /보관|보존|파기|삭제|삭제|지워|폐기/u],
    [1, /주민\s*번호|개인\s*정보|채팅|챗\s*창|가릴|가족.{0,8}서류/u]
  ] },
  { id: 'admin', subject: /피플운영|담당\s*부서|문의처|어느\s*부서|예외\s*(?:승인|심사|불인정)|이의\s*신청|재검토|복직|제휴\s*중단/u, defaultClause: 1, actions: [
    [4, /제휴\s*중단|예산\s*변경|운영\s*변경/u],
    [3, /휴직|복직|조직\s*이동|거점\s*이동|계약\s*전환/u],
    [2, /이의|재검토|예외\s*(?:승인|심사)|재심|예외.{0,8}거절/u],
    [1, /문의처|담당\s*부서|어느\s*부서|입금\s*오류|피플운영.{0,14}재무/u]
  ] }
];

const input = $input.first().json;
const finish = (status, code, message) => [{json: {status, data: {code}, evidence: [], message}}];
const clarify = message => finish('clarify', 'clarification_needed', message);
const absent = () => finish('no_evidence', 'no_evidence', '이 질문을 직접 뒷받침하는 가온워크 복지 규정을 찾지 못했어요.');
if (input.as_of !== '2027-01-01' || input.legal_entity !== 'SME-01' || input.audience !== 'employee') {
  return finish('unavailable', 'invalid_search_scope', '검색 권한을 확인해 주세요.');
}
const query = typeof input.query === 'string' ? input.query.trim() : '';
const personal = /[A-Z0-9._%+-]+@[A-Z0-9.-]+\.[A-Z]{2,}|\b\d{6}[- ]?[1-8]\d{6}\b|(?:\+82[- ]?)?0?1[016789][- ]?\d{3,4}[- ]?\d{4}\b|\b\d{4}[-./]\d{1,2}[-./]\d{1,2}\b/i;
const normalized = query.normalize('NFKC');
if (!query || Array.from(query).length > 450 || personal.test(query) || personal.test(normalized)) {
  return finish('unavailable', 'invalid_question', '개인정보를 제외한 450자 이내의 질문을 입력해 주세요.');
}
let key = normalized.toLowerCase().replace(/\s+/gu, '')
  .replace(/복쥐|뽁지/g, '복지').replace(/훤불/g, '환불').replace(/영슈증/g, '영수증')
  .replace(/모니타|모니텨/g,'모니터').replace(/켬피|커퓌/g,'커피').replace(/택씨/g,'택시')
  .replace(/복포/g,'복지포인트').replace(/건검/g,'건강검진').replace(/자계비/g,'자기계발비')
  .replace(/안왔|오지않|못받|전달되지않/g,'미수신').replace(/되돌려받/g,'환불');
const exclusion = key.match(/(?:말고|빼고|제외하고)(.+)/u);
const focused = normalized.split(/(?:말고|빼고|제외하고)/u).at(-1).trim();
if (exclusion) key = exclusion[1];
const clarifyTopic = () => clarify('어떤 복지 항목의 대상, 금액 또는 신청 방법을 확인하시려는지 알려주세요.');
if (/^(?:그건|그거|그걸|이거|그경우|저번에말한).{0,20}$/u.test(key) && !topics.some(t=>t.subject.test(key))) return clarifyTopic();
if (/대출|비자|월세|전세|반려동물|강아지|고양이|항공권|주식|코인|자동차보험|주유비|요금제|혼수|베이비시터시급|펫보험|보증기간|수리단가|위약금/u.test(key)) return absent();
if (/(?:내|제|저의)(?:신청|신청건).{0,12}(?:승인됐|입금됐|결과가|처리됐)/u.test(key)) return absent();

const refs = [];
let presentation = 'article';
let fallbackTopic = false;
const add = (id, n) => { const ref = 'gaonwork_' + id + ':제' + n + '조'; if (!refs.includes(ref)) refs.push(ref); };
const office = /사무실|탕비실|회사(?:에서쓰는|비치|공용|의|물품|책상|에있는)|공용|업무거점|사내|휴게실/u;
const privateUse = /개인|가정|집에서|우리집|제가마신|내가마신|내돈|사비|카페에서/u;
const liveState = /(?:재고|남은수량|몇개남|몇잔남|보충|수리|처리|접수).{0,5}(?:됐|완료|끝났|끝남|언제됨)|(?:지금|오늘).{0,18}(?:있어|있나|있나요)|언제(?:고쳐|채워|보충|수리)|견적|공임/u;
const equipment = /책상|사무용의자|사무실의자|회의실의자|가구/u.test(key);
const supplies = /커피|원두|간식|음료|과자|티백|생수/u.test(key);
const closed = /(?:되나|될까|돼요|해도돼|나요|까[요?？]|있을까|가능한|가능해|받을수|해주나|맞아|맞는지)(?:[요죠?？.!]*$|.{0,4}$)/u.test(key);
const compound = /그리고|또한|동시에|각각|별도로|이랑|하고.{1,16}(?:도|는)|[?？].+[?？]/u.test(key);
// Treat two explicitly coordinated point-policy fields as two requests.
const hasPairedPointFields = requested => {
  if (compound || exclusion || requested.length !== 1 || !/^gaonwork_points:제[12]조$/u.test(requested[0])) return false;
  if (!/복지포인트/u.test(key) || /아니라|아니고|아닌|아닙|않|됐|그만|이미|취소|퇴직|환불|반환|실제|계정|잔액|내역|받았/u.test(key)) return false;
  const allocation = /배정(?:금액|액|기준|방식)/u.exec(key);
  const useBy = /(?:사용|이용|쓰는)(?:기한|마감일?)/u.exec(key);
  if (!allocation || !useBy) return false;
  const [first, second] = allocation.index < useBy.index ? [allocation, useBy] : [useBy, allocation];
  const before = key.slice(0, first.index);
  const between = key.slice(first.index + first[0].length, second.index);
  const after = key.slice(second.index + second[0].length);
  return /^(?:혹시|올해|연초|기본|복지포인트(?:의|는|를)?|중도입사(?:자|의|때|시)?|신규입사(?:자|의)?|월별|첫){1,8}$/u.test(before) &&
    /^(?:(?:이랑|랑|과|와|및|·|,)|(?:은|이|는|부터)?(?:얼마|무엇|뭐|언제(?:까지)?)?(?:이고|고|이며|인지|예요|인가요|,)[?,]?(?:그리고|또)?)(?:그해|올해|연초|기본|중도입사(?:자|때|시|의)?|신규입사|월별){0,4}$/u.test(between) &&
    /^(?:은|이|는|도|을|를)?(?:함께|같이|각각|둘다)?(?:(?:얼마|무엇|뭐|언제(?:까지)?)(?:인지|인가요|예요|이죠|죠)?|(?:알려|안내해|정리해)(?:줘|주세요)|알고싶어요|궁금합니다)[?？.!。]*$/u.test(after);
};
const semanticRequest = requested => [{json:{status:'semantic',query,search_query:exclusion ? focused : hasPairedPointFields(requested) ? `${normalized}\n복지포인트 배정 기준과 사용 기한` : normalized,as_of:input.as_of,legal_entity:input.legal_entity,
  audience:input.audience,requested,compound,closed,fallbackTopic,presentation}}];
// The approved contact table describes representative inquiry areas.
const catalogWording = key.replace(/[?？.!]$/u, '')
  .replace(/(?:어떻게(?:돼요?|되나요)|뭐(?:야|예요)|(?:알려|보여)(?:줘요?|주세요))$/u, '');
const ruleList = /^(?:(?:가온워크|우리회사|사내)의?)?(?:복지)?(?:규정|제도)의?(?:종류|목록)[가이은는을를]?$/u;
const askableTopics = /^(?:이?챗봇에서|여기서)?(?:내가|제가|직원이)?(?:물어볼|질문할|문의할)수있는(?:복지)?(?:규정|제도|주제)의?(?:종류|목록)?[가이은는을를]?$/u;
if (!exclusion && (ruleList.test(catalogWording) || askableTopics.test(catalogWording))) {
  const guidance = semanticRequest(['gaonwork_admin:제1조']);
  guidance[0].json.search_query = '가온워크 운영 담당과 예외 문의 및 업무 담당 구분';
  return guidance;
}
// Recover only a complete question whose subject is the meal charge itself.
const mealQuestion = !equipment && supplies && !exclusion
  ? key.match(/^(?:승인된|승인받은|회사가승인한|평일|월말을넘기는|월말){0,3}야간식사비(?:의|는|를|은)?(?<action>[^.!?。！？]+)[.!?。！？]?$/u)
  : null;
const mealAction = mealQuestion?.groups?.action ?? '';
const asksFilingDate = /^(?:(?:결제)?영수증|서류|증빙)?(?:접수|제출|정산)(?:기한|마감)(?:은|이|을|만)?(?:언제(?:인가요|예요|죠)|며칠(?:인가요|이에요)|알려주세요|안내해주세요|궁금합니다|알고싶어요)$|^(?:언제(?:까지)?|며칠(?:안에|이내에)?)(?:접수|제출)(?:하나요|하죠|해야하나요|하면되나요|해요)$/u.test(mealAction);
const asksFilingDocuments = /^(?:(?:정산|신청|접수)(?:시|할때|하려면|에서|에는)?(?:의)?)?(?:결제(?:일기준(?:으로)?|후))?(?:언제(?:까지)?|며칠(?:안에|이내(?:에)?))?(?:어떤|무슨)?(?:승인기록(?:과|및|이나))?(?:자료|서류|(?:결제)?영수증|증빙(?:서류|자료)?)(?:을|를|은|는|이)?(?:언제(?:까지)?|며칠(?:안에|이내(?:에)?)|어디(?:에|로)|어떻게)?(?:제출해야|제출|내야|내)(?:하나요|하죠|나요|하면되나요|되나요|돼요|죠|하는지알려주세요)$/u.test(mealAction);
const asksDuplicateMeal = /^(?:출장비|프로젝트비용|단체행사식사(?:비)?)(?:와|과|이랑|랑)(?:같은(?:금액|비용)(?:으로|을)?)?(?:중복|이중)(?:청구|신청|정산)(?:할수있나요|할수있을까요|해도되나요|해도돼요|가능한가요)$/u.test(mealAction);
const recoverMeal = Boolean(mealQuestion && (asksFilingDate || asksFilingDocuments || asksDuplicateMeal));
if (recoverMeal) return semanticRequest([]);
if (equipment || supplies) {
  if (liveState.test(key) || privateUse.test(key) ||
      /수리비|보증|보상|부품값|실비|커피값|구매비|내가산|개인결제|얼마|무상|유상/u.test(key)) return absent();
  if (!office.test(key)) return clarify(equipment ? '회사에서 쓰는 비품인가요, 개인 소유의 가구인가요?' : '사무실 공용 간식·음료 보충 문의인가요, 개인 구매 비용 문의인가요?');
  if (equipment) { add('admin',1); presentation = 'facilities'; }
  if (supplies) {
    add('work_support',5);
    presentation = /떨어|부족|채워|채우|소진|보충|비었|바닥|리필|다썼/u.test(key) ? 'supplies' : 'article';
  }
  if (refs.length > 1 || compound) return clarify('시설 문의와 다른 복지 요청을 각각 알려주시면 해당 근거를 확인할게요.');
} else {
  if (!compound && /(모니터|장비대여|업무기기).{0,20}(공짜|무료|대여료|수수료|돈내|보증금)/u.test(key)) return absent();
  let matched = topics.filter(t => t.subject.test(key));
  // First birthdays refer to a child benefit; adult birthday gifts are a different policy.
  if (/첫(?:번째)?생일|첫돌/u.test(key)) matched = matched.filter(t=>t.id !== 'celebrations');
  // Application and policy contacts are generic; a specific benefit owns its own procedure.
  if (matched.some(t=>!['admin','application'].includes(t.id)) && !compound) {
    matched = matched.filter(t=>!['admin','application'].includes(t.id));
  } else if (matched.some(t=>t.id === 'admin') && /재검토|이의|예외/u.test(key)) {
    matched = matched.filter(t=>t.id !== 'application');
  }
  if (!compound && matched.length > 1 && /(?:근속|포상)/u.test(key)) matched = matched.filter(t=>t.id === 'service_awards');
  const uncertain = matched.length > 1 && !compound;
  for (const topic of matched) {
    let actions = topic.actions.filter(([,rx])=>rx.test(key)).map(([n])=>n);
    if (topic.id === 'family_events' && /부부|각자신청/u.test(key)) actions = [3];
    if (topic.id === 'points' && /이월|내년|연말|12월/u.test(key)) actions = [2];
    if (topic.id === 'points' && !compound && actions[0] === 1 && !/퇴직|퇴사|반환|취소/u.test(key) &&
        /(?:배정|적립)(?:된|받은|받았)|연초에받은/u.test(key) &&
        /언제까지.{0,12}(?:(?:사용|이용)(?:할수|가능|해도)|쓸수|써도)|(?:사용|이용)(?:할수있는)?(?:기간|기한)|쓸수있는(?:기간|기한)/u.test(key) &&
        !/얼마|몇(?:점|포인트)|월단가|배정(?:일|시점|기준|액|량)|적립(?:일|시점|기준|액|량)|언제(?:배정|적립)|어느달부터/u.test(key)) actions = [2];
    if (topic.id === 'family_events' && !/부부|각자신청/u.test(key) && /첫(?:번째)?생일|첫돌|칠순|고희|일흔/u.test(key) && !/증빙|서류|입금|진행상태/u.test(key)) actions = [2];
    if (topic.id === 'service_awards' && /(?:미수신|안왔|분실|안오|오지않)/u.test(key)) actions = [3];
    if (topic.id === 'learning' && /환불|취소/u.test(key)) actions = [3];
    if (uncertain) continue;
    if (actions.length) add(topic.id,actions[0]);
    else if (topic.defaultClause) { add(topic.id,topic.defaultClause); fallbackTopic = true; }
  }
}
// A default topic indicates a domain, but cannot authorize an unfamiliar entitlement or reimbursement.
if (fallbackTopic && /구매비|지출|수당|비용|금액|지원금|영수증|환급|청구|비율|보상|할부|정산|몇퍼센트|절반/u.test(key)) return absent();
if (exclusion && !refs.length) return absent();
if (!refs.length) {
  if (/^(?:얼마|대상|기한|되나요|복지|신청|이거|그럼|그건|그거|어디에|어떻게)/u.test(key) && key.length < 17) return clarifyTopic();
  if (/^(?:그거|그건|그럼|그것|그쪽|저거|어디에|얼마죠|언제요)/u.test(key)) return clarifyTopic();
}
if (refs.length > 4) return clarifyTopic();
// The original, non-identifying question is retained independently of normalization and route selection.
// Match one affirmative question about returning the same company-provided input device.
const timeOfReturn = '(?:퇴사하면서|장기휴직으로|휴직이길어져|교체품을받아)?';
const provision = '(?:회사가(?:지급한|대여한|대여해준)|회사에서지급한|회사로부터대여받은|회사(?:의)?(?:소유|자산)(?:인)?)';
const device = '(?:업무용|무선|유선){0,2}(?:키보드|자판|마우스|트랙패드)(?:을|를|의)?';
const returnAction = '(?:반납(?:은|하려면|할때|하는|요,?)?|돌려(?:드리려면|주려면))';
const where = '(?:(?:어디(?:에|로|에서)?|누구(?:에게|한테)?|누가|어떻게)(?:문의|연락|담당|물어봐)(?:하나요|할까요|해야해요|하면되나요|하죠|해요|요|죠|합니까))';
const procedure = '(?:(?:절차|방법|담당자)(?:가|이|을|를|은|는)?(?:어떻게되(?:나요|죠)|알려(?:주세요|줘요|줘)|궁금(?:해요|합니다)|알고싶(?:어요|습니다)))';
const approvedReturn = new RegExp('^' + timeOfReturn + provision + device + returnAction + '(?:' + where + '|' + procedure + ')[?？.!]?$', 'u');
const result = semanticRequest(refs);
if (!exclusion && !compound && !refs.length && approvedReturn.test(key)) {
  const particles = { 을: '를' };
  result[0].json.search_query = normalized.replace(/(?:키보드|자판|마우스|트랙\s*패드)(을|를|의)?(?=\s|$|[?？.!])/u,
    (_, particle = '') => '업무용 입력장치' + (particles[particle] ?? particle));
}
return result;
