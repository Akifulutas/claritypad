import { spawn, execFileSync } from 'node:child_process';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';

export class ContractMissingError extends Error {
  constructor(message, selector = '') {
    super(message);
    this.name = 'ContractMissingError';
    this.classification = 'MISSING_CONTRACT';
    this.selector = selector;
  }
}

export class PageHealthError extends Error {
  constructor(message, details = {}) {
    super(message);
    this.name = 'PageHealthError';
    this.classification = 'PAGE_ERROR';
    this.details = details;
  }
}

export class TimeoutError extends Error {
  constructor(message) {
    super(message);
    this.name = 'TimeoutError';
    this.classification = 'TIMEOUT';
  }
}

export class EnvOfflineError extends Error {
  constructor(message) {
    super(message);
    this.name = 'EnvOfflineError';
    this.classification = 'ENV_CDN_OFFLINE';
  }
}

const activeResources = new Set();
let hooksInstalled = false;

function cleanupSyncResource(res) {
  try {
    if (res.proc && !res.proc.killed) {
      res.proc.kill('SIGKILL');
    }
  } catch {}
  try {
    if (res.dir) {
      fs.rmSync(res.dir, { recursive: true, force: true });
    }
  } catch {}
}

function ensureCleanupHooks() {
  if (hooksInstalled) return;
  hooksInstalled = true;
  const cleanupAll = () => {
    for (const res of Array.from(activeResources)) {
      cleanupSyncResource(res);
      activeResources.delete(res);
    }
  };
  process.once('exit', cleanupAll);
  process.once('SIGINT', () => {
    cleanupAll();
    process.exit(130);
  });
  process.once('SIGTERM', () => {
    cleanupAll();
    process.exit(143);
  });
}

function getPlaywrightCacheDirs() {
  const home = os.homedir();
  const candidates = [
    path.join(home, 'Library', 'Caches', 'ms-playwright'),
    path.join(home, '.cache', 'ms-playwright'),
  ];
  return candidates.filter(dir => fs.existsSync(dir));
}

function findNewestPlaywrightRevision(cacheDir, prefix) {
  let entries;
  try {
    entries = fs.readdirSync(cacheDir, { withFileTypes: true });
  } catch {
    return [];
  }
  return entries
    .filter(e => e.isDirectory() && e.name.startsWith(prefix))
    .map(e => ({
      name: e.name,
      rev: Number.parseInt(e.name.slice(prefix.length), 10) || 0,
      fullPath: path.join(cacheDir, e.name),
    }))
    .sort((a, b) => b.rev - a.rev);
}

export function discoverBrowser({ headed = false } = {}) {
  const envPath = process.env.CHROME_PATH;
  if (envPath && fs.existsSync(envPath)) {
    const isShell = path.basename(envPath).includes('headless-shell') || path.basename(envPath).includes('headless_shell');
    return { executablePath: envPath, isHeadlessShell: isShell };
  }

  const cacheDirs = getPlaywrightCacheDirs();

  if (!headed) {
    for (const cacheDir of cacheDirs) {
      const shells = findNewestPlaywrightRevision(cacheDir, 'chromium_headless_shell-');
      for (const s of shells) {
        const shellCandidates = [
          path.join(s.fullPath, 'chrome-headless-shell-mac-arm64', 'chrome-headless-shell'),
          path.join(s.fullPath, 'chrome-headless-shell-mac-x64', 'chrome-headless-shell'),
          path.join(s.fullPath, 'chrome-headless-shell-linux', 'chrome-headless-shell'),
          path.join(s.fullPath, 'chrome-headless-shell-linux', 'headless_shell'),
        ];
        for (const bin of shellCandidates) {
          if (fs.existsSync(bin)) {
            return { executablePath: bin, isHeadlessShell: true };
          }
        }
      }
    }
  }

  for (const cacheDir of cacheDirs) {
    const chromes = findNewestPlaywrightRevision(cacheDir, 'chromium-');
    for (const c of chromes) {
      const chromeCandidates = [
        path.join(c.fullPath, 'chrome-mac-arm64', 'Google Chrome for Testing.app', 'Contents', 'MacOS', 'Google Chrome for Testing'),
        path.join(c.fullPath, 'chrome-mac-x64', 'Google Chrome for Testing.app', 'Contents', 'MacOS', 'Google Chrome for Testing'),
        path.join(c.fullPath, 'chrome-mac', 'Google Chrome for Testing.app', 'Contents', 'MacOS', 'Google Chrome for Testing'),
        path.join(c.fullPath, 'chrome-linux', 'chrome'),
      ];
      for (const bin of chromeCandidates) {
        if (fs.existsSync(bin)) {
          return { executablePath: bin, isHeadlessShell: false };
        }
      }
    }
  }

  const systemCandidates = [
    '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome',
    '/Applications/Chromium.app/Contents/MacOS/Chromium',
    '/usr/bin/google-chrome',
    '/usr/bin/chromium',
    '/usr/bin/chromium-browser',
  ];
  for (const bin of systemCandidates) {
    if (fs.existsSync(bin)) {
      return { executablePath: bin, isHeadlessShell: false };
    }
  }

  for (const cmd of ['google-chrome', 'chromium', 'chromium-browser']) {
    try {
      const resolved = execFileSync('which', [cmd], { encoding: 'utf8', stdio: ['ignore', 'pipe', 'ignore'] }).trim();
      if (resolved && fs.existsSync(resolved)) {
        return { executablePath: resolved, isHeadlessShell: false };
      }
    } catch {}
  }

  throw new Error('No Chromium/Chrome binary found. Set CHROME_PATH or install Playwright Chromium.');
}

