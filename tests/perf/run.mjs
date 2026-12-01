import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { startStaticServer } from '../e2e/helpers/static-server.mjs';
import { launchBrowser } from '../e2e/helpers/cdp-driver.mjs';
import { ClarityPadPage } from '../e2e/helpers/claritypad-page.mjs';
import { buildCorpusPlan, generateDocumentContent, DEFAULT_SEED } from './corpus.mjs';

const __filename = fileURLToPath(import.meta.url);
const __dirname = path.dirname(__filename);
const REPO_ROOT = path.resolve(__dirname, '..', '..');

function parseArgs(argv) {
  const opts = {
    count: 1000,
    seed: DEFAULT_SEED,
    headed: false,
    jsonPath: null,
    mathOutput: null, // optional override ('svg' | 'chtml') for Faz 3 comparison
  };
  for (const arg of argv) {
    if (arg.startsWith('--count=')) {
      const n = Number.parseInt(arg.slice('--count='.length), 10);
      if (Number.isFinite(n) && n >= 1) opts.count = n;
    } else if (arg.startsWith('--seed=')) {
      const s = Number.parseInt(arg.slice('--seed='.length), 10);
      if (Number.isFinite(s)) opts.seed = s;
    } else if (arg === '--headed') {
      opts.headed = true;
    } else if (arg.startsWith('--json=')) {
      opts.jsonPath = path.resolve(arg.slice('--json='.length));
    } else if (arg.startsWith('--math-output=')) {
      opts.mathOutput = arg.slice('--math-output='.length).trim().toLowerCase();
    } else if (arg === '--help' || arg === '-h') {
      console.log('Usage: node tests/perf/run.mjs [--count=1000] [--seed=20261127] [--headed] [--json=<file>] [--math-output=svg|chtml]');
      process.exit(0);
    }
  }
  return opts;
}

const LONGTASK_INIT_SCRIPT = `
(() => {
  window.__perfLongTasks = [];
  window.__perfResetLongTasks = () => { window.__perfLongTasks = []; };
  if (typeof PerformanceObserver === 'function') {
    try {
      const po = new PerformanceObserver((list) => {
        for (const entry of list.getEntries()) {
          window.__perfLongTasks.push({
            startTime: entry.startTime,
            duration: entry.duration,
            name: entry.name || 'longtask',
          });
        }
      });
      po.observe({ entryTypes: ['longtask'] });
    } catch {}
  }
})();
`;

async function getCdpMemoryMetrics(page) {
  await page.send('Performance.enable').catch(() => {});
  const res = await page.send('Performance.getMetrics').catch(() => ({ metrics: [] }));
  const map = {};
  for (const m of res.metrics || []) map[m.name] = m.value;
  const storageEst = await page.evaluate(async () => {
    try {
      if (navigator.storage && typeof navigator.storage.estimate === 'function') {
        const est = await navigator.storage.estimate();
        return { usage: est.usage || 0, quota: est.quota || 0 };
      }
    } catch {}
    return { usage: 0, quota: 0 };
  }).catch(() => ({ usage: 0, quota: 0 }));

  return {
    jsHeapUsedMB: +((map.JSHeapUsedSize || 0) / (1024 * 1024)).toFixed(2),
    jsHeapTotalMB: +((map.JSHeapTotalSize || 0) / (1024 * 1024)).toFixed(2),
    domNodes: Math.round(map.Nodes || 0),
    storageUsageMB: +((storageEst.usage || 0) / (1024 * 1024)).toFixed(2),
    storageQuotaMB: +((storageEst.quota || 0) / (1024 * 1024)).toFixed(2),
  };
}

async function readLongTaskSummary(page) {
  return page.evaluate(() => {
    const tasks = Array.isArray(window.__perfLongTasks) ? window.__perfLongTasks : [];
    let maxMs = 0;
    let totalOver50Ms = 0;
    let countOver50 = 0;
    for (const t of tasks) {
      if (t.duration > maxMs) maxMs = t.duration;
      if (t.duration > 50) {
        countOver50++;
        totalOver50Ms += t.duration;
      }
    }
    return {
      count: tasks.length,
      countOver50,
      maxMs: +maxMs.toFixed(1),
      totalOver50Ms: +totalOver50Ms.toFixed(1),
    };
  });
}

function percentile(values, p) {
  if (!values.length) return 0;
  const sorted = [...values].sort((a, b) => a - b);
  const idx = Math.min(sorted.length - 1, Math.max(0, Math.ceil((p / 100) * sorted.length) - 1));
  return +sorted[idx].toFixed(2);
}

