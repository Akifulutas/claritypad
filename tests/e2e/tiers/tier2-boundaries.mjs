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
      title: 'Repeated reloads while empty never seed phantom folders or notes',
      async run({ app }) {
        await app.open('/');
        for (let i = 0; i < 3; i++) {
          await app.requireVisible('#workspaceEmptyState', `Empty state on reload ${i}`);
          await app.requireHidden('#librarySidebar', `Sidebar hidden on reload ${i}`);
          await app.reload();
        }
        await app.requireVisible('#workspaceEmptyState', 'Empty state after 3 reloads');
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
        await app.click('#newFolderBtn', 'New Folder button');
        await app.requireVisible('#newFolderInput', 'Inline new folder input');
        await app.pressShortcut('Escape');
        await app.requireHidden('#newFolderInput', 'New folder input after Escape');
        assert.deepEqual((await app.getFolders()).map(f => f.name), ['Notes']);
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
          await app.requireVisible('#workspaceEmptyState', 'Workspace empty state');
          await app.requireHidden('#librarySidebar', 'Sidebar hidden');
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
        await app.importFilesViaModal([emptyMd], { folderName: 'Notes', from: 'sidebar' });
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
        await app.importFilesViaModal([xssMd], { newFolderName: 'Security', from: 'empty' });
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
      title: 'Importing two files with identical filename preserves both entries without overwrite',
      async run({ app }) {
        await app.open('/');
        await app.importFilesViaModal([lecture1], { newFolderName: 'CS', from: 'empty' });
        await app.importFilesViaModal([lecture1], { folderName: 'CS', from: 'sidebar' });
        const notes = await app.getNotes();
        assert.equal(notes.length, 2, `Expected 2 distinct note entries for duplicate import, got ${notes.length}`);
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
          pill: document.getElementById('activeFilePill')?.textContent?.trim() || '',
          scriptsInList: document.querySelectorAll('#noteList script').length,
        }));
        assert.equal(check.pill, title);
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
          label: '#findCount.none No results',
        });
        assert.equal(
          await app.page.evaluate(() => document.getElementById('findCount')?.textContent?.trim()),
          'No results'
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
        await app.importFilesViaModal([lecture1], { newFolderName: 'Anchors', from: 'empty' });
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
        assert.equal(await app.page.evaluate(() => document.getElementById('moreMenu')?.classList.contains('open')), false);

        await app.click('#newFolderBtn', 'New Folder button');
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
        await app.assertZeroSelects('#moreMenu');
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
            header: disp('.app-header'),
            inputPane: disp('.input-pane'),
            findBar: disp('#findBar'),
            outline: disp('#outlineDrawer'),
            preview: disp('#preview'),
          };
        });
        assert.equal(printState.sidebar, 'none', '#librarySidebar must be hidden in print media');
        assert.equal(printState.header, 'none', '.app-header must be hidden in print media');
        assert.equal(printState.inputPane, 'none', '.input-pane must be hidden in print media');
        assert.notEqual(printState.preview, 'none', '#preview must remain visible in print media');
      },
    },
  ];
}
