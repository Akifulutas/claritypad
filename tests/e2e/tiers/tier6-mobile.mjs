import assert from 'node:assert/strict';
import { startFakeGitHubServer } from '../helpers/fake-github-server.mjs';

const MOBILE_VIEWPORT = {
  width: 375,
  height: 812,
  mobile: true,
  deviceScaleFactor: 2,
  hasTouch: true,
};

function buildSpacesConfigInitScript(config) {
  return `(() => {
    window.__CLARITYPAD_SPACES_TEST_CONFIG__ = ${JSON.stringify(config)};
  })();`;
}

async function waitForVisible(app, selector, label = selector, timeoutMs = 8000) {
  await app.page.waitFor((sel) => {
    const el = document.querySelector(sel);
    if (!el || el.hidden) return false;
    const st = getComputedStyle(el);
    if (st.display === 'none' || st.visibility === 'hidden' || st.opacity === '0') return false;
    const r = el.getBoundingClientRect();
    return r.width > 0 && r.height > 0;
  }, { timeoutMs, label: `${label} visible` }, selector);
}

async function waitForHidden(app, selector, label = selector, timeoutMs = 8000) {
  await app.page.waitFor((sel) => {
    const el = document.querySelector(sel);
    if (!el || el.hidden) return true;
    const st = getComputedStyle(el);
    if (st.display === 'none' || st.visibility === 'hidden' || st.opacity === '0') return true;
    const r = el.getBoundingClientRect();
    return r.width === 0 || r.height === 0;
  }, { timeoutMs, label: `${label} hidden` }, selector);
}

async function assertNoHorizontalOverflow(page, contextLabel) {
  const metrics = await page.evaluate(() => ({
    scrollWidth: document.documentElement.scrollWidth,
    innerWidth: window.innerWidth,
  }));
  assert.ok(
    metrics.scrollWidth <= metrics.innerWidth + 1,
    `Horizontal overflow on mobile (${contextLabel}): scrollWidth=${metrics.scrollWidth} > innerWidth=${metrics.innerWidth}`
  );
}

