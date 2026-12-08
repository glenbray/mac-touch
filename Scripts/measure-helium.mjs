#!/usr/bin/env node
// Measures what a mac-touch gesture does inside Helium.
//
// It opens a separate, disposable Helium (never the user's own window, never
// Chrome), loads Scripts/measure-page.html and reads the page over DevTools
// before and after each gesture. Gestures come from panel-simulator replays,
// or from real fingers in guided mode.
//
//   node Scripts/measure-helium.mjs replay flick nudge:top overscroll,two-tap@0.065:top
//   node Scripts/measure-helium.mjs native flick flick,tap@0.15
//   node Scripts/measure-helium.mjs guided
//   node Scripts/measure-helium.mjs probe
//
// A replay is written as scenario[,scenario...][@gap][:place]. The gap is the
// pause in seconds between the scenarios of a list. Places: page (default,
// the middle of the page), top, text, tap, side, wide. A path to a recorded
// capture (*.json) in place of a scenario replays each of its gestures.
// Native mode plays the same replays into a plain AppKit scroll view instead
// of Helium and reports how far the view moved.
//
// Options: --out DIR (default: a new directory under the system temp dir;
// keep it out of Documents, Desktop and Downloads, where the app stops at a
// macOS privacy prompt when it reads the replay file),
// --port N, --profile DIR, --app PATH (another build of MacTouch.app),
// --scale N (page zoom before a replay), --keep (leave Helium open), and for
// guided mode --steps a,b, --wait SECONDS and --start-now (no tap to start).
// Build the app and the simulator first:
// Scripts/build-app.sh && swift build --product panel-simulator

import { mkdir, mkdtemp, readFile, writeFile, rm } from 'node:fs/promises';
import { fileURLToPath, pathToFileURL } from 'node:url';
import path from 'node:path';
import os from 'node:os';
import { sleep, run, openHelium, openPage, contentOrigin, band, prepare } from './measure/browser.mjs';
import { summarise, traceSummary } from './measure/metrics.mjs';
import { guidedMode } from './measure/guided.mjs';
import { nativeMode } from './measure/native.mjs';

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const args = process.argv.slice(2);
const option = (name, fallback) => { const i = args.indexOf(name); return i >= 0 && i + 1 < args.length ? args.splice(i, 2)[1] : fallback; };
const flag = name => { const i = args.indexOf(name); if (i >= 0) args.splice(i, 1); return i >= 0; };
const port = Number(option('--port', 19222));
const profile = option('--profile', '/tmp/mac-touch-helium');
const startScale = Number(option('--scale', 1));
const keep = flag('--keep');
const cursorAway = flag('--cursor-away');
const waitSeconds = Number(option('--wait', 3 * 3600));
const startNow = flag('--start-now');
const only = option('--steps', null);
const outOption = option('--out', null);
const app = path.resolve(option('--app', path.join(root, '.build/MacTouch.app')));
const pageURL = pathToFileURL(path.join(root, 'Scripts/measure-page.html')).href;
const mode = args.shift();
const helium = { port, profile, pageURL };

const startsDownward = new Set(['reverse', 'overscroll', 'nudge-down']);
const pinches = new Set(['pinch', 'pinch-in', 'pinch-one']);
const oneFinger = new Set(['tap', 'long-press', 'hold-drag']);

// Where the first contact of a replay lands, in screen coordinates. The second
// finger of the simulator is 192 px to the right on a 1920 px wide panel.
async function targetFor(page, origin, place, first) {
  const view = await page.evaluate('({ width: innerWidth, height: innerHeight })');
  const box = place === 'page' || place === 'top' ? { x: 0, y: 0, ...view } : await page.evaluate("__mt.rect('#" + place + "')");
  const centre = { x: box.x + box.width / 2, y: Math.min(box.y + box.height / 2, view.height - 140) };
  const dx = oneFinger.has(first) ? 0 : pinches.has(first) ? -192 : -96;
  const dy = pinches.has(first) || oneFinger.has(first) || place !== 'page' && place !== 'top' && place !== 'text' ? 0 : startsDownward.has(first) ? -110 : 110;
  return { x: Math.round(origin.x + centre.x + dx), y: Math.round(origin.y + centre.y + dy) };
}

// A recorded capture is an array of {time, reportID, bytes} like the guided
// fixtures in Tests. Touches closer than 0.1 s belong to one gesture.
async function recordedGestures(file) {
  const reports = JSON.parse(await readFile(file, 'utf8')).filter(r => typeof r.bytes === 'string')
    .map(r => ({ time: r.time, bytes: [...Buffer.from(r.bytes, 'hex')] }));
  const gestures = [];
  for (const report of reports) {
    if (gestures.length && report.time - gestures.at(-1).at(-1).time < 0.1) gestures.at(-1).push(report); else gestures.push([report]);
  }
  return gestures;
}

const simulatorPath = async () => path.join((await run('swift', ['build', '--package-path', root, '--show-bin-path'])).stdout.trim(), 'panel-simulator');
const descriptorBase64 = async () => (await readFile(path.join(root, 'Sources/PanelSimulator/Fixtures/sis-descriptor.bin'))).toString('base64');