class CdpClient {
  constructor(ws) {
    this.ws = ws;
    this.nextId = 1;
    this.pending = new Map();
    this.browserListeners = new Map();
    this.sessionListeners = new Map();
    this.closed = false;

    ws.addEventListener('message', event => {
      let msg;
      try {
        msg = JSON.parse(typeof event.data === 'string' ? event.data : String(event.data));
      } catch {
        return;
      }

      if (msg.id !== undefined) {
        const entry = this.pending.get(msg.id);
        if (!entry) return;
        this.pending.delete(msg.id);
        if (msg.error) {
          const err = new Error(`CDP ${entry.method} failed (${msg.error.code}): ${msg.error.message}`);
          err.cdpCode = msg.error.code;
          entry.reject(err);
        } else {
          entry.resolve(msg.result || {});
        }
        return;
      }

      if (msg.method) {
        if (msg.sessionId) {
          const sMap = this.sessionListeners.get(msg.sessionId);
          const list = sMap && sMap.get(msg.method);
          if (list) {
            for (const fn of Array.from(list)) {
              try { fn(msg.params || {}); } catch {}
            }
          }
        } else {
          const list = this.browserListeners.get(msg.method);
          if (list) {
            for (const fn of Array.from(list)) {
              try { fn(msg.params || {}); } catch {}
            }
          }
        }
      }
    });

    ws.addEventListener('close', evt => {
      const wasExpectedClose = this.closed;
      this.closed = true;
      const suffix = !wasExpectedClose && evt ? ` (code=${evt.code}, wasClean=${Boolean(evt.wasClean)}${evt.reason ? `, reason=${evt.reason}` : ''})` : '';
      for (const [, entry] of this.pending) {
        entry.reject(new Error(`CDP WebSocket closed before ${entry.method} completed${suffix}`));
      }
      this.pending.clear();
    });
  }

  send(method, params = {}, sessionId = undefined) {
    if (this.closed || this.ws.readyState !== WebSocket.OPEN) {
      return Promise.reject(new Error(`CDP WebSocket is not open for ${method}`));
    }
    const id = this.nextId++;
    const payload = { id, method, params };
    if (sessionId) payload.sessionId = sessionId;
    return new Promise((resolve, reject) => {
      this.pending.set(id, { resolve, reject, method });
      this.ws.send(JSON.stringify(payload));
    });
  }

  onBrowser(method, fn) {
    if (!this.browserListeners.has(method)) this.browserListeners.set(method, new Set());
    this.browserListeners.get(method).add(fn);
    return () => this.browserListeners.get(method)?.delete(fn);
  }

  onSession(sessionId, method, fn) {
    if (!this.sessionListeners.has(sessionId)) this.sessionListeners.set(sessionId, new Map());
    const sMap = this.sessionListeners.get(sessionId);
    if (!sMap.has(method)) sMap.set(method, new Set());
    sMap.get(method).add(fn);
    return () => sMap.get(method)?.delete(fn);
  }

  clearSession(sessionId) {
    this.sessionListeners.delete(sessionId);
  }

  close() {
    this.closed = true;
    try { this.ws.close(); } catch {}
  }
}

