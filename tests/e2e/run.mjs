import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { startStaticServer } from './helpers/static-server.mjs';
import {
  launchBrowser,
  ContractMissingError,
  PageHealthError,
  TimeoutError,
  EnvOfflineError,
} from './helpers/cdp-driver.mjs';
import { ClarityPadPage } from './helpers/claritypad-page.mjs';
import { buildTier1Tests } from './tiers/tier1-features.mjs';
import { buildTier2Tests } from './tiers/tier2-boundaries.mjs';
import { buildTier3Tests } from './tiers/tier3-combinations.mjs';
import { buildTier4Tests } from './tiers/tier4-scenarios.mjs';
import { buildTier5Tests } from './tiers/tier5-shared-spaces.mjs';
import { buildTier6Tests } from './tiers/tier6-mobile.mjs';

const __filename = fileURLToPath(import.meta.url);
const __dirname = path.dirname(__filename);
const REPO_ROOT = path.resolve(__dirname, '..', '..');
const FIXTURES_DIR = path.join(__dirname, 'fixtures');

function parseCliArgs(argv) {
  const opts = {
    tier: 'all',
    filter: null,
    concurrency: 4,
    headed: false,
    bail: false,
    jsonPath: null,
  };

  for (const arg of argv) {
    if (arg.startsWith('--tier=')) {
      opts.tier = arg.slice('--tier='.length).trim().toLowerCase();
    } else if (arg.startsWith('--filter=')) {
      opts.filter = new RegExp(arg.slice('--filter='.length), 'i');
    } else if (arg.startsWith('--concurrency=')) {
      const n = Number.parseInt(arg.slice('--concurrency='.length), 10);
      if (Number.isFinite(n) && n >= 1) opts.concurrency = n;
    } else if (arg === '--headed') {
      opts.headed = true;
    } else if (arg === '--bail') {
      opts.bail = true;
    } else if (arg.startsWith('--json=')) {
      opts.jsonPath = path.resolve(arg.slice('--json='.length));
    } else if (arg === '--help' || arg === '-h') {
      console.log('Usage: node tests/e2e/run.mjs [--tier=1|2|3|4|5|6|all] [--filter=<regex>] [--concurrency=<N>] [--headed] [--bail] [--json=<path>]');
      process.exit(0);
    } else {
      throw new Error(`Unknown CLI argument: ${arg}`);
    }
  }
  return opts;
}

function selectTests(opts) {
  const tierMap = {
    1: () => buildTier1Tests({ fixturesDir: FIXTURES_DIR }),
    2: () => buildTier2Tests({ fixturesDir: FIXTURES_DIR }),
    3: () => buildTier3Tests({ fixturesDir: FIXTURES_DIR }),
    4: () => buildTier4Tests({ fixturesDir: FIXTURES_DIR }),
    5: () => buildTier5Tests({ fixturesDir: FIXTURES_DIR }),
    6: () => buildTier6Tests({ fixturesDir: FIXTURES_DIR }),
  };

  let selectedTiers;
  if (opts.tier === 'all') {
    selectedTiers = [1, 2, 3, 4, 5, 6];
  } else {
    selectedTiers = opts.tier.split(',').map(s => Number.parseInt(s.trim(), 10));
    for (const t of selectedTiers) {
      if (![1, 2, 3, 4, 5, 6].includes(t)) {
        throw new Error(`Invalid tier "${t}". Expected 1, 2, 3, 4, 5, 6, or all.`);
      }
    }
  }

  let tests = [];
  for (const t of selectedTiers) {
    tests = tests.concat(tierMap[t]());
  }

  if (opts.filter) {
    tests = tests.filter(tc =>
      opts.filter.test(tc.id) ||
      opts.filter.test(tc.feature) ||
      opts.filter.test(tc.title)
    );
  }
  return tests;
}

