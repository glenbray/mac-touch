// The guided run of Scripts/measure-helium.mjs: real fingers, one step at a time.

import { writeFile } from 'node:fs/promises';
import path from 'node:path';
import { sleep, run, openHelium, openPage, band, prepare } from './browser.mjs';
import { summarise } from './metrics.mjs';

// Real fingers. Each step shows one instruction in a window of its own, which
// zooming or scrolling the test page cannot move, and records the test page.
const guidedSteps = [
  { id: 'pinch-out', place: 'page', seconds: 18, rezoom: true, text: 'Pinch OUT (spread two fingers) 5 times. Lift between each.' },
  { id: 'pinch-in', place: 'page', scale: 3, seconds: 18, rezoom: true, text: 'Pinch IN (squeeze two fingers) 5 times. Lift between each.' },
  { id: 'nudge', place: 'page', seconds: 16, text: 'Tiny nudges: 5 short two-finger scrolls. Wait a second after each.' },
  { id: 'slow', place: 'page', seconds: 16, text: 'Slow scroll: two fingers slowly up, then slowly down. Twice.' },
  { id: 'flick', place: 'page', seconds: 18, text: '3 fast two-finger flicks. Let each one coast to a stop.' },
  { id: 'flick-again', place: 'page', seconds: 18, text: 'Flick, then flick again while it still coasts. 3 times.' },
  { id: 'edge', place: 'top', seconds: 30, text: 'Page is at the top. Scroll UP past the top 8 times, the way that leaves the grey band.' },
  { id: 'text', place: 'text', seconds: 16, text: 'Two-finger scroll up and down over the text and links. 5 times.' },
  { id: 'two-tap', place: 'top', seconds: 16, text: 'Two-finger TAP on the blue box. 5 times.' },
  { id: 'hold-drag', place: 'text', seconds: 18, text: 'One finger: hold on a word, then drag across the text. 3 times.' },
  { id: 'mouse', place: 'page', seconds: 20, text: 'Only if a mouse is connected: flick, then move the mouse while it coasts. 3 times.' },
];

export async function guidedMode(out, { port, profile, pageURL, app, keep, only, waitSeconds, startNow }) {
  const steps = only ? guidedSteps.filter(step => only.split(',').includes(step.id)) : guidedSteps;
  const { browser } = await openHelium({ port, profile, pageURL });
  const guide = await openPage(browser, pageURL + '?guide=1', s => ({ left: s.left + 20, top: s.top, width: s.width - 40, height: 300 }));
  const page = await openPage(browser, pageURL, s => ({ left: s.left + 20, top: s.top + 305, width: s.width - 40, height: s.height - 310 }));
  const trace = path.join(out, 'guided.trace.jsonl');
  await run('open', ['-n', app, '--args', '--diagnose-touch-until-quit', trace]);
  const show = (title, text, note) => guide.evaluate('__mt.guide(' + JSON.stringify(title) + ',' + JSON.stringify(text) + ',' + JSON.stringify(note) + ')');
  const rows = [];
  try {
    await sleep(2500);
    if (!(await run('pgrep', ['-f', 'mac-touch --diagnose-touch-until-quit']).catch(() => null))) throw new Error('mac-touch did not start touch input: check its permissions and that the panel is connected');
    await guide.front();
    await guide.evaluate('__mt.reset()');
    await show('mac-touch check, about 5 minutes', 'Tap this dark window once with one finger to start.', 'Then do every gesture in the green window below, never in this one. Do not resize or full-screen either window.');
    for (let waited = 0; !startNow && !(await guide.evaluate('(__mt.counts.click || 0) + (__mt.counts.keydown || 0)')); waited++) {
      if (waited > waitSeconds * 2) throw new Error('nobody started the guided run');
      await sleep(500);
    }
    // The instruction window must never cover the test page: a covered page records nothing.
    const arrange = async () => { await guide.layout(); await page.layout(); await page.front(); };
    await page.evaluate('__mt.blockMenu = true');
    await page.evaluate("document.body.insertAdjacentHTML('beforeend', '<div style=\"position:fixed;right:12px;bottom:12px;padding:6px 14px;border-radius:8px;background:#fff;color:#000;font:600 22px system-ui;pointer-events:none;user-select:none\">GESTURES GO IN THIS WINDOW</div>')");
    for (const [index, step] of steps.entries()) {
      await arrange();
      await prepare(page, step.place, step.scale || 1);
      for (let left = 4; left > 0; left--) { await show('Next, step ' + (index + 1) + ' of ' + steps.length + ' (wait)', step.text, 'Starts in ' + left + ' s. Gesture in the green window below, not here.'); await sleep(1000); }
      await page.evaluate('__mt.reset()');
      const before = await page.evaluate('__mt.dump()'), started = Date.now(), bands = [];
      let covered = 0;
      while (Date.now() - started < step.seconds * 1000) {
        if (await page.evaluate("document.visibilityState !== 'visible'")) { covered++; await arrange(); }
        const left = Math.ceil(step.seconds - (Date.now() - started) / 1000);
        await show('GO, step ' + (index + 1) + ' of ' + steps.length, step.text, left + ' s left. Gesture in the green window below.');
        if (step.place === 'top') bands.push([Date.now() - started, await band(page)]);
        // Each pinch starts from the same zoom, so one pinch cannot hide the next at the zoom limit.
        if (step.rezoom && await page.evaluate('visualViewport.scale !== ' + (step.scale || 1) + ' && performance.now() - (__mt.wheel.at(-1)?.[0] ?? 0) > 700')) {
          await page.send('Emulation.setPageScaleFactor', { pageScaleFactor: step.scale || 1 });
        }
        await sleep(step.place === 'top' ? 150 : 300);
      }
      await show('Hands off', 'Hands off for 3 seconds.', '');
      await sleep(3000);
      const after = await page.evaluate('__mt.dump()');
      const bandEnd = step.place === 'top' ? await band(page) : null;
      const row = { step: step.id, covered, ...summarise(before, after), bandMax: bands.length ? Math.max(...bands.map(b => b[1] ?? 0)) : null, bandEnd };
      rows.push(row);
      await writeFile(path.join(out, 'guided-' + step.id + '.json'), JSON.stringify({ step, startedWall: started / 1000, originWall: (await page.evaluate('performance.timeOrigin')) / 1000, row, before, after, bands }, null, 1));
      console.log(JSON.stringify(row));
    }
    await show('Done', 'Done. Thank you.', 'These windows close by themselves.');
    await sleep(2500);
  } finally {
    await run('pkill', ['-TERM', '-f', 'mac-touch --diagnose-touch-until-quit']).catch(() => {});
    await writeFile(path.join(out, 'summary.json'), JSON.stringify(rows, null, 1));
    if (!keep) await browser.send('Browser.close').catch(() => {});
  }
  return rows;
}

