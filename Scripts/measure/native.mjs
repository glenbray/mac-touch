// Measures what a replay does in a plain AppKit scroll view.
//
// The app's native scroll self-test opens the view and records its position
// while a replay aimed at the window scrolls it. A row compares what was posted
// in the finger phase and in the momentum phase with how far the view moved.
// An AppKit scroll view follows the finger phase, ignores momentum deltas and
// coasts by itself once the finger phase ends.

import { readFile, writeFile, rm } from 'node:fs/promises';
import path from 'node:path';
import { sleep, run } from './browser.mjs';

const json = async file => JSON.parse(await readFile(file, 'utf8').catch(() => 'null'));

export async function nativeMode(out, { app, simulator, descriptor, specs }) {
  const rows = [];
  for (const [index, spec] of specs.entries()) {
    const file = path.join(out, index + '-' + spec.label + '.json'), view = file.replace(/\.json$/, '.view.json'), trace = file.replace(/\.json$/, '.trace.jsonl');
    const emit = (x, y) => run(simulator, ['--emit', file, '--scenario', spec.names.join(','), '--gap', String(spec.gap), '--target-x', String(x), '--target-y', String(y)]);
    // The first emit only tells how long the replay lasts.
    if (!spec.reports) await emit(0, 0);
    const reports = spec.reports || (await json(file)).reports;
    const seconds = Math.ceil(reports.at(-1).time - reports[0].time + 9);
    for (const stale of [view, view + '.ready.json', trace]) await rm(stale, { force: true });
    await run('open', ['-n', app, '--args', '--native-scroll-self-test', view, String(seconds)]);
    let ready = null;
    for (let i = 0; i < 40 && !ready; i++) { await sleep(250); ready = await json(view + '.ready.json'); }
    if (!ready) throw new Error('the scroll view did not open');
    // The first finger lands left of the middle, so a pair of fingers straddles it.
    const target = { x: Math.round(ready.x - 96), y: Math.round(ready.y) };
    if (!spec.reports) await emit(target.x, target.y);
    const replay = spec.reports ? { descriptor, reports } : await json(file);
    await writeFile(file, JSON.stringify({ ...replay, targetX: target.x, targetY: target.y, targetPID: ready.pid }));
    await run('open', ['-n', app, '--args', '--replay-touch', file, '--trace', trace]);
    let result = null;
    for (let i = 0; i < (seconds + 8) * 4 && !result; i++) { await sleep(250); result = await json(view); }
    if (!result) throw new Error('the scroll view wrote no result');
    const posted = (await readFile(trace, 'utf8')).split('\n').filter(Boolean).map(line => JSON.parse(line)).filter(r => r.kind === 'posted' && r.type === 22);
    const sum = records => records.reduce((total, r) => total + r.deltaY, 0);
    const row = { replay: spec.text, fingerPhaseY: sum(posted.filter(r => !r.momentumPhase)), momentumPhaseY: sum(posted.filter(r => r.momentumPhase)), viewMovedY: Math.round(result.moved) };
    rows.push(row);
    console.log(JSON.stringify(row));
  }
  await writeFile(path.join(out, 'summary.json'), JSON.stringify(rows, null, 1));
  return rows;
}
