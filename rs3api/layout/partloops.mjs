// Loops that make window parts with no maximum: the client stops at 4096 for the whole screen.
//   node partloops.mjs <plugin folder> [--json]
// Follows calls through the plugin's own files. A loop counts as capped when it runs over a fixed
// list, ends at a number or CONSTANT, goes through math.min, or stops early on a comparison.

import { readdirSync, readFileSync } from 'node:fs';
import { join, relative } from 'node:path';
import { parse, Lang } from '@ast-grep/napi';

const root = process.argv[2];
const asJson = process.argv.includes('--json');
const SKIP = new Set(['test', 'tests', 'node_modules', '.git']);
// callbacks handed to these run later, not in the loop
const LATER = new Set(['Subscribe', 'on', 'defer', 'queuePress', 'sort', 'hoverTip']);
const CONST = /^[A-Z][A-Z0-9_]*$|\.[A-Z][A-Z0-9_]*$/;

function luaFiles(dir) {
  return readdirSync(dir, { withFileTypes: true }).flatMap((e) =>
    e.isDirectory() ? (SKIP.has(e.name) ? [] : luaFiles(join(dir, e.name)))
      : e.name.endsWith('.lua') ? [join(dir, e.name)] : []);
}

const kids = (n) => n.children().filter((c) => c.isNamed());
const line = (n) => n.range().start.line + 1;
const last = (name) => name.split(/[.:]/).pop();

// visits n's code, leaving out functions that only run later or are stored
function* now(n) {
  for (const c of kids(n)) {
    if (c.kind() === 'function_declaration') continue;
    if (c.kind() === 'function_definition') {
      const up = c.parent();
      const call = up?.kind() === 'arguments' ? kids(up.parent())[0].text() : null;
      if (call === null || LATER.has(last(call))) continue;
    }
    yield c;
    yield* now(c);
  }
}

function* all(n) {
  for (const c of kids(n)) {
    yield c;
    yield* all(c);
  }
}

const MAKES = /^ui\.[A-Z]\w*\.new$|^prettyui\.([A-Z]\w*\.(new|attach)|NewComponent)$/;

const files = new Map();
for (const path of luaFiles(root)) {
  const tree = parse(Lang.Lua, readFileSync(path, 'utf8')).root();
  const file = { rel: relative(root, path).replaceAll('\\', '/'), requires: {}, lists: new Map(), fns: new Map(), tree };
  files.set(file.rel.replace(/\.lua$/, ''), file);
  for (const n of all(tree)) {
    if (n.kind() === 'assignment_statement') {
      const [names, values] = kids(n);
      const name = names?.text();
      const value = values && kids(values)[0];
      const req = value?.text().match(/^require\(?\s*["']([^"']+)["']\)?/);
      if (req) file.requires[name] = req[1].replaceAll('.', '/');
      if (value?.kind() === 'table_constructor' && kids(value).length) file.lists.set(name, value);
      if (value?.kind() === 'function_definition') add(file, name, value);
    } else if (n.kind() === 'function_declaration') {
      add(file, kids(n)[0].text(), n);
    } else if (n.kind() === 'field' && kids(n)[1]?.kind() === 'function_definition') {
      add(file, kids(n)[0].text(), kids(n)[1]);
    }
  }
}

function add(file, name, node) {
  const fn = { file, name, node, calls: [], makes: null, via: null, loops: [] };
  file.fns.set(name, [...(file.fns.get(name) ?? []), fn]);
}

// the plugin's own functions a call reaches
function targets(file, callee) {
  if (file.fns.has(callee)) return file.fns.get(callee);
  const at = callee.indexOf('.');
  const mod = at > 0 && files.get(file.requires[callee.slice(0, at)]);
  if (!mod) return [];
  const name = callee.slice(at + 1);
  return [...mod.fns].filter(([k]) => last(k) === name).flatMap(([, v]) => v);
}

const callsIn = (n) => [...now(n)].filter((c) => c.kind() === 'function_call')
  .map((c) => ({ name: kids(c)[0].text(), node: c }));

const fns = [...files.values()].flatMap((f) => [...f.fns.values()].flat());
for (const fn of fns) {
  for (const c of callsIn(fn.node)) {
    if (MAKES.test(c.name)) fn.makes ??= `${c.name} (${fn.file.rel}:${line(c.node)})`;
    else fn.calls.push(c.name);
  }
}
for (let moved = true; moved;) {
  moved = false;
  for (const fn of fns) {
    if (fn.makes) continue;
    for (const name of fn.calls) {
      const hit = targets(fn.file, name).find((t) => t.makes && t !== fn);
      if (hit) {
        fn.makes = hit.makes;
        fn.via = hit;
        moved = true;
        break;
      }
    }
  }
}