function formatTable(report) {
  const rows = [
    ['Corpus', `${report.corpus.count} files (${report.corpus.totalMB} MB, seed=${report.corpus.seed})`],
    ['Storage Backend', report.storage.backend],
    ['Bulk Import', `${report.import.durationMs} ms | imported=${report.import.importedInMemory}/${report.corpus.count} | maxLT=${report.import.maxLongTaskMs} ms (>50ms: ${report.import.longTasksOver50})`],
    ['Reload Startup', `${report.startup.durationMs} ms | persisted=${report.startup.persistedNotes}/${report.corpus.count} | maxLT=${report.startup.maxLongTaskMs} ms`],
    ['Open 1 MB Note', `firstPaint=${report.open1Mb.firstPaintMs} ms | fullRender=${report.open1Mb.fullRenderMs} ms | maxLT=${report.open1Mb.maxLongTaskMs} ms`],
    ['Open 3 MB Note', `firstPaint=${report.open3Mb.firstPaintMs} ms | fullRender=${report.open3Mb.fullRenderMs} ms | maxLT=${report.open3Mb.maxLongTaskMs} ms`],
    ['3 MB Typing', `avg=${report.typing3Mb.inputToFrameAvgMs} ms | p95=${report.typing3Mb.inputToFrameP95Ms} ms | max=${report.typing3Mb.inputToFrameMaxMs} ms | maxLT=${report.typing3Mb.maxLongTaskMs} ms (>50ms: ${report.typing3Mb.longTasksOver50})`],
    ['Memory & DOM', `heap=${report.memory.jsHeapUsedMB}/${report.memory.jsHeapTotalMB} MB | DOM=${report.memory.domNodes} | storage=${report.memory.storageUsageMB} MB`],
  ];

  const col1 = Math.max(...rows.map(r => r[0].length));
  const col2 = Math.max(...rows.map(r => r[1].length));
  const sep = `+-${'-'.repeat(col1)}-+-${'-'.repeat(col2)}-+`;
  const lines = [sep];
  for (const [k, v] of rows) {
    lines.push(`| ${k.padEnd(col1)} | ${v.padEnd(col2)} |`);
  }
  lines.push(sep);
  return lines.join('\n');
}

async function measureNoteOpenAndRender(page, { noteId, content, expectedHeading, label }) {
  await page.evaluate(() => {
    if (window.__perfResetLongTasks) window.__perfResetLongTasks();
  });

  // Measure open -> first paint frame and open -> full render settle
  const metrics = await page.evaluate(async ({ id, rawContent, heading }) => {
    const t0 = performance.now();
    let firstPaintMs = null;
    const previewEl = document.getElementById('preview');

    const firstPaintPromise = new Promise((resolve) => {
      let resolved = false;
      const check = () => {
        if (resolved) return;
        const text = previewEl ? (previewEl.textContent || '') : '';
        if (text.includes(heading) && previewEl.children.length > 0) {
          resolved = true;
          requestAnimationFrame(() => {
            firstPaintMs = +(performance.now() - t0).toFixed(2);
            resolve(firstPaintMs);
          });
          return;
        }
        requestAnimationFrame(check);
      };
      requestAnimationFrame(check);
      setTimeout(() => {
        if (!resolved) {
          resolved = true;
          firstPaintMs = +(performance.now() - t0).toFixed(2);
          resolve(firstPaintMs);
        }
      }, 120000);
    });

    if (id && typeof selectNote === 'function') {
      await selectNote(id);
    } else {
      const inputEl = document.getElementById('input');
      inputEl.value = rawContent;
      await renderPreview();
    }

    const fullRenderMs = +(performance.now() - t0).toFixed(2);
    await firstPaintPromise;

    return {
      firstPaintMs: firstPaintMs ?? fullRenderMs,
      fullRenderMs,
      previewNodes: previewEl ? previewEl.querySelectorAll('*').length : 0,
      mathContainers: previewEl ? previewEl.querySelectorAll('mjx-container').length : 0,
      mathHosts: previewEl ? previewEl.querySelectorAll('.math-display, .math-inline').length : 0,
    };
  }, { id: noteId, rawContent: content, heading: expectedHeading });

  const lt = await readLongTaskSummary(page);
  return {
    label,
    firstPaintMs: metrics.firstPaintMs,
    fullRenderMs: metrics.fullRenderMs,
    maxLongTaskMs: lt.maxMs,
    longTasksOver50: lt.countOver50,
    previewNodes: metrics.previewNodes,
    mathContainers: metrics.mathContainers,
    mathHosts: metrics.mathHosts,
  };
}

