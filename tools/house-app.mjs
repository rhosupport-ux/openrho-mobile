// What every RHOBEAR app has, and where this one stands: house-app.json at the repo root holds one line for each of the
// 13 parts, and one per platform where the repo makes more than one app.
//   {"yes": "<file that proves it>"}
//   {"locked": "<the words on the screen>"}
//   {"later": "YYYY-MM-DD", "who": "...", "missing": "..."}
// usage: node tools/house-app.mjs [root]   exits 1 and names each part that is missing, lost its proof file or is overdue.
// It checks that the proof file is there, not what is in it: whether the file proves the part is for the review.
import { existsSync, readFileSync, statSync } from 'node:fs';
import { join, resolve, sep } from 'node:path';
import { fileURLToPath } from 'node:url';

export const PARTS = ['one harness', 'the chat', 'voice', 'models', 'connectors', 'your things', 'marketplace',
  'nothing hidden', 'success moments', 'sign-in', 'house look', 'empty chat', 'honest'];

const filled = text => typeof text === 'string' && text.trim() !== '';

function wrong(line, root, today) {
  const states = ['yes', 'locked', 'later'].filter(state => line && typeof line === 'object' && state in line);
  if (states.length !== 1) return 'needs exactly one of yes, locked or later';
  if (states[0] === 'yes') {
    const file = filled(line.yes) ? resolve(root, line.yes) : '';
    const inside = file.startsWith(resolve(root) + sep) && existsSync(file) && statSync(file).isFile();
    return inside ? undefined : `its proof file is not here: ${line.yes}`;
  }
  if (states[0] === 'locked') return filled(line.locked) ? undefined : 'locked, but without the words on the screen';
  const day = new Date(`${line.later}T00:00:00Z`);
  if (!/^\d{4}-\d{2}-\d{2}$/.test(line.later) || Number.isNaN(day.getTime()) || day.toISOString().slice(0, 10) !== line.later)
    return `not a date: ${line.later}`;
  if (!filled(line.who) || !filled(line.missing)) return 'later, but without who or what is missing';
  return line.later < today ? `overdue since ${line.later}` : undefined;
}

/** Every fault in `app`, the parsed house-app.json, as one sentence each. */
export function faults(app, root, today = new Date().toISOString().slice(0, 10)) {
  const platforms = Array.isArray(app?.platforms) && app.platforms.length > 0 ? app.platforms : [undefined];
  return PARTS.flatMap((name, index) =>
    platforms.flatMap(platform => {
      const part = app?.parts?.[index + 1];
      const line = platform === undefined ? part : part?.[platform];
      const label = `${index + 1} ${name}${platform === undefined ? '' : `, ${platform}`}`;
      if (line === undefined) return [`${label}: no line`];
      const fault = wrong(line, root, today);
      return fault ? [`${label}: ${fault}`] : [];
    }));
}

if (process.argv[1] && resolve(process.argv[1]) === fileURLToPath(import.meta.url)) {
  const root = resolve(process.argv[2] ?? '.');
  const found = faults(JSON.parse(readFileSync(join(root, 'house-app.json'), 'utf8')), root);
  for (const fault of found) console.error(fault);
  console.log(found.length === 0 ? 'house-app.json: every part has its line, and every proof file is there (what it proves is for the review)' : `house-app.json: ${found.length} to fix`);
  process.exit(found.length === 0 ? 0 : 1);
}