export const VIRTUAL_CLOCK_INIT_SCRIPT = `(() => {
  if (window.__e2eVirtualClockInstalled) return;
  window.__e2eVirtualClockInstalled = true;
  const OrigDate = window.Date;
  const origNow = OrigDate.now.bind(OrigDate);
  const origSetTimeout = window.setTimeout.bind(window);
  const origClearTimeout = window.clearTimeout.bind(window);
  let offsetMs = 0;
  let seq = 1;
  const activeTimers = new Map();

  function virtualNow() {
    return origNow() + offsetMs;
  }

  OrigDate.now = virtualNow;

  window.setTimeout = function(fn, delay = 0, ...args) {
    const ms = Math.max(0, Number(delay) || 0);
    if (typeof fn !== 'function') {
      return origSetTimeout(fn, ms, ...args);
    }
    const id = seq++;
    const fireAt = virtualNow() + ms;
    const entry = { fn, args, fireAt, realId: null, cancelled: false };
    activeTimers.set(id, entry);
    entry.realId = origSetTimeout(() => {
      if (entry.cancelled) return;
      activeTimers.delete(id);
      fn(...args);
    }, ms);
    return id;
  };

  window.clearTimeout = function(id) {
    const entry = activeTimers.get(id);
    if (entry) {
      entry.cancelled = true;
      activeTimers.delete(id);
      if (entry.realId !== null) origClearTimeout(entry.realId);
      return;
    }
    origClearTimeout(id);
  };

  window.__e2eAdvanceClock = function(ms) {
    const delta = Math.max(0, Number(ms) || 0);
    offsetMs += delta;
    const targetNow = virtualNow();
    const due = [];
    for (const [id, entry] of activeTimers.entries()) {
      if (!entry.cancelled && entry.fireAt <= targetNow) {
        due.push([id, entry]);
      }
    }
    due.sort((a, b) => a[1].fireAt - b[1].fireAt);
    for (const [id, entry] of due) {
      if (entry.cancelled || !activeTimers.has(id)) continue;
      entry.cancelled = true;
      activeTimers.delete(id);
      if (entry.realId !== null) origClearTimeout(entry.realId);
      entry.fn(...entry.args);
    }
    return targetNow;
  };
})();`;

export const STORAGE_QUOTA_INIT_SCRIPT = `(() => {
  if (window.__e2eStorageQuotaInstalled) return;
  window.__e2eStorageQuotaInstalled = true;
  window.__e2eFailStorageQuota = false;
  const origSetItem = Storage.prototype.setItem;
  Storage.prototype.setItem = function(key, value) {
    if (window.__e2eFailStorageQuota) {
      throw new DOMException('QuotaExceededError: simulated storage limit reached', 'QuotaExceededError');
    }
    return origSetItem.call(this, key, value);
  };
  if (typeof IDBObjectStore !== 'undefined' && IDBObjectStore.prototype) {
    const origPut = IDBObjectStore.prototype.put;
    const origAdd = IDBObjectStore.prototype.add;
    IDBObjectStore.prototype.put = function(...args) {
      if (window.__e2eFailStorageQuota) {
        throw new DOMException('QuotaExceededError: simulated storage limit reached', 'QuotaExceededError');
      }
      return origPut.apply(this, args);
    };
    IDBObjectStore.prototype.add = function(...args) {
      if (window.__e2eFailStorageQuota) {
        throw new DOMException('QuotaExceededError: simulated storage limit reached', 'QuotaExceededError');
      }
      return origAdd.apply(this, args);
    };
  }
})();`;

const KEY_DEFS = {
  Enter: { key: 'Enter', code: 'Enter', windowsVirtualKeyCode: 13 },
  Escape: { key: 'Escape', code: 'Escape', windowsVirtualKeyCode: 27 },
  Backspace: { key: 'Backspace', code: 'Backspace', windowsVirtualKeyCode: 8 },
  Delete: { key: 'Delete', code: 'Delete', windowsVirtualKeyCode: 46 },
  Tab: { key: 'Tab', code: 'Tab', windowsVirtualKeyCode: 9 },
  ArrowUp: { key: 'ArrowUp', code: 'ArrowUp', windowsVirtualKeyCode: 38 },
  ArrowDown: { key: 'ArrowDown', code: 'ArrowDown', windowsVirtualKeyCode: 40 },
  ArrowLeft: { key: 'ArrowLeft', code: 'ArrowLeft', windowsVirtualKeyCode: 37 },
  ArrowRight: { key: 'ArrowRight', code: 'ArrowRight', windowsVirtualKeyCode: 39 },
  F2: { key: 'F2', code: 'F2', windowsVirtualKeyCode: 113 },
  '\\': { key: '\\', code: 'Backslash', windowsVirtualKeyCode: 220 },
  Backslash: { key: '\\', code: 'Backslash', windowsVirtualKeyCode: 220 },
  ' ': { key: ' ', code: 'Space', windowsVirtualKeyCode: 32 },
};