async function measureTyping3Mb(page) {
  await page.evaluate(() => {
    if (window.__perfResetLongTasks) window.__perfResetLongTasks();
  });

  const frameLatencies = await page.evaluate(async () => {
    const wrapEl = document.getElementById('wrap');
    if (wrapEl && wrapEl.classList.contains('reading-only') && typeof setEditorLayout === 'function') {
      setEditorLayout('split', { persist: false, focusEditor: true });
    }
    const inputEl = document.getElementById('input');
    inputEl.focus();
    const samples = [];
    const baseText = inputEl.value;
    // Insert edits near line 12 (visible top paragraph) so incremental block diffing is exercised
    const insertPos = Math.min(baseText.length, Math.max(0, baseText.indexOf('\n\n') + 2));

    for (let i = 0; i < 10; i++) {
      const ch = String.fromCharCode(97 + (i % 26));
      const cur = inputEl.value;
      const pos = insertPos + i;
      const t0 = performance.now();
      inputEl.value = cur.slice(0, pos) + ch + cur.slice(pos);
      inputEl.selectionStart = inputEl.selectionEnd = pos + 1;
      inputEl.dispatchEvent(new Event('input', { bubbles: true }));
      const dt = await new Promise((resolve) => {
        requestAnimationFrame(() => resolve(performance.now() - t0));
      });
      samples.push(+dt.toFixed(2));
      await new Promise((r) => setTimeout(r, 110));
    }

    // Wait for debounce + background save/render to settle so long tasks during editing are captured
    await new Promise((r) => setTimeout(r, 1400));
    return samples;
  });

  const lt = await readLongTaskSummary(page);
  const avg = frameLatencies.length
    ? +(frameLatencies.reduce((a, b) => a + b, 0) / frameLatencies.length).toFixed(2)
    : 0;

  return {
    samples: frameLatencies,
    inputToFrameAvgMs: avg,
    inputToFrameP95Ms: percentile(frameLatencies, 95),
    inputToFrameMaxMs: frameLatencies.length ? +Math.max(...frameLatencies).toFixed(2) : 0,
    maxLongTaskMs: lt.maxMs,
    longTasksOver50: lt.countOver50,
  };
}