export function buildTier6Tests() {
  return [
    {
      id: 'T6-01',
      tier: 6,
      feature: 'F10-Mobile',
      title: 'Mobile 375x812 touch boot: clean empty state, touch emulation active, zero overflow, zero <select>, zero GitHub network',
      async run({ createPage }) {
        const gh = await startFakeGitHubServer();
        const { app, page, close } = await createPage({ viewport: MOBILE_VIEWPORT });
        try {
          await app.open('/');
          await app.waitForLibraries();

          const touchActive = await page.evaluate(() => (
            'ontouchstart' in window || (navigator.maxTouchPoints || 0) > 0
          ));
          assert.equal(touchActive, true, 'Expected CDP touch emulation active on mobile context');

          await app.requireVisible('#appShell', 'App shell on mobile');
          await app.requireVisible('#workspaceEmptyState', 'Empty state on mobile');
          await app.assertZeroSelects('Mobile empty boot');
          await assertNoHorizontalOverflow(page, 'empty boot');

          const badReqs = page.getOutboundRequests(req => {
            const u = String(req.url || '');
            return u.includes('api.github.com') || u.includes('raw.githubusercontent.com') || u.includes('://github.com') || u.startsWith(gh.baseUrl);
          });
          assert.equal(badReqs.length, 0, `Expected 0 GitHub requests on mobile idle boot, saw: ${JSON.stringify(badReqs)}`);
          assert.equal(gh.getRequestCount(), 0);
          app.assertZeroPageErrors();
        } finally {
          await close();
          await gh.close();
        }
      },
    },
    {
      id: 'T6-02',
      tier: 6,
      feature: 'F10-Mobile',
      title: 'Mobile 375x812 touch compose -> Reader mode -> reload persistence with zero overflow',
      async run({ createPage }) {
        const { app, page, close } = await createPage({ viewport: MOBILE_VIEWPORT });
        try {
          await app.open('/');
          await app.waitForLibraries();
          await app.requireVisible('#emptyAddContentBtn', 'Empty Add content button');

          // Use genuine CDP touch tap on primary CTA
          await page.tapSelector('#emptyAddContentBtn');
          await waitForVisible(app, '#wrap', 'Editor workspace after touch tap');
          await app.waitForSaveIdle();

          await app.typeInEditor('# Mobile Physiology\n\nStroke volume $$SV = EDV - ESV$$.');
          await app.waitForPreviewReady({ expectMath: true });

          const isReading = await page.evaluate(() => document.getElementById('wrap')?.classList.contains('reading-only') || false);
          if (!isReading) await app.pressShortcut('Ctrl+E');
          await assertNoHorizontalOverflow(page, 'reader mode');

          await app.reload();
          assert.ok((await app.getEditorValue()).includes('Mobile Physiology'), 'Note content persists on mobile reload');
          await assertNoHorizontalOverflow(page, 'post-reload');
          app.assertZeroPageErrors();
        } finally {
          await close();
        }
      },
    },
    {
      id: 'T6-03',
      tier: 6,
      feature: 'F10-Mobile',
      title: 'Mobile 375x812 public invite link (#space=gh:o/r) preview + add to library without account',
      async run({ createPage }) {
        const gh = await startFakeGitHubServer();
        gh.seedRepo({
          owner: 'alice',
          name: 'mobile-study',
          isPrivate: false,
          files: {
            '.claritypad/space.json': JSON.stringify({ schema: 1, name: 'Mobile Study', language: 'en', createdWith: 'ClarityPad' }, null, 2),
            'README.md': '# Mobile Study\n\nClass study notes.\n',
            'AGENTS.md': '# Agents\n',
            'INDEX.md': '# Index\n',
            'cardiac-cycle.md': '# Cardiac Cycle\n\nSystole and diastole overview for phone reading.\n',
          },
        });

        const { app, page, close } = await createPage({
          viewport: MOBILE_VIEWPORT,
          initScripts: [buildSpacesConfigInitScript({
            enabled: true,
            apiBaseUrl: gh.apiBaseUrl,
            relayUrl: gh.relayUrl,
            rawBaseUrl: gh.rawBaseUrl,
            clientId: 'Ov23li6YBCBkquBUgdR1',
            pollIntervalMs: 4000,
          })],
        });
        try {
          await app.open('/#space=gh:alice/mobile-study');
          await waitForVisible(app, '#spaceJoinPreviewStage', 'Join preview on phone', 10000);
          await waitForVisible(app, '#joinPreviewAddBtn', 'Primary add CTA on phone', 8000);
          await assertNoHorizontalOverflow(page, 'mobile join preview');

          await app.click('#joinPreviewAddBtn', 'Add to library on phone');
          await waitForHidden(app, '#spaceJoinPreviewStage', 'Join preview closes after adding', 8000);
          await app.page.waitFor(() => (document.getElementById('input')?.value || '').includes('Systole and diastole'), {
            timeoutMs: 8000,
            label: 'Pulled note opened on phone',
          });
          await assertNoHorizontalOverflow(page, 'mobile joined note view');
          app.assertZeroPageErrors();
        } finally {
          await close();
          await gh.close();
        }
      },
    },
    {
      id: 'T6-04',
      tier: 6,
      feature: 'F10-Mobile',
      title: 'Mobile 375x812 sign-in modal & Share dialog open cleanly with zero <select> and zero horizontal overflow',
      async run({ createPage }) {
        const gh = await startFakeGitHubServer({ defaultDeviceLogin: 'alice', autoAuthorizeAfterPolls: 0 });
        const { app, page, close } = await createPage({
          viewport: MOBILE_VIEWPORT,
          initScripts: [buildSpacesConfigInitScript({
            enabled: true,
            apiBaseUrl: gh.apiBaseUrl,
            relayUrl: gh.relayUrl,
            rawBaseUrl: gh.rawBaseUrl,
            clientId: 'Ov23li6YBCBkquBUgdR1',
            pollIntervalMs: 120,
          })],
        });
        try {
          await app.open('/');
          await app.createTextNote({ title: 'Cardiac Cycle', newFolderName: 'Physiology I', from: 'empty' });
          await app.typeInEditor('# Cardiac Cycle\n\nPhone share smoke test.');

          // Open Settings -> Sign in modal on phone (reveal sidebar drawer when note is active)
          if (!(await app.isVisible('#settingsBtn')) && !(await app.isVisible('#emptySettingsBtn'))) {
            await app.toggleSidebarViaButton();
          }
          await app.openMoreMenu();
          await waitForVisible(app, '#settingsGitHubAuthBtn', 'Settings sign-in button');
          await app.click('#settingsGitHubAuthBtn', 'Settings sign-in button');
          await waitForVisible(app, '#githubAuthBackdrop', 'Sign-in modal on phone');
          await app.assertZeroSelects('Mobile sign-in modal');
          await assertNoHorizontalOverflow(page, 'mobile sign-in modal');

          // UX-2 Step 1 mobile layout check: fits inside 375x812 without scrolling & disclosures collapsed
          const signInFit = await page.evaluate(() => {
            const modal = document.getElementById('githubAuthModal');
            const whyBody = document.getElementById('githubWhyBody');
            const patForm = document.getElementById('githubPatForm');
            if (!modal) return null;
            const r = modal.getBoundingClientRect();
            return {
              scrollHeight: modal.scrollHeight,
              clientHeight: modal.clientHeight,
              height: r.height,
              whyHidden: Boolean(whyBody && whyBody.hidden),
              patHidden: Boolean(patForm && patForm.hidden),
            };
          });
          assert.ok(signInFit && signInFit.height <= 800, `Expected mobile sign-in Step 1 to fit in 812px viewport, got ${JSON.stringify(signInFit)}`);
          assert.ok(signInFit.scrollHeight <= signInFit.clientHeight + 2, `Expected mobile sign-in Step 1 without vertical scroll, got ${JSON.stringify(signInFit)}`);
          assert.equal(signInFit.whyHidden, true);
          assert.equal(signInFit.patHidden, true);

          // Complete sign-in via fake device flow & verify account chip appears
          await app.click('#githubStartDeviceBtn', 'Continue with GitHub');
          await waitForHidden(app, '#githubAuthBackdrop', 'Sign-in modal closes on phone', 10000);
          if (!(await app.isVisible('#librarySidebar'))) {
            await app.toggleSidebarViaButton();
          }
          await waitForVisible(app, '#sidebarAccountChipBtn', 'Signed-in account chip on phone');

          // Open Share flow for Physiology I on phone & verify UX-3 single Share dialog
          if (!(await app.isVisible('#librarySidebar'))) {
            await app.toggleSidebarViaButton();
          }
          await page.evaluate(() => {
            const row = document.querySelector('#folderList [data-folder-id]');
            row?.querySelector('[data-action="folder-menu"]')?.click();
          });
          await waitForVisible(app, '#folderActionMenu', 'Folder action menu on phone');
          await page.evaluate(() => {
            document.querySelector('#folderActionMenu [data-action="share-space"]')?.click();
          });
          await waitForVisible(app, '#shareSpaceBackdrop', 'Share modal on phone');
          await waitForVisible(app, '#sharePrimaryActionBtn', 'Primary Share button on mobile');
          await waitForVisible(app, '#shareViaBtn', 'Share via button on mobile');
          await app.assertZeroSelects('Mobile share modal');
          await assertNoHorizontalOverflow(page, 'mobile share modal');

          // Complete silent share on phone -> Done state cleanly without overflow
          await app.click('#sharePrimaryActionBtn', 'Share button on mobile');
          await app.page.waitFor(() => {
            const btn = document.getElementById('sharePrimaryActionBtn');
            return Boolean(btn && /done/i.test((btn.textContent || '').trim()));
          }, { timeoutMs: 8000, label: 'Mobile Share switches to Done' });
          await assertNoHorizontalOverflow(page, 'mobile share Done state');
          await app.click('#sharePrimaryActionBtn', 'Done closes mobile Share modal');
          app.assertZeroPageErrors();
        } finally {
          await close();
          await gh.close();
        }
      },
    },
  ];
}