// The replays named on the command line. In Helium a recorded gesture plays
// where it was made, so its first contact needs no shift.
async function replaySpecs(display) {
  if (!args.length) throw new Error(mode + ' needs at least one scenario');
  const specs = [];
  for (const text of args) {
    const [rest, place = 'page'] = text.split(':'), [names, gap = '0.6'] = rest.split('@');
    if (!names.endsWith('.json')) { specs.push({ text, label: names.replaceAll(',', '+'), names: names.split(','), gap: Number(gap), place }); continue; }
    for (const [number, reports] of (await recordedGestures(names)).entries()) {
      const touch = reports.find(r => r.bytes[61] > 0)?.bytes;
      if (!touch) continue;
      const target = display && { x: Math.round((touch[3] | touch[4] << 8) / 4095 * display.width), y: Math.round((touch[5] | touch[6] << 8) / 4095 * display.height) };
      specs.push({ text: path.basename(names, '.json') + '#' + number + ':' + place, label: path.basename(names, '.json') + '-' + number, reports, target, place });
    }
  }
  return specs;
}

async function replayMode(out) {
  const simulator = await simulatorPath(), descriptor = await descriptorBase64();
  const { browser, pid } = await openHelium(helium);
  const page = await openPage(browser, pageURL, s => ({ left: s.left + 200, top: s.top + 30, width: Math.min(1500, s.width - 400), height: s.height - 60 }));
  const specs = await replaySpecs(await page.evaluate('({ width: screen.width, height: screen.height })'));
  const rows = [];
  for (const [index, spec] of specs.entries()) {
    await page.front();
    await prepare(page, spec.place, startScale);
    const origin = await contentOrigin(page), target = spec.target || await targetFor(page, origin, spec.place, spec.names[0]);
    const file = path.join(out, index + '-' + spec.label + '.json'), trace = file.replace(/\.json$/, '.trace.jsonl');
    if (spec.reports) await writeFile(file, JSON.stringify({ descriptor, reports: spec.reports, targetX: target.x, targetY: target.y }));
    else await run(simulator, ['--emit', file, '--scenario', spec.names.join(','), '--gap', String(spec.gap), '--target-x', String(target.x), '--target-y', String(target.y)]);
    const replay = JSON.parse(await readFile(file, 'utf8'));
    replay.targetPID = pid;
    replay.cursorAway = cursorAway;
    await writeFile(file, JSON.stringify(replay));
    // The page keeps its context menu shut. An open one takes the wheel events of every replay after it.
    await page.evaluate('__mt.blockMenu = true; __mt.reset()');
    const before = await page.evaluate('__mt.dump()');
    // The app writes its state next to the replay file and quits by itself.
    // Waiting on that file works where "open -W" cannot block on the app.
    const state = async () => JSON.parse(await readFile(file + '.result.json', 'utf8').catch(() => '{"status":"starting"}'));
    for (const stale of [file + '.result.json', trace]) await rm(stale, { force: true });
    await run('open', ['-n', app, '--args', '--replay-touch', file, '--trace', trace]);
    const deadline = Date.now() + (replay.reports.at(-1).time - replay.reports[0].time + 25) * 1000, bands = [];
    let result = await state();
    while ((result.status === 'starting' || result.status === 'running') && Date.now() < deadline) {
      if (spec.place === 'top') bands.push(await band(page));
      await sleep(150);
      result = await state();
    }
    await sleep(700);
    const after = await page.evaluate('__mt.dump()');
    const seen = bands.filter(b => b !== null);
    const row = { replay: spec.text, status: result.status + (result.error ? ' (' + result.error + ')' : ''), lateMs: result.lateMs, ...summarise(before, after),
                  bandMax: seen.length ? Math.max(...seen) : null, bandEnd: spec.place === 'top' ? await band(page) : null, ...await traceSummary(trace) };
    rows.push(row);
    await writeFile(path.join(out, index + '-' + spec.label + '.measure.json'), JSON.stringify({ spec: { ...spec, reports: undefined }, target, origin, row, before, after, bands }, null, 1));
    console.log(JSON.stringify(row));
  }
  await writeFile(path.join(out, 'summary.json'), JSON.stringify(rows, null, 1));
  if (!keep) await browser.send('Browser.close').catch(() => {});
  return rows;
}

// Checks the plumbing without posting a single event: where the page is on
// screen, whether page zoom can be set, and what the band reading is at rest.
async function probeMode() {
  const { browser, pid } = await openHelium(helium);
  const page = await openPage(browser, pageURL, s => ({ left: s.left + 200, top: s.top + 30, width: Math.min(1500, s.width - 400), height: s.height - 60 }));
  await page.front();
  await prepare(page, 'top', 2);
  const zoomed = await page.evaluate('visualViewport.scale');
  await prepare(page, 'top', 1);
  const origin = await contentOrigin(page), targets = {};
  for (const place of ['page', 'top', 'text', 'tap', 'side', 'wide']) targets[place] = await targetFor(page, origin, place, 'flick');
  console.log(JSON.stringify({ pid, origin, scaleAfterSettingTwo: zoomed, bandAtRest: await band(page), targets }, null, 1));
  if (!keep) await browser.send('Browser.close').catch(() => {});
}

const out = outOption || await mkdtemp(path.join(os.tmpdir(), 'mac-touch-measure-'));
await mkdir(out, { recursive: true });
if (mode === 'replay') await replayMode(out);
else if (mode === 'native') await nativeMode(out, { app, simulator: await simulatorPath(), descriptor: await descriptorBase64(), specs: await replaySpecs(null) });
else if (mode === 'guided') await guidedMode(out, { ...helium, app, keep, only, waitSeconds, startNow });
else if (mode === 'probe') await probeMode();
else { console.error('usage: measure-helium.mjs replay <scenario...> | native <scenario...> | guided [--steps a,b] | probe'); process.exit(2); }
console.log('results in ' + out);
process.exit(0);
