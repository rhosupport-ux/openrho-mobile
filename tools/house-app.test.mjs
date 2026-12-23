import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { PARTS, faults } from './house-app.mjs';

const root = fileURLToPath(new URL('..', import.meta.url));
const proof = { yes: 'tools/house-app.mjs' };
const all = (line = proof) => ({ parts: Object.fromEntries(PARTS.map((_, index) => [index + 1, line])) });
const with4 = line => ({ parts: { ...all().parts, 4: line } });

test('this repo has a line for every part, on every platform', () => {
  assert.deepEqual(faults(JSON.parse(readFileSync(join(root, 'house-app.json'), 'utf8')), root), []);
});

test('a missing line is found, for one app and per platform', () => {
  assert.equal(PARTS.length, 13);
  assert.deepEqual(faults(all(), root), []);
  assert.deepEqual(faults(with4(undefined), root), ['4 models: no line']);
  const phones = { platforms: ['iphone', 'android'], ...all({ iphone: proof }) };
  assert.equal(faults(phones, root).length, 13);
  assert.equal(faults(phones, root)[0], '1 one harness, android: no line');
  assert.equal(faults({}, root).length, 13);
});

test('a proof has to be a file in this repo', () => {
  for (const yes of ['tools/gone.mjs', 'tools', '', '../../etc/hosts', '/etc/hosts', 7])
    assert.match(faults(with4({ yes }), root)[0] ?? '', /proof file is not here/, String(yes));
});

test('later needs a real day that has not passed, who, and what is missing', () => {
  const later = { later: '2027-01-15', who: 'phones', missing: 'the picker' };
  assert.deepEqual(faults(with4(later), root, '2027-01-15'), []);
  assert.deepEqual(faults(with4(later), root, '2027-01-16'), ['4 models: overdue since 2027-01-15']);
  for (const line of [{ ...later, later: 'soon' }, { ...later, later: '2027-02-31' }, { ...later, who: '' }, { later: later.later }])
    assert.equal(faults(with4(line), root, '2026-12-23').length, 1, JSON.stringify(line));
});

test('locked needs its words, and a line says one thing', () => {
  assert.deepEqual(faults(with4({ locked: 'Opens with the smallest plan' }), root), []);
  assert.equal(faults(with4({ locked: ' ' }), root).length, 1);
  assert.equal(faults(with4({ yes: 'tools/house-app.mjs', later: '2099-01-01' }), root).length, 1);
  assert.equal(faults(with4('yes'), root).length, 1);
});
