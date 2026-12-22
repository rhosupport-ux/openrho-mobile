// No drifted names in the repo: release builds come from this tree, so it carries no internal process names (the
// people and agents who built it, review-round notes), no retired product names and no harness that is only an add-on.
// The same file sits unchanged in every RHOBEAR app repo; change the list in all of them at once.
// usage: node tools/no-drift-names.mjs [root]   exits 1 and names every file, line and path that carries a banned term.
//
// It checks the files git tracks (their text and their paths), this one included: the terms are stored reversed so this
// file is not itself a hit; `node tools/no-drift-names.mjs --list` prints them. A licence credit (code reused with its notice) is allowed
// through `.drift-names-allow` at the repo root, one entry per line:
//   <path or folder/>                 every term is allowed in that file or under that folder
//   <path or folder/> :: <term>       only that term (as listed by --list) is allowed there
// Lines starting with # are comments. Keep each entry as narrow as it can be.
import { execFileSync } from 'node:child_process';
import { existsSync, readFileSync } from 'node:fs';
import { join, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

const rev = s => [...s].reverse().join('');
// [reversed term, case-sensitive?]
const TERMS = [
  ['oen', false], ['suehprom', false], ['eboin', false], ['hpares', false], ['copa', false],
  ['dlofrednic', false], ['stnirpeulb', false], ['tnirpeulb', false], ['semreh', false],
  ['tnega-ip', false], ['tnega ip', false], ['tnega-gnidoc-ip', false], ['renhcezoiram@', false],
  ['draob knat', false], ['draob-knat', false], ['raeb emil', false], ['raeb der', false],
  ['sa ssenisub gniod', false], ['a/b/d', false], ['tuokcehc bew sdliub raebohr', false],
  ['WEIVER-ARTSA', true],
].map(([t, cs]) => ({ term: rev(t), cs }));
// Reviewer and seat names that are also real model names (GPT-6 Astra, GPT-5.6 Luna, GPT-6.1 Terra, Trinity) or an
// ordinary word: a hit only in a citation's shape, "<name> 9993cd7", "<name>'s review", "<name> on #14", "<name> 12-15",
// "(<name>)".
const CITED_ONLY = ['artsA', 'anuL', 'arreT', 'ytinirT', 'knaT'].map(rev);
const CITATION = new RegExp(`(?<![\\p{L}\\p{N}_-])(${CITED_ONLY.join('|')})(?:['’]s)?(?=\\s+(?:(?:at|on)\\s+)?(?:[0-9a-f]{7,40}(?![\\p{L}\\p{N}_])|A-[\\w-]+|#\\d|(?:re-?)?reviews?\\b|rounds?\\b|verdicts?\\b|\\d{1,2}-\\d{2}\\b|0C\\b|0 critical|[CHML]-?\\d\\b))|\\((${CITED_ONLY.join('|')})\\)`, 'gu');
// A worker's signature: the word, a space and a task name in brackets. A Cloudflare worker's folder in brackets
// ("relay/") is not one.
const SIGNATURE = /\bWorker \([\w.-]+\)/;
// The lead seat's name in prose (followed by 's, a bracket, a word, a date or a full stop), not inside code, an SVG
// path ("M0 0 L0 32") or base64.
const SEAT = new RegExp(`(?<=^|[\\s(])${rev('0L')}(?=['’]s\\b|\\)|\\s+[a-z]{2,}|\\s+\\d{1,2}-\\d{2}\\b|[.:;](?:\\s|$)|$)`);

const esc = s => s.replace(/[.*+?^${}()|[\]\\/]/g, '\\$&');
// Whole words in any script: a letter of any alphabet is part of the word, so "neočekivan" (Czech) is not a hit.
const LETTER = '[\\p{L}\\p{N}_]';
const edge = (s, at) => /\w/.test(at === 0 ? s[0] : s[s.length - 1]) ? (at === 0 ? `(?<!${LETTER})` : `(?!${LETTER})`) : '';
const MATCHERS = TERMS.map(({ term, cs }) => ({
  term, re: new RegExp(`${edge(term, 0)}${esc(term)}${edge(term, 1)}`, cs ? 'u' : 'iu'),
}));

// Long base64 runs (data: URLs, embedded fonts) are bytes, not words; their letters can spell anything.
const BASE64_RUN = /[A-Za-z0-9+/=]{120,}/g;
// Files that are bytes even when their first 8,000 have no zero byte (a PDF's streams, for one).
const BINARY = /\.(pdf|png|jpe?g|gif|webp|ico|icns|woff2?|ttf|otf|zip|gz|mp4|webm|mov|wav|mp3|ogg|glb|blend|stl|3mf)$/i;

// React Native's JavaScript engine shares a name with the agent harness; its packages are not the harness.
const RN_ENGINE = new RegExp(`(?:babel-plugin-syntax-)?${rev('semreh')}-(?:parser|estree|compiler|engine|profile-transformer)`, 'gi');

export function hitsIn(text) {
  text = text.replace(BASE64_RUN, ' ').replace(RN_ENGINE, ' ');
  const found = MATCHERS.filter(m => m.re.test(text)).map(m => m.term);
  for (const name of new Set([...text.matchAll(CITATION)].map(m => m[1] ?? m[2]))) found.push(`${name} citation`);
  if (SIGNATURE.test(text)) found.push('worker signature');
  if (SEAT.test(text)) found.push(rev('0L'));
  return found;
}

export function readAllow(root) {
  const p = join(root, '.drift-names-allow');
  if (!existsSync(p)) return [];
  return readFileSync(p, 'utf8').split(/\r?\n/).map(l => l.trim()).filter(l => l && !l.startsWith('#')).map(l => {
    const [path, term] = l.split(/\s+::\s+/);
    return { path, term: term?.toLowerCase() };
  });
}

const allowed = (allow, path, term) => allow.some(a =>
  (a.path.endsWith('/') ? path.startsWith(a.path) : path === a.path) && (!a.term || a.term === term.toLowerCase()));

export function scan(root) {
  const allow = readAllow(root);
  const files = execFileSync('git', ['ls-files', '-z'], { cwd: root, encoding: 'utf8', maxBuffer: 1 << 28 })
    .split('\0').filter(Boolean);
  const out = [];
  for (const path of files) {
    if (path === '.drift-names-allow') continue;
    for (const term of hitsIn(path.replace(/[_/.]/g, ' '))) if (!allowed(allow, path, term)) out.push(`${path}: path names ${term}`);
    if (BINARY.test(path)) continue;
    let buf;
    try { buf = readFileSync(join(root, path)); } catch { continue; } // a tracked file deleted in the work tree
    if (buf.subarray(0, 8000).includes(0)) continue; // binary
    const lines = buf.toString('utf8').split('\n');
    lines.forEach((line, i) => {
      for (const term of hitsIn(line)) if (!allowed(allow, path, term)) out.push(`${path}:${i + 1}: ${term}: ${line.trim().slice(0, 160)}`);
    });
  }
  return out;
}

if (process.argv[1] && resolve(process.argv[1]) === fileURLToPath(import.meta.url)) {
  const args = process.argv.slice(2);
  if (args.includes('--list')) {
    for (const { term, cs } of TERMS) console.log(cs ? `${term} (exact case)` : term);
    for (const name of CITED_ONLY) console.log(`${name} citation: ${name} 9993cd7, ${name}'s review, ${name} on #14, ${name} 12-15, (${name})`);
    console.log(`worker signature: Worker (<task>)\n${rev('0L')} (exact case, in prose)`);
    process.exit(0);
  }
  const root = resolve(args[0] ?? '.');
  const out = scan(root);
  if (out.length) {
    console.error(out.join('\n'));
    console.error(`\n${out.length} drifted name(s). Rewrite them as plain technical text, move internal process files out of the repo, or, for a licence credit only, add a narrow entry to .drift-names-allow.`);
    process.exit(1);
  }
  console.log('no drifted names');
}
