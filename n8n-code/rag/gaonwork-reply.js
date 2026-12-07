const input = $input.first().json;
const request = $('검색 입력 검사').first().json;
const reply = (httpStatus, status, code, text, evidence = []) => [{json:{httpStatus,status,code,reply:text,evidence}}];
const absent = () => reply(200,'no_evidence','no_evidence','이 질문을 직접 뒷받침하는 가온워크 복지 규정을 찾지 못했어요.');
if (request.status === 'clarify') return reply(200,'clarify','clarification_needed',request.message);
if (request.status === 'no_evidence') return absent();
if (request.status !== 'semantic') return reply(400,'invalid_input',request.data?.code ?? 'invalid_question',request.message);
if (!$('승인 규정 검색').isExecuted) return reply(502,'error',input.data?.code ?? 'embedding_failed','질의 임베딩에 실패했어요.');
const lookup = $('승인 규정 검색').first().json.result;
if (lookup?.status === 'no_evidence') return absent();
if (lookup?.status === 'conflict') return reply(409,'error','policy_conflict','활성 규정 버전을 확인해 주세요.');
if (lookup?.status !== 'ok' || !Array.isArray(lookup.evidence)) return reply(503,'error','policy_search_failed','규정 DB 검색에 실패했어요.');
const rows = lookup.evidence;
const texts = [];
const evidence = [];
const rowsUsed = [];
let modelPartial = false;
let relationProof = null;
function add(row,text) {
  if (!text?.trim() || !/^gaonwork_[a-z_]+$/.test(row.doc_id) || row.source_ref !== 'data/policies/'+row.doc_id+'.md' ||
      !row.title || !row.version || !/^제\d+조$/.test(row.clause)) return false;
  rowsUsed.push(row);
  evidence.push({title:row.title,version:row.version,clause:row.clause,source_ref:row.source_ref});
  texts.push(text.trim()); return true;
}
if ($('근거로 답변 생성').isExecuted) {
  if (input.statusCode !== 200) return reply(502,'error','answer_failed','답변 생성에 실패했어요.');
  let decision;
  try { decision=JSON.parse(input.body.choices[0].message.content); } catch { return reply(502,'error','answer_failed','답변 생성에 실패했어요.'); }
  if (decision?.status === 'clarify') return reply(200,'clarify','clarification_needed','확인하려는 복지 항목, 대상 또는 요청 내용을 조금 더 알려주세요.');
  modelPartial = decision?.status === 'partial';
  relationProof = decision?.relation;
  const selected = decision?.sources;
  if (!['ok','partial'].includes(decision?.status) || !Array.isArray(selected) || !selected.length || selected.length > 4) return absent();
  const candidates = [...lookup.ranked,...rows.filter(a=>!lookup.ranked.some(r=>r.ref===a.ref))];
  const seen = new Set();
  for (const item of selected) {
    const row = candidates[item?.id-1];
    // Independent referential check. Provider can select a source, never author a benefit fact.
    if (!Number.isInteger(item?.id) || !row || seen.has(row.ref) || typeof item.quote !== 'string' ||
        item.quote.trim().length < 8 || !row.body.includes(item.quote) ||
        !add(row,row.body.split('\n').slice(1).join('\n').trim())) return absent();
    seen.add(row.ref);
  }
} else {
  if (request.requested.length !== rows.length) return absent();
  for (const ref of request.requested) {
    const row = rows.find(r=>r.doc_id+':'+r.clause === ref);
    if (!row || typeof row.body !== 'string') return absent();
    const body = row.body.split('\n').slice(1).join('\n').trim();
    let text = body;
    if (request.presentation === 'facilities') {
      const line = body.split('\n').find(line=>line.startsWith('| 총무 |') && line.includes('시설'));
      if (!line) return absent();
      const [role,,channel] = line.slice(1,-1).split('|').map(v=>v.trim());
      text = '사무실 시설 문의는 '+channel+'으로 '+role+'에 접수하세요.';
    } else if (request.presentation === 'supplies') {
      const sentence = body.split(/(?<=\.)\s+/u).find(s=>s.includes('총무') && s.includes('간식·음료') && s.includes('공용'));
      if (!sentence) return absent();
      text = sentence+' 공용품 보충은 해당 거점의 총무에 문의하세요.';
    }
    if (!add(row,text)) return absent();
  }
}
// Compare claimed costs and purchased objects with the clauses actually selected, on both reply paths.
// Aliases express the same policy concept; they do not introduce entitlements or prices.
const equivalent = [
  [/복포/g,'복지포인트'], [/경조(?:사비|비|금)/g,'경조금'], [/택시비|귀가비|차비/g,'교통비'],
  [/식대|밥값|저녁값/g,'식사비'], [/강의료|강의비|수강비/g,'수강료'],
  [/교육비|자기개발비/g,'자기계발비'], [/생파/g,'생일'], [/검진비/g,'기본검진'],
  [/모니타/g,'모니터'], [/대여|빌려|빌리|빌릴/g,'대여'],
];
const canonical = value => equivalent.reduce((t,[rx,replacement])=>t.replace(rx,replacement),value.normalize('NFKC')).replace(/\s+/gu,'');
const generic = new Set(['사비','실비','비용','지원비','경비','장비','준비','대비','자료','서류']);
const kinds = [];
for (const match of request.query.matchAll(/(?:^|[\s,·/("'“])([가-힣A-Za-z0-9]{0,18}?(?:수수료|이용료|대여료|보관료|수당|지원금|요금|단가|비용|용품|물품|부품|옵션|비|료|값))(?:(?:에서|까지|으로|이라|라면|인데|이나|부터|만|서|로|을|를|에|이|가|은|는|도|와|과|의|랑|나|죠|요))*?(?=$|[\s,.!?？"'”])/gu)) {
  const word=match[1];
  if (word.length >= 2 && !generic.has(word)) kinds.push({word,index:match.index+match[0].indexOf(word)});
}
const qualifiers = /시간당|분당|가구당|인당|건당|월별|일할|비례|처리완료|무상|무료|보증기간|몇퍼센트/gu;
for (const m of request.query.matchAll(qualifiers)) kinds.push({word:m[0],index:m.index});
// These labels identify the benefit covered by an approved clause.
// They are only aliases for the selected clause, so unrelated costs still require support.
const clauseLabels = {
  'gaonwork_learning:제3조': '교육비',
  'gaonwork_partners:제3조': '활동비',
};
const sources = rowsUsed.map(row => {
  const label = clauseLabels[row.doc_id + ':' + row.clause] ?? '';
  return canonical(row.title + ' ' + row.body + ' ' + label);
}).join('\n');
// Ask which object or benefit the employee wants generated, received, charged or accrued.
// Extract surface nouns from grammatical relations, independent of the topic/category vocabulary.
const forms = [
  /(?:^|\s)([가-힣]{2,18}?)(?:이|가|을|를)\s*(?:붙|부과|발생|쌓|적립|나오|지급받|청구할|환급받|추가되|매겨|생기)/gu,
  /(?:^|\s)([가-힣]{2,18}?)(?=받(?:을|는|고|아|나요|을수))/gu,
];
for (const form of forms) for (const m of request.query.matchAll(form)) {
  if (!generic.has(m[1]) && !/^(?:저희|우리|회사|본인|직원|누구|금액|승인|지급|지원|확인|신청|지원금)$/u.test(m[1])) kinds.push({word:m[1],index:m.index});
}
if ($('근거로 답변 생성').isExecuted && request.closed) {
  // Require the verifier to point to a source span covering the asked operation, independent of cited article IDs.
  if (!relationProof || typeof relationProof.asked !== 'string' || typeof relationProof.support !== 'string' ||
      relationProof.asked.trim().length<2 || relationProof.support.trim().length<8 ||
      !request.query.includes(relationProof.asked) || !rowsUsed.some(r=>r.body.includes(relationProof.support))) return absent();
}
const missing = kinds.filter(k=>!sources.includes(canonical(k.word)));
if (modelPartial && !missing.length) return absent();
if (missing.length) {
  // Only a separate first request can receive a partial answer. A lone coverage question is declined.
  const separator=request.query.search(/[?？!。]|\.(?:\s|$)|\s(?:그리고|별개로|추가로)\s/u);
  const first=separator<0 ? '' : request.query.slice(0,separator);
  const isSeparate=first.length>=6 && missing.every(k=>k.index>separator);
  if (!isSeparate || !rowsUsed.every(row=>
    [...first.matchAll(/[가-힣]{2,}/gu)].some(m=>{
      const term=m[0].replace(/(?:에서|으로|에게|까지|[을를은는의이가도])$/u,'');
      return term.length>=2 && !/^(회사|지원|가능|직원|기준|받을|알려|어디|이번|얼마|제가|어떻게|되는|신청|문의|확인|소속|규정|올해|대한|있어|있나|대상|비용|제도|하는)$/u.test(term)
        && canonical(row.title+' '+row.body).includes(canonical(term));
    }))) return absent();
  texts.push('별도로 문의하신 '+[...new Set(missing.map(k=>k.word))].join('·')+'에 대한 기준은 이 규정에서 확인할 수 없어요.');
}

return evidence.length ? reply(200,'ok',null,texts.join('\n\n'),evidence) : absent();
