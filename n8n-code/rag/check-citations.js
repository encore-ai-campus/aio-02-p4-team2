const { answer, search } = $input.first().json;

const failed = () => [{ json: { citation_ok: false } }];
const fields = ['conclusion', 'criteria', 'next_action'];
if (search?.status !== 'ok' || !Array.isArray(search.evidence) ||
    !answer || answer.insufficient !== false || !Array.isArray(answer.citations) ||
    answer.citations.length === 0 || answer.citations.length > 4 ||
    fields.some((key) => typeof answer[key] !== 'string' || answer[key].length > 180) ||
    !answer.conclusion.trim()) {
  return failed();
}

const key = (row) => JSON.stringify([row.doc_id, row.version, row.clause]);
const available = new Map(search.evidence.map((row) => [key(row), row]));
const sources = new Map();
for (const citation of answer.citations) {
  if (!citation || typeof citation !== 'object' ||
      ['doc_id', 'version', 'clause'].some((field) => typeof citation[field] !== 'string')) {
    return failed();
  }
  const evidence = available.get(key(citation));
  if (!evidence || typeof evidence.title !== 'string' || !evidence.title.trim()) return failed();
  sources.set(key(evidence), { title: evidence.title, version: evidence.version, clause: evidence.clause });
}

return [{ json: {
  citation_ok: true,
  answer: Object.fromEntries(fields.map((field) => [field, answer[field].replace(/\s+/g, ' ').trim()])),
  sources: [...sources.values()],
} }];