function classifyError(err) {
  if (!err) return 'ASSERTION_FAIL';
  if (err instanceof ContractMissingError || err.classification === 'MISSING_CONTRACT') return 'MISSING_CONTRACT';
  if (err instanceof PageHealthError || err.classification === 'PAGE_ERROR') return 'PAGE_ERROR';
  if (err instanceof TimeoutError || err.classification === 'TIMEOUT') return 'TIMEOUT';
  return 'ASSERTION_FAIL';
}

async function runStartupPreflight(browser, baseUrl) {
  const cdpPage = await browser.newContext();
  const app = new ClarityPadPage(cdpPage, baseUrl);
  try {
    await app.open('/');
    try {
      await app.waitForLibraries(15000);
    } catch (err) {
      const issues = cdpPage.getHealthIssues();
      throw new EnvOfflineError(
        `ENV_CDN_OFFLINE: External CDN libraries (marked, DOMPurify, MathJax, mermaid, hljs) failed to load within 15s. (${err.message}; networkFailures=${JSON.stringify(issues.networkFailures)})`
      );
    }
    const issues = cdpPage.getHealthIssues();
    if (issues.networkFailures.length > 0) {
      throw new EnvOfflineError(
        `ENV_CDN_OFFLINE: Network loading failures during preflight: ${JSON.stringify(issues.networkFailures)}`
      );
    }
  } finally {
    await cdpPage.close();
  }
}

async function executeSingleTest(tc, { browser, baseUrl }) {
  const startedAt = Date.now();
  const trackedPages = new Set();
  let lastCustomApp = null;
  let lastCustomPage = null;
  let closedCustomSnapshot = null;
  let closedCustomHealth = null;

  const createPage = async (contextOpts = {}) => {
    const p = await browser.newContext(contextOpts);
    trackedPages.add(p);
    const appInstance = new ClarityPadPage(p, baseUrl);
    lastCustomApp = appInstance;
    lastCustomPage = p;
    return {
      page: p,
      app: appInstance,
      close: async () => {
        try {
          closedCustomSnapshot = await Promise.race([
            appInstance.getDomSnapshot(),
            new Promise(r => setTimeout(() => r(null), 500)),
          ]);
        } catch {}
        try { closedCustomHealth = p.getHealthIssues(); } catch {}
        trackedPages.delete(p);
        await p.close();
      },
    };
  };

  const primary = await createPage();
  lastCustomApp = null;
  lastCustomPage = null;
  let snapshot = null;
  let health = null;

  try {
    await tc.run({
      app: primary.app,
      page: primary.page,
      browser,
      baseUrl,
      createPage,
    });
    primary.app.assertZeroPageErrors();
    return {
      id: tc.id,
      tier: tc.tier,
      feature: tc.feature,
      title: tc.title,
      status: 'PASS',
      classification: null,
      durationMs: Date.now() - startedAt,
      error: null,
      snapshot: null,
    };
  } catch (err) {
    const classification = classifyError(err);
    const activeApp = (lastCustomApp && !lastCustomPage?.closed) ? lastCustomApp : primary.app;
    const activePage = (lastCustomPage && !lastCustomPage?.closed) ? lastCustomPage : primary.page;
    try {
      snapshot = await Promise.race([
        activeApp.getDomSnapshot(),
        new Promise(r => setTimeout(() => r(null), 1000)),
      ]);
    } catch {}
    if ((!snapshot || snapshot.url === 'about:blank') && closedCustomSnapshot) {
      snapshot = closedCustomSnapshot;
    }
    try {
      health = activePage.getHealthIssues();
    } catch {}
    if (closedCustomHealth && (!health || (!health.pageErrors.length && !health.consoleErrors.length))) {
      health = closedCustomHealth;
    }
    return {
      id: tc.id,
      tier: tc.tier,
      feature: tc.feature,
      title: tc.title,
      status: 'FAIL',
      classification,
      durationMs: Date.now() - startedAt,
      error: err?.message || String(err),
      health,
      snapshot,
    };
  } finally {
    for (const p of Array.from(trackedPages)) {
      try { await p.close(); } catch {}
    }
    trackedPages.clear();
  }
}

