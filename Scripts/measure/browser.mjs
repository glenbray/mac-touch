// Helium over DevTools: the connection, the test page window, and screenshots.
// Used by Scripts/measure-helium.mjs.

import { execFile } from 'node:child_process';
import { promisify } from 'node:util';
import { inflateSync } from 'node:zlib';

export const sleep = ms => new Promise(resolve => setTimeout(resolve, ms));
export const run = (command, argv) => promisify(execFile)(command, argv, { maxBuffer: 64 << 20 });

export class CDP {
  constructor(socket) {
    this.socket = socket; this.next = 0; this.pending = new Map();
    socket.addEventListener('message', event => {
      const message = JSON.parse(event.data), waiter = this.pending.get(message.id);
      if (!waiter) return;
      this.pending.delete(message.id);
      if (message.error) waiter.reject(new Error(message.error.message)); else waiter.resolve(message.result);
    });
  }
  static connect(url) {
    return new Promise((resolve, reject) => {
      const socket = new WebSocket(url);
      socket.addEventListener('open', () => resolve(new CDP(socket)), { once: true });
      socket.addEventListener('error', () => reject(new Error('cannot connect to ' + url)), { once: true });
    });
  }
  send(method, params = {}, sessionId) {
    const id = ++this.next;
    this.socket.send(JSON.stringify(sessionId ? { id, method, params, sessionId } : { id, method, params }));
    return new Promise((resolve, reject) => this.pending.set(id, { resolve, reject }));
  }
}

// Screenshots come back as PNG. Only 8-bit RGB and RGBA are needed here.
export function decodePNG(buffer) {
  let offset = 8, width = 0, height = 0, channels = 0;
  const parts = [];
  while (offset < buffer.length) {
    const length = buffer.readUInt32BE(offset), type = buffer.toString('latin1', offset + 4, offset + 8);
    const data = buffer.subarray(offset + 8, offset + 8 + length);
    if (type === 'IHDR') {
      width = data.readUInt32BE(0); height = data.readUInt32BE(4); channels = { 2: 3, 6: 4 }[data[9]];
      if (data[8] !== 8 || !channels || data[12] !== 0) throw new Error('unsupported PNG format');
    } else if (type === 'IDAT') parts.push(data);
    offset += 12 + length;
  }
  const raw = inflateSync(Buffer.concat(parts)), stride = width * channels, pixels = Buffer.alloc(stride * height);
  for (let y = 0; y < height; y++) {
    const filter = raw[y * (stride + 1)], line = y * (stride + 1) + 1, row = y * stride;
    for (let i = 0; i < stride; i++) {
      const a = i >= channels ? pixels[row + i - channels] : 0, b = y ? pixels[row - stride + i] : 0;
      const c = y && i >= channels ? pixels[row - stride + i - channels] : 0;
      let predicted = 0;
      if (filter === 1) predicted = a; else if (filter === 2) predicted = b; else if (filter === 3) predicted = (a + b) >> 1;
      else if (filter === 4) { const p = a + b - c, pa = Math.abs(p - a), pb = Math.abs(p - b), pc = Math.abs(p - c); predicted = pa <= pb && pa <= pc ? a : pb <= pc ? b : c; }
      pixels[row + i] = (raw[line + i] + predicted) & 255;
    }
  }
  return { width, height, channels, pixels };
}

// Rows above the red strip that starts the page. With the page at its top the
// strip sits on row 0, unless an overscroll stretch is holding the page down.
export function topBand(image) {
  const x = Math.floor(image.width / 2);
  for (let y = 0; y < image.height; y++) {
    const i = (y * image.width + x) * image.channels;
    if (image.pixels[i] > 150 && image.pixels[i + 1] < 80 && image.pixels[i + 2] < 80) return y;
  }
  return null;
}

