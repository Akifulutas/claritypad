import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { startStaticServer } from './helpers/static-server.mjs';
import { launchBrowser } from './helpers/cdp-driver.mjs';
import { ClarityPadPage } from './helpers/claritypad-page.mjs';
import { startFakeGitHubServer } from './helpers/fake-github-server.mjs';

const __filename = fileURLToPath(import.meta.url);
const __dirname = path.dirname(__filename);
const REPO_ROOT = path.resolve(__dirname, '..', '..');

const VIEWPORTS = {
  desktop: { width: 1440, height: 900, mobile: false, deviceScaleFactor: 2, hasTouch: false },
  mobile: { width: 375, height: 812, mobile: true, deviceScaleFactor: 2, hasTouch: true },
};

function parseOutDir(argv) {
  for (const arg of argv) {
    if (arg.startsWith('--out=')) {
      return path.resolve(REPO_ROOT, arg.slice('--out='.length));
    }
  }
  return path.join(REPO_ROOT, '.ai', 'ux-audit', 'before');
}

function buildConfigScript(config) {
  return `(() => { window.__CLARITYPAD_SPACES_TEST_CONFIG__ = ${JSON.stringify(config)}; })();`;
}

async function waitForVisible(page, selector, timeoutMs = 8000) {
  await page.waitFor((sel) => {
    const el = document.querySelector(sel);
    if (!el || el.hidden) return false;
    const st = getComputedStyle(el);
    if (st.display === 'none' || st.visibility === 'hidden' || st.opacity === '0') return false;
    const r = el.getBoundingClientRect();
    return r.width > 0 && r.height > 0;
  }, { timeoutMs, label: `${selector} visible` }, selector);
}

async function waitForHidden(page, selector, timeoutMs = 8000) {
  await page.waitFor((sel) => {
    const el = document.querySelector(sel);
    if (!el || el.hidden) return true;
    const st = getComputedStyle(el);
    if (st.display === 'none' || st.visibility === 'hidden' || st.opacity === '0') return true;
    const r = el.getBoundingClientRect();
    return r.width === 0 || r.height === 0;
  }, { timeoutMs, label: `${selector} hidden` }, selector);
}

async function settleVisuals(page) {
  await page.evaluate(() => new Promise(resolve => requestAnimationFrame(() => requestAnimationFrame(resolve))));
}