async function main() {
  const opts = parseArgs(process.argv.slice(2));
  const plan = buildCorpusPlan({ count: opts.count, seed: opts.seed });

  // Materialize synthetic corpus into temp directory for real browser FileList import
  const tempDir = fs.mkdtempSync(path.join(os.tmpdir(), 'claritypad-perf-'));
  let totalBytes = 0;
  const filePaths = [];
  let canonical1MbDoc = null;
  let canonical3MbDoc = null;

  const genStart = performance.now();
  try {
    for (const item of plan) {
      const content = generateDocumentContent(item);
      const byteLen = Buffer.byteLength(content, 'utf8');
      totalBytes += byteLen;
      const fp = path.join(tempDir, item.fileName);
      fs.writeFileSync(fp, content, 'utf8');
      filePaths.push(fp);
      if (item.role === 'canonical-1mb') canonical1MbDoc = { ...item, content, byteLen };
      if (item.role === 'canonical-3mb') canonical3MbDoc = { ...item, content, byteLen };
    }
    const genMs = +(performance.now() - genStart).toFixed(1);
    const totalMB = +(totalBytes / (1024 * 1024)).toFixed(2);
    console.log(`[PERF] Generated ${plan.length} synthetic .md files (${totalMB} MB) in ${genMs} ms`);

    const serverOptions = {};
    if (opts.mathOutput === 'chtml') {
      // Benchmark-only swap to pinned MathJax 3.2.2 CHTML (verified SRI) for Faz 3 SVG vs CHTML comparison
      serverOptions.transformHtml = (html) => html.replace(
        'src="https://cdn.jsdelivr.net/npm/mathjax@3.2.2/es5/tex-svg-full.js" integrity="sha384-4kE/rQ11E8xT9QgrCBTyvenkuPfQo8rXYQvJZuMgxyPOoUfpatjQPlgdv6V5yhUK"',
        'src="https://cdn.jsdelivr.net/npm/mathjax@3.2.2/es5/tex-chtml-full.js" integrity="sha384-NR8saakDju74wZ6sprPPhEoWbaP3iVtXVJH12mRSiaIgxMdi33mOQj8bnF2WxzY3"'
      );
    }
    const server = await startStaticServer(REPO_ROOT, serverOptions);
    const browser = await launchBrowser({ headed: opts.headed });

    try {
      const page = await browser.newContext({
        viewport: { width: 1440, height: 900, mobile: false },
        initScripts: [LONGTASK_INIT_SCRIPT],
      });
      const app = new ClarityPadPage(page, server.url);

      // 1. Fresh boot & verify CDN scripts (including SRI) loaded cleanly
      await app.open('/');
      await app.waitForLibraries(20000);

      // 2. Bulk import all N files via real #fileInput chooser
      await page.evaluate(() => {
        if (window.__perfResetLongTasks) window.__perfResetLongTasks();
      });

      const importStart = performance.now();
      await page.triggerFileChooser(() => app.click('#emptyImportBtn', 'Import .md button'), filePaths, 15000);

      // Wait for import completion (dataset.importing clears, or workspace populated / quota settled)
      await page.waitFor(() => {
        if (document.body.dataset.importing) return false;
        const ws = typeof getWorkspaceState === 'function' ? getWorkspaceState() : null;
        const toast = document.getElementById('undoToast');
        const hasToast = Boolean(toast && toast.classList.contains('show'));
        return Boolean((ws && ws.notes && ws.notes.length > 0) || hasToast);
      }, { timeoutMs: 240000, label: 'bulk import completion' });

      // Ensure any trailing save dot settles
      await page.waitFor(() => {
        const dot = document.getElementById('saveDot');
        return !document.body.dataset.importing && (!dot || !dot.classList.contains('saving'));
      }, { timeoutMs: 30000, label: 'post-import save idle' }).catch(() => {});

      const bulkImportMs = +(performance.now() - importStart).toFixed(1);
      const importLt = await readLongTaskSummary(page);

      const postImportState = await page.evaluate(() => {
        const ws = typeof getWorkspaceState === 'function' ? getWorkspaceState() : { folders: [], notes: [] };
        return {
          importedInMemory: ws.notes.length,
          folderCount: ws.folders.length,
          storageBackend: typeof window.__clarityStorageBackend === 'string'
            ? window.__clarityStorageBackend
            : 'localStorage',
          toastText: document.getElementById('undoToastMessage')?.textContent || '',
        };
      });

      // 3. Reload startup measurement with persisted corpus
      const startupStart = performance.now();
      await page.reload(30000);
      await page.waitFor(() => {
        if (typeof window.__clarityPadReady === 'boolean') return window.__clarityPadReady;
        const appShell = document.getElementById('appShell');
        const emptyState = document.getElementById('workspaceEmptyState');
        return Boolean((appShell && !appShell.hidden) || (emptyState && !emptyState.hidden));
      }, { timeoutMs: 30000, label: 'app startup hydration' });
      const startupMs = +(performance.now() - startupStart).toFixed(1);
      const startupLt = await readLongTaskSummary(page);

      const postReloadState = await page.evaluate(() => {
        const ws = typeof getWorkspaceState === 'function' ? getWorkspaceState() : { folders: [], notes: [] };
        const n1 = ws.notes.find(n => (n.title || '').includes('canonical-1mb') || (n.sourceFileName || '').includes('canonical-1mb'));
        const n3 = ws.notes.find(n => (n.title || '').includes('canonical-3mb') || (n.sourceFileName || '').includes('canonical-3mb'));
        return {
          persistedNotes: ws.notes.length,
          persistedFolders: ws.folders.length,
          canonical1MbId: n1 ? n1.id : null,
          canonical3MbId: n3 ? n3.id : null,
        };
      });

      // 4. Open 1 MB document -> First Paint & Full Render
      // If persisted inside the 1000-note workspace, open it there; otherwise measure in a clean tab (Faz 0 localStorage fallback)
      let open1Mb;
      let open3Mb;
      let typing3Mb;
      let memoryAfter1000 = await getCdpMemoryMetrics(page);

      if (postReloadState.canonical1MbId) {
        // Ensure we switch away first so selecting 1MB actually opens it cold
        await page.evaluate(async (targetId) => {
          const ws = getWorkspaceState();
          const other = ws.notes.find(n => n.id !== targetId);
          if (other && ws.activeNoteId === targetId && typeof selectNote === 'function') {
            await selectNote(other.id);
          }
        }, postReloadState.canonical1MbId);
        open1Mb = await measureNoteOpenAndRender(page, {
          noteId: postReloadState.canonical1MbId,
          content: canonical1MbDoc.content,
          expectedHeading: canonical1MbDoc.title,
          label: '1MB-persisted',
        });
      } else {
        const cleanPage = await browser.newContext({
          viewport: { width: 1440, height: 900, mobile: false },
          initScripts: [LONGTASK_INIT_SCRIPT],
        });
        const cleanApp = new ClarityPadPage(cleanPage, server.url);
        await cleanApp.open('/');
        await cleanApp.waitForLibraries(20000);
        await cleanApp.createTextNote({ title: 'Bench1MB', newFolderName: 'Bench', from: 'empty' });
        open1Mb = await measureNoteOpenAndRender(cleanPage, {
          noteId: null,
          content: canonical1MbDoc.content,
          expectedHeading: canonical1MbDoc.title,
          label: '1MB-isolated-fallback',
        });
        await cleanPage.close();
      }

      // 5. Open 3 MB document + Typing benchmark
      if (postReloadState.canonical3MbId) {
        open3Mb = await measureNoteOpenAndRender(page, {
          noteId: postReloadState.canonical3MbId,
          content: canonical3MbDoc.content,
          expectedHeading: canonical3MbDoc.title,
          label: '3MB-persisted',
        });
        typing3Mb = await measureTyping3Mb(page);
        memoryAfter1000 = await getCdpMemoryMetrics(page);
      } else {
        const cleanPage3 = await browser.newContext({
          viewport: { width: 1440, height: 900, mobile: false },
          initScripts: [LONGTASK_INIT_SCRIPT],
        });
        const cleanApp3 = new ClarityPadPage(cleanPage3, server.url);
        await cleanApp3.open('/');
        await cleanApp3.waitForLibraries(20000);
        await cleanApp3.createTextNote({ title: 'Bench3MB', newFolderName: 'Bench', from: 'empty' });
        open3Mb = await measureNoteOpenAndRender(cleanPage3, {
          noteId: null,
          content: canonical3MbDoc.content,
          expectedHeading: canonical3MbDoc.title,
          label: '3MB-isolated-fallback',
        });
        typing3Mb = await measureTyping3Mb(cleanPage3);
        memoryAfter1000 = await getCdpMemoryMetrics(cleanPage3);
        await cleanPage3.close();
      }

      const health = page.getHealthIssues();
      await page.close();

      const report = {
        timestamp: new Date().toISOString(),
        corpus: {
          count: plan.length,
          seed: opts.seed,
          totalMB,
          generationMs: genMs,
          canonical1MbKB: +(canonical1MbDoc.byteLen / 1024).toFixed(1),
          canonical3MbKB: +(canonical3MbDoc.byteLen / 1024).toFixed(1),
        },
        storage: {
          backend: postImportState.storageBackend,
        },
        import: {
          durationMs: bulkImportMs,
          importedInMemory: postImportState.importedInMemory,
          folderCount: postImportState.folderCount,
          maxLongTaskMs: importLt.maxMs,
          longTasksOver50: importLt.countOver50,
          toastText: postImportState.toastText,
        },
        startup: {
          durationMs: startupMs,
          persistedNotes: postReloadState.persistedNotes,
          persistedFolders: postReloadState.persistedFolders,
          maxLongTaskMs: startupLt.maxMs,
          longTasksOver50: startupLt.countOver50,
        },
        open1Mb,
        open3Mb,
        typing3Mb,
        memory: memoryAfter1000,
        health: {
          pageErrors: health.pageErrors.length,
          consoleErrors: health.consoleErrors.length,
          networkFailures: health.networkFailures.length,
        },
      };

      console.log('\n' + formatTable(report) + '\n');
      console.log('PERF_REPORT_JSON=' + JSON.stringify(report, null, 2));

      if (opts.jsonPath) {
        fs.mkdirSync(path.dirname(opts.jsonPath), { recursive: true });
        fs.writeFileSync(opts.jsonPath, JSON.stringify(report, null, 2), 'utf8');
        console.log(`[PERF] Wrote JSON report to ${opts.jsonPath}`);
      }
    } finally {
      await browser.close();
      await server.close();
    }
  } finally {
    fs.rmSync(tempDir, { recursive: true, force: true });
  }
}

main().catch((err) => {
  console.error('[PERF FATAL]', err);
  process.exit(1);
});
