// The drift-name guard (tools/no-drift-names.mjs): the repo carries no banned name, and the guard catches one.
import test from 'node:test';
import assert from 'node:assert/strict';
import { execFileSync, spawnSync } from 'node:child_process';
import { mkdtempSync, mkdirSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { hitsIn, scan } from '../tools/no-drift-names.mjs';

const root = fileURLToPath(new URL('..', import.meta.url));
const rev = s => [...s].reverse().join(''); // banned words are spelled reversed here too, so this file is not a hit

test('no drifted name in the repo', () => {
  const r = spawnSync(process.execPath, [join(root, 'tools/no-drift-names.mjs'), root], { encoding: 'utf8' });
  assert.equal(r.status, 0, r.stderr);
});

test('the guard finds crew names, review citations, retired names and worker signatures', () => {
  assert.deepEqual(hitsIn(`// fixed after the ${rev('artsA')} review`), [`${rev('artsA')} citation`]);
  assert.deepEqual(hitsIn(`refused (${rev('anuL')} 779d0f7 M)`), [`${rev('anuL')} citation`]);
  assert.deepEqual(hitsIn(`// ${rev('artsA')} on #14: file-only`), [`${rev('artsA')} citation`]);
  assert.deepEqual(hitsIn(`asked by ${rev('ytinirT')} 12-15`), [`${rev('ytinirT')} citation`]);
  assert.deepEqual(hitsIn(`the board (${rev('knaT')})`), [`${rev('knaT')} citation`]);
  assert.deepEqual(hitsIn(`${rev('artsA')} 1234567 and ${rev('ytinirT')} 2345678, ${rev('artsA')} 3456789`),
    [`${rev('artsA')} citation`, `${rev('ytinirT')} citation`], 'every citation on a line');
  assert.deepEqual(hitsIn(`${rev('WEIVER-ARTSA')} 0b56493`), [rev('WEIVER-ARTSA')]);
  assert.deepEqual(hitsIn(`{pi:"pi.png", ${rev('semreh')}:"${rev('semreh')}.png"}`), [rev('semreh')], 'a harness, not the RN engine');
  assert.deepEqual(hitsIn(`${rev('oeN')} 12-11: local first`), [rev('oen')]);
  assert.deepEqual(hitsIn(`the ${rev('dlofredniC')} chain`), [rev('dlofrednic')]);
  assert.deepEqual(hitsIn(`uploaded by ${rev('0L')}`), [rev('0L')]);
  for (const line of [`${rev('0L')} uploads the setup`, `on ${rev('0L')}'s go`, `(${rev('0L')} 12-16)`, `(${rev('0L')})`]) {
    assert.deepEqual(hitsIn(line), [rev('0L')], line);
  }
  assert.deepEqual(hitsIn('signed Work' + 'er (store-listings)'), ['worker signature']);
  assert.deepEqual(hitsIn(`RHOBEAR ${rev('A/B/D')} Sun Sponge`), [rev('a/b/d')]);
});

test('the guard leaves ordinary words alone', () => {
  for (const line of ['neon lights', 'a tank of water', 'lunar', 'Terraform', 'astral', 'new Worker(url)', 'Neo4j',
    'Deploys the notify relay Work' + 'er (relay/)', `GPT-6 ${rev('artsA')}`, `"gpt-6-${rev('artsa')}"`, `GPT-5.6 ${rev('anuL')} (≤ 272K tokens)`,
    `"resolved": "https://registry.npmjs.org/${rev('semreh')}-parser/-/${rev('semreh')}-parser-0.36.0.tgz"`,
    `"babel-plugin-syntax-${rev('semreh')}-parser": "0.29.1"`,
    `Add GPT-6.1 ${rev('arreT')} and GPT-6.1 ${rev('arreT')} Fast`, `${rev('knaT')} is full.`,
    `<img src="data:image/jpeg;base64,/9j/4AAQSkZJRgABAQAAAQABAAD/${'Qx'.repeat(60)}/${rev('oen')}/${'Rk'.repeat(40)}">`,
    `'<path d="M0 0 ${rev('0L')} 32 L8.5 24.5 Z"'`, `" ${rev('0L')}," + vp.height + " Z "`, `"${rev('ytinirt')}-large-preview-free"`, `the ${rev('anuL')} response`, 'jj4+L0+vQ+fPhQ', 'w(20,e.sli);L0=1', 'Server odeslal neočekávanou odpověď.', 'Tankový']) {
    assert.deepEqual(hitsIn(line), [], line);
  }
});

test('a file, a path and the allow-list', () => {
  const dir = mkdtempSync(join(tmpdir(), 'drift-'));
  try {
    const git = (...a) => execFileSync('git', a, { cwd: dir });
    git('init', '-q');
    mkdirSync(join(dir, rev('suehproM')));
    writeFileSync(join(dir, rev('suehproM'), 'a.txt'), 'plain\n');
    writeFileSync(join(dir, 'b.md'), `line one\nasked by ${rev('eboiN')}\n`);
    writeFileSync(join(dir, 'NOTICE'), `Portions from ${rev('semreH')} Agent, MIT\n`);
    mkdirSync(join(dir, 'tools'));
    writeFileSync(join(dir, 'tools/no-drift-names.mjs'), `// kept by ${rev('suehproM')}\n`); // the guard checks itself too
    git('add', '-A');
    const out = scan(dir);
    assert.equal(out.length, 4, out.join('\n'));
    assert.ok(out.some(l => l.startsWith('tools/no-drift-names.mjs:1: ')));
    assert.ok(out.some(l => l.startsWith(`${rev('suehproM')}/a.txt: path names`)));
    assert.ok(out.some(l => l.startsWith('b.md:2: ')));
    writeFileSync(join(dir, '.drift-names-allow'), `# licence credit\nNOTICE :: ${rev('semreh')}\n${rev('suehproM')}/\n`);
    assert.deepEqual(scan(dir).map(l => l.split(':')[0]).sort(), ['b.md', 'tools/no-drift-names.mjs']);
    writeFileSync(join(dir, '.drift-names-allow'), `NOTICE :: ${rev('artsa')}\n`);
    assert.ok(scan(dir).some(l => l.startsWith('NOTICE:1:')), 'an entry for one term does not allow another');
  } finally { rmSync(dir, { recursive: true, force: true }); }
});