function resolveKeySpec(keyName, modifiers = 0) {
  if (KEY_DEFS[keyName]) {
    return { ...KEY_DEFS[keyName], modifiers };
  }
  if (keyName.length === 1) {
    const upper = keyName.toUpperCase();
    const codePoint = upper.charCodeAt(0);
    if (codePoint >= 65 && codePoint <= 90) {
      const withShift = Boolean(modifiers & 8);
      return {
        key: withShift ? upper : keyName.toLowerCase(),
        code: `Key${upper}`,
        windowsVirtualKeyCode: codePoint,
        modifiers,
      };
    }
    if (codePoint >= 48 && codePoint <= 57) {
      return {
        key: keyName,
        code: `Digit${keyName}`,
        windowsVirtualKeyCode: codePoint,
        modifiers,
      };
    }
    return {
      key: keyName,
      code: '',
      windowsVirtualKeyCode: keyName.charCodeAt(0),
      modifiers,
    };
  }
  return { key: keyName, code: keyName, windowsVirtualKeyCode: 0, modifiers };
}

export class CdpPage {
  constructor({ client, browserContextId, targetId, sessionId, downloadDir }) {
    this.client = client;
    this.browserContextId = browserContextId;
    this.targetId = targetId;
    this.sessionId = sessionId;
    this.downloadDir = downloadDir;
    this.mainFrameId = null;

    this.pageErrors = [];
    this.consoleErrors = [];
    this.dialogs = [];
    this.networkFailures = [];
    this.outboundRequests = [];
    this.downloads = new Map();
    this.fileChooserQueue = [];
    this.fileChooserWaiters = [];
    this.unsubs = [];
    this.closed = false;
  }

  async init({ viewport, initScripts = [] } = {}) {
    await this.send('Page.enable');
    await this.send('Runtime.enable');
    await this.send('DOM.enable');
    await this.send('Network.enable');

    const tree = await this.send('Page.getFrameTree');
    this.mainFrameId = tree?.frameTree?.frame?.id || null;

    try {
      await this.send('Page.setInterceptFileChooserDialog', { enabled: true });
    } catch {}

    this.unsubs.push(
      this.client.onSession(this.sessionId, 'Runtime.exceptionThrown', ev => {
        const desc = ev?.exceptionDetails?.exception?.description
          || ev?.exceptionDetails?.text
          || 'Uncaught runtime exception';
        this.pageErrors.push(desc);
      }),
      this.client.onSession(this.sessionId, 'Runtime.consoleAPICalled', ev => {
        if (ev?.type === 'error') {
          const text = (ev.args || []).map(a => a.value ?? a.description ?? '').join(' ').trim();
          this.consoleErrors.push(text || 'console.error');
        }
      }),
      this.client.onSession(this.sessionId, 'Page.javascriptDialogOpening', async ev => {
        this.dialogs.push({ type: ev.type, message: ev.message });
        try {
          await this.send('Page.handleJavaScriptDialog', { accept: false });
        } catch {}
      }),
      this.client.onSession(this.sessionId, 'Network.requestWillBeSent', ev => {
        const req = ev?.request;
        if (!req?.url) return;
        this.outboundRequests.push({
          url: req.url,
          method: req.method || 'GET',
          type: ev?.type || 'Other',
          timestamp: Date.now(),
        });
      }),
      this.client.onSession(this.sessionId, 'Network.loadingFailed', ev => {
        if (ev?.canceled) return;
        this.networkFailures.push({
          type: ev?.type || 'Other',
          errorText: ev?.errorText || 'Network failure',
        });
      }),
      this.client.onSession(this.sessionId, 'Page.fileChooserOpened', ev => {
        if (this.fileChooserWaiters.length > 0) {
          const resolve = this.fileChooserWaiters.shift();
          resolve(ev);
        } else {
          this.fileChooserQueue.push(ev);
        }
      }),
      this.client.onBrowser('Browser.downloadWillBegin', ev => {
        if (this.mainFrameId && ev.frameId !== this.mainFrameId) return;
        this.downloads.set(ev.guid, {
          guid: ev.guid,
          suggestedFilename: ev.suggestedFilename || 'download',
          url: ev.url || '',
          state: 'inProgress',
          filePath: null,
        });
      }),
      this.client.onBrowser('Browser.downloadProgress', ev => {
        const rec = this.downloads.get(ev.guid);
        if (!rec) return;
        if (ev.filePath) {
          const resolvedFile = path.resolve(ev.filePath);
          const resolvedDir = path.resolve(this.downloadDir);
          if (resolvedFile !== resolvedDir && !resolvedFile.startsWith(resolvedDir + path.sep)) {
            this.downloads.delete(ev.guid);
            return;
          }
          rec.filePath = resolvedFile;
        }
        rec.state = ev.state;
      })
    );

    if (viewport) {
      await this.setViewport(viewport);
    }

    for (const script of initScripts) {
      await this.send('Page.addScriptToEvaluateOnNewDocument', { source: script });
    }
  }

