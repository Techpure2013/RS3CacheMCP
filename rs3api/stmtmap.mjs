// Coverage flags for the test client: each statement of each lua file gets `__C[id]=true;` in front of it,
// on its own line, so line numbers stay exact. Writes the flagged copy and answers with each flag's lines.
//
// stdin  { files: [{ path, out }], first: <first id> }
// stdout { files: [{ path, probes: [{ id, line, rows: [...] }] }], next: <next id> }
//   or   { error }

import { readFileSync, writeFileSync, mkdirSync } from 'node:fs';
import { dirname } from 'node:path';
import { parse, Lang } from '@ast-grep/napi';

const req = JSON.parse(readFileSync(0, 'utf-8') || '{}');
let id = req.first || 1;
const out = [];

function blocksUnder(node, acc) {
  for (const c of node.children()) {
    if (c.kind() === 'block') acc.push(c);
    else blocksUnder(c, acc);
  }
  return acc;
}

function statementsOf(node, acc) {
  for (const c of node.children()) {
    const k = c.kind();
    if ((node.kind() === 'chunk' || node.kind() === 'block') && c.isNamed() && k !== 'comment') acc.push(c);
    statementsOf(c, acc);
  }
  return acc;
}

for (const f of req.files || []) {
  const src = readFileSync(f.path, 'utf-8');
  const root = parse(Lang.Lua, src).root();
  const stmts = statementsOf(root, []);
  const info = new Map();
  for (const s of stmts) {
    const r = s.range();
    const a = r.start.line + 1, b = r.end.line + 1;
    const inner = blocksUnder(s, []).map(bl => [bl.range().start.line + 1, bl.range().end.line + 1]);
    const rows = new Set([a]);
    for (let row = a + 1; row <= b; row++) {
      if (!inner.some(([x, y]) => row >= x && row <= y)) rows.add(row);
    }
    info.set(s, { id: id++, line: a, rows, index: r.start.index, text: s.text() });
  }
  // an elseif or else header belongs to its branch's first statement
  for (const s of stmts) {
    for (const c of s.children()) {
      if (c.kind() !== 'elseif_statement' && c.kind() !== 'else_statement') continue;
      const header = c.range().start.line + 1;
      const own = info.get(s);
      if (own && own.line !== header) own.rows.delete(header);
      // forcing an elseif's condition happens before the whole if
      if (own && c.kind() === 'elseif_statement') (own.alt = own.alt || []).push(header);
      const block = c.children().find(x => x.kind() === 'block');
      const first = block && statementsOf(block, []).find(x => info.has(x));
      if (first) info.get(first).rows.add(header);
    }
  }
  // flags inserted from the end, so earlier offsets hold; each checked against its statement's text
  const marks = [...info.values()].sort((x, y) => y.index - x.index);
  let text = src;
  for (const m of marks) {
    if (src.slice(m.index, m.index + m.text.length) !== m.text) {
      process.stdout.write(JSON.stringify({ error: `${f.path}:${m.line}: statement not where the parser put it` }));
      process.exit(0);
    }
    text = text.slice(0, m.index) + `__C[${m.id}]=true;` + text.slice(m.index);
  }
  mkdirSync(dirname(f.out), { recursive: true });
  writeFileSync(f.out, text, 'utf-8');
  out.push({ path: f.path, probes: [...info.values()].map(m => ({ id: m.id, line: m.line, rows: [...m.rows].sort((x, y) => x - y), alt: m.alt || [] })) });
}
process.stdout.write(JSON.stringify({ files: out, next: id }));
