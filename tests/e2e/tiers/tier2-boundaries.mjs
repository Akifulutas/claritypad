import assert from 'node:assert/strict';
import path from 'node:path';

export function buildTier2Tests({ fixturesDir }) {
  const lecture1 = path.join(fixturesDir, 'lecture1.md');
  const emptyMd = path.join(fixturesDir, 'empty.md');
  const xssMd = path.join(fixturesDir, 'xss_attempt.md');
  const invalidPng = path.join(fixturesDir, 'invalid_binary.png');

  return [
    // ================= F1 Boundaries (5) =================
    {
      id: 'T2-F1-01',
      tier: 2,
      feature: 'F1',
      title: 'Repeated reloads while empty keep 3-column empty state and never seed phantom folders or notes',
      async run({ app }) {
        await app.open('/');
        for (let i = 0; i < 3; i++) {
          await app.requireVisible('#appShell', `App shell visible on reload ${i}`);
          await app.requireVisible('#librarySidebar', `Sidebar visible on reload ${i}`);
          await app.requireVisible('#workspaceEmptyState', `Empty state in stage on reload ${i}`);
          await app.requireHidden('#wrap', `Wrap hidden on reload ${i}`);
          assert.equal((await app.getFolders()).length, 0, `Zero phantom folders on reload ${i}`);
          assert.equal((await app.getNotes()).length, 0, `Zero phantom notes on reload ${i}`);
          await app.reload();
        }
        await app.requireVisible('#workspaceEmptyState', 'Empty state after 3 reloads');
        await app.requireVisible('#librarySidebar', 'Sidebar visible after 3 reloads');
      },
    },
    {
      id: 'T2-F1-02',
      tier: 2,
      feature: 'F1',
      title: 'Pressing Escape cancels inline + Folder and #moveNotePopover cleanly without phantom creation',
      async run({ app }) {
        await app.open('/');
        await app.createTextNote({ title: 'Alpha', newFolderName: 'Notes', from: 'empty' });
        await app.openNewFolderInline();
        await app.requireVisible('#newFolderInput', 'Inline new folder input');
        await app.page.insertText('GhostFolder');
        await app.pressShortcut('Escape');
        await app.requireHidden('#newFolderInput', 'New folder input after Escape');
        assert.deepEqual((await app.getFolders()).map(f => f.name), ['Notes']);

        await app.openMoveToFolderPopover('Alpha');
        await app.requireVisible('#moveNotePopover', 'Move Note popover');
        await app.page.evaluate(() => {
          const inp = document.getElementById('moveNoteNewFolderInput');
          if (inp) {
            inp.focus();
            inp.value = 'PhantomMoveFolder';
            inp.dispatchEvent(new Event('input', { bubbles: true }));
          }
        });
        await app.pressShortcut('Escape');
        await app.requireHidden('#moveNotePopover', 'Move Note popover after Escape');
        assert.deepEqual((await app.getFolders()).map(f => f.name), ['Notes']);
        assert.deepEqual((await app.getNotes()).map(n => n.title), ['Alpha']);
      },
    },
    {
      id: 'T2-F1-03',
      tier: 2,
      feature: 'F1',
      title: 'Whitespace-only legacy clarityPadText stays in clean empty state',
      async run({ createPage, baseUrl }) {
        const { app, close } = await createPage({
          initScripts: [
            `if (!sessionStorage.getItem('__e2e_seed_f103')) {
              sessionStorage.setItem('__e2e_seed_f103', '1');
              localStorage.setItem('clarityPadText', '   \\n\\t  ');
            }`,
          ],
        });
        try {
          await app.open(baseUrl);
          await app.requireVisible('#appShell', 'App shell visible');
          await app.requireVisible('#librarySidebar', 'Sidebar visible');
          await app.requireVisible('#workspaceEmptyState', 'Workspace empty state in stage');
          await app.requireHidden('#wrap', 'Wrap hidden');
          assert.equal((await app.getFolders()).length, 0, 'Zero folders for whitespace-only legacy text');
          assert.equal((await app.getNotes()).length, 0, 'Zero notes for whitespace-only legacy text');
          app.assertZeroPageErrors();
        } finally {
          await close();
        }
      },
    },
    {
      id: 'T2-F1-04',
      tier: 2,
      feature: 'F1',
      title: 'Corrupt JSON in clarityPadWorkspace degrades safely to clean empty state',
      async run({ createPage, baseUrl }) {
        const { app, close } = await createPage({
          initScripts: [
            `if (!sessionStorage.getItem('__e2e_seed_f104')) {
              sessionStorage.setItem('__e2e_seed_f104', '1');
              localStorage.setItem('clarityPadWorkspace', '{corrupt-json');
            }`,
          ],
        });
        try {
          await app.open(baseUrl);
          await app.requireVisible('#workspaceEmptyState', 'Workspace empty state recovery');
          await app.requireVisible('#emptyAddContentBtn', 'Add content CTA after corrupt JSON recovery');
          app.assertZeroPageErrors();
        } finally {
          await close();
        }
      },
    },
    {
      id: 'T2-F1-05',
      tier: 2,
      feature: 'F1',
      title: 'Deleting last note shows #folderEmptyState while protecting default Notes folder from collapsing to zero folders',
      async run({ app }) {
        await app.open('/');
        await app.createTextNote({ title: 'Only Note', newFolderName: 'Notes', from: 'empty' });
        await app.deleteNote('Only Note');
        await app.requireVisible('#librarySidebar', 'Sidebar remains visible when folder exists');
        await app.requireVisible('#folderEmptyState', 'Folder empty state when last note deleted');
        await app.requireHidden('#wrap', 'Editor/Preview hidden when folder is empty');

        const notesDeleteVisible = await app.isVisible('#folderList [data-folder-id] [data-action="delete"]');
        assert.equal(notesDeleteVisible, false, 'Sole Notes folder cannot expose Delete action');
        const notes = await app.getNotes();
        assert.equal(notes.length, 0);
        assert.deepEqual((await app.getFolders()).map(f => f.name), ['Notes']);
      },
    },

    // ================= F2 Boundaries (5) =================
    {
      id: 'T2-F2-01',
      tier: 2,
      feature: 'F2',
      title: 'Empty or whitespace-only folder name rejected on create and rename',
      async run({ app }) {
        await app.open('/');
        await app.createTextNote({ title: 'Seed', newFolderName: 'ValidFolder', from: 'empty' });
        await app.createFolder('   ');
        let folders = await app.getFolders();
        assert.deepEqual(folders.map(f => f.name), ['ValidFolder'], 'Blank folder name must not create a folder');

        await app.renameFolder('ValidFolder', '   ');
        folders = await app.getFolders();
        assert.deepEqual(folders.map(f => f.name), ['ValidFolder'], 'Blank folder rename must revert to original name');
      },
    },
    {
      id: 'T2-F2-02',
      tier: 2,
      feature: 'F2',
      title: 'Duplicate and very long (120-char) folder names handled without overflow',
      async run({ app }) {
        await app.open('/');
        const longName = 'A'.repeat(120);
        await app.createTextNote({ title: 'Seed', newFolderName: 'Shared', from: 'empty' });
        await app.createFolder('Shared');
        await app.createFolder(longName);
        const folders = await app.getFolders();
        assert.ok(folders.length >= 3, 'Expected all 3 folders created without collision');
        const sidebarOverflow = await app.page.evaluate(() => {
          const sb = document.getElementById('librarySidebar');
          return sb ? sb.scrollWidth > sb.clientWidth + 2 : false;
        });
        assert.equal(sidebarOverflow, false, 'Long folder name must not cause horizontal overflow in #librarySidebar');
      },
    },
    {
      id: 'T2-F2-03',
      tier: 2,
      feature: 'F2',
      title: 'XSS payload in folder name is safely escaped without DOM injection',
      async run({ app }) {
        await app.open('/');
        const payload = '<img src=x onerror="window.__xss=1">';
        await app.createTextNote({ title: 'Seed', newFolderName: payload, from: 'empty' });
        const check = await app.page.evaluate(() => ({
          xssFlag: window.__xss,
          injectedImgs: document.querySelectorAll('#folderList img').length,
          folderText: document.getElementById('folderList')?.textContent || '',
        }));
        assert.equal(check.xssFlag, undefined);
        assert.equal(check.injectedImgs, 0);
        assert.ok(check.folderText.includes('<img'), 'Literal escaped folder name should display');
      },
    },
    {
      id: 'T2-F2-04',
      tier: 2,
      feature: 'F2',
      title: 'Pressing Escape during inline folder rename aborts edit without mutating name',
      async run({ app }) {
        await app.open('/');
        await app.createTextNote({ title: 'Seed', newFolderName: 'Math', from: 'empty' });
        await app.renameFolder('Math', 'WrongName', { cancel: true });
        let folders = await app.getFolders();
        assert.deepEqual(folders.map(f => f.name), ['Math']);
        await app.reload();
        folders = await app.getFolders();
        assert.deepEqual(folders.map(f => f.name), ['Math']);
      },
    },
    {
      id: 'T2-F2-05',
      tier: 2,
      feature: 'F2',
      title: 'Undo window expires deterministically after 5 seconds via virtual clock',
      async run({ createPage, baseUrl }) {
        const { app, close } = await createPage({ virtualClock: true });
        try {
          await app.open(baseUrl);
          await app.createTextNote({ title: 'Keep', newFolderName: 'KeepFolder', from: 'empty' });
          await app.createTextNote({ title: 'Trash', newFolderName: 'TempFolder', from: 'sidebar' });
          await app.deleteFolder('TempFolder');
          await app.page.waitFor(() => document.getElementById('undoToast')?.classList.contains('show'), {
            timeoutMs: 2000,
            label: 'Undo toast shown',
          });
          await app.page.advanceVirtualClock(5200);
          await app.page.waitFor(() => !document.getElementById('undoToast')?.classList.contains('show'), {
            timeoutMs: 2000,
            label: 'Undo toast dismissed after 5200ms virtual clock advance',
          });
          await app.reload();
          const folders = await app.getFolders();
          assert.equal(folders.some(f => f.name === 'TempFolder'), false, 'Deleted folder must stay deleted after Undo expiry');
          app.assertZeroPageErrors();
        } finally {
          await close();
        }
      },
    },

    // ================= F3 Boundaries (5) =================
    {
      id: 'T2-F3-01',
      tier: 2,
      feature: 'F3',
      title: 'Promptless new note defaults to New Note while empty and auto-names on first line',
      async run({ app }) {
        await app.open('/');
        await app.createTextNote({ title: '', newFolderName: 'Notes', from: 'empty' });
        let notes = await app.getNotes();
        assert.equal(notes.length, 1);
        assert.equal(notes[0].title, 'New Note');
        await app.typeInEditor('   \n  ', { replace: true });
        notes = await app.getNotes();
        assert.equal(notes[0].title, 'New Note', 'Whitespace-only content must stay New Note');
        await app.typeInEditor('\n# Line One Title\n\nBody text', { replace: true });
        notes = await app.getNotes();
        assert.equal(notes[0].title, 'Line One Title');
      },
    },
    {
      id: 'T2-F3-02',
      tier: 2,
      feature: 'F3',
      title: 'Switching away immediately after typing flushes debounced save with zero data loss',
      async run({ app }) {
        await app.open('/');
        await app.createTextNote({ title: 'Note A', newFolderName: 'Notes', from: 'empty' });
        await app.createTextNote({ title: 'Note B', folderName: 'Notes', from: 'sidebar' });
        await app.selectNote('Note A');
        await app.typeInEditor('Unsaved draft line', { waitSave: false });
        // Immediately switch to Note B before 220ms debounce finishes
        await app.selectNote('Note B');
        await app.selectNote('Note A');
        assert.equal(await app.getEditorValue(), 'Unsaved draft line');
      },
    },
    {
      id: 'T2-F3-03',
      tier: 2,
      feature: 'F3',
      title: 'Rapid switching between 5 notes causes zero stale async preview cross-contamination',
      async run({ app }) {
        await app.open('/');
        for (let i = 1; i <= 5; i++) {
          await app.createTextNote({
            title: `Note ${i}`,
            ...(i === 1 ? { newFolderName: 'Rapid', from: 'empty' } : { folderName: 'Rapid', from: 'sidebar' }),
          });
          await app.typeInEditor(`# Note ${i}\n\n$$x_${i} = ${i * 10}$$`);
        }
        await app.page.evaluate(() => {
          const rows = Array.from(document.querySelectorAll('#noteList [data-note-id], #noteList .note-item, #noteList li'));
          const targets = rows.length ? rows : Array.from(document.querySelectorAll('#noteList > *'));
          targets.forEach(r => r.click());
        });
        await app.waitForPreviewReady({ expectMath: true });
        const editorVal = await app.getEditorValue();
        const previewHeading = await app.page.evaluate(() => document.querySelector('#preview h1')?.textContent?.replace(/#$/, '').trim() || '');
        assert.ok(editorVal.includes('# Note 5'));
        assert.equal(previewHeading, 'Note 5');
      },
    },
    {
      id: 'T2-F3-04',
      tier: 2,
      feature: 'F3',
      title: 'Currency amounts inside stored notes do not trigger false-positive MathJax parsing',
      async run({ app }) {
        await app.open('/');
        await app.createTextNote({ title: 'Budget', newFolderName: 'Finance', from: 'empty' });
        await app.typeInEditor('The cost is $15.50 and the tip is $3.00.');
        await app.waitForPreviewReady();
        const check = await app.page.evaluate(() => ({
          mjxCount: document.querySelectorAll('#preview mjx-container').length,
          text: document.getElementById('preview')?.textContent || '',
        }));
        assert.equal(check.mjxCount, 0, 'Currency amounts must not be parsed as MathJax');
        assert.ok(check.text.includes('$15.50'));
        assert.ok(check.text.includes('$3.00'));
      },
    },
    {
      id: 'T2-F3-05',
      tier: 2,
      feature: 'F3',
      title: 'Large 50KB+ Markdown + math note edits, saves, switches, and reloads cleanly',
      async run({ app }) {
        await app.open('/');
        await app.createTextNote({ title: 'Large Note', newFolderName: 'Heavy', from: 'empty' });
        await app.createTextNote({ title: 'Small Note', folderName: 'Heavy', from: 'sidebar' });
        await app.selectNote('Large Note');
        const chunk = '## Chunk\n\nIdentity $a^2 + b^2 = c^2$ in real vector spaces.\n\n';
        const largeText = chunk.repeat(950); // > 50KB
        assert.ok(largeText.length > 50000);
        await app.page.evaluate((txt) => {
          const el = document.getElementById('input');
          el.value = txt;
          el.dispatchEvent(new Event('input', { bubbles: true }));
        }, largeText);
        await app.waitForSaveIdle(8000);
        await app.selectNote('Small Note');
        await app.selectNote('Large Note');
        assert.equal((await app.getEditorValue()).length, largeText.length);
        await app.reload();
        assert.equal((await app.getEditorValue()).length, largeText.length);
      },
    },
    {
      id: 'T2-F3-06',
      tier: 2,
      feature: 'F3',
      title: 'Live search #librarySearchInput handles empty matches, Escape clear, and XSS-safe auto-title/snippet',
      async run({ app }) {
        await app.open('/');
        const xssLine1 = '<img src=x onerror="window.__xssTitle=1"> AlphaTitle';
        const xssLine2 = '<script>window.__xssSnippet=1</script> BodySnippet';
        await app.createTextNote({
          newFolderName: 'Notes',
          from: 'empty',
          autoTitleContent: `${xssLine1}\n${xssLine2}`,
        });

        const xssCheck = await app.page.evaluate(() => ({
          xssTitle: window.__xssTitle,
          xssSnippet: window.__xssSnippet,
          imgsInList: document.querySelectorAll('#noteList img').length,
          scriptsInList: document.querySelectorAll('#noteList script').length,
          handlersInList: document.querySelectorAll('#noteList [onerror], #noteList [onload]').length,
        }));
        assert.equal(xssCheck.xssTitle, undefined);
        assert.equal(xssCheck.xssSnippet, undefined);
        assert.equal(xssCheck.imgsInList, 0);
        assert.equal(xssCheck.scriptsInList, 0);
        assert.equal(xssCheck.handlersInList, 0);

        const cardsBefore = await app.getNoteCards();
        assert.equal(cardsBefore.notes.length, 1);
        assert.ok(cardsBefore.notes[0].title.includes('AlphaTitle'), `Expected literal XSS title, got "${cardsBefore.notes[0].title}"`);
        assert.ok(cardsBefore.notes[0].snippetText.includes('BodySnippet'), `Expected literal XSS snippet, got "${cardsBefore.notes[0].snippetText}"`);

        await app.searchLibraryNotes('zzz_no_match_999');
        await app.requireVisible('#librarySearchClearBtn', 'Clear search button when query non-empty');
        const emptyCards = await app.getNoteCards();
        assert.equal(emptyCards.notes.length, 0);
        const meta = await app.getLibraryMeta();
        assert.equal(meta.emptyListText, 'No matching notes.');

        // Escape inside #librarySearchInput clears search and restores matching notes
        await app.page.evaluate(() => document.getElementById('librarySearchInput')?.focus());
        await app.pressShortcut('Escape');
        await app.waitForSaveIdle();
        assert.equal((await app.getDomSnapshot()).librarySearchValue, '');
        await app.requireHidden('#librarySearchClearBtn', 'Clear search button hidden after Escape');
        assert.equal((await app.getNoteCards()).notes.length, 1);
      },
    },

    // ================= F4 Boundaries (5) =================
    {
      id: 'T2-F4-01',
      tier: 2,
      feature: 'F4',
      title: 'Unsupported binary file (.png) is rejected gracefully with warning toast',
      async run({ app }) {
        await app.open('/');
        await app.createTextNote({ title: 'Safe Note', newFolderName: 'Notes', from: 'empty' });
        await app.page.dispatchOsFileDrop([invalidPng], { drop: true });
        await app.page.waitFor(() => document.getElementById('undoToast')?.classList.contains('show'), {
          timeoutMs: 2500,
          label: 'unsupported file warning toast',
        });
        const msg = await app.page.evaluate(() => document.getElementById('undoToastMessage')?.textContent || '');
        assert.match(msg, /\.md|\.markdown|\.txt/i);
        const notes = await app.getNotes();
        assert.equal(notes.some(n => n.title.includes('invalid_binary')), false);
      },
    },
    {
      id: 'T2-F4-02',
      tier: 2,
      feature: 'F4',
      title: 'Importing 0-byte empty.md stores the file and clears previous preview safely',
      async run({ app }) {
        await app.open('/');
        await app.createTextNote({ title: 'Prior Note', newFolderName: 'Notes', from: 'empty' });
        await app.typeInEditor('# Previous Heading');
        await app.importFiles([emptyMd], { folderName: 'Notes', from: 'sidebar' });
        const notes = await app.getNotes();
        assert.ok(notes.some(n => n.title === 'empty.md'));
        assert.equal(await app.getEditorValue(), '');
        const hasPreviousHeading = await app.page.evaluate(() => (document.getElementById('preview')?.textContent || '').includes('Previous Heading'));
        assert.equal(hasPreviousHeading, false, 'Previous note preview must not leak into empty.md');
      },
    },
    {
      id: 'T2-F4-03',
      tier: 2,
      feature: 'F4',
      title: 'Importing .md with <script>/onerror/javascript: XSS payload is sanitized by DOMPurify',
      async run({ app }) {
        await app.open('/');
        await app.importFiles([xssMd], { newFolderName: 'Security', from: 'empty' });
        await app.waitForPreviewReady();
        const check = await app.page.evaluate(() => ({
          xss: window.__xss,
          scripts: document.querySelectorAll('#preview script').length,
          onerrorAttrs: document.querySelectorAll('#preview [onerror], #preview [onload]').length,
          text: document.getElementById('preview')?.textContent || '',
        }));
        assert.equal(check.xss, undefined);
        assert.equal(check.scripts, 0);
        assert.equal(check.onerrorAttrs, 0);
        assert.ok(check.text.includes('Normal markdown content renders safely.'));
      },
    },
    {
      id: 'T2-F4-04',
      tier: 2,
      feature: 'F4',
      title: 'Drag-leave without dropping cancels #dropOverlay cleanly',
      async run({ app }) {
        await app.open('/');
        await app.createTextNote({ title: 'Baseline', newFolderName: 'Notes', from: 'empty' });
        await app.page.dispatchOsFileDrop([lecture1], { drop: false, leave: true });
        const active = await app.page.evaluate(() => document.getElementById('dropOverlay')?.classList.contains('active') || false);
        assert.equal(active, false, '#dropOverlay must close on dragleave');
        const notes = await app.getNotes();
        assert.deepEqual(notes.map(n => n.title), ['Baseline']);
      },
    },
    {
      id: 'T2-F4-05',
      tier: 2,
      feature: 'F4',
      title: 'Re-importing identical .md filename into same folder deduplicates in place while separate folder keeps distinct copy',
      async run({ app }) {
        await app.open('/');
        await app.importFiles([lecture1], { newFolderName: 'CS', from: 'empty' });
        await app.importFiles([lecture1], { folderName: 'CS', from: 'sidebar' });
        const csNotes = await app.getNotes();
        assert.equal(csNotes.length, 1, `Expected deduplicated single note for re-import into CS, got ${csNotes.length}`);
        await app.createFolder('Archive');
        await app.importFiles([lecture1], { folderName: 'Archive', from: 'sidebar' });
        const archiveNotes = await app.getNotes();
        assert.equal(archiveNotes.length, 1, 'Expected separate note entry when importing same filename into different folder');
      },
    },
    {
      id: 'T2-F4-06',
      tier: 2,
      feature: 'F4',
      title: 'Mermaid HTML labels cannot clobber core app DOM IDs or names in preview or diagram modal',
      async run({ app }) {
        await app.open('/');
        await app.createTextNote({ newFolderName: 'Security', from: 'empty' });
        await app.typeInEditor([
          '# Mermaid Security',
          '',
          '```mermaid',
          'flowchart LR',
          '  A["<div id=\'moveNotePopover\'>FakePopover</div><div id=\'cmdBackdrop\'>FakeCmd</div><form name=\'evilForm\'><input name=\'cmdBackdrop\'></form>"] --> B["<span id=\'librarySidebar\'>FakeSidebar</span>"]',
          '```',
        ].join('\n'));
        await app.waitForPreviewReady({ expectMermaid: true });

        const check = await app.page.evaluate(() => ({
          foreignIds: document.querySelectorAll('#preview .mermaid-viewport foreignObject [id]').length,
          names: document.querySelectorAll('#preview .mermaid-viewport [name]').length,
          forms: document.querySelectorAll('#preview .mermaid-viewport form, #preview .mermaid-viewport input').length,
          popoverInPreview: Boolean(document.getElementById('moveNotePopover')?.closest('#preview')),
          cmdInPreview: Boolean(document.getElementById('cmdBackdrop')?.closest('#preview')),
          sidebarInPreview: Boolean(document.getElementById('librarySidebar')?.closest('#preview')),
        }));
        assert.equal(check.foreignIds, 0, 'Expected zero [id] inside Mermaid foreignObject');
        assert.equal(check.names, 0, 'Expected zero [name] inside Mermaid SVG');
        assert.equal(check.forms, 0, 'Expected zero form/input inside Mermaid SVG');
        assert.equal(check.popoverInPreview, false, 'Real #moveNotePopover must not be clobbered');
        assert.equal(check.cmdInPreview, false, 'Real #cmdBackdrop must not be clobbered');
        assert.equal(check.sidebarInPreview, false, 'Real #librarySidebar must not be clobbered');

        // Verify Expand modal also sanitizes and real overlays/compose still work
        await app.click('#preview .mermaid-card .mermaid-actions button:last-child', 'Expand Mermaid diagram');
        await app.page.waitFor(() => document.getElementById('diagramModal')?.classList.contains('open'), {
          timeoutMs: 2500,
          label: 'diagram modal open',
        });
        assert.equal(
          await app.page.evaluate(() => document.querySelectorAll('#diagramModalContent foreignObject [id], #diagramModalContent [name]').length),
          0
        );
        await app.pressShortcut('Escape');

        await app.openCommandPalette();
        assert.equal(await app.page.evaluate(() => document.getElementById('cmdBackdrop')?.classList.contains('open')), true);
        await app.pressShortcut('Escape');

        await app.click('#headerAddContentBtn', 'Topbar direct compose button');
        await app.waitForSaveIdle();
        assert.equal((await app.getNotes()).length, 2, 'Direct compose must continue working cleanly');
      },
    },

    // ================= F5 Boundaries (5) =================
    {
      id: 'T2-F5-01',
      tier: 2,
      feature: 'F5',
      title: 'Blank note rename rejected and Escape cancels rename',
      async run({ app }) {
        await app.open('/');
        await app.createTextNote({ title: 'Lecture 1', newFolderName: 'Notes', from: 'empty' });
        await app.renameNote('Lecture 1', '   ');
        let notes = await app.getNotes();
        assert.deepEqual(notes.map(n => n.title), ['Lecture 1']);

        await app.renameNote('Lecture 1', 'Temporary Name', { cancel: true });
        notes = await app.getNotes();
        assert.deepEqual(notes.map(n => n.title), ['Lecture 1']);
      },
    },
    {
      id: 'T2-F5-02',
      tier: 2,
      feature: 'F5',
      title: 'Unicode & XSS string in note title renders literally and safely',
      async run({ app }) {
        await app.open('/');
        await app.createTextNote({ title: 'Seed', newFolderName: 'Notes', from: 'empty' });
        const title = 'Bölüm 1 — <script>alert(1)</script> 📐';
        await app.renameNote('Seed', title);
        const check = await app.page.evaluate(() => ({
          activeTitle: document.querySelector('#noteList [data-note-id].active [data-role="note-title"]')?.textContent?.trim() || '',
          docTitle: document.title,
          scriptsInList: document.querySelectorAll('#noteList script').length,
        }));
        assert.equal(check.activeTitle, title);
        assert.ok(check.docTitle.includes(title));
        assert.equal(check.scriptsInList, 0);
      },
    },
    {
      id: 'T2-F5-03',
      tier: 2,
      feature: 'F5',
      title: 'Boundary Move Up on first note & Move Down on last note are safe no-ops',
      async run({ app }) {
        await app.open('/');
        await app.createTextNote({ title: 'A', newFolderName: 'Order', from: 'empty' });
        await app.createTextNote({ title: 'B', folderName: 'Order', from: 'sidebar' });
        await app.createTextNote({ title: 'C', folderName: 'Order', from: 'sidebar' });
        await app.moveNoteUp('A').catch(err => {
          if (err.classification === 'MISSING_CONTRACT') throw err;
        });
        await app.moveNoteDown('C').catch(err => {
          if (err.classification === 'MISSING_CONTRACT') throw err;
        });
        const notes = await app.getNotes();
        assert.deepEqual(notes.map(n => n.title), ['A', 'B', 'C']);
      },
    },
    {
      id: 'T2-F5-04',
      tier: 2,
      feature: 'F5',
      title: 'Move to folder popover with only 1 folder supports inline + New folder & move',
      async run({ app }) {
        await app.open('/');
        await app.createTextNote({ title: 'LoneNote', newFolderName: 'OnlyFolder', from: 'empty' });
        await app.moveNoteToFolder('LoneNote', null, { newFolderName: 'Archive' });
        const folders = await app.getFolders();
        assert.ok(folders.some(f => f.name === 'Archive'));
        await app.selectFolder('Archive');
        const notes = await app.getNotes();
        assert.deepEqual(notes.map(n => n.title), ['LoneNote']);
      },
    },
    {
      id: 'T2-F5-05',
      tier: 2,
      feature: 'F5',
      title: 'Deleting a non-active note keeps current active note selected & editable',
      async run({ app }) {
        await app.open('/');
        await app.createTextNote({ title: 'ActiveNote', newFolderName: 'Notes', from: 'empty' });
        await app.typeInEditor('Keep editing me');
        await app.createTextNote({ title: 'OtherNote', folderName: 'Notes', from: 'sidebar' });
        await app.selectNote('ActiveNote');
        await app.deleteNote('OtherNote');
        assert.equal(await app.getEditorValue(), 'Keep editing me');
        const notes = await app.getNotes();
        assert.deepEqual(notes.map(n => n.title), ['ActiveNote']);
        await app.clickUndoToast();
        const restored = await app.getNotes();
        assert.ok(restored.some(n => n.title === 'OtherNote'));
      },
    },
    {
      id: 'T2-F5-06',
      tier: 2,
      feature: 'F5',
      title: 'All Notes date-group ordering (Today/Yesterday/Previous 7 Days/Older) and disabled Move Up/Down preserve folder order',
      async run({ app }) {
        await app.open('/');
        await app.createTextNote({ title: 'Today Note', newFolderName: 'Alpha', from: 'empty' });
        await app.createTextNote({ title: 'Yesterday Note', folderName: 'Alpha', from: 'sidebar' });
        await app.createTextNote({ title: 'Week Note', folderName: 'Alpha', from: 'sidebar' });
        await app.createTextNote({ title: 'Older Note', newFolderName: 'Beta', from: 'sidebar' });
        await app.selectFolder('Alpha');
        await app.selectNote('Today Note');
        await app.waitForSaveIdle();

        // Backdate UI-created notes' updatedAt timestamps relative to todayStart (since VIRTUAL_CLOCK only advances forward while getDateGroupLabel compares against new Date())
        await app.page.evaluate(async () => {
          const d = new Date();
          const todayStart = new Date(d.getFullYear(), d.getMonth(), d.getDate()).getTime();
          const stamps = {
            'Today Note': Date.now(),
            'Yesterday Note': todayStart - 12 * 3600 * 1000,
            'Week Note': todayStart - 3 * 86400 * 1000,
            'Older Note': todayStart - 14 * 86400 * 1000,
          };
          if (window.__clarityStorageBackend === 'indexeddb' && window.__clarityDb) {
            const notes = await window.__clarityDb.getAllNotesMeta();
            notes.forEach(n => {
              if (stamps[n.title] !== undefined) n.updatedAt = stamps[n.title];
            });
            await window.__clarityDb.putNotesMetaBatch(notes);
          } else {
            const raw = JSON.parse(localStorage.getItem('clarityPadWorkspace') || '{}');
            (raw.notes || []).forEach(n => {
              if (stamps[n.title] !== undefined) n.updatedAt = stamps[n.title];
            });
            localStorage.setItem('clarityPadWorkspace', JSON.stringify(raw));
          }
        });

        await app.reload();
        await app.selectAllNotesView();

        const cards = await app.getNoteCards();
        assert.deepEqual(cards.dateGroups, ['Today', 'Yesterday', 'Previous 7 Days', 'Older']);
        assert.deepEqual(cards.notes.map(n => n.title), ['Today Note', 'Yesterday Note', 'Week Note', 'Older Note']);

        // Open #rowActionMenu on Yesterday Note in All Notes view and verify Move Up/Down are aria-disabled="true"
        const menuState = await app.page.evaluate(() => {
          const rows = Array.from(document.querySelectorAll('#noteList [data-note-id]'));
          const row = rows.find(r => r.querySelector('[data-role="note-title"]')?.textContent?.trim() === 'Yesterday Note');
          const btn = row?.querySelector('[data-action="menu"]');
          if (!btn) return { opened: false };
          btn.click();
          const menu = document.getElementById('rowActionMenu');
          const up = menu?.querySelector('[data-action="move-up"]');
          const down = menu?.querySelector('[data-action="move-down"]');
          return {
            opened: Boolean(menu && !menu.hidden),
            upDisabled: up?.getAttribute('aria-disabled'),
            downDisabled: down?.getAttribute('aria-disabled'),
          };
        });
        assert.equal(menuState.opened, true, 'Expected #rowActionMenu to open for Yesterday Note');
        assert.equal(menuState.upDisabled, 'true', 'Move Up must be aria-disabled="true" in All Notes view');
        assert.equal(menuState.downDisabled, 'true', 'Move Down must be aria-disabled="true" in All Notes view');

        // Clicking disabled Move Up/Down must not mutate folder order
        await app.page.clickSelector('#rowActionMenu [data-action="move-up"]');
        await app.page.evaluate(() => {
          const rows = Array.from(document.querySelectorAll('#noteList [data-note-id]'));
          const row = rows.find(r => r.querySelector('[data-role="note-title"]')?.textContent?.trim() === 'Yesterday Note');
          row?.querySelector('[data-action="menu"]')?.click();
        });
        await app.page.clickSelector('#rowActionMenu [data-action="move-down"]');

        await app.selectFolder('Alpha');
        assert.deepEqual((await app.getNotes()).map(n => n.title), ['Today Note', 'Yesterday Note', 'Week Note']);
      },
    },

    // ================= F6 Boundaries (5) =================
    {
      id: 'T2-F6-01',
      tier: 2,
      feature: 'F6',
      title: 'Legacy v5.5.0 non-empty clarityPadText migrates once to folder + note on first v6 load',
      async run({ createPage, baseUrl }) {
        const { app, close } = await createPage({
          initScripts: [
            `if (!sessionStorage.getItem('__e2e_seed_f601')) {
              sessionStorage.setItem('__e2e_seed_f601', '1');
              localStorage.setItem('clarityPadText', '# Legacy Study Note\\n\\n$$a^2 + b^2 = c^2$$');
            }`,
          ],
        });
        try {
          await app.open(baseUrl);
          await app.requireVisible('#librarySidebar', 'Sidebar visible after legacy migration');
          await app.waitForPreviewReady({ expectMath: true });
          const folders = await app.getFolders();
          assert.ok(folders.some(f => f.name === 'General'), `Expected migrated General folder, got ${JSON.stringify(folders)}`);
          const notes = await app.getNotes();
          assert.ok(notes.some(n => n.title.includes('Legacy Study Note')), `Expected migrated note title, got ${JSON.stringify(notes)}`);
          await app.reload();
          assert.ok((await app.getEditorValue()).includes('$$a^2 + b^2 = c^2$$'));
          app.assertZeroPageErrors();
        } finally {
          await close();
        }
      },
    },
    {
      id: 'T2-F6-02',
      tier: 2,
      feature: 'F6',
      title: 'Legacy clarityPadText sync does not resurrect phantom notes after deleting all notes',
      async run({ app }) {
        await app.open('/');
        await app.createTextNote({ title: 'Temp', newFolderName: 'Notes', from: 'empty' });
        await app.typeInEditor('Important text');
        await app.deleteNote('Temp');
        await app.requireVisible('#folderEmptyState', 'Folder empty state');
        await app.reload();
        await app.requireVisible('#folderEmptyState', 'Folder empty state persists after reload');
        assert.deepEqual(await app.getNotes(), [], 'No phantom note resurrected');
      },
    },
    {
      id: 'T2-F6-03',
      tier: 2,
      feature: 'F6',
      title: 'localStorage QuotaExceededError does not crash editing',
      async run({ createPage, baseUrl }) {
        const { app, close } = await createPage({ storageQuotaMock: true });
        try {
          await app.open(baseUrl);
          await app.createTextNote({ title: 'Quota Test', newFolderName: 'Notes', from: 'empty' });
          await app.page.setStorageQuotaFailure(true);
          await app.typeInEditor('# Still Editable\n\nQuota warning should appear');
          await app.page.waitFor(() => document.getElementById('undoToast')?.classList.contains('show'), {
            timeoutMs: 3000,
            label: 'storage quota warning toast',
          });
          assert.ok((await app.getEditorValue()).includes('Still Editable'));
          app.assertZeroPageErrors();
        } finally {
          await close();
        }
      },
    },
    {
      id: 'T2-F6-04',
      tier: 2,
      feature: 'F6',
      title: 'Cross-tab folder deletion leaves surviving tab recovering gracefully on reload',
      async run({ app, browser, baseUrl }) {
        await app.open('/');
        await app.createTextNote({ title: 'Note 1', newFolderName: 'Folder 1', from: 'empty' });
        await app.createTextNote({ title: 'Note 2', newFolderName: 'Folder 2', from: 'sidebar' });

        // Open a second target in the SAME BrowserContext (sharing localStorage)
        const { targetId } = await browser.client.send('Target.createTarget', {
          url: baseUrl,
          browserContextId: app.page.browserContextId,
          width: 1440,
          height: 900,
        });
        const { sessionId } = await browser.client.send('Target.attachToTarget', { targetId, flatten: true });
        const { CdpPage } = await import('../helpers/cdp-driver.mjs');
        const { ClarityPadPage } = await import('../helpers/claritypad-page.mjs');
        const tab2Cdp = new CdpPage({
          client: browser.client,
          browserContextId: app.page.browserContextId,
          targetId,
          sessionId,
          downloadDir: app.page.downloadDir,
        });
        await tab2Cdp.init({ viewport: { width: 1440, height: 900, mobile: false } });
        const tab2 = new ClarityPadPage(tab2Cdp, baseUrl);
        try {
          await tab2.open(baseUrl);
          await tab2.deleteFolder('Folder 2');
        } finally {
          for (const unsub of tab2Cdp.unsubs) {
            try { unsub(); } catch {}
          }
          tab2Cdp.unsubs.length = 0;
          browser.client.clearSession(tab2Cdp.sessionId);
          await browser.client.send('Target.closeTarget', { targetId }).catch(() => {});
        }

        await app.reload();
        const folders = await app.getFolders();
        assert.deepEqual(folders.map(f => f.name), ['Folder 1']);
        app.assertZeroPageErrors();
      },
    },
    {
      id: 'T2-F6-05',
      tier: 2,
      feature: 'F6',
      title: 'Deleted note stays deleted across reload once 5s Undo expires',
      async run({ createPage, baseUrl }) {
        const { app, close } = await createPage({ virtualClock: true });
        try {
          await app.open(baseUrl);
          await app.createTextNote({ title: 'Keep', newFolderName: 'Notes', from: 'empty' });
          await app.createTextNote({ title: 'DeleteMe', folderName: 'Notes', from: 'sidebar' });
          await app.deleteNote('DeleteMe');
          await app.page.advanceVirtualClock(5200);
          await app.reload();
          const notes = await app.getNotes();
          assert.deepEqual(notes.map(n => n.title), ['Keep']);
          app.assertZeroPageErrors();
        } finally {
          await close();
        }
      },
    },

    // ================= F7 Boundaries (5) =================
    {
      id: 'T2-F7-01',
      tier: 2,
      feature: 'F7',
      title: 'Broken LaTeX triggers #mathErrorBtn, #mathStatusDot.error, and Jump-to-Error',
      async run({ app }) {
        await app.open('/');
        await app.createTextNote({ title: 'Broken Math', newFolderName: 'Math', from: 'empty' });
        await app.typeInEditor('# Broken\n\n$$\\frac{missing$$');
        await app.waitForPreviewReady({ expectMathError: true });
        const state = await app.page.evaluate(() => ({
          dotErr: document.getElementById('mathStatusDot')?.classList.contains('error') || false,
          btnHidden: document.getElementById('mathErrorBtn')?.hidden ?? true,
          btnText: document.getElementById('mathErrorBtn')?.textContent?.trim() || '',
        }));
        assert.equal(state.dotErr, true);
        assert.equal(state.btnHidden, false);
        assert.match(state.btnText, /syntax error/i);
        await app.click('#mathErrorBtn', 'Math error pill');
        const focused = await app.page.evaluate(() => document.activeElement?.id === 'input');
        assert.equal(focused, true);
      },
    },
    {
      id: 'T2-F7-02',
      tier: 2,
      feature: 'F7',
      title: 'Invalid Mermaid syntax shows .mermaid-error-banner and falls back to source safely',
      async run({ app }) {
        await app.open('/');
        await app.createTextNote({ title: 'Broken Mermaid', newFolderName: 'Diagrams', from: 'empty' });
        await app.typeInEditor('```mermaid\nflowchart INVALID >>>\n```\n\n$$a+b$$');
        await app.waitForPreviewReady({ expectMermaidError: true, expectMath: true });
        const check = await app.page.evaluate(() => ({
          banner: document.querySelector('#preview .mermaid-error-banner')?.textContent || '',
          view: document.querySelector('#preview .mermaid-card')?.getAttribute('data-view') || '',
          mjx: document.querySelectorAll('#preview mjx-container svg').length,
        }));
        assert.match(check.banner, /Mermaid syntax error/i);
        assert.equal(check.view, 'source');
        assert.ok(check.mjx >= 1);
      },
    },
    {
      id: 'T2-F7-03',
      tier: 2,
      feature: 'F7',
      title: 'Find Bar shows No results on unmatched query and ignores mjx-container internals',
      async run({ app }) {
        await app.open('/');
        await app.createTextNote({ title: 'Search Edge', newFolderName: 'Notes', from: 'empty' });
        await app.typeInEditor('Simple prose word alpha and formula $$\\alpha + \\beta$$');
        await app.waitForPreviewReady({ expectMath: true });
        await app.pressShortcut('Ctrl+Shift+F');
        await app.page.insertText('zzzz_nonexistent_term');
        await app.page.waitFor(() => document.getElementById('findCount')?.classList.contains('none'), {
          timeoutMs: 2500,
          label: '#findCount.none 0/0',
        });
        assert.equal(
          await app.page.evaluate(() => document.getElementById('findCount')?.textContent?.trim()),
          '0/0'
        );
        await app.fillInput('#findInput', 'alpha', 'Find input');
        const marks = await app.page.evaluate(() => ({
          total: document.querySelectorAll('#preview mark.find-match').length,
          insideMjx: document.querySelectorAll('#preview mjx-container mark.find-match').length,
        }));
        assert.equal(marks.total, 1);
        assert.equal(marks.insideMjx, 0, 'Find must never mutate inside mjx-container');
      },
    },
    {
      id: 'T2-F7-04',
      tier: 2,
      feature: 'F7',
      title: 'Turkish/German Markdown TOC anchor links scroll preview to target heading',
      async run({ app }) {
        await app.open('/');
        await app.importFiles([lecture1], { newFolderName: 'Anchors', from: 'empty' });
        await app.waitForPreviewReady({ expectMath: true });
        await app.page.evaluate(() => {
          const shell = document.getElementById('previewShell');
          if (shell) shell.scrollTop = shell.scrollHeight;
        });
        await app.click('#preview a[href="#bölüm-0-büyük-resim"]', 'Turkish/German TOC link');
        await app.page.waitFor(() => (document.getElementById('previewShell')?.scrollTop ?? 9999) < 120, {
          timeoutMs: 3000,
          label: 'previewShell scrolled back to heading #bölüm-0-büyük-resim',
        });
      },
    },
    {
      id: 'T2-F7-05',
      tier: 2,
      feature: 'F7',
      title: 'SyncTeX double-click on preview heading jumps editor cursor & exits Reader Mode',
      async run({ app }) {
        await app.open('/');
        await app.createTextNote({ title: 'SyncTeX', newFolderName: 'Study', from: 'empty' });
        await app.typeInEditor('# Top Heading\n\nIntro\n\n## Target Equation Section\n\nParagraph');
        await app.pressShortcut('Ctrl+E');
        assert.equal(
          await app.page.evaluate(() => document.getElementById('wrap')?.classList.contains('reading-only')),
          true
        );
        await app.page.dblclickSelector('#preview h2');
        await app.page.waitFor(() => !document.getElementById('wrap')?.classList.contains('reading-only'), {
          timeoutMs: 2500,
          label: 'SyncTeX exits reading-only mode',
        });
        const focused = await app.page.evaluate(() => document.activeElement?.id === 'input');
        assert.equal(focused, true);
      },
    },

    // ================= F8 Boundaries (5) =================
    {
      id: 'T2-F8-01',
      tier: 2,
      feature: 'F8',
      title: 'Escape closes open overlays and modals without altering active note text',
      async run({ app }) {
        await app.open('/');
        await app.createTextNote({ title: 'Overlay Safe', newFolderName: 'Notes', from: 'empty' });
        await app.typeInEditor('Preserved note text');

        await app.openCommandPalette();
        await app.pressShortcut('Escape');
        assert.equal(await app.page.evaluate(() => document.getElementById('cmdBackdrop')?.classList.contains('open')), false);

        await app.pressShortcut('Ctrl+Shift+F');
        await app.pressShortcut('Escape');
        assert.equal(await app.page.evaluate(() => document.getElementById('findBar')?.classList.contains('open')), false);

        await app.openMoreMenu();
        await app.pressShortcut('Escape');
        assert.equal(await app.page.evaluate(() => document.getElementById('settingsBackdrop')?.classList.contains('open')), false);

        await app.click('#newFolderBtn', 'New Folder button');
        await app.pressShortcut('Escape');
        await app.requireHidden('#folderActionMenu', 'Folder action menu after Escape');

        await app.openNewFolderInline();
        await app.pressShortcut('Escape');
        await app.requireHidden('#newFolderInput', 'New folder input after Escape');

        await app.openMoveToFolderPopover('Overlay Safe');
        await app.pressShortcut('Escape');
        await app.requireHidden('#moveNotePopover', 'Move note popover after Escape');

        assert.equal(await app.getEditorValue(), 'Preserved note text');
      },
    },
    {
      id: 'T2-F8-02',
      tier: 2,
      feature: 'F8',
      title: 'Cmd/Ctrl+K on clean empty state works safely without uncaught errors',
      async run({ app }) {
        await app.open('/');
        await app.requireVisible('#workspaceEmptyState', 'Workspace empty state');
        await app.openCommandPalette();
        await app.pressShortcut('Escape');
        app.assertZeroPageErrors();
      },
    },
    {
      id: 'T2-F8-03',
      tier: 2,
      feature: 'F8',
      title: 'Mobile (390x844) drawer, folder/note switch, and Reader Mode work with zero overflow',
      async run({ app }) {
        await app.page.setViewport({ width: 390, height: 844, mobile: true });
        await app.open('/');
        await app.createTextNote({ title: 'Mobile Note', newFolderName: 'MobileFolder', from: 'empty' });
        await app.typeInEditor('# Mobile\n\nReadable on phone');
        if (!(await app.isVisible('#librarySidebar'))) {
          await app.toggleSidebarViaButton();
        }
        await app.createFolder('SecondMobile');
        await app.selectFolder('MobileFolder');
        await app.pressShortcut('Ctrl+E');
        const overflow = await app.page.evaluate(() => document.documentElement.scrollWidth > window.innerWidth);
        assert.equal(overflow, false, 'Mobile viewport must have zero horizontal overflow');
      },
    },
    {
      id: 'T2-F8-04',
      tier: 2,
      feature: 'F8',
      title: 'Zero <select> elements anywhere in DOM across all UI states',
      async run({ app }) {
        await app.open('/');
        await app.assertZeroSelects('empty state');

        await app.createTextNote({ title: 'ZeroSelect', newFolderName: 'Notes', from: 'empty' });
        await app.assertZeroSelects('workspace');
        await app.selectAllNotesView();
        await app.assertZeroSelects('All Notes view');
        await app.openMoreMenu();
        await app.assertZeroSelects('#settingsModal');
        await app.pressShortcut('Escape');
        await app.openMoveToFolderPopover('ZeroSelect');
        await app.assertZeroSelects('#moveNotePopover');
      },
    },
    {
      id: 'T2-F8-05',
      tier: 2,
      feature: 'F8',
      title: 'Zero banned design tokens and @media print hides sidebar & editor while keeping preview',
      async run({ app }) {
        await app.open('/');
        await app.createTextNote({ title: 'Print Check', newFolderName: 'PrintFolder', from: 'empty' });
        await app.typeInEditor('# Printable Heading\n\nPrintable body');

        const tokenCheck = await app.page.evaluate(() => {
          const cssText = Array.from(document.querySelectorAll('style')).map(s => s.textContent || '').join('\n').toLowerCase();
          return {
            has105: cssText.includes('10.5px'),
            hasPurple1: cssText.includes('#af52de'),
            hasPurple2: cssText.includes('#9333ea'),
          };
        });
        assert.deepEqual(tokenCheck, { has105: false, hasPurple1: false, hasPurple2: false });

        await app.page.emulateMedia('print');
        const printState = await app.page.evaluate(() => {
          const disp = sel => {
            const el = document.querySelector(sel);
            return el ? getComputedStyle(el).display : 'missing';
          };
          return {
            sidebar: disp('#librarySidebar'),
            header: disp('#stageFloatingHeader'),
            inputPane: disp('.input-pane'),
            findBar: disp('#findBar'),
            outline: disp('#outlineDrawer'),
            preview: disp('#preview'),
          };
        });
        assert.equal(printState.sidebar, 'none', '#librarySidebar must be hidden in print media');
        assert.equal(printState.header, 'none', '#stageFloatingHeader must be hidden in print media');
        assert.equal(printState.inputPane, 'none', '.input-pane must be hidden in print media');
        assert.notEqual(printState.preview, 'none', '#preview must remain visible in print media');
      },
    },
    {
      id: 'T2-F8-06',
      tier: 2,
      feature: 'F8',
      title: '180KB+ large Markdown renders without freeze, updates scroll outline, skips clarityPadText bloat, and preserves pre-existing notes',
      async run({ createPage, baseUrl }) {
        const preSavedBody = '# PreExisting Note\n\nImportant saved work that must never be lost.';
        const preWs = {
          version: 1,
          activeFolderId: 'fld_pre',
          activeNoteId: 'note_pre',
          sidebarOpen: true,
          readingOnly: false,
          folders: [{ id: 'fld_pre', name: 'ExistingDocs', createdAt: 1000 }],
          notes: [{
            id: 'note_pre',
            folderId: 'fld_pre',
            title: 'PreExisting.md',
            kind: 'markdown-file',
            sourceFileName: 'PreExisting.md',
            titleManual: true,
            order: 0,
            createdAt: 1000,
            updatedAt: 2000,
          }],
        };
        const { app, close } = await createPage({
          initScripts: [
            `if (!sessionStorage.getItem('__e2e_seed_f806')) {
              sessionStorage.setItem('__e2e_seed_f806', '1');
              localStorage.setItem('clarityPadWorkspace', ${JSON.stringify(JSON.stringify(preWs))});
              localStorage.setItem('clarityPadNote_note_pre', ${JSON.stringify(preSavedBody)});
            }`,
          ],
        });
        try {
          await app.open(baseUrl);
          assert.ok((await app.getEditorValue()).includes('Important saved work'), 'Pre-existing note must load intact');

          const block = (i) => [
            `## Section ${i}: Optimization`,
            '',
            `Minimize \\alpha_k + \\beta_k with cost $14.50 in step ${i}.`,
            '',
            `$$\\mathcal{L}_${i}(\\theta) = \\frac{1}{N}\\sum_{j=1}^N (y_j - \\hat{y}_j)^2$$`,
            '',
            '```js',
            `const step${i} = x => x * ${i};`,
            '```',
            '',
          ].join('\n');
          const parts = ['# Heavy 180KB Document\n'];
          for (let i = 1; i <= 900; i++) parts.push(block(i));
          const largeMd = parts.join('\n');
          assert.ok(largeMd.length > 180000, `Expected >180000 bytes, got ${largeMd.length}`);

          await app.createTextNote({ title: 'HeavyPerfNote', folderName: 'ExistingDocs', from: 'sidebar' });
          await app.page.evaluate(async (txt) => {
            const el = document.getElementById('input');
            el.value = txt;
            el.dispatchEvent(new Event('input', { bubbles: true }));
          }, largeMd);
          await app.waitForSaveIdle(10000);
          await app.waitForPreviewReady({ expectMath: true, timeoutMs: 12000 });

          // Verify outline populated and scroll spy highlights an active heading without hanging
          const scrollMetrics = await app.page.evaluate(async () => {
            const ps = document.getElementById('previewShell');
            ps.scrollTop = Math.floor(ps.scrollHeight * 0.55);
            updatePreviewScrollUi();
            await new Promise(res => requestAnimationFrame(() => requestAnimationFrame(res)));
            return {
              outlineCount: document.querySelectorAll('#outlineList .outline-item').length,
              activeCount: document.querySelectorAll('#outlineList .outline-item.active').length,
              progressWidth: document.getElementById('readingProgress')?.style?.width || '0%',
              legacyMirror: localStorage.getItem('clarityPadText'),
            };
          });
          assert.ok(scrollMetrics.outlineCount > 400, `Expected >400 outline items, got ${scrollMetrics.outlineCount}`);
          assert.equal(scrollMetrics.activeCount, 1, 'Expected exactly one active outline item after mid-scroll');
          assert.notEqual(scrollMetrics.progressWidth, '0.0%');
          assert.equal(scrollMetrics.legacyMirror, null, 'Large >32KB note must not duplicate into clarityPadText');

          // Reload and verify BOTH pre-existing note and new 180KB note survived cleanly
          await app.reload();
          assert.ok((await app.getEditorValue()).includes('# Heavy 180KB Document'));
          await app.selectNote('PreExisting.md');
          assert.equal(await app.getEditorValue(), preSavedBody);
          app.assertZeroPageErrors();
        } finally {
          await close();
        }
      },
    },
    {
      id: 'T2-F6-06',
      tier: 2,
      feature: 'F6',
      title: 'IndexedDB migrates localStorage notes, exposes storage estimate UI, and falls back gracefully when IDB fails',
      async run({ createPage, baseUrl }) {
        // Part 1: Verified localStorage -> IndexedDB migration + cleanup + estimate display
        const seedWs = {
          version: 1,
          activeFolderId: 'fld_mig',
          activeNoteId: 'nte_mig1',
          folders: [{ id: 'fld_mig', name: 'Migrated', order: 0, createdAt: 1000, updatedAt: 1000 }],
          notes: [
            { id: 'nte_mig1', folderId: 'fld_mig', title: 'Alpha.md', kind: 'markdown-file', sourceFileName: 'Alpha.md', titleManual: true, order: 0, createdAt: 1000, updatedAt: 2000 },
            { id: 'nte_mig2', folderId: 'fld_mig', title: 'Beta Note', kind: 'text-note', titleManual: true, order: 1, createdAt: 1000, updatedAt: 2100 },
          ],
        };
        const p1 = await createPage({
          initScripts: [
            `if (!sessionStorage.getItem('__e2e_seed_f606')) {
              sessionStorage.setItem('__e2e_seed_f606', '1');
              localStorage.setItem('clarityPadWorkspace', ${JSON.stringify(JSON.stringify(seedWs))});
              localStorage.setItem('clarityPadNote_nte_mig1', '# Alpha\\n\\nFirst migrated file $$x^2$$');
              localStorage.setItem('clarityPadNote_nte_mig2', '# Beta Note\\n\\nSecond note snippet');
            }`,
          ],
        });
        try {
          await p1.app.open(baseUrl);
          const migState = await p1.app.page.evaluate(() => ({
            backend: window.__clarityStorageBackend,
            lsWs: localStorage.getItem('clarityPadWorkspace'),
            lsN1: localStorage.getItem('clarityPadNote_nte_mig1'),
            lsN2: localStorage.getItem('clarityPadNote_nte_mig2'),
            editor: document.getElementById('input')?.value || '',
          }));
          assert.equal(migState.backend, 'indexeddb');
          assert.equal(migState.lsWs, null, 'clarityPadWorkspace should be cleaned after verified migration');
          assert.equal(migState.lsN1, null, 'clarityPadNote_nte_mig1 should be cleaned after verified migration');
          assert.equal(migState.lsN2, null, 'clarityPadNote_nte_mig2 should be cleaned after verified migration');
          assert.ok(migState.editor.includes('First migrated file'));

          await p1.app.openMoreMenu();
          const estText = await p1.app.page.evaluate(() => document.getElementById('storageEstimateValue')?.textContent?.trim() || '');
          assert.ok(estText.length > 0 && estText !== 'Local', `Expected live storage estimate label, got "${estText}"`);
          await p1.app.pressShortcut('Escape');

          await p1.app.reload();
          assert.ok((await p1.app.getEditorValue()).includes('First migrated file'));
          await p1.app.selectNote('Beta Note');
          assert.ok((await p1.app.getEditorValue()).includes('Second note snippet'));
          p1.app.assertZeroPageErrors();
        } finally {
          await p1.close();
        }

        // Part 2: IndexedDB unavailable -> explicit warning toast & localStorage fallback
        const p2 = await createPage({
          initScripts: [
            `Object.defineProperty(window, 'indexedDB', {
              configurable: true,
              get() {
                return {
                  open() { throw new DOMException('IndexedDB blocked', 'SecurityError'); }
                };
              }
            });`,
            `if (!sessionStorage.getItem('__e2e_seed_f606_fb')) {
              sessionStorage.setItem('__e2e_seed_f606_fb', '1');
              localStorage.setItem('clarityPadText', '# Fallback Works\\n\\nSafe under localStorage');
            }`,
          ],
        });
        try {
          await p2.app.open(baseUrl);
          const fbState = await p2.app.page.evaluate(() => ({
            backend: window.__clarityStorageBackend,
            editor: document.getElementById('input')?.value || '',
            toastVisible: document.getElementById('undoToast')?.classList.contains('show') || false,
            toastMsg: document.getElementById('undoToastMessage')?.textContent || '',
          }));
          assert.equal(fbState.backend, 'localStorage');
          assert.ok(fbState.editor.includes('Safe under localStorage'));
          assert.equal(fbState.toastVisible, true, 'Fallback warning toast should be shown when IDB fails');
          assert.ok(fbState.toastMsg.toLowerCase().includes('indexeddb'));
          p2.app.assertZeroPageErrors();
        } finally {
          await p2.close();
        }
      },
    },
    {
      id: 'T2-F6-07',
      tier: 2,
      feature: 'F6',
      title: 'Bulk import preserves subfolders, virtualizes 100+ sidebar note list, and flushes decoupled saves on visibilitychange',
      async run({ createPage, baseUrl }) {
        const { app, close } = await createPage();
        try {
          await app.open(baseUrl);

          // 1. Subfolder hierarchy import via relativePath entries (simulating folder drag-drop / webkitdirectory)
          const hierResult = await app.page.evaluate(async () => {
            const mkFile = (name, rel, body) => ({
              file: new File([body], name, { type: 'text/markdown' }),
              relativePath: rel,
            });
            const entries = [
              mkFile('overview.md', 'CS101/overview.md', '# CS101 Overview\nCourse syllabus'),
              mkFile('week1.md', 'CS101/Week1/week1.md', '# Week 1\nBig-O analysis'),
              mkFile('week2.md', 'CS101/Week2/week2.md', '# Week 2\nRecurrence relations'),
            ];
            await importMarkdownFiles(entries, null);
            const ws = getWorkspaceState();
            return {
              folderNames: ws.folders.map(f => f.name),
              noteCount: ws.notes.length,
            };
          });
          assert.ok(hierResult.folderNames.includes('CS101'), `Missing CS101 folder: ${JSON.stringify(hierResult.folderNames)}`);
          assert.ok(hierResult.folderNames.includes('CS101/Week1'), `Missing CS101/Week1 folder: ${JSON.stringify(hierResult.folderNames)}`);
          assert.ok(hierResult.folderNames.includes('CS101/Week2'), `Missing CS101/Week2 folder: ${JSON.stringify(hierResult.folderNames)}`);
          assert.equal(hierResult.noteCount, 3);

          // 2. Bulk import 120 files into CS101 -> verify sidebar list virtualization keeps rendered DOM rows bounded
          const virtMetrics = await app.page.evaluate(async () => {
            const ws = getWorkspaceState();
            const csFolder = ws.folders.find(f => f.name === 'CS101');
            const files = [];
            for (let i = 1; i <= 120; i++) {
              files.push(new File([`# Lecture ${i}\n\nNotes for lecture ${i}.`], `lecture_${String(i).padStart(3, '0')}.md`, { type: 'text/markdown' }));
            }
            await importMarkdownFiles(files, { folderId: csFolder.id });
            const list = document.getElementById('noteList');
            const scroller = list.parentElement;
            const initialRendered = list.querySelectorAll('[data-note-id]').length;
            const totalAttr = list.getAttribute('data-total-items');
            const isVirt = list.getAttribute('data-virtualized');
            const initialScrollTop = scroller.scrollTop;

            // Scroll to top -> row 0 (overview.md) should become rendered
            scroller.scrollTop = 0;
            scroller.dispatchEvent(new Event('scroll'));
            await new Promise(r => requestAnimationFrame(() => requestAnimationFrame(r)));
            const topTitles = Array.from(list.querySelectorAll('[data-note-id] [data-role="note-title"]')).map(el => el.textContent.trim());
            const topRendered = list.querySelectorAll('[data-note-id]').length;

            return {
              initialRendered,
              topRendered,
              totalAttr,
              isVirt,
              initialScrollTop,
              hasTopNote: topTitles.includes('overview.md'),
            };
          });
          assert.equal(virtMetrics.isVirt, 'true', 'Sidebar note list should activate virtualization for >60 notes');
          assert.equal(virtMetrics.totalAttr, '121');
          assert.ok(virtMetrics.initialRendered < 55, `Expected bounded virtual DOM (<55 rows), got ${virtMetrics.initialRendered}`);
          assert.ok(virtMetrics.topRendered < 55, `Expected bounded virtual DOM after scroll (<55 rows), got ${virtMetrics.topRendered}`);
          assert.equal(virtMetrics.hasTopNote, true, 'Scrolling to top of virtualized list should materialize first note');

          // 3. Decoupled save flushes on visibilitychange -> hidden and survives reload
          await app.page.evaluate(() => {
            const el = document.getElementById('input');
            el.value = '# Visibility Flushed Note\n\nSaved via visibilitychange hidden event.';
            el.dispatchEvent(new Event('input', { bubbles: true }));
            Object.defineProperty(document, 'visibilityState', { configurable: true, get: () => 'hidden' });
            document.dispatchEvent(new Event('visibilitychange'));
          });
          await app.reload();
          assert.ok((await app.getEditorValue()).includes('Saved via visibilitychange hidden event.'));
          app.assertZeroPageErrors();
        } finally {
          await close();
        }
      },
    },
    {
      id: 'T2-F8-07',
      tier: 2,
      feature: 'F8',
      title: 'Incremental block reconciliation preserves untouched MathJax DOM, honors \\newcommand across lazy blocks, and exports unrendered blocks',
      async run({ createPage, baseUrl }) {
        const { app, close } = await createPage();
        try {
          await app.open(baseUrl);
          await app.waitForLibraries(15000);
          await app.createTextNote({ title: 'IncrementalDoc', from: 'empty' });

          // 1. Build a 65-section lazy document with a macro defined at top and used at section 60
          const sections = [
            '# Incremental Benchmark Doc',
            '',
            '$$\\newcommand{\\myvec}[1]{\\mathbf{#1}}$$',
            '',
            'Stable math block: $$E = mc^2$$',
            '',
            'Editable intro paragraph alpha.',
            '',
          ];
          for (let i = 1; i <= 62; i++) {
            sections.push(`## Lazy Section ${i}`);
            sections.push('');
            if (i === 60) {
              sections.push('Macro verification in far block: $$\\myvec{v} + \\myvec{w} = \\myvec{u}$$');
            } else if (i === 62) {
              sections.push('Final tail marker SentinelTail62 with <script>alert(1)</script> and $$a^2 + b^2 = c^2$$');
            } else {
              sections.push(`Paragraph body for section ${i} with inline math $\\alpha_${i} + \\beta_${i}$.`);
            }
            sections.push('');
          }
          const initialDoc = sections.join('\n');

          await app.page.evaluate(async (doc) => {
            const el = document.getElementById('input');
            el.value = doc;
            await renderPreview();
          }, initialDoc);
          await app.waitForPreviewReady({ expectMath: true, timeoutMs: 12000 });

          // Verify lazy blocks exist, mark untouched E=mc^2 MathJax DOM node, then edit ONLY "Editable intro paragraph alpha."
          const reconCheck = await app.page.evaluate(async () => {
            const lazyBefore = document.querySelectorAll('#preview .preview-block[data-hydrated="0"]').length;
            const blocks = Array.from(document.querySelectorAll('#preview .preview-block'));
            const stableBlock = blocks.find(b => (b.textContent || '').includes('Stable math block'));
            const stableMjx = stableBlock ? stableBlock.querySelector('mjx-container') : null;
            if (stableMjx) stableMjx.__untouchedMarker = 9991;

            // Export BEFORE scrolling must include SentinelTail62 and strip <script>
            const exportedHtml = getCleanExportHtml();

            // Edit only the editable paragraph
            const el = document.getElementById('input');
            el.value = el.value.replace('Editable intro paragraph alpha.', 'Editable intro paragraph BetaUpdated.');
            await renderPreview();

            const blocksAfter = Array.from(document.querySelectorAll('#preview .preview-block'));
            const stableAfter = blocksAfter.find(b => (b.textContent || '').includes('Stable math block'));
            const stableMjxAfter = stableAfter ? stableAfter.querySelector('mjx-container') : null;
            const editedPresent = blocksAfter.some(b => (b.textContent || '').includes('BetaUpdated'));

            // Jump via outline anchor to Lazy Section 60 (uses \myvec defined in Block 1)
            scrollToPreviewAnchor('lazy-section-60');
            // Wait for lazy block's async MathJax pass to finish
            await new Promise(r => setTimeout(r, 450));
            const sec60Block = Array.from(document.querySelectorAll('#preview .preview-block'))
              .find(b => (b.textContent || '').includes('Macro verification in far block'));
            const sec60Mjx = sec60Block ? sec60Block.querySelectorAll('mjx-container').length : 0;
            const sec60Errs = sec60Block ? sec60Block.querySelectorAll('mjx-merror').length : -1;

            return {
              lazyBefore,
              markerPreserved: Boolean(stableMjxAfter && stableMjxAfter.__untouchedMarker === 9991),
              editedPresent,
              exportHasTail: exportedHtml.includes('SentinelTail62'),
              exportHasScript: exportedHtml.toLowerCase().includes('<script'),
              sec60Mjx,
              sec60Errs,
            };
          });

          assert.ok(reconCheck.lazyBefore > 20, `Expected >20 initially lazy blocks, got ${reconCheck.lazyBefore}`);
          assert.equal(reconCheck.markerPreserved, true, 'Untouched block MathJax DOM node must stay intact across edits');
          assert.equal(reconCheck.editedPresent, true, 'Edited block must update in preview');
          assert.equal(reconCheck.exportHasTail, true, 'getCleanExportHtml() must include unrendered lazy tail blocks');
          assert.equal(reconCheck.exportHasScript, false, 'Exported lazy blocks must still be DOMPurify-sanitized');
          assert.ok(reconCheck.sec60Mjx >= 1, `Expected compiled math in Lazy Section 60, got ${reconCheck.sec60Mjx}`);
          assert.equal(reconCheck.sec60Errs, 0, `Expected 0 macro errors in Lazy Section 60, got ${reconCheck.sec60Errs}`);
          app.assertZeroPageErrors();
        } finally {
          await close();
        }
      },
    },
    {
      id: 'T2-F8-08',
      tier: 2,
      feature: 'F8',
      title: 'Real IntersectionObserver lazy hydration, async export materialization (MathJax + Mermaid), A4 unbounded Find, A5 macro deletion, and B3 mixed headings',
      async run({ createPage, baseUrl }) {
        const { app, close } = await createPage();
        try {
          await app.open(baseUrl);
          await app.waitForLibraries(15000);
          await app.createTextNote({ title: 'LazyHydrationE2E', from: 'empty' });

          const sections = [
            '# Lazy Hydration Master Doc',
            '',
            '$$\\newcommand{\\myop}[1]{\\operatorname{#1}}$$',
            '',
            '<details>',
            '<summary><h4>Details Summary Heading</h4></summary>',
            '',
            '#### Inside Details Heading',
            '',
            '</details>',
            '',
            '<think>',
            '### Think Ignored Heading',
            '</think>',
            '',
          ];
          for (let i = 1; i <= 62; i++) {
            sections.push(`## Stream Section ${i}`);
            sections.push('');
            if (i === 58) {
              sections.push('```mermaid\ngraph LR\n  TailStart --> TailEnd\n```');
            } else if (i === 60) {
              sections.push('Tail macro check: $$\\myop{Spec}(A) + \\beta_{60}$$');
            } else if (i === 62) {
              sections.push('Final tail marker FindSentinelBlock62 in section 62.');
            } else {
              sections.push(`Stream paragraph ${i} with inline math $\\gamma_${i} + \\delta_${i}$ and prose line.`);
            }
            sections.push('');
          }
          const fullDoc = sections.join('\n');

          await app.page.evaluate(async (doc) => {
            const el = document.getElementById('input');
            el.value = doc;
            await renderPreview();
          }, fullDoc);
          await app.waitForPreviewReady({ expectMath: true, timeoutMs: 15000 });

          // 1. Verify initial lazy state + B3 mixed headings outline
          const initialCheck = await app.page.evaluate(() => {
            const lazyCount = document.querySelectorAll('#preview .preview-block[data-hydrated="0"]').length;
            const outlineIds = Array.from(document.querySelectorAll('#outlineList [data-target]'))
              .map(el => el.getAttribute('data-target') || '');
            return {
              lazyCount,
              hasDetailsSummary: outlineIds.includes('details-summary-heading'),
              hasInsideDetails: outlineIds.includes('inside-details-heading'),
              hasThinkIgnored: outlineIds.some(id => id.includes('think-ignored')),
            };
          });
          assert.ok(initialCheck.lazyCount > 20, `Expected >20 initially lazy blocks, got ${initialCheck.lazyCount}`);
          assert.equal(initialCheck.hasDetailsSummary, true, 'B3 outline must include <summary><h4> heading');
          assert.equal(initialCheck.hasInsideDetails, true, 'B3 outline must include heading inside <details>');
          assert.equal(initialCheck.hasThinkIgnored, false, 'B3 outline must ignore headings inside <think>');

          // 2. Real IntersectionObserver scroll mid-way and verify mid-document lazy block hydrates
          await app.page.evaluate(() => {
            const shell = document.getElementById('previewShell');
            shell.scrollTop = Math.floor(shell.scrollHeight * 0.45);
          });
          await app.page.waitFor(() => {
            const blocks = Array.from(document.querySelectorAll('#preview .preview-block'));
            return blocks.some((b, idx) => idx >= 18 && idx <= 45 && b.getAttribute('data-hydrated') === '1');
          }, { timeoutMs: 6000, label: 'IntersectionObserver mid-doc lazy block hydration' });

          // 3. B2 async materializeAllPreviewBlocksForExport() completes tail Mermaid + MathJax
          const exportCheck = await app.page.evaluate(async () => {
            await materializeAllPreviewBlocksForExport();
            const remainingLazy = document.querySelectorAll('#preview .preview-block[data-hydrated="0"]').length;
            const blocks = Array.from(document.querySelectorAll('#preview .preview-block'));
            const mmdBlock = blocks.find(b => b.querySelector('.mermaid-card'));
            const mmdCard = mmdBlock ? mmdBlock.querySelector('.mermaid-card') : null;
            const mmdSvg = mmdCard ? mmdCard.querySelector('.mermaid-viewport svg') : null;
            const sec60Block = blocks.find(b => (b.textContent || '').includes('Tail macro check'));
            const sec60Done = sec60Block ? sec60Block.getAttribute('data-math-done') : null;
            const sec60Mjx = sec60Block ? sec60Block.querySelectorAll('mjx-container').length : 0;
            const sec60Errs = sec60Block ? sec60Block.querySelectorAll('mjx-merror').length : -1;
            const exportHtml = getCleanExportHtml();
            return {
              remainingLazy,
              mmdDone: mmdCard ? mmdCard.getAttribute('data-mermaid-done') : null,
              hasMmdSvg: Boolean(mmdSvg),
              sec60Done,
              sec60Mjx,
              sec60Errs,
              exportHasTail: exportHtml.includes('FindSentinelBlock62'),
              exportHasMmd: exportHtml.includes('<svg') && exportHtml.includes('TailStart'),
            };
          });
          assert.equal(exportCheck.remainingLazy, 0, 'materializeAllPreviewBlocksForExport must hydrate all lazy blocks');
          assert.equal(exportCheck.mmdDone, '1', 'Tail Mermaid card must be marked data-mermaid-done="1"');
          assert.equal(exportCheck.hasMmdSvg, true, 'Tail Mermaid card must render SVG before export');
          assert.equal(exportCheck.sec60Done, '1', 'Tail math block must be marked data-math-done="1"');
          assert.ok(exportCheck.sec60Mjx >= 1, `Expected MathJax output in section 60, got ${exportCheck.sec60Mjx}`);
          assert.equal(exportCheck.sec60Errs, 0, `Expected 0 errors while \\myop is defined, got ${exportCheck.sec60Errs}`);
          assert.equal(exportCheck.exportHasTail, true, 'Export HTML must include tail sentinel');
          assert.equal(exportCheck.exportHasMmd, true, 'Export HTML must include rendered Mermaid SVG');

          // 4. A5: Delete the last \newcommand{\myop} and verify hydrated section 60 re-typesets with undefined-macro marker
          const afterMacroDelete = await app.page.evaluate(async () => {
            const el = document.getElementById('input');
            el.value = el.value.replace('$$\\newcommand{\\myop}[1]{\\operatorname{#1}}$$\n\n', '');
            await renderPreview();
            const blocks = Array.from(document.querySelectorAll('#preview .preview-block'));
            const sec60Block = blocks.find(b => (b.textContent || '').includes('Tail macro check'));
            return {
              sec60Errs: sec60Block ? sec60Block.querySelectorAll('[fill="red"], [mathcolor="red"], mjx-merror').length : 0,
            };
          });
          assert.ok(afterMacroDelete.sec60Errs >= 1, `Expected A5 re-typeset to flag undefined \\myop after deletion, got ${afterMacroDelete.sec60Errs}`);

          // 5. A4: Re-mount a fresh lazy document and verify Find hydrates tail block beyond block 40
          const a4Check = await app.page.evaluate(async (doc) => {
            const el = document.getElementById('input');
            const shell = document.getElementById('previewShell');
            shell.scrollTop = 0;
            el.value = '';
            await renderPreview();
            el.value = doc;
            await renderPreview();
            const blocksBefore = Array.from(document.querySelectorAll('#preview .preview-block'));
            const tailBefore = blocksBefore[blocksBefore.length - 1]?.getAttribute('data-hydrated');
            toggleFindBar(true);
            const fi = document.getElementById('findInput');
            if (fi) fi.value = 'FindSentinelBlock62';
            runFindInPreview('FindSentinelBlock62', false);
            const blocksAfter = Array.from(document.querySelectorAll('#preview .preview-block'));
            const matchedTail = blocksAfter.find(b => (b.textContent || '').includes('FindSentinelBlock62'));
            return {
              tailBefore,
              tailHydratedAfter: matchedTail ? matchedTail.getAttribute('data-hydrated') : null,
              findCount: document.getElementById('findCount')?.textContent || '',
            };
          }, fullDoc);
          assert.equal(a4Check.tailBefore, '0', 'Tail block should start unhydrated after fresh lazy render');
          assert.equal(a4Check.tailHydratedAfter, '1', 'A4 Find must hydrate matching block beyond block 40');
          assert.ok(a4Check.findCount.includes('1/1'), `Expected Find count "1/1", got "${a4Check.findCount}"`);
          app.assertZeroPageErrors();
        } finally {
          await close();
        }
      },
    },
    {
      id: 'T2-F9-01',
      tier: 2,
      feature: 'F9',
      title: 'Liquid Glass Backup UI, encrypted AES-GCM ZIP round-trip, wrong passphrase guard, diff preview, and exact restore across reload',
      async run({ createPage, baseUrl }) {
        const { app, close } = await createPage();
        try {
          await app.open(baseUrl);
          await app.waitForLibraries(15000);

          // 1. Seed 2 folders and 3 ordered notes
          await app.createTextNote({ title: 'First Note', newFolderName: 'Research', from: 'empty' });
          await app.typeInEditor('# First Note\n\nQuantum derivation $$\\hbar \\omega$$');
          await app.createTextNote({ title: 'Second Note', folderName: 'Research', from: 'sidebar' });
          await app.typeInEditor('# Second Note\n\nSecond body content');
          await app.createTextNote({ title: 'Archive Doc', newFolderName: 'Archive', from: 'sidebar' });
          await app.typeInEditor('# Archive Doc\n\nArchived theorem proof.');
          await app.waitForSaveIdle();

          // 2. Open Backup Panel via #moreMenu, verify Liquid Glass modal & zero <select>
          await app.clickMoreMenuItem('Backup');
          await app.page.waitFor(() => document.getElementById('backupBackdrop')?.classList.contains('open'), {
            timeoutMs: 3000,
            label: '#backupBackdrop open',
          });
          await app.assertZeroSelects('#backupModal');

          // Check iCloud Drive guidance displays macOS subfolder instruction
          await app.click('#backupProviderTabs [data-provider="icloud-drive"]', 'iCloud Drive tab');
          const icloudHint = await app.page.evaluate(() => document.getElementById('backupTargetHint')?.textContent || '');
          assert.ok(icloudHint.toLowerCase().includes('subfolder') || icloudHint.toLowerCase().includes('icloud drive'), `Expected iCloud subfolder guidance, got: ${icloudHint}`);

          // 3. Create encrypted AES-GCM ZIP backup via fflate, mutate workspace, verify wrong passphrase rejects safely, then restore exact workspace!
          const roundTrip = await app.page.evaluate(async () => {
            const B = window.__clarityBackup;
            const origWs = getWorkspaceState();
            const zipProv = B.providers.get('local-zip');
            zipProv.clear();
            const backupRes = await B.runIncrementalBackup(zipProv, {
              reason: 'zip-e2e',
              encrypted: true,
              passphrase: 'correct-horse-battery',
              skipRetention: true,
            });
            const zipBytes = zipProv.exportZipBytes();

            // Verify raw zip entries are actually encrypted (.md.enc containing AES-GCM, NOT plaintext!)
            zipProv.clear();
            const loadedPaths = zipProv.loadZipBytes(zipBytes);
            const encSamplePath = loadedPaths.find(p => p.endsWith('.md.enc'));
            const encSampleRaw = encSamplePath ? await zipProv.readFile(encSamplePath) : '';
            const actuallyEncrypted = Boolean(encSampleRaw.includes('"AES-GCM"') && !encSampleRaw.includes('Quantum derivation'));

            // Mutate current workspace: add a stray note & delete Research folder
            const researchFld = origWs.folders.find(f => f.name === 'Research');
            deleteFolder(researchFld.id);
            await window.__waitStorageIdle();
            const mutatedCount = getWorkspaceState().notes.length;

            // Load snapshot & compute diff preview
            const snaps = await B.listBackupSnapshots(zipProv);
            const diff = await B.computeSnapshotRestoreDiff(snaps[0]);

            // Wrong passphrase must reject cleanly without mutating workspace!
            let wrongPassError = '';
            try {
              await B.restoreFromBackupSnapshot(zipProv, snaps[0], { mode: 'replace', passphrase: 'wrong-password' });
            } catch (err) {
              wrongPassError = err.message || String(err);
            }
            const countAfterWrongPass = getWorkspaceState().notes.length;

            // Correct passphrase restores exact folders, notes, order, titles & content!
            await B.restoreFromBackupSnapshot(zipProv, snaps[0], { mode: 'replace', passphrase: 'correct-horse-battery' });
            await window.__waitStorageIdle();
            const restoredWs = getWorkspaceState();
            const firstNote = restoredWs.notes.find(n => n.title === 'First Note');
            const firstBody = firstNote ? await getNoteContentAsync(firstNote.id) : '';

            return {
              writtenCount: backupRes.writtenCount,
              zipByteLen: zipBytes.byteLength,
              actuallyEncrypted,
              mutatedCount,
              diffAdded: diff.added.length,
              wrongPassError,
              countAfterWrongPass,
              restoredFolders: restoredWs.folders.map(f => f.name),
              restoredNotes: restoredWs.notes.map(n => ({ title: n.title, order: n.order })),
              firstBody,
              hasSafetyBackup: Boolean(window.__lastPreRestoreSafetyBackup && window.__lastPreRestoreSafetyBackup.manifest),
            };
          });

          assert.equal(roundTrip.writtenCount, 3);
          assert.ok(roundTrip.zipByteLen > 300, 'Expected non-empty ZIP archive');
          assert.equal(roundTrip.actuallyEncrypted, true, 'Encrypted ZIP notes must store AES-GCM ciphertext, not plaintext');
          assert.equal(roundTrip.mutatedCount, 1);
          assert.equal(roundTrip.diffAdded, 2, 'Diff preview should report 2 missing notes to add back');
          assert.ok(/passphrase|decrypt/i.test(roundTrip.wrongPassError), `Expected passphrase error, got: ${roundTrip.wrongPassError}`);
          assert.equal(roundTrip.countAfterWrongPass, 1, 'Failed decryption must not alter existing workspace');
          assert.deepEqual(roundTrip.restoredFolders, ['Research', 'Archive']);
          assert.equal(roundTrip.restoredNotes.length, 3);
          assert.ok(roundTrip.firstBody.includes('Quantum derivation'));
          assert.equal(roundTrip.hasSafetyBackup, true, 'Pre-restore safety backup must be captured automatically');

          // Close modal with Escape and reload to verify restored state persisted in IndexedDB
          await app.pressShortcut('Escape');
          assert.equal(await app.page.evaluate(() => document.getElementById('backupBackdrop')?.classList.contains('open')), false);
          await app.reload();
          const foldersAfterReload = (await app.getFolders()).map(f => f.name);
          assert.deepEqual(foldersAfterReload, ['Research', 'Archive']);
          await app.selectFolder('Research');
          const notesAfterReload = (await app.getNotes()).map(n => n.title);
          assert.deepEqual(notesAfterReload, ['First Note', 'Second Note']);
          app.assertZeroPageErrors();
        } finally {
          await close();
        }
      },
    },
    {
      id: 'T2-F9-02',
      tier: 2,
      feature: 'F9',
      title: 'Google Drive backup is strictly opt-in (zero Google network calls by default), shows disabled reason when unconfigured, and works end-to-end when opted in',
      async run({ createPage, baseUrl }) {
        const { app, close } = await createPage();
        try {
          const googleUrlsRequested = [];
          const unsubNet = app.page.client.onSession(app.page.sessionId, 'Network.requestWillBeSent', (params) => {
            const url = params?.request?.url || '';
            if (url.includes('accounts.google.com') || url.includes('googleapis.com')) {
              googleUrlsRequested.push(url);
            }
          });
          app.page.unsubs.push(unsubNet);

          await app.open(baseUrl);
          await app.createTextNote({ title: 'Local First Note', newFolderName: 'Private', from: 'empty' });
          await app.typeInEditor('# Local First Note\n\nStrictly local until opted in.');
          await app.waitForSaveIdle();

          // 1. Open Backup panel -> Google Drive tab must be disabled by default with ZERO Google network calls
          await app.clickMoreMenuItem('Backup');
          await app.page.waitFor(() => document.getElementById('backupBackdrop')?.classList.contains('open'), {
            timeoutMs: 3000,
            label: '#backupBackdrop open',
          });
          await app.click('#backupProviderTabs [data-provider="google-drive"]', 'Google Drive tab');

          const disabledState = await app.page.evaluate(() => ({
            connectDisabled: document.getElementById('backupConnectBtn')?.disabled,
            backupDisabled: document.getElementById('backupNowBtn')?.disabled,
            hint: document.getElementById('backupTargetHint')?.textContent || '',
          }));
          assert.equal(googleUrlsRequested.length, 0, `Expected 0 Google network requests by default, got: ${JSON.stringify(googleUrlsRequested)}`);
          assert.equal(disabledState.connectDisabled, true, 'Google Drive connect button must be disabled when GOOGLE_DRIVE_CLIENT_ID is empty');
          assert.equal(disabledState.backupDisabled, true, 'Backup Now must be disabled when Google Drive is not connected');
          assert.ok(/GOOGLE_DRIVE_CLIENT_ID|not configured/i.test(disabledState.hint), `Expected disabled explanation, got: ${disabledState.hint}`);

          // 2. Opt-in flow with mocked GIS + Drive REST v3 fetch inside real browser
          const driveRoundTrip = await app.page.evaluate(async () => {
            const B = window.__clarityBackup;
            const driveFiles = new Map();
            let seq = 1;
            window.google = {
              accounts: {
                oauth2: {
                  initTokenClient: ({ callback }) => ({
                    requestAccessToken: () => callback({ access_token: 'e2e_tok', expires_in: 3600 }),
                  }),
                },
              },
            };
            const mkR = (status, body) => ({
              ok: status >= 200 && status < 300,
              status,
              headers: { get: () => null },
              json: async () => (typeof body === 'string' ? JSON.parse(body) : body),
              text: async () => (typeof body === 'string' ? body : JSON.stringify(body)),
            });
            const mockFetch = async (url, init = {}) => {
              const method = (init.method || 'GET').toUpperCase();
              if (url.includes('/upload/drive/v3/files')) {
                const raw = String(init.body || '');
                const bMatch = (init.headers['Content-Type'] || '').match(/boundary=([^\s;]+)/);
                const parts = raw.split('--' + bMatch[1]).filter(p => p.includes('\r\n\r\n'));
                const meta = JSON.parse(parts[0].split('\r\n\r\n')[1].replace(/\r\n$/, ''));
                const content = parts[1].split('\r\n\r\n').slice(1).join('\r\n\r\n').replace(/\r\n$/, '');
                const patchMatch = url.match(/\/files\/([^/?]+)/);
                const id = patchMatch ? decodeURIComponent(patchMatch[1]) : ('gd_' + (seq++));
                const prev = driveFiles.get(id);
                driveFiles.set(id, {
                  id,
                  name: meta.name || (prev && prev.name),
                  parentId: (meta.parents && meta.parents[0]) || (prev && prev.parentId) || 'root',
                  mimeType: 'text/plain',
                  content,
                });
                return mkR(200, { id });
              }
              if (method === 'GET' && url.includes('alt=media')) {
                const id = decodeURIComponent(url.split('/drive/v3/files/')[1].split('?')[0]);
                const rec = driveFiles.get(id);
                return rec ? mkR(200, rec.content) : mkR(404, {});
              }
              if (method === 'POST' && url.includes('/drive/v3/files')) {
                const meta = JSON.parse(init.body);
                const id = 'gd_' + (seq++);
                driveFiles.set(id, { id, name: meta.name, parentId: (meta.parents && meta.parents[0]) || 'root', mimeType: meta.mimeType, content: '' });
                return mkR(200, { id, name: meta.name });
              }
              if (method === 'GET' && url.includes('/drive/v3/files')) {
                const q = new URL(url).searchParams.get('q') || '';
                const pM = q.match(/'([^']+)' in parents/);
                const nM = q.match(/name = '([^']+)'/);
                const wf = q.includes("mimeType = 'application/vnd.google-apps.folder'");
                const wnf = q.includes("mimeType != 'application/vnd.google-apps.folder'");
                const list = Array.from(driveFiles.values()).filter(it => {
                  if (pM && it.parentId !== pM[1]) return false;
                  if (nM && it.name !== nM[1]) return false;
                  if (wf && it.mimeType !== 'application/vnd.google-apps.folder') return false;
                  if (wnf && it.mimeType === 'application/vnd.google-apps.folder') return false;
                  return true;
                });
                return mkR(200, { files: list.map(x => ({ id: x.id, name: x.name, mimeType: x.mimeType })) });
              }
              return mkR(204, '');
            };

            const gd = B.createGoogleDriveBackupProvider({
              fetchFn: mockFetch,
              loadGisFn: async () => {},
              getClientId: () => 'e2e-client-id.apps.googleusercontent.com',
              getProtocol: () => 'https:',
              retryBaseMs: 1,
            });
            await gd.connect();
            const bRes = await B.runIncrementalBackup(gd, { reason: 'e2e-gdrive' });
            const origNoteId = getWorkspaceState().activeNoteId;
            saveNoteContent(origNoteId, 'Overwritten before Drive restore');
            await window.__waitStorageIdle();
            const snaps = await B.listBackupSnapshots(gd);
            await B.restoreFromBackupSnapshot(gd, snaps[0], { mode: 'replace' });
            await window.__waitStorageIdle();
            return {
              writtenCount: bRes.writtenCount,
              hasRootFolder: Array.from(driveFiles.values()).some(f => f.name === 'ClarityPad Backups'),
              restoredEditor: document.getElementById('input')?.value || '',
            };
          });

          assert.equal(driveRoundTrip.writtenCount, 1);
          assert.equal(driveRoundTrip.hasRootFolder, true);
          assert.ok(driveRoundTrip.restoredEditor.includes('Strictly local until opted in.'));
          assert.equal(googleUrlsRequested.length, 0);
          app.assertZeroPageErrors();
        } finally {
          await close();
        }
      },
    },
  ];
}
