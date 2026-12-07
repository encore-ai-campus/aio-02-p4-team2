const { citation_ok, answer, sources, verdict } = $input.first().json;

if (verdict?.conflict === true) {
  return [{ json: {
    status: 'conflict', end_reason: 'conflict', reply: '규정 근거가 서로 달라 인사팀 확인이 필요합니다.',
  } }];
}

if (citation_ok !== true || verdict?.grounded !== true || verdict?.conflict !== false ||
    !answer || !Array.isArray(sources) || sources.length === 0) {
  return [{ json: {
    status: 'no_evidence', end_reason: 'needs_info',
    reply: '답변에 필요한 규정 근거를 확인하지 못했습니다. 인사팀에 문의해 주세요.',
  } }];
}

const lines = [answer.conclusion, answer.criteria, answer.next_action].filter(Boolean);
const cited = sources.map((row) => row.title + ' ' + row.version + ' ' + row.clause).join(', ');
return [{ json: {
  status: 'ok', end_reason: 'completed', reply: [...lines, '출처 ' + cited].join('\n'),
  evidence: sources,
} }];