async function main() {
  let opts;
  try {
    opts = parseCliArgs(process.argv.slice(2));
  } catch (err) {
    console.error(`[ERROR] ${err.message}`);
    process.exit(2);
  }

  const tests = selectTests(opts);
  if (tests.length === 0) {
    console.log('No E2E tests matched the selected --tier / --filter criteria.');
    process.exit(0);
  }

  let server = null;
  let browser = null;

  try {
    server = await startStaticServer(REPO_ROOT);
    browser = await launchBrowser({ headed: opts.headed });
    console.log(`[E2E] Static server: ${server.url} | Tests: ${tests.length} | Concurrency: ${opts.concurrency}`);

    await runStartupPreflight(browser, server.url);
    console.log('[E2E] Preflight OK: Chromium + static server + CDN libraries ready.');

    const results = new Array(tests.length);
    let nextIndex = 0;
    let aborted = false;

    const worker = async () => {
      while (!aborted) {
        const idx = nextIndex++;
        if (idx >= tests.length) return;
        const tc = tests[idx];
        const res = await executeSingleTest(tc, { browser, baseUrl: server.url });
        results[idx] = res;

        const tag = res.status === 'PASS' ? 'PASS' : `FAIL:${res.classification}`;
        console.log(`  [${tag}] ${res.id} (${res.durationMs}ms) — ${res.title}`);
        if (res.status === 'FAIL') {
          console.log(`      Reason: ${res.error}`);
          if (res.snapshot) {
            console.log(`      DOM Snapshot: ${JSON.stringify(res.snapshot)}`);
          }
          if (res.health && (res.health.pageErrors.length || res.health.consoleErrors.length || res.health.networkFailures.length)) {
            console.log(`      Page Health: ${JSON.stringify(res.health)}`);
          }
          if (opts.bail) {
            aborted = true;
          }
        }
      }
    };

    const workerCount = Math.min(opts.concurrency, tests.length);
    await Promise.all(Array.from({ length: workerCount }, () => worker()));

    const executed = results.filter(Boolean);
    const passed = executed.filter(r => r.status === 'PASS');
    const failed = executed.filter(r => r.status === 'FAIL');

    const byTier = {};
    for (const t of [1, 2, 3, 4, 5, 6]) {
      const items = executed.filter(r => r.tier === t);
      if (items.length > 0) {
        byTier[`tier${t}`] = {
          total: items.length,
          passed: items.filter(r => r.status === 'PASS').length,
          failed: items.filter(r => r.status === 'FAIL').length,
        };
      }
    }

    const byClass = {};
    for (const r of failed) {
      byClass[r.classification] = (byClass[r.classification] || 0) + 1;
    }

    console.log('\n======================================================');
    console.log(`E2E SUMMARY: TOTAL: ${executed.length} | PASSED: ${passed.length} | FAILED: ${failed.length}`);
    for (const [k, v] of Object.entries(byTier)) {
      console.log(`  ${k}: ${v.passed}/${v.total} passed (${v.failed} failed)`);
    }
    if (failed.length > 0) {
      console.log(`  Failure Breakdown: ${JSON.stringify(byClass)}`);
    }
    console.log('======================================================\n');

    if (opts.jsonPath) {
      fs.mkdirSync(path.dirname(opts.jsonPath), { recursive: true });
      fs.writeFileSync(opts.jsonPath, JSON.stringify({
        summary: {
          total: executed.length,
          passed: passed.length,
          failed: failed.length,
          byTier,
          byClassification: byClass,
        },
        results: executed,
      }, null, 2));
      console.log(`[E2E] JSON report written to ${opts.jsonPath}`);
    }

    process.exitCode = failed.length > 0 ? 1 : 0;
  } catch (err) {
    console.error(`[E2E STARTUP FAILURE] ${err?.message || err}`);
    process.exitCode = 2;
  } finally {
    if (browser) {
      try { await browser.close(); } catch {}
    }
    if (server) {
      try { await server.close(); } catch {}
    }
  }
}

main();