// Opens the separate Helium, or joins it when it is already running.
export async function openHelium({ port, profile, pageURL }) {
  const base = 'http://127.0.0.1:' + port;
  const version = async () => { try { return await (await fetch(base + '/json/version')).json(); } catch { return null; } };
  let info = await version();
  if (!info) {
    await run('open', ['-na', 'Helium', '--args', '--remote-debugging-port=' + port, '--user-data-dir=' + profile, '--no-first-run', '--no-default-browser-check', pageURL]);
    for (let i = 0; i < 150 && !info; i++) { await sleep(200); info = await version(); }
    if (!info) throw new Error('Helium did not open DevTools on port ' + port);
  }
  const browser = await CDP.connect(info.webSocketDebuggerUrl);
  const pid = (await browser.send('SystemInfo.getProcessInfo')).processInfo.find(p => p.type === 'browser').id;
  const executable = (await run('ps', ['-o', 'comm=', '-p', String(pid)])).stdout.trim();
  if (!executable.includes('/Helium.app/')) throw new Error('port ' + port + ' belongs to ' + executable + ', not Helium');
  return { browser, pid };
}

export async function openPage(browser, url, bounds) {
  let target = (await browser.send('Target.getTargets')).targetInfos.find(t => t.type === 'page' && t.url === url);
  const targetId = target ? target.targetId : (await browser.send('Target.createTarget', { url, newWindow: true })).targetId;
  const { sessionId } = await browser.send('Target.attachToTarget', { targetId, flatten: true });
  const send = (method, params) => browser.send(method, params, sessionId);
  const evaluate = async expression => {
    const reply = await send('Runtime.evaluate', { expression, returnByValue: true, awaitPromise: true });
    if (reply.exceptionDetails) throw new Error(reply.exceptionDetails.exception?.description || reply.exceptionDetails.text);
    return reply.result.value;
  };
  for (let i = 0; i < 100 && !(await evaluate("typeof __mt === 'object'").catch(() => false)); i++) await sleep(100);
  const { windowId } = await browser.send('Browser.getWindowForTarget', { targetId });
  const normal = () => browser.send('Browser.setWindowBounds', { windowId, bounds: { windowState: 'normal' } });
  await normal();
  const screen = await evaluate('({ left: screen.availLeft, top: screen.availTop, width: screen.availWidth, height: screen.availHeight })');
  // A double-click on a title bar maximises the window; layout puts it back.
  const layout = async () => { await normal(); await browser.send('Browser.setWindowBounds', { windowId, bounds: bounds(screen) }); };
  await layout();
  await sleep(400);
  const front = async () => { await browser.send('Target.activateTarget', { targetId }); await send('Page.bringToFront'); await sleep(250); };
  return { targetId, send, evaluate, front, layout };
}

// Screen position of the page's top-left corner, taken from a synthetic mouse
// move, which the browser stamps with both page and screen coordinates.
export async function contentOrigin(page) {
  await page.evaluate('__mt.mouse = []');
  await page.send('Input.dispatchMouseEvent', { type: 'mouseMoved', x: 40, y: 40 });
  await sleep(100);
  const move = await page.evaluate('__mt.mouse.at(-1) || null');
  const fallback = await page.evaluate('({ x: screenX + (outerWidth - innerWidth) / 2, y: screenY + outerHeight - innerHeight })');
  return move ? { x: move[1] - move[3], y: move[2] - move[4], fallback } : { ...fallback, fallback };
}

export async function band(page) {
  const shot = await page.send('Page.captureScreenshot', { format: 'png' });
  return topBand(decodePNG(Buffer.from(shot.data, 'base64')));
}

// Puts the page in a known state before a gesture.
export async function prepare(page, place, scale) {
  await page.send('Emulation.setPageScaleFactor', { pageScaleFactor: scale });
  const top = place === 'page' ? 6000 : 0;
  await page.evaluate('scrollTo(0, ' + top + "); document.getElementById('side').scrollTop = 600; document.getElementById('wide').scrollLeft = 2000; history.replaceState(null, '', location.pathname + location.search); __mt.reset()");
  await sleep(300);
  await page.evaluate('__mt.reset()');
}