  send(method, params = {}) {
    return this.client.send(method, params, this.sessionId);
  }

  async setViewport({ width, height, mobile = false, deviceScaleFactor = 1, hasTouch = undefined }) {
    await this.send('Emulation.setDeviceMetricsOverride', {
      width,
      height,
      deviceScaleFactor,
      mobile,
    });
    if (typeof hasTouch === 'boolean') {
      await this.setTouchEmulation(hasTouch);
    }
  }

  async setTouchEmulation(enabled = true, maxTouchPoints = 5) {
    const params = { enabled: Boolean(enabled) };
    if (params.enabled) {
      params.maxTouchPoints = Math.max(1, Number(maxTouchPoints) || 5);
    }
    await this.send('Emulation.setTouchEmulationEnabled', params);
  }

  async captureScreenshot({ filePath = null, format = 'png', fullPage = false } = {}) {
    const params = { format };
    if (fullPage) {
      params.captureBeyondViewport = true;
    }
    const res = await this.send('Page.captureScreenshot', params);
    const buf = Buffer.from(res?.data || '', 'base64');
    if (filePath) {
      fs.mkdirSync(path.dirname(filePath), { recursive: true });
      fs.writeFileSync(filePath, buf);
    }
    return buf;
  }

  async tapPoint(x, y) {
    await this.send('Input.dispatchTouchEvent', {
      type: 'touchStart',
      touchPoints: [{ x, y, radiusX: 4, radiusY: 4, force: 1, id: 1 }],
    });
    await this.send('Input.dispatchTouchEvent', {
      type: 'touchEnd',
      touchPoints: [],
    });
  }

  async tapSelector(selector) {
    const pt = await this.getBoxPoint(selector);
    await this.tapPoint(pt.x, pt.y);
  }

  async emulateMedia(media) {
    await this.send('Emulation.setEmulatedMedia', { media });
  }

  async goto(url, timeoutMs = 20000) {
    const loadPromise = this._waitForLoadEvent(timeoutMs);
    const nav = await this.send('Page.navigate', { url });
    if (nav.errorText) {
      throw new Error(`Navigation to ${url} failed: ${nav.errorText}`);
    }
    await loadPromise;
  }

  async reload(timeoutMs = 20000) {
    const loadPromise = this._waitForLoadEvent(timeoutMs);
    await this.send('Page.reload', { ignoreCache: false });
    await loadPromise;
  }

  _waitForLoadEvent(timeoutMs = 20000) {
    return new Promise((resolve, reject) => {
      let done = false;
      const timer = setTimeout(() => {
        if (done) return;
        done = true;
        unsub();
        reject(new TimeoutError(`Timed out waiting for Page.loadEventFired (${timeoutMs}ms)`));
      }, timeoutMs);
      const unsub = this.client.onSession(this.sessionId, 'Page.loadEventFired', () => {
        if (done) return;
        done = true;
        clearTimeout(timer);
        unsub();
        resolve();
      });
    });
  }

  async evaluate(fn, ...args) {
    const expr = typeof fn === 'function'
      ? `(${fn.toString()})(...${JSON.stringify(args)})`
      : String(fn);
    const res = await this.send('Runtime.evaluate', {
      expression: expr,
      awaitPromise: true,
      returnByValue: true,
    });
    if (res.exceptionDetails) {
      const desc = res.exceptionDetails.exception?.description || res.exceptionDetails.text || 'Evaluation error';
      throw new Error(desc);
    }
    return res.result ? res.result.value : undefined;
  }

  async waitFor(fn, { timeoutMs = 10000, intervalMs = 40, label = 'condition' } = {}, ...args) {
    const deadline = Date.now() + timeoutMs;
    let lastErr = null;
    while (Date.now() < deadline) {
      try {
        const val = await this.evaluate(fn, ...args);
        if (val) return val;
      } catch (err) {
        lastErr = err;
      }
      await new Promise(r => setTimeout(r, intervalMs));
    }
    const extra = lastErr ? ` (last error: ${lastErr.message})` : '';
    throw new TimeoutError(`Timed out after ${timeoutMs}ms waiting for ${label}${extra}`);
  }

  async getBoxPoint(selector) {
    const pt = await this.evaluate(sel => {
      const el = document.querySelector(sel);
      if (!el) return { missing: true };
      el.scrollIntoView({ block: 'center', inline: 'center' });
      const r = el.getBoundingClientRect();
      return {
        missing: false,
        width: r.width,
        height: r.height,
        x: r.left + r.width / 2,
        y: r.top + r.height / 2,
      };
    }, selector);
    if (pt.missing) {
      throw new ContractMissingError(`Element not found: ${selector}`, selector);
    }
    if (pt.width <= 0 || pt.height <= 0) {
      throw new Error(`Element has zero bounding box (not visible): ${selector}`);
    }
    return pt;
  }

