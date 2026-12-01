import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';

export function buildTier4Tests({ fixturesDir }) {
  const lecture1 = path.join(fixturesDir, 'lecture1.md');
  const architecture = path.join(fixturesDir, 'architecture.md');
  const notesWithMath = path.join(fixturesDir, 'notes_with_math.txt');

  return [
    {
      id: 'T4-01',
      tier: 4,
      feature: 'F1,F2,F3,F6,F7',
      title: 'AI Research Math Notebook (Explicit Math, <think>, Math Align, .tex export & reload)',
      async run({ app }) {
        await app.open('/');
        await app.requireVisible('#workspaceEmptyState', 'Initial clean empty state');
        await app.createTextNote({
          title: 'Transformer Notes',
          newFolderName: 'Deep Learning',
          from: 'empty',
        });

        const llmRaw = fs.readFileSync(notesWithMath, 'utf8');
        await app.typeInEditor(llmRaw);
        await app.waitForPreviewReady({ expectMath: true });

        // Toggle Math Alignment to Center via Command Palette
        await app.runCommandPaletteQuery('Cycle Math Alignment');
        await app.waitForPreviewReady({ expectMath: true });

        const check = await app.page.evaluate(() => ({
          thinkCard: Boolean(document.querySelector('#preview details.think-card')),
          centeredMath: document.querySelectorAll('#preview .math-display.center').length,
          mjxSvgs: document.querySelectorAll('#preview mjx-container svg').length,
          text: document.getElementById('preview')?.textContent || '',
          mathErr: document.getElementById('mathStatusDot')?.classList.contains('error') || false,
        }));
        assert.equal(check.thinkCard, true, 'Expected <think> card rendered');
        assert.ok(check.centeredMath >= 1, 'Expected centered math display blocks');
        assert.ok(check.mjxSvgs >= 2, 'Expected compiled MathJax SVGs');
        assert.ok(check.text.includes('$12.50'), 'Currency $12.50 must remain plain text');
        assert.equal(check.mathErr, false, 'Expected zero math syntax errors');

        const texDl = await app.page.waitForDownload(() => app.clickMoreMenuItem('Download LaTeX (.tex)'));
        assert.equal(texDl.filename, 'Transformer Notes.tex');
        assert.ok(texDl.content.includes('\\documentclass'));

        await app.reload();
        await app.waitForPreviewReady({ expectMath: true });
        assert.ok((await app.getEditorValue()).includes('\\operatorname{Attention}'));
        const folders = await app.getFolders();
        assert.ok(folders.some(f => f.name === 'Deep Learning'));
      },
    },
    {
      id: 'T4-02',
      tier: 4,
      feature: 'F2,F4,F6,F7,F8',
      title: 'System Architecture Documentation (Mermaid, Code, Dark Mode, Zoom, .html/.md exports)',
      async run({ app }) {
        await app.open('/');
        await app.importFiles([architecture], { newFolderName: 'Architecture', from: 'empty' });
        await app.waitForPreviewReady({ expectMermaid: true });

        // Append a new section to the imported .md note
        const isReading = await app.page.evaluate(() => document.getElementById('wrap')?.classList.contains('reading-only'));
        if (isReading) await app.pressShortcut('Ctrl+E');
        await app.typeInEditor('\n\n## 5. Deployment Notes\n\nStatic GitHub Pages hosting.', { atEnd: true });
        await app.waitForPreviewReady({ expectMermaid: true });

        // Toggle Dark Mode & expand Mermaid diagram + zoom +20% -> 120%
        await app.clickMoreMenuItem('Toggle Dark / Light Mode');
        await app.waitForPreviewReady({ expectMermaid: true });
        const hljsCount = await app.page.evaluate(() => document.querySelectorAll('#preview .code-block-wrapper code.hljs').length);
        assert.ok(hljsCount >= 2, 'Expected highlighted python & sql code blocks');

        await app.click('#preview .mermaid-card .mermaid-actions button:last-child', 'Expand Mermaid diagram');
        await app.page.waitFor(() => document.getElementById('diagramModal')?.classList.contains('open'), {
          timeoutMs: 2500,
          label: '#diagramModal.open',
        });
        await app.click('#diagramModal button[onclick*="zoomDiagram(0.2)"]', 'Zoom in diagram');
        assert.equal(
          await app.page.evaluate(() => document.getElementById('diagramZoomLabel')?.textContent?.trim()),
          '120%'
        );
        await app.pressShortcut('Escape');

        const htmlDl = await app.page.waitForDownload(() => app.clickMoreMenuItem('Download Standalone HTML'));
        assert.equal(htmlDl.filename, 'architecture.html');
        assert.ok(htmlDl.content.includes('class="dark"'));

        const mdDl = await app.page.waitForDownload(() => app.clickMoreMenuItem('Download Markdown (.md)'));
        assert.equal(mdDl.filename, 'architecture.md');
        assert.ok(mdDl.content.includes('Deployment Notes'));

        await app.reload();
        assert.ok((await app.getEditorValue()).includes('Deployment Notes'));
      },
    },
    {
      id: 'T4-03',
      tier: 4,
      feature: 'F1,F2,F4,F5,F6',
      title: 'Multi-Folder Semester Notebook (Batch import, rename, within/cross-folder curation, reload)',
      async run({ app }) {
        await app.open('/');
        await app.importFiles([lecture1, architecture, notesWithMath], { newFolderName: 'Inbox', from: 'empty' });
        await app.createFolder('Semester 1');
        await app.createFolder('Archive');

        await app.selectFolder('Inbox');
        await app.renameNote('lecture1.md', 'Week 1 - Calculus.md');
        await app.renameNote('architecture.md', 'Week 2 - Linear Algebra');
        await app.moveNoteToFolder('Week 1 - Calculus.md', 'Semester 1');
        await app.moveNoteToFolder('Week 2 - Linear Algebra', 'Semester 1');
        await app.moveNoteToFolder('notes_with_math.txt', 'Archive');

        await app.selectFolder('Semester 1');
        await app.moveNoteUp('Week 2 - Linear Algebra');
        await app.waitForSaveIdle();

        await app.reload();
        const folders = await app.getFolders();
        assert.deepEqual(folders.map(f => f.name), ['Inbox', 'Semester 1', 'Archive']);
        assert.match(folders.find(f => f.name === 'Inbox').countText, /0/);
        assert.match(folders.find(f => f.name === 'Semester 1').countText, /2/);
        assert.match(folders.find(f => f.name === 'Archive').countText, /1/);

        await app.selectFolder('Semester 1');
        assert.deepEqual((await app.getNotes()).map(n => n.title), ['Week 2 - Linear Algebra', 'Week 1 - Calculus.md']);
        await app.selectFolder('Archive');
        assert.deepEqual((await app.getNotes()).map(n => n.title), ['notes_with_math.txt']);
      },
    },
    {
      id: 'T4-04',
      tier: 4,
      feature: 'F2,F4,F7,F8',
      title: 'Active Reading & Study Session (Outline Drawer, Find Bar stepping, SyncTeX & Reader Mode)',
      async run({ app }) {
        await app.open('/');
        await app.createTextNote({ title: 'Textbook Chapter', newFolderName: 'Reading', from: 'empty' });
        const longDoc = [
          '# Chapter 1: Foundations',
          'Intro paragraph discussing vectors and keyword target.',
          '\n\n'.repeat(12),
          '## Section 2: Projections',
          'Projection paragraph with keyword target.',
          '\n\n'.repeat(12),
          '## Section 3: Eigenvalues',
          'Eigenvalue discussion with $$A v = \\lambda v$$ and keyword target.',
          '\n\n'.repeat(12),
          '## Section 4: Conclusion',
          'Final summary.',
        ].join('\n');
        await app.typeInEditor(longDoc);
        await app.waitForPreviewReady({ expectMath: true });

        await app.click('#outlineBtn', 'Outline button');
        await app.click('#outlineList .outline-item[data-target*="section-3"]', 'Outline Section 3');

        await app.pressShortcut('Ctrl+Shift+F');
        await app.page.insertText('target');
        await app.page.waitFor(() => {
          const txt = document.getElementById('findCount')?.textContent || '';
          return /^1\/3/.test(txt);
        }, { timeoutMs: 2500, label: 'Find count 1/3' });

        await app.pressShortcut('Enter');
        const nextCount = await app.page.evaluate(() => document.getElementById('findCount')?.textContent?.trim() || '');
        assert.equal(nextCount, '2/3');

        await app.pressShortcut('Ctrl+E');
        await app.page.dblclickSelector('#preview h2[id*="section-3"]');
        await app.page.waitFor(() => !document.getElementById('wrap')?.classList.contains('reading-only'), {
          timeoutMs: 2500,
          label: 'SyncTeX exits Reader Mode',
        });
      },
    },
    {
      id: 'T4-05',
      tier: 4,
      feature: 'F1,F2,F3,F5,F6',
      title: 'Accidental Deletion & Clean Reset Disaster Recovery (5s Undo restore + expiry + empty reset)',
      async run({ createPage, baseUrl }) {
        const { app, close } = await createPage({ virtualClock: true });
        try {
          await app.open(baseUrl);
          await app.createTextNote({ title: 'Quarterly Plan', newFolderName: 'Work', from: 'empty' });
          await app.typeInEditor('# Work Goals\n\nShip v6.0');
          await app.createTextNote({ title: 'Todo List', folderName: 'Work', from: 'sidebar' });
          await app.createTextNote({ title: 'Journal', newFolderName: 'Personal', from: 'sidebar' });

          // Clear active note -> Undo
          await app.selectFolder('Work');
          await app.selectNote('Quarterly Plan');
          await app.clickMoreMenuItem('Clear Note');
          await app.clickUndoToast();
          assert.equal(await app.getEditorValue(), '# Work Goals\n\nShip v6.0');

          // Delete note -> Undo
          await app.deleteNote('Todo List');
          await app.clickUndoToast();
          assert.ok((await app.getNotes()).some(n => n.title === 'Todo List'));

          // Delete Personal folder -> let 5s Undo expire
          await app.deleteFolder('Personal');
          await app.page.advanceVirtualClock(5200);
          assert.equal((await app.getFolders()).some(f => f.name === 'Personal'), false);

          // Delete remaining notes in Work -> let 5s Undo expire -> sole Work folder remains cleanly without collapsing to zero folders
          await app.selectFolder('Work');
          await app.deleteNote('Quarterly Plan');
          await app.deleteNote('Todo List');
          await app.page.advanceVirtualClock(5200);
          await app.requireVisible('#folderEmptyState', 'Clean folder empty state when last notes removed');
          assert.deepEqual((await app.getFolders()).map(f => f.name), ['Work']);
          await app.reload();
          await app.requireVisible('#folderEmptyState', 'Clean empty folder state persists after reload');
          app.assertZeroPageErrors();
        } finally {
          await close();
        }
      },
    },
    {
      id: 'T4-06',
      tier: 4,
      feature: 'F1,F2,F3,F6,F8',
      title: 'Mobile Phone Review & Quick Capture (390x844 drawer, folder/note workflow, Reader Mode, reload)',
      async run({ app }) {
        await app.page.setViewport({ width: 390, height: 844, mobile: true });
        await app.open('/');
        await app.createTextNote({ title: 'Meeting Summary', newFolderName: 'Field Notes', from: 'empty' });
        await app.typeInEditor('# Standup\n\n- [x] Capture notes\n- [ ] Share recap');

        if (!(await app.isVisible('#librarySidebar'))) {
          await app.toggleSidebarViaButton();
        }
        await app.createFolder('Ideas');
        await app.selectFolder('Field Notes');
        const alreadyReading = await app.page.evaluate(() => document.getElementById('wrap')?.classList.contains('reading-only') || false);
        if (!alreadyReading) await app.pressShortcut('Ctrl+E');

        const mobileCheck = await app.page.evaluate(() => ({
          overflow: document.documentElement.scrollWidth > window.innerWidth,
          reading: document.getElementById('wrap')?.classList.contains('reading-only') || false,
        }));
        assert.equal(mobileCheck.overflow, false, 'Zero horizontal overflow on mobile');
        assert.equal(mobileCheck.reading, true);

        await app.reload();
        const folders = await app.getFolders();
        assert.deepEqual(folders.map(f => f.name), ['Field Notes', 'Ideas']);
        assert.ok((await app.getEditorValue()).includes('Capture notes'));
      },
    },
  ];
}
