// Turns what the test page and the app trace recorded into numbers.
// Used by Scripts/measure-helium.mjs.

import { readFile } from 'node:fs/promises';

const sum = values => values.reduce((a, b) => a + b, 0);
const round = value => Math.round(value * 100) / 100;

// Splits timestamped events into bursts separated by a pause.
export function bursts(events, pause = 350) {
  const groups = [];
  for (const event of events) {
    if (!groups.length || event[0] - groups.at(-1).at(-1)[0] > pause) groups.push([]);
    groups.at(-1).push(event);
  }
  return groups;
}

export function summarise(before, after) {
  const plain = after.wheel.filter(w => !w[3]), pinch = after.wheel.filter(w => w[3]);
  const page = after.scroll.filter(s => s[1] === 'page');
  let last = before.scrollY;
  const travel = bursts(page).map(group => { const moved = group.at(-1)[3] - last; last = group.at(-1)[3]; return round(moved); });
  return {
    movedY: round(after.scrollY - before.scrollY), movedX: round(after.scrollX - before.scrollX),
    scrollBursts: travel,
    wheelEvents: plain.length, wheelSumY: round(sum(plain.map(w => w[2]))), wheelPeakY: round(Math.max(0, ...plain.map(w => Math.abs(w[2])))),
    wheelMs: plain.length ? Math.round(plain.at(-1)[0] - plain[0][0]) : 0,
    pinchEvents: pinch.length, pinchBursts: bursts(pinch).length, scale: round(after.scale),
    selection: after.selection, clicks: after.counts.click || 0, contextMenus: after.counts.contextmenu || 0, hash: after.hash,
    sideMoved: round(after.sideTop - before.sideTop), wideMoved: round(after.wideLeft - before.wideLeft),
  };
}

// What the app posted, from its trace. A scroll ends on phase 4 when the
// fingers lift without a coast, and on phase 8 (the cancel that follows a
// coast). Any other last phase is a scroll left open, which makes an app hold
// its overscroll stretch.
export async function traceSummary(file) {
  let text; try { text = await readFile(file, 'utf8'); } catch { return null; }
  const records = text.split('\n').filter(Boolean).map(line => JSON.parse(line));
  const scrolls = records.filter(r => r.kind === 'posted' && r.type === 22);
  const lastPhase = scrolls.length ? scrolls.at(-1).phase : null;
  return { postedScrolls: scrolls.length, lastScrollPhase: lastPhase, scrollLeftOpen: scrolls.length > 0 && lastPhase !== 4 && lastPhase !== 8,
           postedOther: records.filter(r => r.kind === 'posted' && r.type !== 22).length };
}