  async clickPoint(x, y, { button = 'left', clickCount = 1 } = {}) {
    await this.send('Input.dispatchMouseEvent', { type: 'mouseMoved', x, y });
    await this.send('Input.dispatchMouseEvent', { type: 'mousePressed', x, y, button, clickCount });
    await this.send('Input.dispatchMouseEvent', { type: 'mouseReleased', x, y, button, clickCount });
  }

  async clickSelector(selector) {
    const pt = await this.getBoxPoint(selector);
    await this.clickPoint(pt.x, pt.y);
  }

  async dblclickSelector(selector) {
    const pt = await this.getBoxPoint(selector);
    await this.clickPoint(pt.x, pt.y, { clickCount: 1 });
    await this.clickPoint(pt.x, pt.y, { clickCount: 2 });
  }

  async insertText(text) {
    await this.send('Input.insertText', { text: String(text) });
  }

  async pressKey(keyName, modifiers = 0) {
    const spec = resolveKeySpec(keyName, modifiers);
    await this.send('Input.dispatchKeyEvent', {
      type: 'rawKeyDown',
      key: spec.key,
      code: spec.code,
      windowsVirtualKeyCode: spec.windowsVirtualKeyCode,
      nativeVirtualKeyCode: spec.windowsVirtualKeyCode,
      modifiers: spec.modifiers,
    });
    const isModifierCombo = Boolean(modifiers & (1 | 2 | 4));
    if (!isModifierCombo && spec.key.length === 1) {
      await this.send('Input.dispatchKeyEvent', {
        type: 'char',
        text: spec.key,
        unmodifiedText: spec.key,
        key: spec.key,
        code: spec.code,
        windowsVirtualKeyCode: spec.windowsVirtualKeyCode,
        modifiers: spec.modifiers,
      });
    } else if (!isModifierCombo && spec.key === 'Enter') {
      await this.send('Input.dispatchKeyEvent', {
        type: 'char',
        text: '\r',
        unmodifiedText: '\r',
        key: 'Enter',
        code: 'Enter',
        windowsVirtualKeyCode: 13,
        modifiers: spec.modifiers,
      });
    }
    await this.send('Input.dispatchKeyEvent', {
      type: 'keyUp',
      key: spec.key,
      code: spec.code,
      windowsVirtualKeyCode: spec.windowsVirtualKeyCode,
      nativeVirtualKeyCode: spec.windowsVirtualKeyCode,
      modifiers: spec.modifiers,
    });
  }

  async setFileInputFiles(selector, files) {
    const absFiles = (Array.isArray(files) ? files : [files]).map(f => path.resolve(f));
    const doc = await this.send('DOM.getDocument', { depth: 1 });
    const res = await this.send('DOM.querySelector', {
      nodeId: doc.root.nodeId,
      selector,
    });
    if (!res || !res.nodeId) {
      throw new ContractMissingError(`File input not found: ${selector}`, selector);
    }
    await this.send('DOM.setFileInputFiles', {
      nodeId: res.nodeId,
      files: absFiles,
    });
  }

  async triggerFileChooser(triggerFn, files, timeoutMs = 5000) {
    const absFiles = (Array.isArray(files) ? files : [files]).map(f => path.resolve(f));
    this.fileChooserQueue.length = 0;

    const chooserPromise = new Promise((resolve, reject) => {
      if (this.fileChooserQueue.length > 0) {
        resolve(this.fileChooserQueue.shift());
        return;
      }
      const timer = setTimeout(() => {
        const idx = this.fileChooserWaiters.indexOf(onChooser);
        if (idx !== -1) this.fileChooserWaiters.splice(idx, 1);
        reject(new TimeoutError(`Timed out waiting for file chooser (${timeoutMs}ms)`));
      }, timeoutMs);
      const onChooser = ev => {
        clearTimeout(timer);
        resolve(ev);
      };
      this.fileChooserWaiters.push(onChooser);
    });

    await triggerFn();
    const chooser = await chooserPromise;
    await this.send('DOM.setFileInputFiles', {
      backendNodeId: chooser.backendNodeId,
      files: absFiles,
    });
  }

