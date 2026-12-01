import assert from 'node:assert/strict';
import path from 'node:path';

export function buildTier1Tests({ fixturesDir }) {
  const lecture1 = path.join(fixturesDir, 'lecture1.md');
  const architecture = path.join(fixturesDir, 'architecture.md');
  const notesWithMath = path.join(fixturesDir, 'notes_with_math.txt');

  return [
    // ================= F1: Clean Empty State & Initial Entry (5) =================
    {
      id: 'T1-F1-01',
      tier: 1,
      feature: 'F1',
      title: 'Fresh load opens directly into 3-column layout with zero sample content',
      async run({ app }) {
        await app.open('/');
        await app.requireVisible('#appShell', 'App shell on fresh empty state');
        await app.requireVisible('#librarySidebar', 'Library sidebar on fresh empty state');
        await app.requireVisible('#settingsBtn', 'Column 1 settings button on fresh empty state');
        await app.requireVisible('#newFolderBtn', 'New Folder button on fresh empty state');
        await app.requireVisible('#libraryToggleBtn', 'Library toggle button on fresh empty state');
        await app.requireVisible('#allNotesBtn', 'All Notes view button on fresh empty state');
        await app.requireVisible('#workspaceEmptyState', 'Workspace empty state inside stage');
        await app.requireVisible('#emptyAddContentBtn', 'Empty state Add content button');
        await app.requireVisible('#emptyImportBtn', 'Empty state Import .md button');
        await app.requireHidden('#emptySettingsBtn', 'Duplicate empty settings button hidden while sidebar open');
        await app.requireHidden('#stageTopRightControls', 'Note stage controls hidden when no note selected');
        await app.requireHidden('#wrap', 'Editor/Preview workspace');
        const btnText = await app.page.evaluate(() => document.querySelector('#emptyAddContentBtn')?.textContent?.trim() || '');
        assert.match(btnText, /add content/i, `Expected Add content label, got "${btnText}"`);
        const insideStage = await app.page.evaluate(() => Boolean(document.querySelector('#workspaceStage #workspaceEmptyState')));
        assert.equal(insideStage, true, 'Expected #workspaceEmptyState nested inside #workspaceStage');
        const inputVal = await app.getEditorValue();
        assert.equal(inputVal, '', 'Expected #input to be empty on fresh load');
        const previewHtml = await app.page.evaluate(() => document.getElementById('preview')?.innerHTML?.trim() || '');
        assert.equal(previewHtml.includes('Formula Verification'), false, 'Expected no sample formulas in DOM');
      },
    },
    {
      id: 'T1-F1-02',
      tier: 1,
      feature: 'F1',
      title: '3-column empty layout cycles sidebar cleanly and opens directly without duplicate buttons',
      async run({ app }) {
        await app.open('/');
        await app.requireVisible('#emptyAddContentBtn', 'Workspace empty Add content CTA');
        await app.requireVisible('#emptyImportBtn', 'Workspace empty Import .md CTA');
        const check = await app.page.evaluate(() => ({
          hasOldModalOrPrompt: Boolean(document.getElementById('addContentModal') || document.getElementById('addContentNoteTitle')),
          hasSubtitleOrHint: Boolean(document.querySelector('#workspaceEmptyState .empty-state-subtitle, #workspaceEmptyState .empty-state-shortcuts')),
          hasDupSidebarBtns: Boolean(document.getElementById('sidebarAddContentBtn') || document.getElementById('sidebarImportBtn')),
        }));
        assert.equal(check.hasOldModalOrPrompt, false, 'Expected zero blocking #addContentModal or title prompt');
        assert.equal(check.hasSubtitleOrHint, false, 'Expected minimal welcome screen without subtitle or shortcut clutter');
        assert.equal(check.hasDupSidebarBtns, false, 'Expected no duplicate sidebar Compose/Import buttons');
        await app.assertZeroSelects('#workspaceEmptyState');

        // Cycle 3-stage sidebar on empty workspace: all-open -> notes-only -> collapsed -> all-open
        await app.pressShortcut('Ctrl+\\');
        await app.requireVisible('#notesSidebarToggleBtn', 'Notes-only toggle button on empty workspace');
        await app.pressShortcut('Ctrl+\\');
        await app.requireHidden('#librarySidebar', 'Collapsed sidebar on empty workspace');
        await app.requireVisible('#stageSidebarToggleBtn', 'Stage sidebar toggle button on collapsed empty workspace');
        await app.requireVisible('#emptySettingsBtn', 'Empty settings button revealed when sidebar collapses');
        await app.pressShortcut('Ctrl+\\');
        await app.requireVisible('#librarySidebar', 'Reopened sidebar on empty workspace');
        await app.requireHidden('#emptySettingsBtn', 'Empty settings button hidden again when sidebar reopens');

        await app.click('#emptyAddContentBtn', 'Workspace empty Add content CTA');
        await app.waitForSaveIdle();
        await app.requireVisible('#wrap', 'Editor workspace after direct compose');
        await app.requireVisible('#librarySidebar', 'Apple Notes 2-column library sidebar');
        await app.requireVisible('#allNotesBtn', 'All Notes view button');
        await app.requireVisible('#newFolderBtn', 'New Folder button next to sidebar toggle');
        await app.requireVisible('#libraryToggleBtn', 'Sidebar toggle button next to New Folder');
      },
    },
    {
      id: 'T1-F1-03',
      tier: 1,
      feature: 'F1',
      title: 'Creating first text note transitions immediately to editor and names note from first line',
      async run({ app }) {
        await app.open('/');
        await app.createTextNote({ from: 'empty', autoTitleContent: 'First Note' });
        await app.requireHidden('#workspaceEmptyState', 'Workspace empty state');
        await app.requireVisible('#librarySidebar', 'Library sidebar');
        await app.requireVisible('#wrap', 'Editor/Preview workspace');
        const folders = await app.getFolders();
        assert.ok(folders.length >= 1, 'Expected at least 1 folder after creating first note');
        const notes = await app.getNotes();
        assert.ok(notes.some(n => n.title === 'First Note'), 'Expected First Note in #noteList');
        const activeSidebarTitle = await app.page.evaluate(() => document.querySelector('#noteList [data-note-id].active [data-role="note-title"]')?.textContent?.trim() || '');
        assert.equal(activeSidebarTitle, 'First Note');
        const isFocused = await app.page.evaluate(() => document.activeElement?.id === 'input');
        assert.equal(isFocused, true, 'Expected #input to receive focus after creating text note');
      },
    },
    {
      id: 'T1-F1-04',
      tier: 1,
      feature: 'F1',
      title: 'Importing first .md file from empty state opens formatted workspace',
      async run({ app }) {
        await app.open('/');
        await app.importFiles([lecture1], { from: 'empty' });
        await app.requireHidden('#workspaceEmptyState', 'Workspace empty state');
        await app.requireVisible('#librarySidebar', 'Library sidebar');
        await app.waitForPreviewReady({ expectMath: true });
        const notes = await app.getNotes();
        assert.ok(notes.some(n => n.title === 'lecture1.md'), 'Expected lecture1.md in #noteList');
        const activeSidebarTitle = await app.page.evaluate(() => document.querySelector('#noteList [data-note-id].active [data-role="note-title"]')?.textContent?.trim() || '');
        assert.equal(activeSidebarTitle, 'lecture1.md');
        const hasHeading = await app.page.evaluate(() => Boolean(document.querySelector('#preview h1')));
        assert.equal(hasHeading, true, 'Expected formatted heading inside #preview');
      },
    },
    {
      id: 'T1-F1-05',
      tier: 1,
      feature: 'F1',
      title: 'Default Notes and sole remaining folder are protected so workspace never collapses to zero folders',
      async run({ app }) {
        await app.open('/');
        await app.createTextNote({ title: 'Solo Note', from: 'empty' });
        await app.createFolder('CustomTemp');
        const folderBtns = await app.page.evaluate(() => ({
          notesHasDelete: Boolean(
            Array.from(document.querySelectorAll('#folderList [data-folder-id]'))
              .find(li => li.textContent.includes('Notes'))
              ?.querySelector('[data-action="delete"]:not([hidden])')
          ),
          customHasDelete: Boolean(
            Array.from(document.querySelectorAll('#folderList [data-folder-id]'))
              .find(li => li.textContent.includes('CustomTemp'))
              ?.querySelector('[data-action="delete"]:not([hidden])')
          ),
        }));
        assert.equal(folderBtns.notesHasDelete, false, 'Default Notes folder must not show Delete button');
        assert.equal(folderBtns.customHasDelete, true, 'Custom folder should allow deletion');
        await app.deleteFolder('CustomTemp');
        await app.requireVisible('#librarySidebar', 'Library sidebar remains intact');
        await app.requireVisible('#wrap', 'Workspace remains active with Notes folder');
        assert.deepEqual((await app.getFolders()).map(f => f.name), ['Notes']);
      },
    },

    // ================= F2: Folder Creation, Switching & Management (5) =================
    {
      id: 'T1-F2-01',
      tier: 1,
      feature: 'F2',
      title: 'Create multiple folders from sidebar + Folder button',
      async run({ app }) {
        await app.open('/');
        await app.createTextNote({ title: 'Seed', newFolderName: 'Notes', from: 'empty' });
        await app.createFolder('Calculus');
        await app.createFolder('Algorithms');
        const folders = await app.getFolders();
        const names = folders.map(f => f.name);
        assert.ok(names.includes('Notes'), `Missing Notes in ${JSON.stringify(names)}`);
        assert.ok(names.includes('Calculus'), `Missing Calculus in ${JSON.stringify(names)}`);
        assert.ok(names.includes('Algorithms'), `Missing Algorithms in ${JSON.stringify(names)}`);
        const calc = folders.find(f => f.name === 'Calculus');
        assert.match(calc.countText, /0/, `Expected 0 count for empty folder Calculus, got "${calc.countText}"`);
      },
    },
    {
      id: 'T1-F2-02',
      tier: 1,
      feature: 'F2',
      title: 'Switching to an empty folder shows #folderEmptyState',
      async run({ app }) {
        await app.open('/');
        await app.createTextNote({ title: 'Seed', newFolderName: 'Notes', from: 'empty' });
        await app.createFolder('Calculus');
        await app.selectFolder('Calculus');
        await app.requireVisible('#librarySidebar', 'Library sidebar');
        await app.requireVisible('#folderEmptyState', 'Folder empty state');
        await app.requireHidden('#wrap', 'Editor/Preview workspace');
        const emptyInfo = await app.page.evaluate(() => ({
          title: document.getElementById('folderEmptyStateTitle')?.textContent?.trim() || '',
          hasNewNote: Boolean(document.getElementById('folderNewNoteBtn')),
          hasImport: Boolean(document.getElementById('folderImportBtn')),
        }));
        assert.equal(emptyInfo.title, 'No note selected');
        assert.equal(emptyInfo.hasNewNote, true);
        assert.equal(emptyInfo.hasImport, true);
      },
    },
    {
      id: 'T1-F2-03',
      tier: 1,
      feature: 'F2',
      title: 'Switching between populated folders updates #noteList and active preview',
      async run({ app }) {
        await app.open('/');
        await app.createTextNote({ title: 'Integrals', newFolderName: 'Calculus', from: 'empty' });
        await app.typeInEditor('# Calculus Integrals\n\nArea under curve');
        await app.createTextNote({ title: 'Sorting', newFolderName: 'Algorithms', from: 'sidebar' });
        await app.typeInEditor('# Merge Sort\n\nDivide and conquer');

        await app.selectFolder('Calculus');
        let notes = await app.getNotes();
        assert.deepEqual(notes.map(n => n.title), ['Integrals']);
        let previewText = await app.page.evaluate(() => document.getElementById('preview')?.textContent || '');
        assert.ok(previewText.includes('Area under curve'));

        await app.selectFolder('Algorithms');
        notes = await app.getNotes();
        assert.deepEqual(notes.map(n => n.title), ['Sorting']);
        previewText = await app.page.evaluate(() => document.getElementById('preview')?.textContent || '');
        assert.ok(previewText.includes('Divide and conquer'));
      },
    },
    {
      id: 'T1-F2-04',
      tier: 1,
      feature: 'F2',
      title: 'Inline rename folder updates sidebar and #folderEmptyState',
      async run({ app }) {
        await app.open('/');
        await app.createTextNote({ title: 'Seed', newFolderName: 'Notes', from: 'empty' });
        await app.createFolder('Calculus');
        await app.selectFolder('Calculus');
        await app.renameFolder('Calculus', 'Linear Algebra');
        const folders = await app.getFolders();
        const names = folders.map(f => f.name);
        assert.ok(names.includes('Linear Algebra'), 'Expected Linear Algebra in #folderList');
        assert.equal(names.includes('Calculus'), false, 'Expected old name Calculus to be replaced');
        await app.requireVisible('#folderEmptyState', '#folderEmptyState remains visible for empty renamed folder');
      },
    },
    {
      id: 'T1-F2-05',
      tier: 1,
      feature: 'F2',
      title: 'Delete non-empty folder removes folder & notes and supports 5s Undo',
      async run({ app }) {
        await app.open('/');
        await app.createTextNote({ title: 'Seed', newFolderName: 'Notes', from: 'empty' });
        await app.createTextNote({ title: 'Integrals', newFolderName: 'Linear Algebra', from: 'sidebar' });
        await app.deleteFolder('Linear Algebra');

        let folders = await app.getFolders();
        assert.equal(folders.some(f => f.name === 'Linear Algebra'), false, 'Folder should be removed after delete');

        await app.clickUndoToast();
        folders = await app.getFolders();
        assert.ok(folders.some(f => f.name === 'Linear Algebra'), 'Folder should be restored after Undo');
        await app.selectFolder('Linear Algebra');
        const notes = await app.getNotes();
        assert.ok(notes.some(n => n.title === 'Integrals'), 'Deleted folder note should be restored after Undo');
      },
    },

    // ================= F3: Text Note Creation & Editing (5) =================
    {
      id: 'T1-F3-01',
      tier: 1,
      feature: 'F3',
      title: 'Create text note inside a specifically chosen folder',
      async run({ app }) {
        await app.open('/');
        await app.createTextNote({ title: 'Axioms', newFolderName: 'Math', from: 'empty' });
        await app.createFolder('CS');
        await app.createTextNote({ title: 'Graph Theory', folderName: 'CS', from: 'sidebar' });
        const folders = await app.getFolders();
        const cs = folders.find(f => f.name === 'CS');
        assert.ok(cs && cs.active, 'Expected CS to become active folder');
        assert.match(cs.countText, /1/, 'Expected CS count to increment to 1');
        const notes = await app.getNotes();
        assert.deepEqual(notes.map(n => n.title), ['Graph Theory']);
      },
    },
    {
      id: 'T1-F3-02',
      tier: 1,
      feature: 'F3',
      title: 'Create folder and direct compose note inside the Apple Notes sidebar',
      async run({ app }) {
        await app.open('/');
        await app.createTextNote({ title: 'Seed', newFolderName: 'Notes', from: 'empty' });
        await app.createTextNote({ title: 'Kinematics', newFolderName: 'Physics', from: 'sidebar' });
        const folders = await app.getFolders();
        assert.ok(folders.some(f => f.name === 'Physics'), 'Physics folder should exist');
        const notes = await app.getNotes();
        assert.ok(notes.some(n => n.title === 'Kinematics'), 'Kinematics note should exist inside Physics');
      },
    },
    {
      id: 'T1-F3-03',
      tier: 1,
      feature: 'F3',
      title: 'Typing in #input updates #preview cleanly with minimal search icon and zero pane footers',
      async run({ app }) {
        await app.open('/');
        await app.createTextNote({ title: 'Physics Note', newFolderName: 'Physics', from: 'empty' });
        await app.typeInEditor('# Energy\n\n$$E = mc^2$$');
        await app.waitForPreviewReady({ expectMath: true });
        const check = await app.page.evaluate(() => ({
          h1: document.querySelector('#preview h1')?.textContent?.replace(/#$/, '').trim() || '',
          hintsCount: document.querySelectorAll('.pane .hint').length,
          findBtnText: document.getElementById('findToggleBtn')?.textContent?.trim() || '',
          findBtnHasSvg: Boolean(document.querySelector('#findToggleBtn svg')),
        }));
        assert.equal(check.h1, 'Energy');
        assert.equal(check.hintsCount, 0, 'Expected zero bottom pane footer clutter');
        assert.equal(check.findBtnText, '', 'Expected minimal magnifying glass icon without Find label');
        assert.equal(check.findBtnHasSvg, true, 'Expected magnifying glass SVG in #findToggleBtn');
      },
    },
    {
      id: 'T1-F3-04',
      tier: 1,
      feature: 'F3',
      title: 'Manual save shortcut (Cmd/Ctrl+S) confirms local save',
      async run({ app }) {
        await app.open('/');
        await app.createTextNote({ title: 'Shortcut Save', newFolderName: 'Notes', from: 'empty' });
        await app.typeInEditor('Draft content');
        await app.page.clickSelector('#input');
        await app.pressShortcut('Ctrl+S');
        await app.page.waitFor(() => document.getElementById('undoToast')?.classList.contains('show'), {
          timeoutMs: 2500,
          label: 'save confirmation toast',
        });
        const msg = await app.page.evaluate(() => document.getElementById('undoToastMessage')?.textContent || '');
        assert.match(msg, /saved locally/i);
        assert.equal(await app.getEditorValue(), 'Draft content');
      },
    },
    {
      id: 'T1-F3-05',
      tier: 1,
      feature: 'F3',
      title: 'clearNote clears active note content while keeping note entry, resets auto-title to New Note, and offers 5s Undo',
      async run({ app }) {
        await app.open('/');
        await app.createTextNote({ title: 'Energy Note', newFolderName: 'Notes', from: 'empty' });
        await app.typeInEditor('# Energy\n\nKinetic energy');
        await app.clickMoreMenuItem('Clear Note');
        await app.waitForSaveIdle();
        assert.equal(await app.getEditorValue(), '');
        let notes = await app.getNotes();
        assert.ok(notes.some(n => n.title === 'Energy Note'), 'Manual note title must remain in #noteList after Clear Note');
        await app.clickUndoToast();
        assert.equal(await app.getEditorValue(), '# Energy\n\nKinetic energy');

        // Auto-titled note (titleManual: false): Clear resets to "New Note", Undo restores derived title & keeps auto-titling unlocked
        await app.createTextNote({ folderName: 'Notes', from: 'sidebar', autoTitleContent: '# Momentum\n\nMass times velocity' });
        notes = await app.getNotes();
        assert.ok(notes.some(n => n.title === 'Momentum'), 'Expected auto-derived title Momentum');
        await app.clickMoreMenuItem('Clear Note');
        await app.waitForSaveIdle();
        assert.equal(await app.getEditorValue(), '');
        notes = await app.getNotes();
        assert.equal(notes.find(n => n.active)?.title, 'New Note', 'Clearing auto-titled note must reset title to New Note');

        await app.clickUndoToast();
        assert.equal(await app.getEditorValue(), '# Momentum\n\nMass times velocity');
        notes = await app.getNotes();
        assert.equal(notes.find(n => n.active)?.title, 'Momentum', 'Undo must restore derived first-line title');

        await app.typeInEditor('# Impulse\n\nForce times time', { replace: true });
        notes = await app.getNotes();
        assert.equal(notes.find(n => n.active)?.title, 'Impulse', 'Undo must preserve titleManual: false so auto-titling keeps working');
      },
    },
    {
      id: 'T1-F3-06',
      tier: 1,
      feature: 'F3',
      title: 'Promptless new note derives name automatically from first line and locks upon manual rename',
      async run({ app }) {
        await app.open('/');
        await app.createTextNote({ from: 'empty' });
        let notes = await app.getNotes();
        assert.deepEqual(notes.map(n => n.title), ['New Note']);

        await app.typeInEditor('# Quantum Optics\n\nPhoton statistics');
        notes = await app.getNotes();
        assert.deepEqual(notes.map(n => n.title), ['Quantum Optics']);
        assert.ok(
          await app.page.evaluate(() => document.title.includes('Quantum Optics')),
          'Expected document.title to include Quantum Optics'
        );

        await app.typeInEditor('Plain Text First Line\nSecond line details', { replace: true });
        notes = await app.getNotes();
        assert.deepEqual(notes.map(n => n.title), ['Plain Text First Line']);

        await app.typeInEditor('   \n  ', { replace: true });
        notes = await app.getNotes();
        assert.deepEqual(notes.map(n => n.title), ['New Note']);

        await app.typeInEditor('# Auto Heading\n\nBody', { replace: true });
        await app.renameNote('Auto Heading', 'Custom Locked Title');
        await app.typeInEditor('# Edited Line Should Not Rename\n\nUpdated body', { replace: true });
        await app.reload();
        notes = await app.getNotes();
        assert.deepEqual(notes.map(n => n.title), ['Custom Locked Title']);
      },
    },
    {
      id: 'T1-F3-07',
      tier: 1,
      feature: 'F3',
      title: 'Apple Notes All Notes view shows Today date groups, body snippets, folder badges, counts, and live search',
      async run({ app }) {
        await app.open('/');
        await app.createTextNote({ newFolderName: 'Work', from: 'empty', autoTitleContent: '# Weekly Sync\nReview Q4 roadmap milestones' });
        await app.createTextNote({ newFolderName: 'Personal', from: 'sidebar', autoTitleContent: '# Grocery List\nMilk and espresso beans' });

        // Single-folder non-search view hides folder badges
        let folderCards = await app.getNoteCards();
        assert.equal(folderCards.notes.length, 1);
        assert.equal(folderCards.notes[0].folderBadgeVisible, false, 'Folder badge must be hidden in single-folder view');
        assert.equal(folderCards.notes[0].folderLabel, '');
        let meta = await app.getLibraryMeta();
        assert.equal(meta.notesHeading, 'Personal');
        assert.equal(meta.noteCountLabel, '1 note');
        assert.equal(meta.allNotesCountLabel, '2');

        await app.selectAllNotesView();
        meta = await app.getLibraryMeta();
        assert.equal(meta.notesHeading, 'All Notes');
        assert.equal(meta.noteCountLabel, '2 notes');
        assert.equal(meta.allNotesCountLabel, '2');
        let cards = await app.getNoteCards();
        assert.ok(cards.dateGroups.includes('Today'), `Expected Today group in ${JSON.stringify(cards.dateGroups)}`);
        const syncCard = cards.notes.find(n => n.title === 'Weekly Sync');
        const groceryCard = cards.notes.find(n => n.title === 'Grocery List');
        assert.ok(syncCard && syncCard.snippetText.includes('Review Q4 roadmap milestones'), 'Expected Weekly Sync body snippet');
        assert.equal(syncCard.folderBadgeVisible, true, 'Folder badge must be visible in All Notes');
        assert.equal(syncCard.folderLabel, 'Work');
        assert.ok(groceryCard && groceryCard.snippetText.includes('Milk and espresso beans'), 'Expected Grocery List body snippet');
        assert.equal(groceryCard.folderBadgeVisible, true, 'Folder badge must be visible in All Notes');
        assert.equal(groceryCard.folderLabel, 'Personal');

        // Search by body content
        await app.searchLibraryNotes('espresso');
        cards = await app.getNoteCards();
        assert.deepEqual(cards.notes.map(n => n.title), ['Grocery List']);
        assert.equal(cards.notes[0].folderBadgeVisible, true, 'Folder badge must be visible in search view');
        assert.equal(cards.notes[0].folderLabel, 'Personal');

        // Search by folder name
        await app.searchLibraryNotes('Work');
        cards = await app.getNoteCards();
        assert.deepEqual(cards.notes.map(n => n.title), ['Weekly Sync']);
        assert.equal(cards.notes[0].folderBadgeVisible, true);
        assert.equal(cards.notes[0].folderLabel, 'Work');

        await app.clearLibrarySearch();
        cards = await app.getNoteCards();
        assert.equal(cards.notes.length, 2);
      },
    },

    // ================= F4: .md / .txt File Import & Drop Ingestion (5) =================
    {
      id: 'T1-F4-01',
      tier: 1,
      feature: 'F4',
      title: 'Single .md import via #headerImportBtn into chosen folder',
      async run({ app }) {
        await app.open('/');
        await app.createTextNote({ from: 'empty', autoTitleContent: 'Seed Note' });
        await app.createFolder('Lectures');
        await app.selectFolder('Lectures');
        await app.requireVisible('#folderEmptyState', 'Empty Lectures folder state before header import');

        await app.importFileViaHeader([lecture1]);
        await app.waitForPreviewReady({ expectMath: true });
        await app.requireHidden('#folderEmptyState', '#folderEmptyState hides after #headerImportBtn import');

        const notes = await app.getNotes();
        assert.deepEqual(notes.map(n => n.title), ['lecture1.md']);
        const meta = await app.page.evaluate(() => ({
          activeTitle: document.querySelector('#noteList [data-note-id].active [data-role="note-title"]')?.textContent?.trim() || '',
          title: document.title,
        }));
        assert.equal(meta.activeTitle, 'lecture1.md');
        assert.ok(meta.title.includes('lecture1.md'));

        await app.selectFolder('Notes');
        assert.deepEqual((await app.getNotes()).map(n => n.title), ['Seed Note']);
      },
    },
    {
      id: 'T1-F4-02',
      tier: 1,
      feature: 'F4',
      title: 'Multi-file .md + .txt batch import into a single folder',
      async run({ app }) {
        await app.open('/');
        await app.importFiles([lecture1, notesWithMath], { newFolderName: 'Batch', from: 'empty' });
        const notes = await app.getNotes();
        const titles = notes.map(n => n.title);
        assert.ok(titles.includes('lecture1.md'), `Missing lecture1.md in ${JSON.stringify(titles)}`);
        assert.ok(titles.includes('notes_with_math.txt'), `Missing notes_with_math.txt in ${JSON.stringify(titles)}`);
        const folders = await app.getFolders();
        const batch = folders.find(f => f.name === 'Batch');
        assert.match(batch.countText, /2/);
      },
    },
    {
      id: 'T1-F4-03',
      tier: 1,
      feature: 'F4',
      title: 'Cmd/Ctrl+O imports .md into active folder without overwriting existing notes',
      async run({ app }) {
        await app.open('/');
        await app.createTextNote({ title: 'Existing CS Note', newFolderName: 'CS', from: 'empty' });
        await app.importFileViaShortcut([architecture]);
        await app.waitForPreviewReady({ expectMermaid: true });
        const notes = await app.getNotes();
        const titles = notes.map(n => n.title);
        assert.ok(titles.includes('Existing CS Note'));
        assert.ok(titles.includes('architecture.md'));
      },
    },
    {
      id: 'T1-F4-04',
      tier: 1,
      feature: 'F4',
      title: 'OS window drag-and-drop .md file activates #dropOverlay and stores note',
      async run({ app }) {
        await app.open('/');
        await app.createTextNote({ title: 'Existing', newFolderName: 'Drops', from: 'empty' });
        await app.page.dispatchOsFileDrop([lecture1], { drop: false });
        const activeDuring = await app.page.evaluate(() => document.getElementById('dropOverlay')?.classList.contains('active') || false);
        assert.equal(activeDuring, true, 'Expected #dropOverlay.active during OS file dragenter');
        await app.page.dispatchOsFileDrop([lecture1], { drop: true });
        await app.waitForPreviewReady({ expectMath: true });
        const activeAfter = await app.page.evaluate(() => document.getElementById('dropOverlay')?.classList.contains('active') || false);
        assert.equal(activeAfter, false, 'Expected #dropOverlay.active cleared after drop');
        const notes = await app.getNotes();
        assert.ok(notes.some(n => n.title === 'lecture1.md'));
      },
    },
    {
      id: 'T1-F4-05',
      tier: 1,
      feature: 'F4',
      title: 'Imported .md sets active sidebar title, document.title, and Download Markdown (.md) filename/content',
      async run({ app }) {
        await app.open('/');
        await app.importFiles([lecture1], { newFolderName: 'Lectures', from: 'empty' });
        await app.waitForPreviewReady({ expectMath: true });
        const meta = await app.page.evaluate(() => ({
          activeTitle: document.querySelector('#noteList [data-note-id].active [data-role="note-title"]')?.textContent?.trim() || '',
          title: document.title,
        }));
        assert.equal(meta.activeTitle, 'lecture1.md');
        assert.ok(meta.title.includes('lecture1.md'), `Expected document.title to include lecture1.md, got "${meta.title}"`);
        const dl = await app.page.waitForDownload(() => app.clickMoreMenuItem('Download Markdown (.md)'));
        assert.equal(dl.filename, 'lecture1.md');
        assert.ok(dl.content.includes('Fundamental Theorem of Calculus'), 'Downloaded .md should contain lecture1 content');
      },
    },

    // ================= F5: Rename & Within-Folder / Cross-Folder Organization (5) =================
    {
      id: 'T1-F5-01',
      tier: 1,
      feature: 'F5',
      title: 'Inline rename note updates sidebar and document.title',
      async run({ app }) {
        await app.open('/');
        await app.createTextNote({ title: 'New Note', newFolderName: 'Notes', from: 'empty' });
        await app.renameNote('New Note', 'Linear Algebra Summary');
        const notes = await app.getNotes();
        assert.ok(notes.some(n => n.title === 'Linear Algebra Summary'));
        assert.equal(notes.some(n => n.title === 'New Note'), false);
        const meta = await app.page.evaluate(() => ({
          activeTitle: document.querySelector('#noteList [data-note-id].active [data-role="note-title"]')?.textContent?.trim() || '',
          title: document.title,
        }));
        assert.equal(meta.activeTitle, 'Linear Algebra Summary');
        assert.ok(meta.title.includes('Linear Algebra Summary'));
      },
    },
    {
      id: 'T1-F5-02',
      tier: 1,
      feature: 'F5',
      title: 'Move Up / Move Down buttons reorder notes within the same folder',
      async run({ app }) {
        await app.open('/');
        await app.createTextNote({ title: 'Note A', newFolderName: 'Notes', from: 'empty' });
        await app.typeInEditor('Content A');
        await app.createTextNote({ title: 'Note B', folderName: 'Notes', from: 'sidebar' });
        await app.createTextNote({ title: 'Note C', folderName: 'Notes', from: 'sidebar' });
        await app.moveNoteDown('Note A');
        await app.moveNoteUp('Note C');
        const notes = await app.getNotes();
        assert.deepEqual(notes.map(n => n.title), ['Note B', 'Note C', 'Note A']);
        await app.selectNote('Note A');
        assert.equal(await app.getEditorValue(), 'Content A');
      },
    },
    {
      id: 'T1-F5-03',
      tier: 1,
      feature: 'F5',
      title: 'Drag-and-drop reorders notes within the same folder without triggering OS file drop overlay',
      async run({ app }) {
        await app.open('/');
        await app.createTextNote({ title: 'Note A', newFolderName: 'Notes', from: 'empty' });
        await app.createTextNote({ title: 'Note B', folderName: 'Notes', from: 'sidebar' });
        await app.createTextNote({ title: 'Note C', folderName: 'Notes', from: 'sidebar' });
        await app.dragNoteToNote('Note C', 'Note A');
        const titles = (await app.getNotes()).map(n => n.title);
        assert.ok(titles.indexOf('Note C') < titles.indexOf('Note A'), `Expected Note C reordered before Note A, got ${JSON.stringify(titles)}`);
      },
    },
    {
      id: 'T1-F5-04',
      tier: 1,
      feature: 'F5',
      title: 'Move to folder popover moves note to another folder with zero <select>',
      async run({ app }) {
        await app.open('/');
        await app.createTextNote({ title: 'Draft', newFolderName: 'Inbox', from: 'empty' });
        await app.createFolder('Archive');
        await app.moveNoteToFolder('Draft', 'Archive');
        await app.requireHidden('#moveNotePopover', 'Move Note popover');
        const folders = await app.getFolders();
        const inbox = folders.find(f => f.name === 'Inbox');
        const archive = folders.find(f => f.name === 'Archive');
        assert.match(inbox.countText, /0/);
        assert.match(archive.countText, /1/);
        await app.selectFolder('Archive');
        const notes = await app.getNotes();
        assert.deepEqual(notes.map(n => n.title), ['Draft']);
      },
    },
    {
      id: 'T1-F5-05',
      tier: 1,
      feature: 'F5',
      title: 'Drag note onto a folder row in #folderList moves it across folders',
      async run({ app }) {
        await app.open('/');
        await app.createTextNote({ title: 'Draft', newFolderName: 'Archive', from: 'empty' });
        await app.typeInEditor('Moved body');
        await app.createFolder('Inbox');
        await app.dragNoteToFolder('Draft', 'Inbox');
        const folders = await app.getFolders();
        assert.match(folders.find(f => f.name === 'Archive').countText, /0/);
        assert.match(folders.find(f => f.name === 'Inbox').countText, /1/);
        await app.selectFolder('Inbox');
        const notes = await app.getNotes();
        assert.deepEqual(notes.map(n => n.title), ['Draft']);
        assert.equal(await app.getEditorValue(), 'Moved body');
      },
    },

    // ================= F6: Client-Side localStorage Persistence & Reload Recovery (5) =================
    {
      id: 'T1-F6-01',
      tier: 1,
      feature: 'F6',
      title: 'Multiple folders and notes survive full page reload',
      async run({ app }) {
        await app.open('/');
        await app.createTextNote({ title: 'Text Alpha', newFolderName: 'Folder 1', from: 'empty' });
        await app.typeInEditor('Alpha body');
        await app.importFiles([lecture1], { folderName: 'Folder 1', from: 'sidebar' });
        await app.createTextNote({ title: 'Text Beta', newFolderName: 'Folder 2', from: 'sidebar' });
        await app.typeInEditor('Beta body');
        await app.waitForSaveIdle();

        await app.reload();
        const folders = await app.getFolders();
        assert.deepEqual(folders.map(f => f.name), ['Folder 1', 'Folder 2']);
        assert.match(folders[0].countText, /2/);
        assert.match(folders[1].countText, /1/);
        await app.selectFolder('Folder 1');
        const f1Notes = await app.getNotes();
        assert.deepEqual(f1Notes.map(n => n.title), ['Text Alpha', 'lecture1.md']);
      },
    },
    {
      id: 'T1-F6-02',
      tier: 1,
      feature: 'F6',
      title: 'Renamed titles and within/cross-folder order survive page reload',
      async run({ app }) {
        await app.open('/');
        await app.createTextNote({ title: 'A', newFolderName: 'F1', from: 'empty' });
        await app.createTextNote({ title: 'B', folderName: 'F1', from: 'sidebar' });
        await app.createTextNote({ title: 'C', folderName: 'F1', from: 'sidebar' });
        await app.createFolder('F2');
        await app.renameFolder('F1', 'F1-Renamed');
        await app.renameNote('A', 'A-Renamed');
        await app.moveNoteUp('B');
        await app.moveNoteToFolder('C', 'F2');
        await app.waitForSaveIdle();

        await app.reload();
        const folders = await app.getFolders();
        assert.deepEqual(folders.map(f => f.name), ['F1-Renamed', 'F2']);
        await app.selectFolder('F1-Renamed');
        assert.deepEqual((await app.getNotes()).map(n => n.title), ['B', 'A-Renamed']);
        await app.selectFolder('F2');
        assert.deepEqual((await app.getNotes()).map(n => n.title), ['C']);
      },
    },
    {
      id: 'T1-F6-03',
      tier: 1,
      feature: 'F6',
      title: 'Active folder, active note selection, and formatted preview restore on reload',
      async run({ app }) {
        await app.open('/');
        await app.createTextNote({ title: 'F1N1', newFolderName: 'F1', from: 'empty' });
        await app.createTextNote({ title: 'F2N1', newFolderName: 'F2', from: 'sidebar' });
        await app.createTextNote({ title: 'F2N2', folderName: 'F2', from: 'sidebar' });
        await app.typeInEditor('# Reloaded Math\n\n$$x^2 + y^2 = z^2$$');
        await app.waitForPreviewReady({ expectMath: true });

        await app.reload();
        await app.waitForPreviewReady({ expectMath: true });
        const folders = await app.getFolders();
        assert.equal(folders.find(f => f.active)?.name, 'F2');
        const notes = await app.getNotes();
        assert.equal(notes.find(n => n.active)?.title, 'F2N2');
        assert.ok((await app.getEditorValue()).includes('$$x^2 + y^2 = z^2$$'));
      },
    },
    {
      id: 'T1-F6-04',
      tier: 1,
      feature: 'F6',
      title: 'Theme (dark/light) and sidebar collapsed state persist across reload',
      async run({ app }) {
        await app.open('/');
        await app.createTextNote({ title: 'Theme Note', newFolderName: 'Notes', from: 'empty' });
        await app.clickMoreMenuItem('Toggle Dark / Light Mode');
        await app.toggleSidebarViaButton();
        await app.toggleSidebarViaButton();
        await app.waitForSaveIdle();

        await app.reload();
        const state = await app.page.evaluate(() => ({
          dark: document.body.classList.contains('dark'),
          sidebarVisible: (() => {
            const el = document.getElementById('librarySidebar');
            if (!el) return false;
            const st = getComputedStyle(el);
            return st.display !== 'none' && st.visibility !== 'hidden' && el.getBoundingClientRect().width > 0;
          })(),
        }));
        assert.equal(state.dark, true, 'Dark mode must persist across reload');
        assert.equal(state.sidebarVisible, false, 'Collapsed sidebar state must persist across reload');
      },
    },
    {
      id: 'T1-F6-05',
      tier: 1,
      feature: 'F6',
      title: 'Fresh incognito BrowserContext has isolated empty state',
      async run({ app, browser, baseUrl, createPage }) {
        await app.open('/');
        await app.createTextNote({ title: 'Private Secret', newFolderName: 'SecretFolder', from: 'empty' });
        await app.waitForSaveIdle();

        const { app: app2, close: close2 } = await createPage();
        try {
          await app2.open(baseUrl);
          await app2.requireVisible('#appShell', 'Isolated context app shell');
          await app2.requireVisible('#librarySidebar', 'Isolated context 3-column sidebar');
          await app2.requireVisible('#workspaceEmptyState', 'Isolated context workspace empty state');
          await app2.requireHidden('#wrap', 'Isolated context editor workspace');
          assert.equal((await app2.getFolders()).length, 0, 'Isolated context starts with zero folders');
          assert.equal((await app2.getNotes()).length, 0, 'Isolated context starts with zero notes');
          app2.assertZeroPageErrors();
        } finally {
          await close2();
        }
      },
    },
    {
      id: 'T1-F6-06',
      tier: 1,
      feature: 'F6',
      title: 'All Notes view persists across reload and launch recovery auto-opens topmost note when activeNoteId is null',
      async run({ app, createPage, baseUrl }) {
        await app.open('/');
        await app.createTextNote({ newFolderName: 'Work', from: 'empty', autoTitleContent: 'Alpha Item' });
        await app.createTextNote({ newFolderName: 'Personal', from: 'sidebar', autoTitleContent: 'Beta Item' });
        await app.selectAllNotesView();
        await app.reload();

        const snap = await app.getDomSnapshot();
        assert.equal(snap.allNotesActive, true, 'All Notes active state must persist across reload');
        const meta = await app.getLibraryMeta();
        assert.equal(meta.notesHeading, 'All Notes');
        const cards = await app.getNoteCards();
        assert.equal(cards.notes.length, 2);
        assert.ok(cards.notes.every(n => n.folderBadgeVisible === true), 'Folder badges must remain visible in persisted All Notes view');

        // Boundary setup: pre-load clarityPadWorkspace with activeFolderId on an empty folder and activeNoteId === null
        const { app: app2, close: close2 } = await createPage({
          initScripts: [
            `if (!sessionStorage.getItem('__e2e_seed_f606')) {
              sessionStorage.setItem('__e2e_seed_f606', '1');
              localStorage.setItem('clarityPadWorkspace', JSON.stringify({
                version: 1,
                activeFolderId: 'fld_empty',
                activeNoteId: null,
                ui: { sidebarOpen: true, sidebarView: 'folder', mathAlignMode: 'left', strictMarkdownMode: false, readingOnly: false },
                folders: [
                  { id: 'fld_empty', name: 'EmptyBox', order: 0, parentId: null, createdAt: 1700000000000, updatedAt: 1700000000000 },
                  { id: 'fld_full', name: 'Study', order: 1, parentId: null, createdAt: 1700000000000, updatedAt: 1700000000000 }
                ],
                notes: [
                  { id: 'nte_top', folderId: 'fld_full', title: 'Topmost Recovery Note', titleManual: true, kind: 'text-note', sourceFileName: '', order: 0, createdAt: 1700000000000, updatedAt: 1700000000000 }
                ]
              }));
              localStorage.setItem('clarityPadNote_nte_top', '# Recovered\\n\\nAuto-opened on boot');
            }`,
          ],
        });
        try {
          await app2.open(baseUrl);
          await app2.requireVisible('#wrap', 'Launch recovery must open editor/preview instead of stranding on empty folder');
          await app2.requireHidden('#folderEmptyState', 'Folder empty state must be hidden after launch recovery');
          const folders = await app2.getFolders();
          assert.equal(folders.find(f => f.active)?.name, 'Study');
          const notes = await app2.getNotes();
          assert.equal(notes.find(n => n.active)?.title, 'Topmost Recovery Note');
          assert.equal(await app2.getEditorValue(), '# Recovered\n\nAuto-opened on boot');
          app2.assertZeroPageErrors();
        } finally {
          await close2();
        }
      },
    },

    // ================= F7: Formatted Markdown, MathJax, Code & Mermaid Rendering (5) =================
    {
      id: 'T1-F7-01',
      tier: 1,
      feature: 'F7',
      title: 'Inline $...$ and display $$...$$ LaTeX render via MathJax SVG with Copy LaTeX',
      async run({ app }) {
        await app.open('/');
        await app.createTextNote({ title: 'Math Test', newFolderName: 'Math', from: 'empty' });
        await app.typeInEditor('Inline: $\\alpha + \\beta = \\gamma$\n\n$$\\sum_{i=1}^n x_i$$');
        await app.waitForPreviewReady({ expectMath: true });
        const check = await app.page.evaluate(() => ({
          mjxSvgs: document.querySelectorAll('#preview mjx-container svg').length,
          dotErr: document.getElementById('mathStatusDot')?.classList.contains('error') || false,
          errBtnHidden: document.getElementById('mathErrorBtn')?.hidden ?? true,
          copyBtnCount: document.querySelectorAll('#preview .math-display[data-tex] .math-copy-btn').length,
        }));
        assert.ok(check.mjxSvgs >= 2, `Expected >=2 MathJax SVGs, got ${check.mjxSvgs}`);
        assert.equal(check.dotErr, false);
        assert.equal(check.errBtnHidden, true);
        assert.ok(check.copyBtnCount >= 1);
      },
    },
    {
      id: 'T1-F7-02',
      tier: 1,
      feature: 'F7',
      title: 'GFM tables, task lists, callouts, YAML frontmatter & <think> blocks render cleanly',
      async run({ app }) {
        await app.open('/');
        await app.createTextNote({ title: 'Rich Markdown', newFolderName: 'Docs', from: 'empty' });
        await app.typeInEditor([
          '---',
          'title: Spec',
          '---',
          '',
          '> [!NOTE]',
          '> Important context',
          '',
          '<think>Step 1 reasoning</think>',
          '',
          '- [x] Done task',
          '',
          '| A | B |',
          '| --- | --- |',
          '| 1 | 2 |',
        ].join('\n'));
        await app.waitForPreviewReady();
        const check = await app.page.evaluate(() => ({
          yaml: Boolean(document.querySelector('#preview .yaml-frontmatter')),
          callout: Boolean(document.querySelector('#preview .callout.callout-note')),
          think: Boolean(document.querySelector('#preview details.think-card')),
          checkbox: Boolean(document.querySelector('#preview input[type="checkbox"][checked]')),
          table: Boolean(document.querySelector('#preview .table-scroll table.preview-table')),
        }));
        assert.deepEqual(check, { yaml: true, callout: true, think: true, checkbox: true, table: true });
      },
    },
    {
      id: 'T1-F7-03',
      tier: 1,
      feature: 'F7',
      title: 'Fenced code blocks highlight via highlight.js & Mermaid diagrams render SVGs',
      async run({ app }) {
        await app.open('/');
        await app.createTextNote({ title: 'Code & Mermaid', newFolderName: 'Tech', from: 'empty' });
        await app.typeInEditor([
          '```python',
          'def greet(name):',
          '    return f"hi {name}"',
          '```',
          '',
          '```mermaid',
          'flowchart LR',
          '  A --> B',
          '```',
        ].join('\n'));
        await app.waitForPreviewReady({ expectMermaid: true });
        const check = await app.page.evaluate(() => ({
          hljs: Boolean(document.querySelector('#preview .code-block-wrapper code.hljs')),
          copyBtn: Boolean(document.querySelector('#preview .code-block-wrapper .code-copy-btn')),
          mermaidSvg: Boolean(document.querySelector('#preview .mermaid-card[data-view="svg"] svg')),
        }));
        assert.deepEqual(check, { hljs: true, copyBtn: true, mermaidSvg: true });
        await app.click('#preview .mermaid-card .mermaid-actions button:last-child', 'Expand Mermaid diagram button');
        await app.page.waitFor(() => document.getElementById('diagramModal')?.classList.contains('open'), {
          timeoutMs: 2500,
          label: '#diagramModal.open',
        });
      },
    },
    {
      id: 'T1-F7-04',
      tier: 1,
      feature: 'F7',
      title: 'Outline Drawer & In-Preview Find Bar reflect active note when switching notes',
      async run({ app }) {
        await app.open('/');
        await app.createTextNote({ title: 'Note 1', newFolderName: 'Study', from: 'empty' });
        await app.typeInEditor('# Alpha Heading\n\nhello from note one');
        await app.createTextNote({ title: 'Note 2', folderName: 'Study', from: 'sidebar' });
        await app.typeInEditor('# Beta Heading\n\nworld inside note two');

        await app.click('#outlineBtn', 'Outline button');
        await app.pressShortcut('Ctrl+Shift+F');
        await app.page.insertText('world');
        await app.page.waitFor(() => document.querySelectorAll('#preview mark.find-match').length === 1, {
          timeoutMs: 2500,
          label: 'Find match in Note 2',
        });
        let outlineText = await app.page.evaluate(() => document.getElementById('outlineList')?.textContent || '');
        assert.ok(outlineText.includes('Beta Heading'));

        await app.selectNote('Note 1');
        outlineText = await app.page.evaluate(() => document.getElementById('outlineList')?.textContent || '');
        assert.ok(outlineText.includes('Alpha Heading'));
        assert.equal(outlineText.includes('Beta Heading'), false);
        const matchCount = await app.page.evaluate(() => document.querySelectorAll('#preview mark.find-match').length);
        assert.equal(matchCount, 0, 'Find matches from Note 2 must not leak into Note 1');
      },
    },
    {
      id: 'T1-F7-05',
      tier: 1,
      feature: 'F7',
      title: 'Export menu downloads .tex and .html using active note renamed title',
      async run({ app }) {
        await app.open('/');
        await app.createTextNote({ title: 'Draft', newFolderName: 'Physics', from: 'empty' });
        await app.renameNote('Draft', 'Quantum Notes');
        await app.typeInEditor('# Quantum State\n\n$E=mc^2$');
        await app.waitForPreviewReady({ expectMath: true });

        const texDl = await app.page.waitForDownload(() => app.clickMoreMenuItem('Download LaTeX (.tex)'));
        assert.equal(texDl.filename, 'Quantum Notes.tex');
        assert.ok(texDl.content.includes('\\documentclass'));
        assert.ok(texDl.content.includes('$E=mc^2$'));

        const htmlDl = await app.page.waitForDownload(() => app.clickMoreMenuItem('Download Standalone HTML'));
        assert.equal(htmlDl.filename, 'Quantum Notes.html');
        assert.ok(htmlDl.content.includes('MathJax'));
        assert.ok(htmlDl.content.includes('Quantum State'));
      },
    },

    // ================= F8: Layout, Theme, Reader Mode, Command Palette & Responsive Design (5) =================
    {
      id: 'T1-F8-01',
      tier: 1,
      feature: 'F8',
      title: '3-Stage Sidebar cycle (Cmd/Ctrl+\\ and Tahoe glass toggle buttons) collapses Folders -> Notes -> Stage -> All Open',
      async run({ app }) {
        await app.open('/');
        await app.createTextNote({ title: 'Note', newFolderName: 'Notes', from: 'empty' });
        await app.requireVisible('#librarySidebar', 'Library sidebar');
        await app.requireVisible('.sidebar-folders-pane', 'Folders column initially visible');
        await app.toggleSidebarViaButton();
        assert.equal(await app.getSidebarMode(), 'notes-only');
        await app.requireHidden('.sidebar-folders-pane', 'Folders column hidden in notes-only mode');
        await app.requireVisible('#notesSidebarToggleBtn', 'Notes header sidebar toggle in notes-only mode');
        await app.toggleSidebarViaButton();
        assert.equal(await app.getSidebarMode(), 'collapsed');
        await app.requireHidden('#librarySidebar', 'Library sidebar after collapse');
        await app.requireVisible('#stageTopLeftControls', 'Floating top-left stage controls when sidebar collapsed');
        await app.requireVisible('#stageSidebarToggleBtn', 'Show sidebar button when collapsed');
        assert.deepEqual(
          await app.page.evaluate(() => ({
            stageImportExists: Boolean(document.getElementById('stageImportBtn')),
            stageAddExists: Boolean(document.getElementById('stageAddContentBtn')),
          })),
          { stageImportExists: false, stageAddExists: false },
          'Stage Import and New Note buttons must stay attached strictly to Notes sidebar'
        );
        await app.pressShortcut('Ctrl+\\');
        assert.equal(await app.getSidebarMode(), 'all-open');
        await app.requireVisible('#librarySidebar', 'Library sidebar after Ctrl+\\ expand');
      },
    },
    {
      id: 'T1-F8-02',
      tier: 1,
      feature: 'F8',
      title: 'Toggle Dark / Light theme updates body class and Mermaid theme',
      async run({ app }) {
        await app.open('/');
        await app.importFiles([architecture], { newFolderName: 'Arch', from: 'empty' });
        await app.waitForPreviewReady({ expectMermaid: true });
        const beforeDark = await app.page.evaluate(() => ({
          dark: document.body.classList.contains('dark'),
          bg: getComputedStyle(document.body).backgroundColor,
        }));
        await app.clickMoreMenuItem('Toggle Dark / Light Mode');
        await app.waitForPreviewReady({ expectMermaid: true });
        const afterDark = await app.page.evaluate(() => ({
          dark: document.body.classList.contains('dark'),
          bg: getComputedStyle(document.body).backgroundColor,
        }));
        assert.notEqual(beforeDark.dark, afterDark.dark);
        assert.notEqual(beforeDark.bg, afterDark.bg);
      },
    },
    {
      id: 'T1-F8-03',
      tier: 1,
      feature: 'F8',
      title: 'New Note opens straight into Split View, View Mode toggle and Cmd/Ctrl+E switch Split <-> Reader cleanly without Editor Only',
      async run({ app }) {
        await app.open('/');
        await app.createTextNote({ newFolderName: 'Notes', from: 'empty' });
        assert.equal(
          await app.page.evaluate(() => document.getElementById('wrap')?.classList.contains('reading-only') || false),
          false,
          'New Note must open straight into Split View'
        );
        assert.equal(
          await app.page.evaluate(() => document.activeElement?.id === 'input'),
          true,
          'New Note must focus editor immediately'
        );
        await app.typeInEditor('# Alpha');
        await app.createTextNote({ title: 'Second Note', folderName: 'Notes', from: 'header' });
        await app.selectNote('Alpha');
        assert.equal(
          await app.page.evaluate(() => document.getElementById('wrap')?.classList.contains('reading-only') || false),
          true,
          'Selecting saved note must open in Reader-First mode'
        );
        await app.pressShortcut('Ctrl+E');
        assert.equal(
          await app.page.evaluate(() => document.getElementById('wrap')?.classList.contains('reading-only') || false),
          false,
          'Expected Split View after Ctrl+E from Reader-First'
        );
        await app.requireVisible('#viewModeBtn', 'Stage View Mode button');
        await app.click('#viewModeBtn', 'View Mode button single click -> Reader');
        const readerCheck = await app.page.evaluate(() => ({
          reading: document.getElementById('wrap')?.classList.contains('reading-only') || false,
          editorOnly: document.getElementById('wrap')?.classList.contains('editor-only') || false,
          hasMenu: Boolean(document.getElementById('viewModeMenu')),
          outlineVisible: document.getElementById('outlineBtn')?.hidden === false,
        }));
        assert.equal(readerCheck.reading, true);
        assert.equal(readerCheck.editorOnly, false);
        assert.equal(readerCheck.hasMenu, false);
        assert.equal(readerCheck.outlineVisible, true);

        await app.pressShortcut('Ctrl+E');
        assert.equal(
          await app.page.evaluate(() => document.getElementById('wrap')?.classList.contains('reading-only') || false),
          false,
          'Expected Split View after Ctrl+E'
        );
        await app.pressShortcut('Ctrl+E');
        assert.equal(
          await app.page.evaluate(() => document.getElementById('wrap')?.classList.contains('reading-only') || false),
          true,
          'Expected #wrap.reading-only after second Ctrl+E'
        );
        const normalizedLegacySplit = await app.page.evaluate(() => {
          setEditorLayout('editorOnly', { persist: false });
          return {
            layout: getEditorLayout(),
            editorOnlyClass: document.getElementById('wrap')?.classList.contains('editor-only') || false,
          };
        });
        assert.equal(normalizedLegacySplit.layout, 'split');
        assert.equal(normalizedLegacySplit.editorOnlyClass, false);
      },
    },
    {
      id: 'T1-F8-04',
      tier: 1,
      feature: 'F8',
      title: 'Command Palette (Cmd/Ctrl+K) filters commands, headings, and folder/note actions',
      async run({ app }) {
        await app.open('/');
        await app.createTextNote({ title: 'Palette Note', newFolderName: 'Notes', from: 'empty' });
        await app.typeInEditor('# Intro Section\n\nBody\n\n## Deep Dive Section\n\nMore');
        await app.openCommandPalette();
        await app.page.insertText('Deep Dive Section');
        const visibleCount = await app.page.evaluate(() => {
          return Array.from(document.querySelectorAll('#cmdBackdrop .cmd-item'))
            .filter(it => getComputedStyle(it).display !== 'none').length;
        });
        assert.ok(visibleCount >= 1, 'Expected matching heading item in command palette');
        await app.pressShortcut('Enter');
        const closed = await app.page.evaluate(() => !document.getElementById('cmdBackdrop')?.classList.contains('open'));
        assert.equal(closed, true, 'Command palette should close after executing item');

        // Execute New Folder action via Cmd+K
        await app.runCommandPaletteQuery('New Folder');
        await app.requireVisible('#newFolderInput', 'Inline new folder input from Cmd+K');
        await app.page.insertText('PaletteFolder');
        await app.pressShortcut('Enter');
        await app.waitForSaveIdle();
        assert.ok((await app.getFolders()).some(f => f.name === 'PaletteFolder'), 'Expected PaletteFolder created via Cmd+K');

        // Execute New Note action via Cmd+K (opens directly into Split View with #input focused and no Open Editor button)
        await app.runCommandPaletteQuery('New Note (First Line = Title)');
        await app.waitForSaveIdle();
        const notes = await app.getNotes();
        assert.ok(notes.some(n => n.title === 'New Note' && n.active), 'Expected New Note created & active via Cmd+K');
        const cmdNewState = await app.page.evaluate(() => ({
          openEditorBtnExists: Boolean(document.getElementById('emptyNoteOpenEditorBtn')),
          readingOnly: document.getElementById('wrap')?.classList.contains('reading-only') || false,
          inputFocused: document.activeElement?.id === 'input',
        }));
        assert.equal(cmdNewState.openEditorBtnExists, false, 'Empty-note Open Editor CTA button must be removed');
        assert.equal(cmdNewState.readingOnly, false, 'Cmd+K New Note must open straight into Split View');
        assert.equal(cmdNewState.inputFocused, true, 'Expected #input focused immediately on Cmd+K New Note');
      },
    },
    {
      id: 'T1-F8-05',
      tier: 1,
      feature: 'F8',
      title: 'Desktop (1440x900) and Mobile (390x844) responsive layout with zero horizontal overflow',
      async run({ app }) {
        await app.open('/');
        await app.createTextNote({ title: 'Responsive Note', newFolderName: 'MobileDir', from: 'empty' });
        await app.typeInEditor('# Responsive Title\n\nParagraph text.');
        const desktopOverflow = await app.page.evaluate(() => document.documentElement.scrollWidth > window.innerWidth);
        assert.equal(desktopOverflow, false, 'Desktop 1440x900 must not horizontally overflow');

        await app.openMoreMenu();
        const syncInsideMenu = await app.page.evaluate(() => {
          const btn = document.getElementById('syncScroll');
          const menu = document.getElementById('settingsModal');
          return Boolean(btn && menu && menu.contains(btn) && document.getElementById('syncScrollValue')?.textContent === 'On');
        });
        assert.equal(syncInsideMenu, true, '#syncScroll must live inside #settingsModal with initial value On');
        await app.click('#syncScroll', 'Sync Scroll menu item');
        assert.equal(await app.page.evaluate(() => document.getElementById('syncScrollValue')?.textContent), 'Off');
        await app.click('#syncScroll', 'Sync Scroll menu item');
        assert.equal(await app.page.evaluate(() => document.getElementById('syncScrollValue')?.textContent), 'On');
        await app.pressShortcut('Escape');

        await app.page.setViewport({ width: 390, height: 844, mobile: true });
        await app.page.waitFor(() => window.innerWidth === 390, { timeoutMs: 2000, label: 'mobile viewport 390px' });
        const mobileState = await app.page.evaluate(() => ({
          overflow: document.documentElement.scrollWidth > window.innerWidth,
          syncOutsideMenu: Boolean(document.querySelector('.stage-top-right > #syncScroll')),
        }));
        assert.equal(mobileState.overflow, false, 'Mobile 390x844 must not horizontally overflow');
        assert.equal(mobileState.syncOutsideMenu, false, '#syncScroll must not occupy outer stage bar slot');
      },
    },
    {
      id: 'T1-F8-06',
      tier: 1,
      feature: 'F8',
      title: 'Back-to-Top (#backToTopBtn) scrolls both Preview and Editor to top together when Sync Scroll is enabled',
      async run({ app }) {
        await app.open('/');
        await app.createTextNote({ title: 'Long Scroll Note', newFolderName: 'ScrollTest', from: 'empty' });
        const longMd = Array.from({ length: 120 }, (_, i) => `## Section ${i + 1}\n\nParagraph content for section ${i + 1} with enough vertical height to require scrolling.\n`).join('\n');
        await app.typeInEditor(longMd);
        await app.waitForPreviewReady();

        // Scroll both preview and editor down far enough to reveal #backToTopBtn
        await app.page.evaluate(() => {
          const shell = document.getElementById('previewShell');
          const inp = document.getElementById('input');
          shell.scrollTop = 1400;
          inp.scrollTop = 1200;
          shell.dispatchEvent(new Event('scroll'));
        });
        await app.page.waitFor(() => document.getElementById('backToTopBtn')?.classList.contains('visible'), {
          timeoutMs: 3000,
          label: '#backToTopBtn visible',
        });

        // Click Top with Sync Scroll On -> both preview and editor scroll to 0
        await app.click('#backToTopBtn', 'Back to Top button');
        await app.page.waitFor(() => {
          const shell = document.getElementById('previewShell');
          const inp = document.getElementById('input');
          return shell && inp && shell.scrollTop <= 2 && inp.scrollTop <= 2;
        }, { timeoutMs: 4000, label: 'both previewShell and input scrolled to top' });

        // Pause Sync Scroll -> click Top -> preview returns to 0 while editor stays put
        await app.openMoreMenu();
        await app.click('#syncScroll', 'Pause Sync Scroll');
        await app.pressShortcut('Escape');

        await app.page.evaluate(() => {
          const shell = document.getElementById('previewShell');
          const inp = document.getElementById('input');
          shell.scrollTop = 1400;
          inp.scrollTop = 900;
          shell.dispatchEvent(new Event('scroll'));
        });
        await app.page.waitFor(() => document.getElementById('backToTopBtn')?.classList.contains('visible'), {
          timeoutMs: 3000,
          label: '#backToTopBtn visible (sync off)',
        });
        await app.click('#backToTopBtn', 'Back to Top button (sync off)');
        await app.page.waitFor(() => {
          const shell = document.getElementById('previewShell');
          return shell && shell.scrollTop <= 2;
        }, { timeoutMs: 4000, label: 'previewShell scrolled to top with sync off' });
        const inputScrollSyncOff = await app.page.evaluate(() => document.getElementById('input')?.scrollTop || 0);
        assert.ok(inputScrollSyncOff >= 850, `Expected #input to stay scrolled when Sync Scroll is Off, got ${inputScrollSyncOff}`);
      },
    },
    {
      id: 'T1-F8-07',
      tier: 1,
      feature: 'F8',
      title: 'macOS Tahoe parity: Swipe-left red Trash pill, EN/TR/DE Settings language, Typography Zoom, Rename vs Search guard & Reader-first scroll reset',
      async run({ app }) {
        await app.open('/');
        await app.createTextNote({ title: 'Long Reader', newFolderName: 'Work', from: 'empty' });
        const longText = Array.from({ length: 80 }, (_, i) => `## Topic ${i + 1}\n\nParagraph ${i + 1} content.`).join('\n\n');
        await app.typeInEditor(longText);
        await app.createTextNote({ title: 'Swipe Victim', folderName: 'Work', from: 'header' });
        await app.typeInEditor('# Disposable\n\nSwipe me');

        // Scroll Reader down on Long Reader, then switch away and back -> must reset to Reader-First + scrollTop 0
        await app.selectNote('Long Reader');
        await app.page.evaluate(() => {
          const shell = document.getElementById('previewShell');
          if (shell) shell.scrollTop = 700;
        });
        await app.selectNote('Swipe Victim');
        await app.selectNote('Long Reader');
        const resetCheck = await app.page.evaluate(() => ({
          readingOnly: document.getElementById('wrap')?.classList.contains('reading-only') || false,
          scrollTop: document.getElementById('previewShell')?.scrollTop || 0,
        }));
        assert.equal(resetCheck.readingOnly, true);
        assert.equal(resetCheck.scrollTop, 0);

        // Swipe-left reveals ONLY red Trash pill and deletes note cleanly
        await app.page.evaluate(() => {
          const card = Array.from(document.querySelectorAll('#noteList .note-item'))
            .find(el => (el.querySelector('[data-role="note-title"]')?.textContent || '').trim() === 'Swipe Victim');
          if (card) {
            for (let i = 0; i < 4; i++) {
              card.dispatchEvent(new WheelEvent('wheel', { deltaX: 16, deltaY: 0, bubbles: true, cancelable: true }));
            }
          }
        });
        await app.page.waitFor(() => {
          const card = Array.from(document.querySelectorAll('#noteList .note-item'))
            .find(el => (el.querySelector('[data-role="note-title"]')?.textContent || '').trim() === 'Swipe Victim');
          return Boolean(card && card.classList.contains('swipe-open'));
        }, { timeoutMs: 2500, label: 'Note card swipe-open Trash pill' });
        const swipeButtons = await app.page.evaluate(() => {
          const card = Array.from(document.querySelectorAll('#noteList .note-item'))
            .find(el => (el.querySelector('[data-role="note-title"]')?.textContent || '').trim() === 'Swipe Victim');
          return card ? card.querySelectorAll('.note-swipe-bg button').length : 0;
        });
        assert.equal(swipeButtons, 1, 'Swipe-left must reveal ONLY the red Trash button');
        await app.page.evaluate(() => {
          const card = Array.from(document.querySelectorAll('#noteList .note-item'))
            .find(el => (el.querySelector('[data-role="note-title"]')?.textContent || '').trim() === 'Swipe Victim');
          card?.querySelector('.note-swipe-delete-btn')?.click();
        });
        await app.waitForSaveIdle();
        assert.equal((await app.getNotes()).some(n => n.title === 'Swipe Victim'), false);

        // Rename vs Search focus guard: focusing Search cancels active inline rename
        await app.page.evaluate(() => {
          if (typeof startInlineRename === 'function') {
            const firstId = getWorkspaceState().notes[0]?.id;
            if (firstId) startInlineRename('note', firstId);
          }
        });
        await app.requireVisible('#noteList input.inline-rename', 'Active inline rename input');
        await app.click('#librarySearchInput', 'Search notes input cancels rename');
        await app.requireHidden('#noteList input.inline-rename', 'Inline rename cancelled on Search focus');

        // Smooth Zoom + Language switcher (TR -> DE -> EN) inside Settings
        await app.openMoreMenu();
        await app.click('#settingsZoomInBtn', 'Zoom in button');
        assert.equal(await app.page.evaluate(() => document.getElementById('settingsZoomLabel')?.textContent), '108%');
        await app.click('#settingsZoomResetBtn', 'Zoom reset button');
        assert.equal(await app.page.evaluate(() => document.getElementById('settingsZoomLabel')?.textContent), '100%');

        await app.click('#settingsLangTrBtn', 'Switch UI language to Turkish');
        assert.equal(await app.page.evaluate(() => document.getElementById('settingsModalTitle')?.textContent), 'Ayarlar');
        await app.click('#settingsLangDeBtn', 'Switch UI language to German');
        assert.equal(await app.page.evaluate(() => document.getElementById('settingsModalTitle')?.textContent), 'Einstellungen');
        await app.click('#settingsLangEnBtn', 'Switch UI language back to English');
        assert.equal(await app.page.evaluate(() => document.getElementById('settingsModalTitle')?.textContent), 'Settings');
        assert.equal(await app.page.evaluate(() => Boolean(document.getElementById('settingsAiRepairBtn'))), false);
        await app.pressShortcut('Escape');

        const headerParity = await app.page.evaluate(() => {
          const btns = Array.from(document.querySelectorAll('.tahoe-circle-btn'));
          const anyEagerTitle = btns.some(b => b.hasAttribute('title') && b.getAttribute('title'));
          const outlineCircles = document.querySelectorAll('#outlineBtn circle').length;
          const outlineLines = document.querySelectorAll('#outlineBtn line').length;
          const folderBlue = getComputedStyle(document.documentElement).getPropertyValue('--folder-blue').trim();
          const diagZ = Number(getComputedStyle(document.getElementById('diagramModal')).zIndex || '0');
          const secHdr = document.querySelector('.sidebar-date-group');
          const secBg = secHdr ? getComputedStyle(secHdr).backgroundColor : 'rgba(0, 0, 0, 0)';
          const clickableBtns = btns
            .filter(b => b.offsetParent !== null)
            .every(b => getComputedStyle(b).pointerEvents !== 'none');
          const standaloneActionContainers = ['.folders-col-actions', '.notes-col-actions', '.stage-top-left', '.stage-top-right']
            .every(sel => {
              const el = document.querySelector(sel);
              return !el || getComputedStyle(el).backgroundColor === 'rgba(0, 0, 0, 0)';
            });
          return { anyEagerTitle, outlineCircles, outlineLines, folderBlue, diagZ, secBg, clickableBtns, standaloneActionContainers };
        });
        assert.equal(headerParity.anyEagerTitle, false, 'Top header circle buttons must not use eager native title tooltips');
        assert.equal(headerParity.outlineCircles, 3);
        assert.equal(headerParity.outlineLines, 3);
        assert.ok(headerParity.folderBlue.toLowerCase().includes('#3584f2'));
        assert.ok(headerParity.diagZ >= 1200);
        assert.equal(headerParity.secBg, 'rgba(0, 0, 0, 0)');
        assert.equal(headerParity.clickableBtns, true);
        assert.equal(headerParity.standaloneActionContainers, true);

        // Internal note dragover sets dropEffect = 'move' (never 'copy' / '+') and All Notes drag reorders cleanly
        await app.createTextNote({ title: 'Drag Alpha', folderName: 'Work', from: 'header' });
        await app.createFolder('Bucket');
        await app.createTextNote({ title: 'Drag Beta', folderName: 'Bucket', from: 'header' });
        await app.selectAllNotesView();
        const dragEffects = await app.page.evaluate(() => {
          const rows = Array.from(document.querySelectorAll('#noteList [data-note-id]'));
          const src = rows.find(r => r.querySelector('[data-role="note-title"]')?.textContent?.trim() === 'Long Reader');
          const dst = rows.find(r => r.querySelector('[data-role="note-title"]')?.textContent?.trim() === 'Drag Beta');
          if (!src || !dst) return { ok: false };
          const srcId = src.getAttribute('data-note-id') || '';
          const dtProxy = {
            types: ['Files', 'application/x-claritypad-note'],
            dropEffect: 'copy',
            effectAllowed: 'all',
            setData() {},
            getData(t) { return t === 'application/x-claritypad-note' ? srcId : ''; },
          };
          const startEv = new Event('dragstart', { bubbles: true, cancelable: true });
          startEv.dataTransfer = dtProxy;
          src.dispatchEvent(startEv);
          const winOver = new Event('dragover', { bubbles: true, cancelable: true });
          winOver.dataTransfer = dtProxy;
          window.dispatchEvent(winOver);
          const winDropEffect = dtProxy.dropEffect;
          dtProxy.dropEffect = 'copy';
          const rowOver = new Event('dragover', { bubbles: true, cancelable: true });
          rowOver.dataTransfer = dtProxy;
          dst.dispatchEvent(rowOver);
          const rowDropEffect = dtProxy.dropEffect;
          const endEv = new Event('dragend', { bubbles: true });
          endEv.dataTransfer = dtProxy;
          src.dispatchEvent(endEv);
          return { ok: true, winDropEffect, rowDropEffect };
        });
        assert.equal(dragEffects.ok, true);
        assert.equal(dragEffects.winDropEffect, 'move');
        assert.equal(dragEffects.rowDropEffect, 'move');
        await app.dragNoteToNote('Long Reader', 'Drag Beta');
        const allNotesTitles = (await app.getNotes()).map(n => n.title);
        const dropOverlayActive = await app.page.evaluate(() => document.getElementById('dropOverlay')?.classList.contains('active') || false);
        assert.equal(dropOverlayActive, false);
        assert.ok(
          allNotesTitles.indexOf('Long Reader') !== -1 && allNotesTitles.indexOf('Long Reader') < allNotesTitles.indexOf('Drag Beta'),
          `Dragging note over another note inside All Notes must reorder cleanly, got ${JSON.stringify(allNotesTitles)}`
        );
      },
    },
  ];
}