// true when an amount can't grow with the player's data
function fixed(text, fn, file, depth = 0) {
  if (/math\.min|clamp\(/.test(text)) return true;
  if (text.includes('#') || depth > 4) return false;
  const names = text.replace(/"[^"]*"/g, '').match(/[A-Za-z_][\w.]*/g) ?? [];
  return names.every((name) => {
    if (CONST.test(name) || /^(and|or|not|true|false|nil|math\.\w+)$/.test(name)) return true;
    const from = [...all(fn)].filter((n) => n.kind() === 'assignment_statement' && kids(n)[0].text() === name);
    return from.length > 0 && from.every((n) => fixed(kids(n)[1].text(), fn, file, depth + 1));
  });
}

function capped(loop, fn, file) {
  const [clause] = kids(loop);
  const body = kids(loop).at(-1);
  const stops = [...now(body)].some((n) => n.kind() === 'if_statement' && /[<>]/.test(kids(n)[0].text())
    && kids(n).slice(1).some((b) => [...now(b)].some((s) => /^(break|return)_statement$/.test(s.kind()))));
  if (stops) return true;
  if (clause.kind() === 'for_numeric_clause') return fixed(kids(clause)[2].text(), fn, file);
  if (clause.kind() !== 'for_generic_clause') return false;
  const over = kids(kids(clause)[1])[0];
  const arg = over?.kind() === 'function_call' ? kids(kids(over).at(-1))[0] : over;
  if (!arg || arg.kind() === 'table_constructor') return true;
  return file.lists.has(arg.text()) && !file.tree.text().includes(`${arg.text()}[#`);
}

const overWhat = (loop) => {
  const [clause] = kids(loop);
  return clause.kind() === 'for_generic_clause' ? kids(clause)[1].text()
    : clause.kind() === 'for_numeric_clause' ? `up to ${kids(clause)[2].text()}` : `while ${clause.text()}`;
};

const open = [];
for (const file of files.values()) {
  for (const loop of all(file.tree)) {
    if (!/^(for|while|repeat)_statement$/.test(loop.kind())) continue;
    let owner = loop.parent();
    while (owner && !/^function_/.test(owner.kind())) owner = owner.parent();
    const scope = owner ?? file.tree;
    let makes = null, first = null;
    for (const c of callsIn(loop)) {
      if (MAKES.test(c.name)) makes = `${c.name} (${file.rel}:${line(c.node)})`;
      else if ((first = targets(file, c.name).find((t) => t.makes))) makes = first.makes;
      if (makes) break;
    }
    if (!makes || capped(loop, scope, file)) continue;
    const path = [];
    for (let t = first; t; t = t.via) path.push(t.name);
    const at = { file: file.rel, line: line(loop), over: overWhat(loop), path, makes, inner: [] };
    open.push(at);
    for (const fn of fns) if (fn.node.id() === scope.id()) fn.loops.push(at);
    at.calls = callsIn(loop).flatMap((c) => targets(file, c.name));
  }
}
// an open loop inside an open loop multiplies
for (const l of open) {
  const seen = new Set();
  const walk = (t, depth) => {
    if (seen.has(t) || depth > 6) return;
    seen.add(t);
    for (const i of t.loops) if (i !== l) l.inner.push(`${i.file}:${i.line}`);
    for (const name of t.calls) for (const n of targets(t.file, name)) walk(n, depth + 1);
  };
  for (const t of l.calls) walk(t, 0);
  delete l.calls;
}
open.sort((a, b) => b.inner.length - a.inner.length || a.file.localeCompare(b.file) || a.line - b.line);

if (asJson) console.log(JSON.stringify(open));
else {
  console.log(`${files.size} files, ${open.length} loops make window parts with no maximum`);
  for (const l of open) {
    console.log(`  ${l.file}:${l.line}  ${l.over}`);
    console.log(`      ${[...l.path, l.makes].join(' -> ')}`);
    if (l.inner.length) console.log(`      each pass runs another open loop: ${[...new Set(l.inner)].slice(0, 3).join(', ')}`);
  }
}