  async dispatchOsFileDrop(files, { drop = true, leave = false, x = 400, y = 300 } = {}) {
    const absFiles = (Array.isArray(files) ? files : [files]).map(f => path.resolve(f));
    await this.send('Input.dispatchDragEvent', {
      type: 'dragEnter',
      x,
      y,
      data: { items: [], files: absFiles, dragOperationsMask: 1 },
    });
    await this.send('Input.dispatchDragEvent', {
      type: 'dragOver',
      x,
      y,
      data: { items: [], files: absFiles, dragOperationsMask: 1 },
    });
    if (leave) {
      // Dispatch dragleave cleanly so overlay resets even if dragDepth > 0
      await this.evaluate(() => {
        window.dispatchEvent(new DragEvent('dragleave', { bubbles: true, cancelable: true }));
      });
    }
    if (drop) {
      await this.send('Input.dispatchDragEvent', {
        type: 'drop',
        x,
        y,
        data: { items: [], files: absFiles, dragOperationsMask: 1 },
      });
    }
  }

  async waitForDownload(triggerFn, timeoutMs = 8000) {
    const beforeGuids = new Set(this.downloads.keys());
    await triggerFn();

    const deadline = Date.now() + timeoutMs;
    let targetRec = null;
    while (Date.now() < deadline) {
      for (const [guid, rec] of this.downloads.entries()) {
        if (!beforeGuids.has(guid) && rec.state === 'completed') {
          targetRec = rec;
          break;
        }
      }
      if (targetRec) break;
      await new Promise(r => setTimeout(r, 40));
    }

    if (!targetRec) {
      throw new TimeoutError(`Timed out waiting for browser download (${timeoutMs}ms)`);
    }

    const resolvedDir = path.resolve(this.downloadDir);
    const isInsideDownloadDir = p => {
      if (!p) return false;
      const abs = path.resolve(p);
      return abs === resolvedDir || abs.startsWith(resolvedDir + path.sep);
    };
    const candidates = [
      isInsideDownloadDir(targetRec.filePath) ? targetRec.filePath : null,
      path.join(this.downloadDir, targetRec.guid),
      path.join(this.downloadDir, targetRec.suggestedFilename),
    ].filter(Boolean);

    let diskPath = candidates.find(p => fs.existsSync(p)) || null;
    if (!diskPath) {
      const files = fs.readdirSync(this.downloadDir);
      if (files.length > 0) {
        diskPath = path.join(this.downloadDir, files[0]);
      }
    }
    const content = diskPath ? fs.readFileSync(diskPath, 'utf8') : '';
    return {
      filename: targetRec.suggestedFilename,
      content,
      path: diskPath,
    };
  }

  async advanceVirtualClock(ms) {
    return this.evaluate(delta => {
      if (typeof window.__e2eAdvanceClock !== 'function') {
        throw new Error('Virtual clock init script is not installed on this page');
      }
      return window.__e2eAdvanceClock(delta);
    }, ms);
  }

  async setStorageQuotaFailure(enabled) {
    return this.evaluate(flag => {
      if (!window.__e2eStorageQuotaInstalled) {
        throw new Error('Storage quota mock init script is not installed on this page');
      }
      window.__e2eFailStorageQuota = Boolean(flag);
    }, enabled);
  }

  getOutboundRequests(filterFn = null) {
    return filterFn ? this.outboundRequests.filter(filterFn) : [...this.outboundRequests];
  }

  clearOutboundRequests() {
    this.outboundRequests.length = 0;
  }

  clearHealthIssues() {
    this.pageErrors.length = 0;
    this.consoleErrors.length = 0;
    this.dialogs.length = 0;
    this.networkFailures.length = 0;
  }

  getHealthIssues() {
    return {
      pageErrors: [...this.pageErrors],
      consoleErrors: [...this.consoleErrors],
      dialogs: [...this.dialogs],
      networkFailures: [...this.networkFailures],
    };
  }

  async close() {
    if (this.closed) return;
    this.closed = true;
    for (const unsub of this.unsubs) {
      try { unsub(); } catch {}
    }
    this.unsubs.length = 0;
    this.client.clearSession(this.sessionId);
    try {
      await this.client.send('Target.disposeBrowserContext', { browserContextId: this.browserContextId });
    } catch {}
    try {
      fs.rmSync(this.downloadDir, { recursive: true, force: true });
    } catch {}
  }
}

export class CdpBrowser {
  constructor({ proc, userDataDir, client, wsUrl }) {
    this.proc = proc;
    this.userDataDir = userDataDir;
    this.client = client;
    this.wsUrl = wsUrl;
    this.resourceToken = { proc, dir: userDataDir };
    activeResources.add(this.resourceToken);
    this.closed = false;
  }

