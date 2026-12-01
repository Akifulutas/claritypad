import assert from 'node:assert/strict';
import path from 'node:path';

export function buildTier3Tests({ fixturesDir }) {
  const lecture1 = path.join(fixturesDir, 'lecture1.md');
  const architecture = path.join(fixturesDir, 'architecture.md');
  const notesWithMath = path.join(fixturesDir, 'notes_with_math.txt');

  return [
    {
      id: 'T3-01',
      tier: 3,
      feature: 'F1+F4',
      title: 'Cold empty state OS drag-and-drop .md creates auto-folder and renders formatted preview',
      async run({ app }) {
        await app.open('/');
        await app.requireVisible('#workspaceEmptyState', 'Workspace empty state');
        await app.page.dispatchOsFileDrop([lecture1], { drop: true });
        await app.waitForPreviewReady({ expectMath: true });
        await app.requireHidden('#workspaceEmptyState', 'Workspace empty state hides after drop');
        await app.requireVisible('#librarySidebar', 'Library sidebar appears');
        const folders = await app.getFolders();
        const notes = await app.getNotes();
        assert.ok(folders.length >= 1, 'Expected auto-created folder after drop on empty state');
        assert.ok(notes.some(n => n.title === 'lecture1.md'));
      },
    },
    {
      id: 'T3-02',
      tier: 3,
      feature: 'F2+F3+F4',
      title: 'Topbar New Note & Open .md target active empty folder from #folderEmptyState',
      async run({ app }) {
        await app.open('/');
        await app.createTextNote({ title: 'Bayesian Inference', newFolderName: 'Stats', from: 'empty' });
        await app.typeInEditor('Prior and Posterior');
        await app.createFolder('ML');
        await app.selectFolder('ML');
        await app.requireVisible('#folderEmptyState', 'ML folder empty state');
        await app.createTextNote({ title: 'Gradient Descent', from: 'header' });
        await app.requireHidden('#folderEmptyState', '#folderEmptyState hides immediately after New Note creation');
        await app.typeInEditor('Step size alpha');

        const mlNotes = await app.getNotes();
        assert.deepEqual(mlNotes.map(n => n.title), ['Gradient Descent']);

        // Also verify #headerImportBtn targets an active empty folder
        await app.createFolder('Vision');
        await app.selectFolder('Vision');
        await app.requireVisible('#folderEmptyState', 'Vision folder empty state before #headerImportBtn');
        await app.importFileViaHeader([lecture1]);
        await app.waitForPreviewReady({ expectMath: true });
        await app.requireHidden('#folderEmptyState', '#folderEmptyState hides after #headerImportBtn import');
        assert.deepEqual((await app.getNotes()).map(n => n.title), ['lecture1.md']);

        await app.selectFolder('Stats');
        const statsNotes = await app.getNotes();
        assert.deepEqual(statsNotes.map(n => n.title), ['Bayesian Inference']);
        assert.equal(await app.getEditorValue(), 'Prior and Posterior');
      },
    },
    {
      id: 'T3-03',
      tier: 3,
      feature: 'F2+F5',
      title: 'Multi-folder reorder, cross-folder move, folder rename, and folder delete Undo stay consistent',
      async run({ app }) {
        await app.open('/');
        await app.createTextNote({ title: 'N1', newFolderName: 'Inbox', from: 'empty' });
        await app.createTextNote({ title: 'N2', folderName: 'Inbox', from: 'sidebar' });
        await app.createTextNote({ title: 'N3', folderName: 'Inbox', from: 'sidebar' });
        await app.createFolder('Active');
        await app.createFolder('Done');

        await app.selectFolder('Inbox');
        await app.moveNoteUp('N3');
        await app.moveNoteToFolder('N2', 'Active');
        await app.renameFolder('Active', 'Current');
        await app.deleteFolder('Done');
        await app.clickUndoToast();

        const folders = await app.getFolders();
        assert.deepEqual(folders.map(f => f.name), ['Inbox', 'Current', 'Done']);
        await app.selectFolder('Inbox');
        assert.deepEqual((await app.getNotes()).map(n => n.title), ['N1', 'N3']);
        await app.selectFolder('Current');
        assert.deepEqual((await app.getNotes()).map(n => n.title), ['N2']);
      },
    },
    {
      id: 'T3-04',
      tier: 3,
      feature: 'F3+F7',
      title: 'Command palette math snippet + Cmd+B/Cmd+M formatting + MathJax SVG + SyncTeX jump',
      async run({ app }) {
        await app.open('/');
        await app.createTextNote({ title: 'Snippet Math', newFolderName: 'Algebra', from: 'empty' });
        await app.runCommandPaletteQuery('Insert 2×2 Matrix Template');
        await app.typeInEditor('\n\n', { preserveCursor: true });
        await app.pressShortcut('Ctrl+B');
        await app.page.insertText('Bold Heading');
        await app.waitForPreviewReady({ expectMath: true });

        const hasMatrix = await app.page.evaluate(() => document.querySelectorAll('#preview mjx-container svg').length >= 1);
        assert.equal(hasMatrix, true);
        await app.page.dblclickSelector('#preview .math-display');
        const focused = await app.page.evaluate(() => document.activeElement?.id === 'input');
        assert.equal(focused, true);
      },
    },
    {
      id: 'T3-05',
      tier: 3,
      feature: 'F4+F5',
      title: 'Batch-import 3 files, rename .md, reorder to top, move across folders, verify export filename',
      async run({ app }) {
        await app.open('/');
        await app.importFiles([lecture1, architecture, notesWithMath], { newFolderName: 'Lectures', from: 'empty' });
        await app.createFolder('Systems');

        await app.renameNote('lecture1.md', '01 - Intro.md');
        await app.moveNoteToFolder('architecture.md', 'Systems');
        await app.selectFolder('Lectures');

        let notes = await app.getNotes();
        let idx = notes.map(n => n.title).indexOf('01 - Intro.md');
        assert.ok(idx !== -1, 'Expected 01 - Intro.md in Lectures folder');
        for (let step = 0; step < 5 && idx > 0; step++) {
          await app.moveNoteUp('01 - Intro.md');
          notes = await app.getNotes();
          idx = notes.map(n => n.title).indexOf('01 - Intro.md');
        }
        await app.selectNote('01 - Intro.md');

        notes = await app.getNotes();
        assert.equal(notes[0].title, '01 - Intro.md');
        const dl = await app.page.waitForDownload(() => app.clickMoreMenuItem('Download Markdown (.md)'));
        assert.equal(dl.filename, '01 - Intro.md');
      },
    },
    {
      id: 'T3-06',
      tier: 3,
      feature: 'F4+F7',
      title: 'Imported architecture.md works with Outline, Find Bar, hljs, and Mermaid Expand modal',
      async run({ app }) {
        await app.open('/');
        await app.importFiles([architecture], { newFolderName: 'ArchDocs', from: 'empty' });
        await app.waitForPreviewReady({ expectMermaid: true });

        await app.click('#outlineBtn', 'Outline button');
        await app.page.waitFor(() => document.getElementById('previewContainer')?.classList.contains('show-outline'), {
          timeoutMs: 2500,
          label: 'outline drawer open',
        });
        await app.pressShortcut('Ctrl+Shift+F');
        await app.page.insertText('LocalStorage');
        const matches = await app.page.evaluate(() => document.querySelectorAll('#preview mark.find-match').length);
        assert.ok(matches >= 1);

        await app.click('#preview .mermaid-card .mermaid-actions button:last-child', 'Expand Mermaid diagram');
        await app.page.waitFor(() => document.getElementById('diagramModal')?.classList.contains('open'), {
          timeoutMs: 2500,
          label: 'diagram modal open',
        });
      },
    },
    {
      id: 'T3-07',
      tier: 3,
      feature: 'F5+F6',
      title: 'Complex organization + reload + delete + Undo + second reload remain consistent',
      async run({ app }) {
        await app.open('/');
        await app.createTextNote({ title: 'First', newFolderName: 'Alpha', from: 'empty' });
        await app.createTextNote({ title: 'Second', folderName: 'Alpha', from: 'sidebar' });
        await app.createFolder('Beta');

        await app.renameFolder('Alpha', 'Alpha-1');
        await app.renameNote('First', 'First-1');
        await app.moveNoteDown('First-1');
        await app.moveNoteToFolder('Second', 'Beta');
        await app.reload();

        await app.selectFolder('Alpha-1');
        await app.deleteNote('First-1');
        await app.clickUndoToast();
        await app.reload();

        const folders = await app.getFolders();
        assert.deepEqual(folders.map(f => f.name), ['Alpha-1', 'Beta']);
        await app.selectFolder('Alpha-1');
        assert.deepEqual((await app.getNotes()).map(n => n.title), ['First-1']);
        await app.selectFolder('Beta');
        assert.deepEqual((await app.getNotes()).map(n => n.title), ['Second']);
      },
    },
    {
      id: 'T3-08',
      tier: 3,
      feature: 'F5+F8',
      title: 'Collapsed sidebar + Command Palette note switch syncs sidebar highlight on expand',
      async run({ app }) {
        await app.open('/');
        await app.createTextNote({ title: 'Alpha Note', newFolderName: 'Work', from: 'empty' });
        await app.typeInEditor('Alpha content');
        await app.createTextNote({ title: 'Omega Note', newFolderName: 'Personal', from: 'sidebar' });
        await app.typeInEditor('Omega content');
        await app.selectFolder('Work');
        await app.toggleSidebarViaButton();
        await app.toggleSidebarViaButton();
        await app.requireHidden('#librarySidebar', 'Collapsed sidebar');

        await app.runCommandPaletteQuery('Omega Note');
        await app.toggleSidebarViaButton();
        await app.requireVisible('#librarySidebar', 'Expanded sidebar');
        const notes = await app.getNotes();
        assert.equal(notes.find(n => n.active)?.title, 'Omega Note');
        assert.equal(await app.getEditorValue(), 'Omega content');
      },
    },
    {
      id: 'T3-09',
      tier: 3,
      feature: 'F6+F7',
      title: 'Dark Mode + MathJax + Mermaid + <think> card survive reload cleanly',
      async run({ app }) {
        await app.open('/');
        await app.createTextNote({ title: 'Dark Rich Note', newFolderName: 'Research', from: 'empty' });
        await app.typeInEditor([
          '<think>Checking convergence</think>',
          '',
          '$$\\nabla f(x) = 0$$',
          '',
          '```mermaid',
          'flowchart LR',
          '  Init --> Converge',
          '```',
        ].join('\n'));
        await app.waitForPreviewReady({ expectMath: true, expectMermaid: true });
        await app.clickMoreMenuItem('Toggle Dark / Light Mode');
        await app.waitForPreviewReady({ expectMath: true, expectMermaid: true });

        await app.reload();
        await app.waitForPreviewReady({ expectMath: true, expectMermaid: true });
        const check = await app.page.evaluate(() => ({
          dark: document.body.classList.contains('dark'),
          think: Boolean(document.querySelector('#preview details.think-card')),
          mjx: document.querySelectorAll('#preview mjx-container svg').length,
          mmd: document.querySelectorAll('#preview .mermaid-card[data-view="svg"] svg').length,
        }));
        assert.equal(check.dark, true);
        assert.equal(check.think, true);
        assert.ok(check.mjx >= 1);
        assert.ok(check.mmd >= 1);
      },
    },
    {
      id: 'T3-10',
      tier: 3,
      feature: 'F6+F8',
      title: 'Reader Mode and collapsed sidebar persist across reload and restore via shortcuts',
      async run({ app }) {
        await app.open('/');
        await app.createTextNote({ title: 'Layout Persist', newFolderName: 'Docs', from: 'empty' });
        await app.typeInEditor('# Full Focus');
        await app.pressShortcut('Ctrl+E');
        await app.toggleSidebarViaButton();
        await app.toggleSidebarViaButton();
        await app.waitForSaveIdle();

        await app.reload();
        assert.equal(await app.page.evaluate(() => document.getElementById('wrap')?.classList.contains('reading-only')), true);
        await app.requireHidden('#librarySidebar', 'Sidebar collapsed after reload');

        await app.pressShortcut('Ctrl+E');
        await app.pressShortcut('Ctrl+\\');
        assert.equal(await app.page.evaluate(() => document.getElementById('wrap')?.classList.contains('reading-only')), false);
        await app.requireVisible('#librarySidebar', 'Sidebar restored via Ctrl+\\');
      },
    },
    {
      id: 'T3-11',
      tier: 3,
      feature: 'F7+F8',
      title: 'Theme + Reader Mode toggles preserve Find matches and Outline on multi-heading note',
      async run({ app }) {
        await app.open('/');
        await app.importFiles([architecture], { newFolderName: 'System', from: 'empty' });
        await app.waitForPreviewReady({ expectMermaid: true });

        await app.click('#outlineBtn', 'Outline button');
        await app.pressShortcut('Ctrl+Shift+F');
        await app.page.insertText('Component');
        await app.clickMoreMenuItem('Toggle Dark / Light Mode');
        // Note starts in Reader-First; Ctrl+E enters Split, Ctrl+E again returns to Reader
        await app.pressShortcut('Ctrl+E');
        await app.pressShortcut('Ctrl+E');
        await app.waitForPreviewReady({ expectMermaid: true });

        const check = await app.page.evaluate(() => ({
          dark: document.body.classList.contains('dark'),
          reading: document.getElementById('wrap')?.classList.contains('reading-only') || false,
          outlineOpen: document.getElementById('previewContainer')?.classList.contains('show-outline') || false,
          matches: document.querySelectorAll('#preview mark.find-match').length,
        }));
        assert.equal(check.dark, true);
        assert.equal(check.reading, true);
        assert.equal(check.outlineOpen, true);
        assert.ok(check.matches >= 1);
      },
    },
    {
      id: 'T3-12',
      tier: 3,
      feature: 'F2+F8',
      title: 'Mobile 390x844 drawer create/switch folder, add note, and Reader Mode without overflow',
      async run({ app }) {
        await app.page.setViewport({ width: 390, height: 844, mobile: true });
        await app.open('/');
        await app.createTextNote({ title: 'First Mobile', newFolderName: 'Pocket', from: 'empty' });
        if (!(await app.isVisible('#librarySidebar'))) {
          await app.toggleSidebarViaButton();
        }
        await app.createFolder('Ideas');
        await app.selectFolder('Ideas');
        await app.createTextNote({ title: 'Quick Idea', from: 'header' });
        await app.typeInEditor('- [x] Captured on phone');
        await app.pressShortcut('Ctrl+E');
        const overflow = await app.page.evaluate(() => document.documentElement.scrollWidth > window.innerWidth);
        assert.equal(overflow, false);
      },
    },
    {
      id: 'T3-13',
      tier: 3,
      feature: 'F3+F5+F6',
      title: 'All Notes live search -> edit active note -> Move to folder -> clear search -> reload persistence',
      async run({ app }) {
        await app.open('/');
        await app.createTextNote({
          newFolderName: 'Work',
          from: 'empty',
          autoTitleContent: '# Draft Alpha\nInitial project scope',
        });
        await app.createTextNote({
          newFolderName: 'Home',
          from: 'sidebar',
          autoTitleContent: '# Grocery\nOat milk',
        });
        await app.createFolder('Archive');

        await app.selectAllNotesView();
        await app.searchLibraryNotes('scope');
        let cards = await app.getNoteCards();
        assert.deepEqual(cards.notes.map(n => n.title), ['Draft Alpha']);

        await app.selectNote('Draft Alpha');
        await app.typeInEditor('# Final Scope\nApproved Q4 milestones', { replace: true });
        cards = await app.getNoteCards();
        assert.equal(cards.notes.length, 1);
        assert.equal(cards.notes[0].title, 'Final Scope');
        assert.ok(cards.notes[0].snippetText.includes('Approved Q4 milestones'));

        await app.moveNoteToFolder('Final Scope', 'Archive');
        cards = await app.getNoteCards();
        assert.equal(cards.notes[0].folderBadgeVisible, true);
        assert.equal(cards.notes[0].folderLabel, 'Archive');

        await app.requireVisible('#librarySearchClearBtn', 'Clear search button');
        await app.clearLibrarySearch();
        cards = await app.getNoteCards();
        assert.equal(cards.notes.length, 2);

        await app.reload();
        const snap = await app.getDomSnapshot();
        assert.equal(snap.allNotesActive, true, 'All Notes view must persist across reload');
        cards = await app.getNoteCards();
        const finalCard = cards.notes.find(n => n.title === 'Final Scope');
        assert.ok(finalCard, 'Edited note title must persist across reload');
        assert.equal(finalCard.folderLabel, 'Archive');
        assert.ok(finalCard.snippetText.includes('Approved Q4 milestones'));
        const folders = await app.getFolders();
        assert.match(folders.find(f => f.name === 'Work').countText, /0/);
        assert.match(folders.find(f => f.name === 'Archive').countText, /1/);
      },
    },
  ];
}
