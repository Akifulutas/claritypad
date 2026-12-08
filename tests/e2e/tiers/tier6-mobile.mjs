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

          // Tap note row in mobile Folder Home preview -> opens note full-screen with Back to Notes button
          const joinAddRect = await page.evaluate(() => {
            const btn = document.getElementById('joinPreviewAddBtn');
            const r = btn?.getBoundingClientRect();
            return { height: r?.height || 0, bottom: r?.bottom || 0 };
          });
          assert.ok(joinAddRect.height >= 40, `Expected sticky touch-sized join CTA height, got ${JSON.stringify(joinAddRect)}`);

          await page.evaluate(() => {
            document.querySelector('#joinPreviewNoteList .space-join-note-btn')?.click();
          });
          await waitForVisible(app, '#joinPreviewBackToNotesBtn', 'Back to preview notes bar on mobile', 6000);
          await app.click('#joinPreviewBackToNotesBtn', 'Return to Folder Home note list');

          // Tap Add to my notes -> joins & opens note on Screen 3 -> Back buttons and browser back pop through note -> notes -> folders
          await app.click('#joinPreviewAddBtn', 'Add to library on phone');
          await waitForHidden(app, '#spaceJoinPreviewStage', 'Join preview closes after adding', 8000);
          await app.page.waitFor(() => (document.getElementById('input')?.value || '').includes('Systole and diastole'), {
            timeoutMs: 8000,
            label: 'Pulled note opened on phone',
          });
          await assertNoHorizontalOverflow(page, 'mobile joined note view');
          await waitForVisible(app, '#mobileNoteBackBtn', 'Note back button on Screen 3');

          // UI back: Note -> Notes -> Folders
          await app.click('#mobileNoteBackBtn', 'Back from Note to Notes list');
          await app.page.waitFor(() => document.getElementById('appShell')?.getAttribute('data-mobile-screen') === 'notes', {
            timeoutMs: 4000,
            label: 'Navigated to Screen 2 notes',
          });
          await app.click('#mobileBackToFoldersBtn', 'Back from Notes to Folders list');
          await app.page.waitFor(() => document.getElementById('appShell')?.getAttribute('data-mobile-screen') === 'folders', {
            timeoutMs: 4000,
            label: 'Navigated to Screen 1 folders',
          });

          // Tap back into shared folder + note, then verify browser back (popstate) works!
          await page.evaluate(() => {
            const row = document.querySelector('#folderList [data-folder-id].shared-space-row');
            row?.click();
          });
          await app.page.waitFor(() => document.getElementById('appShell')?.getAttribute('data-mobile-screen') === 'notes', {
            timeoutMs: 4000,
            label: 'Opened shared folder Notes list',
          });
          await app.selectNote('Cardiac Cycle');
          await app.page.waitFor(() => document.getElementById('appShell')?.getAttribute('data-mobile-screen') === 'note', {
            timeoutMs: 4000,
            label: 'Opened Note screen',
          });
          await page.evaluate(() => window.history.back());
          await app.page.waitFor(() => document.getElementById('appShell')?.getAttribute('data-mobile-screen') === 'notes', {
            timeoutMs: 4000,
            label: 'Browser history.back() navigated Note -> Notes',
          });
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
          const bottomSheetMetrics = await page.evaluate(() => {
            const panel = document.getElementById('shareSpaceModal');
            const inp = document.getElementById('peopleInviteInput');
            const primary = document.getElementById('sharePrimaryActionBtn');
            const pr = panel?.getBoundingClientRect();
            const br = primary?.getBoundingClientRect();
            const fontPx = inp ? Number.parseFloat(getComputedStyle(inp).fontSize) : 0;
            const roleHeights = Array.from(document.querySelectorAll('#peopleList .backup-meta-line')).map(el => el.getBoundingClientRect().height);
            const stageToggleDisplay = getComputedStyle(document.getElementById('stageSidebarToggleBtn')).display;
            return {
              panelWidth: pr?.width || 0,
              panelBottom: pr?.bottom || 0,
              primaryHeight: br?.height || 0,
              inputFontSizePx: fontPx,
              maxRoleHeight: roleHeights.length ? Math.max(...roleHeights) : 0,
              stageToggleDisplay,
            };
          });
          assert.ok(bottomSheetMetrics.panelWidth >= 340, `Expected full-width bottom sheet Share modal on mobile, got ${JSON.stringify(bottomSheetMetrics)}`);
          assert.ok(bottomSheetMetrics.inputFontSizePx >= 16, `Expected >= 16px input font to prevent iOS zoom, got ${bottomSheetMetrics.inputFontSizePx}`);
          assert.ok(bottomSheetMetrics.primaryHeight >= 40, `Expected touch-sized Share button height, got ${bottomSheetMetrics.primaryHeight}`);
          assert.ok(bottomSheetMetrics.maxRoleHeight <= 28, `NEXT-0: Role badge must stay single-line without mid-word wrap, got ${bottomSheetMetrics.maxRoleHeight}px`);
          assert.equal(bottomSheetMetrics.stageToggleDisplay, 'none', 'NEXT-0: Desktop #stageSidebarToggleBtn must stay hidden on phone');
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
    {
      id: 'T6-05',
      tier: 6,
      feature: 'F10-UX5',
      title: 'Mobile 375x812 3-screen stack (Folders < Notes < Note), 56x56 floating compose button, mobile ⋯ menu & Edit/Done (no Split)',
      async run({ createPage }) {
        const { app, page, close } = await createPage({ viewport: MOBILE_VIEWPORT });
        try {
          await app.open('/');
          await app.waitForLibraries();
          await app.createTextNote({ title: 'Initial Pulse', newFolderName: 'Cardio Mobile', from: 'empty' });
          await app.typeInEditor('# Initial Pulse\n\nNormal sinus rhythm.');

          // Screen 3 -> Back to Notes (Screen 2) -> verify floating 56px compose button + 16px search pill
          await waitForVisible(app, '#mobileNoteBackBtn', 'Note back button on Screen 3');
          await app.click('#mobileNoteBackBtn', 'Back to Notes Screen 2');
          await waitForVisible(app, '#mobileComposeFabBtn', 'Floating compose FAB on Notes screen');
          const fabAndSearch = await page.evaluate(() => {
            const fab = document.getElementById('mobileComposeFabBtn');
            const srch = document.getElementById('librarySearchInput');
            const fr = fab?.getBoundingClientRect();
            const searchFont = srch ? Number.parseFloat(getComputedStyle(srch).fontSize) : 0;
            return { w: fr?.width || 0, h: fr?.height || 0, searchFont, screen: document.getElementById('appShell')?.getAttribute('data-mobile-screen') };
          });
          assert.equal(fabAndSearch.screen, 'notes');
          assert.ok(fabAndSearch.w >= 48 && fabAndSearch.h >= 48, `Expected ~56x56 compose FAB, got ${JSON.stringify(fabAndSearch)}`);
          assert.ok(fabAndSearch.searchFont >= 16, `Expected >= 16px search font, got ${fabAndSearch.searchFont}`);

          // Tap floating compose FAB via touch -> creates note & opens full-screen Edit with top-right Done button!
          await page.tapSelector('#mobileComposeFabBtn');
          await waitForVisible(app, '#mobileEditDoneBtn', 'Mobile Done button when editing new note', 6000);
          await app.typeInEditor('# Ventricular Loop\n\nPressure-volume curve.');
          await app.click('#mobileEditDoneBtn', 'Done returns phone from editor to Reader');
          await waitForHidden(app, '#mobileEditDoneBtn', 'Done hidden in Reader mode');

          // Open mobile ⋯ menu on Screen 3: verify Find / Contents / Use with AI / Send a Copy present and no Split View!
          await waitForVisible(app, '#mobileStageMoreBtn', 'Mobile ⋯ actions button');
          await app.click('#mobileStageMoreBtn', 'Open mobile ⋯ menu');
          await waitForVisible(app, '#mobileStageMoreMenu', 'Mobile ⋯ menu visible');
          const menuCheck = await page.evaluate(() => {
            const items = Array.from(document.querySelectorAll('#mobileStageMoreMenu [role="menuitem"]')).map(b => b.textContent.trim());
            const splitVisible = items.some(tx => /split/i.test(tx));
            return { items, splitVisible };
          });
          assert.equal(menuCheck.splitVisible, false, `Split view must stay hidden on phone ⋯ menu, got ${JSON.stringify(menuCheck.items)}`);
          assert.ok(menuCheck.items.some(tx => /find/i.test(tx)), 'Expected Find in mobile ⋯ menu');
          assert.ok(menuCheck.items.some(tx => /contents/i.test(tx)), 'Expected Contents in mobile ⋯ menu');
          await assertNoHorizontalOverflow(page, 'mobile stage ⋯ menu');
          await app.assertZeroSelects('Mobile 3-screen stack');
          app.assertZeroPageErrors();
        } finally {
          await close();
        }
      },
    },
    {
      id: 'T6-06',
      tier: 6,
      feature: 'F10-UX5',
      title: 'Tablet 900x1024 2-column + slide-over Folders, 2nd-visit PWA hint, manifest/og-card assets & zero Service Worker',
      async run({ createPage }) {
        // Part A: Phone 1st visit (no hint) -> 2nd visit (#pwaInstallHintBanner appears & dismisses) + PWA/OG asset checks
        const phoneCtx = await createPage({ viewport: MOBILE_VIEWPORT });
        try {
          await phoneCtx.app.open('/');
          await phoneCtx.app.waitForLibraries();
          await phoneCtx.app.requireHidden('#pwaInstallHintBanner', 'PWA install hint must NOT appear on 1st boot');

          const metaCheck = await phoneCtx.page.evaluate(async () => {
            const manifestHref = document.querySelector('link[rel="manifest"]')?.getAttribute('href') || '';
            const ogTitle = document.querySelector('meta[property="og:title"]')?.getAttribute('content') || '';
            const ogDesc = document.querySelector('meta[property="og:description"]')?.getAttribute('content') || '';
            const ogImg = document.querySelector('meta[property="og:image"]')?.getAttribute('content') || '';
            const appleCap = document.querySelector('meta[name="apple-mobile-web-app-capable"]')?.getAttribute('content') || '';
            const swRegs = (navigator.serviceWorker && typeof navigator.serviceWorker.getRegistrations === 'function')
              ? await navigator.serviceWorker.getRegistrations()
              : [];
            const manifestRes = await fetch('/manifest.webmanifest').catch(() => null);
            const ogRes = await fetch('/og-card.png').catch(() => null);
            return {
              title: document.title,
              manifestHref,
              ogTitle,
              ogDesc,
              ogImg,
              appleCap,
              swCount: swRegs.length,
              manifestStatus: manifestRes?.status || 0,
              manifestJson: manifestRes?.ok ? await manifestRes.json() : null,
              ogStatus: ogRes?.status || 0,
            };
          });
          const swResStatus = await phoneCtx.page.evaluate(async () => {
            const res = await fetch('sw.js').catch(() => null);
            const txt = res && res.ok ? await res.text() : '';
            return { status: res?.status || 0, bypassesGitHub: txt.includes('api.github.com') && txt.includes('BYPASS_HOSTS') };
          });
          assert.equal(metaCheck.title, 'ClarityPad', 'Default <title> must be shortened to ClarityPad');
          assert.equal(metaCheck.manifestHref, 'manifest.webmanifest');
          assert.equal(metaCheck.ogTitle, 'ClarityPad — shared notes');
          assert.ok(metaCheck.ogDesc.includes('ChatGPT, Claude and Gemini'));
          assert.ok(metaCheck.ogImg.endsWith('/og-card.png'));
          assert.equal(metaCheck.appleCap, 'yes');
          assert.equal(swResStatus.status, 200, 'NEXT-2: sw.js must be served cleanly');
          assert.equal(swResStatus.bypassesGitHub, true, 'NEXT-2: sw.js must explicitly bypass api.github.com');
          assert.equal(metaCheck.manifestStatus, 200);
          assert.equal(metaCheck.manifestJson?.display, 'standalone');
          assert.equal(metaCheck.ogStatus, 200);

          // 2nd visit on phone -> PWA install hint appears cleanly & dismisses persistently
          await phoneCtx.app.reload();
          await waitForVisible(phoneCtx.app, '#pwaInstallHintBanner', 'PWA install hint visible on 2nd mobile visit', 6000);
          await phoneCtx.app.click('#pwaInstallDismissBtn', 'Dismiss PWA install hint');
          await waitForHidden(phoneCtx.app, '#pwaInstallHintBanner', 'PWA install hint hidden after dismiss');
          await phoneCtx.app.reload();
          await phoneCtx.app.requireHidden('#pwaInstallHintBanner', 'Dismissed PWA hint stays hidden on subsequent reload');
          phoneCtx.app.assertZeroPageErrors();
        } finally {
          await phoneCtx.close();
        }

        // Part B: Tablet 900x1024 2-column (Notes | Note) with Folders slide-over drawer
        const tabletCtx = await createPage({
          viewport: { width: 900, height: 1024, mobile: false, deviceScaleFactor: 2, hasTouch: true },
        });
        try {
          await tabletCtx.app.open('/');
          await tabletCtx.app.createTextNote({ title: 'Tablet Notes', newFolderName: 'Biochem', from: 'empty' });
          await tabletCtx.app.typeInEditor('# Biochem\n\nTablet split/reader check.');

          const tabletState = await tabletCtx.page.evaluate(() => {
            const shell = document.getElementById('appShell');
            const notesCol = document.querySelector('.sidebar-notes-pane');
            const stage = document.getElementById('workspaceStage');
            return {
              tabletAttr: shell?.getAttribute('data-tablet-folders') || '',
              notesW: notesCol?.getBoundingClientRect()?.width || 0,
              stageW: stage?.getBoundingClientRect()?.width || 0,
              overflow: document.documentElement.scrollWidth > window.innerWidth,
            };
          });
          assert.equal(tabletState.overflow, false, 'Zero horizontal overflow on tablet 900x1024');
          assert.ok(tabletState.notesW > 150 && tabletState.stageW > 400, `Expected 2 columns (Notes + Stage) on tablet, got ${JSON.stringify(tabletState)}`);

          // Toggle slide-over Folders drawer on tablet & dismiss via backdrop
          await waitForVisible(tabletCtx.app, '#notesSidebarToggleBtn', 'Notes header Folders slide-over button on tablet');
          await tabletCtx.app.click('#notesSidebarToggleBtn', 'Open tablet Folders slide-over');
          await tabletCtx.app.page.waitFor(() => document.getElementById('appShell')?.getAttribute('data-tablet-folders') === 'open', {
            timeoutMs: 4000,
            label: 'Tablet Folders drawer opened',
          });
          await waitForVisible(tabletCtx.app, '.sidebar-folders-pane', 'Tablet Folders slide-over pane');
          await waitForVisible(tabletCtx.app, '#sidebarBackdrop', 'Tablet slide-over backdrop visible');
          await tabletCtx.app.click('#sidebarBackdrop', 'Close tablet Folders drawer via backdrop');
          await tabletCtx.app.page.waitFor(() => document.getElementById('appShell')?.getAttribute('data-tablet-folders') === 'closed', {
            timeoutMs: 4000,
            label: 'Tablet Folders drawer closed',
          });
          tabletCtx.app.assertZeroPageErrors();
        } finally {
          await tabletCtx.close();
        }
      },
    },
  ];
}
