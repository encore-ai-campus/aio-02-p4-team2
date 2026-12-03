/* Export exact approved chunks from the current WF-05 Code node for local comparison. */
const fs = require('node:fs');
const path = require('node:path');
const root = path.join(__dirname, '..');
const workflow = JSON.parse(fs.readFileSync(path.join(root, 'workspaces', 'WF-05_정책_적재.json'), 'utf8'));
const chunker = workflow.nodes.find(x => x.name === '메타데이터 검사와 조항 청킹');
if (typeof chunker?.parameters?.jsCode !== 'string') throw new Error('WF-05 chunking Code node missing');
const folder = path.join(root, 'data', 'policies');
const files = fs.readdirSync(folder).filter(name => /^gaonwork_.*\.md$/.test(name)).sort();
if (files.length !== 12) throw new Error('Expected twelve Gaonwork corpus files');
const fixtures = files.map(fileName => ({ binary: { data: { fileName } } }));
const records = files.map(fileName => ({json: {markdown: fs.readFileSync(path.join(folder, fileName), 'utf8')}}));
const results = new Function('$', '$input', 'require', chunker.parameters.jsCode)(
  (name) => {
    if (name !== '정책 파일 읽기') throw new Error('Unexpected workflow reference');
    return {all: () => fixtures};
  },
  {all: () => records}, require,
);
for (const plan of results) {
  const {status, document, chunks} = plan.json;
  if (status !== 'ready' || document.legal_entity !== 'SME-01' || document.approval_status !== 'approved') {
    throw new Error('Expected an approved simulation document plan for SME-01');
  }
  for (const chunk of chunks) {
    process.stdout.write(JSON.stringify({
      ref: `${document.doc_id}@${document.version}:${chunk.clause}`, part: chunk.part, text: chunk.text,
      tokens: chunk.tokens,
    })+'\n');
  }
}