async function captureAll(outDir) {
  fs.mkdirSync(outDir, { recursive: true });
  const server = await startStaticServer(REPO_ROOT);
  const gh = await startFakeGitHubServer({ defaultDeviceLogin: 'alice', autoAuthorizeAfterPolls: 0 });
  gh.seedRepo({
    owner: 'alice',
    name: 'physiology-1',
    isPrivate: false,
    files: {
      '.claritypad/space.json': JSON.stringify({ schema: 1, name: 'Physiology I', language: 'en', createdWith: 'ClarityPad' }, null, 2),
      'README.md': '# Physiology I\n\nShared lecture and exam notes.\n',
      'AGENTS.md': '# Agents\n',
      'INDEX.md': '# Index\n',
      'cardiac-cycle.md': '---\ntitle: Cardiac Cycle\ntype: exam-analysis\nstatus: reviewed\n---\n\n# Cardiac Cycle\n\nStroke volume depends on preload, afterload, and contractility:\n\n$$CO = HR \\times SV$$\n\n## Key Exam Points\n- S1 occurs at mitral and tricuspid valve closure.\n- S2 occurs at aortic and pulmonic valve closure.\n',
      'renal-filtration.md': '---\ntitle: Renal Filtration\ntype: lecture-notes\nstatus: draft\n---\n\n# Renal Filtration\n\nGlomerular filtration rate is governed by Starling forces.\n',
    },
  });

  const browser = await launchBrowser({ headed: false });
  const saved = [];

  try {
    for (const [label, viewport] of Object.entries(VIEWPORTS)) {
      // 1. Empty app
      {
        const page = await browser.newContext({ viewport });
        const app = new ClarityPadPage(page, server.url);
        try {
          await app.open('/');
          await app.waitForLibraries();
          await settleVisuals(page);
          const fp = path.join(outDir, `${label}-empty.png`);
          await page.captureScreenshot({ filePath: fp });
          saved.push(fp);
        } finally {
          await page.close();
        }
      }

      // 2. Sign-in modal (uses real default relayUrl="" config to capture exact live user experience)
      {
        const page = await browser.newContext({ viewport });
        const app = new ClarityPadPage(page, server.url);
        try {
          await app.open('/');
          await app.waitForLibraries();
          await app.openMoreMenu();
          await waitForVisible(page, '#settingsGitHubAuthBtn');
          await app.click('#settingsGitHubAuthBtn', 'Settings sign-in');
          await waitForVisible(page, '#githubAuthBackdrop');
          await settleVisuals(page);
          const fp = path.join(outDir, `${label}-signin.png`);
          await page.captureScreenshot({ filePath: fp });
          saved.push(fp);
        } finally {
          await page.close();
        }
      }

      // 3. Join link preview (public space served by fake-github-server.mjs)
      {
        const page = await browser.newContext({
          viewport,
          initScripts: [buildConfigScript({
            enabled: true,
            apiBaseUrl: gh.apiBaseUrl,
            relayUrl: gh.relayUrl,
            rawBaseUrl: gh.rawBaseUrl,
            clientId: 'Ov23li6YBCBkquBUgdR1',
            pollIntervalMs: 4000,
          })],
        });
        const app = new ClarityPadPage(page, server.url);
        try {
          await app.open('/#space=gh:alice/physiology-1');
          await waitForVisible(page, '#spaceJoinPreviewStage', 10000);
          await page.waitFor(() => {
            const art = document.getElementById('joinPreviewArticle')?.textContent || '';
            return art.includes('Cardiac Cycle') || art.includes('Stroke volume');
          }, { timeoutMs: 8000, label: 'join preview content loaded' });
          await settleVisuals(page);
          const fp = path.join(outDir, `${label}-join.png`);
          await page.captureScreenshot({ filePath: fp });
          saved.push(fp);
        } finally {
          await page.close();
        }
      }

      // 4. Share flow (signed-in owner opening Share dialog on Physiology I)
      {
        const page = await browser.newContext({
          viewport,
          initScripts: [buildConfigScript({
            enabled: true,
            apiBaseUrl: gh.apiBaseUrl,
            relayUrl: gh.relayUrl,
            rawBaseUrl: gh.rawBaseUrl,
            clientId: 'Ov23li6YBCBkquBUgdR1',
            pollIntervalMs: 120,
          })],
        });
        const app = new ClarityPadPage(page, server.url);
        try {
          await app.open('/');
          await app.createTextNote({ title: 'Cardiac Cycle', newFolderName: 'Physiology I', from: 'empty' });
          await app.typeInEditor('# Cardiac Cycle\n\nStroke volume and cardiac output review.');

          // Sign in via fake device flow (on mobile with active note, open sidebar drawer first to reach #settingsBtn)
          if (!(await app.isVisible('#settingsBtn')) && !(await app.isVisible('#emptySettingsBtn'))) {
            await app.toggleSidebarViaButton();
          }
          await app.openMoreMenu();
          await waitForVisible(page, '#settingsGitHubAuthBtn');
          await app.click('#settingsGitHubAuthBtn', 'Settings sign-in');
          await waitForVisible(page, '#githubAuthBackdrop');
          await app.click('#githubStartDeviceBtn', 'Continue with GitHub');
          await waitForHidden(page, '#githubAuthBackdrop', 10000);

          // Open Share modal (supports both UX-0 folder menu and UX-3+ Share toolbar button)
          const hasShareToolbarBtn = await app.isVisible('#stageShareBtn');
          if (hasShareToolbarBtn) {
            await app.click('#stageShareBtn', 'Stage Share button');
          } else {
            if (!(await app.isVisible('#librarySidebar'))) {
              await app.toggleSidebarViaButton();
            }
            await page.evaluate(() => {
              const row = document.querySelector('#folderList [data-folder-id]');
              row?.querySelector('[data-action="folder-menu"]')?.click();
            });
            await waitForVisible(page, '#folderActionMenu');
            await page.evaluate(() => {
              const btn = document.querySelector('#folderActionMenu [data-action="share-space"]')
                || document.querySelector('#folderActionMenu [data-action="manage-space"]');
              btn?.click();
            });
          }
          await waitForVisible(page, '#shareSpaceBackdrop', 8000);
          await settleVisuals(page);
          const fp = path.join(outDir, `${label}-share.png`);
          await page.captureScreenshot({ filePath: fp });
          saved.push(fp);
        } finally {
          await page.close();
        }
      }
    }
  } finally {
    await browser.close();
    await gh.close();
    await server.close();
  }

  for (const fp of saved) {
    const stat = fs.statSync(fp);
    console.log(`[UX-SHOT] ${fp} (${stat.size} bytes)`);
  }
}

captureAll(parseOutDir(process.argv.slice(2))).catch(err => {
  console.error(`[UX-SHOT ERROR] ${err?.stack || err}`);
  process.exit(1);
});