  async newContext(options = {}) {
    const downloadDir = fs.mkdtempSync(path.join(os.tmpdir(), 'claritypad-e2e-dl-'));
    const dlToken = { proc: null, dir: downloadDir };
    activeResources.add(dlToken);

    try {
      const { browserContextId } = await this.client.send('Target.createBrowserContext', {
        disposeOnDetach: true,
      });

      await this.client.send('Browser.setDownloadBehavior', {
        behavior: 'allowAndName',
        browserContextId,
        downloadPath: downloadDir,
        eventsEnabled: true,
      });

      const viewport = options.viewport || { width: 1440, height: 900, mobile: false };
      const { targetId } = await this.client.send('Target.createTarget', {
        url: 'about:blank',
        browserContextId,
        width: viewport.width,
        height: viewport.height,
      });

      const { sessionId } = await this.client.send('Target.attachToTarget', {
        targetId,
        flatten: true,
      });

      const initScripts = [];
      if (options.virtualClock) initScripts.push(VIRTUAL_CLOCK_INIT_SCRIPT);
      if (options.storageQuotaMock) initScripts.push(STORAGE_QUOTA_INIT_SCRIPT);
      if (Array.isArray(options.initScripts)) initScripts.push(...options.initScripts);

      const page = new CdpPage({
        client: this.client,
        browserContextId,
        targetId,
        sessionId,
        downloadDir,
      });
      const origClose = page.close.bind(page);
      page.close = async () => {
        await origClose();
        activeResources.delete(dlToken);
      };

      await page.init({ viewport, initScripts });
      return page;
    } catch (err) {
      activeResources.delete(dlToken);
      try { fs.rmSync(downloadDir, { recursive: true, force: true }); } catch {}
      throw err;
    }
  }

  async close() {
    if (this.closed) return;
    this.closed = true;
    try { await this.client.send('Browser.close'); } catch {}
    try { this.client.close(); } catch {}
    await new Promise(resolve => {
      if (this.proc.exitCode !== null || this.proc.killed) {
        resolve();
        return;
      }
      const timer = setTimeout(() => {
        try { this.proc.kill('SIGKILL'); } catch {}
        resolve();
      }, 1500);
      this.proc.once('exit', () => {
        clearTimeout(timer);
        resolve();
      });
      try { this.proc.kill('SIGTERM'); } catch {}
    });
    try { fs.rmSync(this.userDataDir, { recursive: true, force: true }); } catch {}
    activeResources.delete(this.resourceToken);
  }
}

export async function launchBrowser({ headed = false, launchTimeoutMs = 15000 } = {}) {
  ensureCleanupHooks();
  const { executablePath, isHeadlessShell } = discoverBrowser({ headed });
  const userDataDir = fs.mkdtempSync(path.join(os.tmpdir(), 'claritypad-e2e-chrome-'));

  const args = [
    `--user-data-dir=${userDataDir}`,
    '--remote-debugging-port=0',
    '--no-first-run',
    '--no-default-browser-check',
    '--disable-background-networking',
    '--disable-default-apps',
    '--disable-sync',
    '--metrics-recording-only',
    '--mute-audio',
    '--disable-features=Translate',
  ];
  if (!headed) {
    args.push('--disable-gpu');
  }
  if (!headed && !isHeadlessShell) {
    args.push('--headless=new');
  }

  const proc = spawn(executablePath, args, {
    stdio: ['ignore', 'pipe', 'pipe'],
  });
  const bootToken = { proc, dir: userDataDir };
  activeResources.add(bootToken);

  let wsUrl;
  try {
    wsUrl = await new Promise((resolve, reject) => {
      let stderrBuf = '';
      const timer = setTimeout(() => {
        reject(new Error(`Timed out waiting for Chromium DevTools URL. stderr:\n${stderrBuf}`));
      }, launchTimeoutMs);

      const onData = chunk => {
        stderrBuf += chunk.toString();
        const match = stderrBuf.match(/DevTools listening on (ws:\/\/[^\s]+)/);
        if (match) {
          clearTimeout(timer);
          proc.stderr.off('data', onData);
          resolve(match[1]);
        }
      };

      proc.stderr.on('data', onData);
      proc.once('error', err => {
        clearTimeout(timer);
        reject(err);
      });
      proc.once('exit', code => {
        clearTimeout(timer);
        reject(new Error(`Chromium exited prematurely with code ${code}. stderr:\n${stderrBuf}`));
      });
    });

    const ws = new WebSocket(wsUrl);
    await new Promise((resolve, reject) => {
      const timer = setTimeout(() => reject(new Error('CDP WebSocket open timeout')), 10000);
      ws.addEventListener('open', () => { clearTimeout(timer); resolve(); }, { once: true });
      ws.addEventListener('error', err => { clearTimeout(timer); reject(err); }, { once: true });
    });

    const client = new CdpClient(ws);
    activeResources.delete(bootToken);
    return new CdpBrowser({ proc, userDataDir, client, wsUrl });
  } catch (err) {
    cleanupSyncResource(bootToken);
    activeResources.delete(bootToken);
    throw err;
  }
}
