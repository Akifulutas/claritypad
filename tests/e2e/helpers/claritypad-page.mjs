import assert from 'node:assert/strict';
import path from 'node:path';
import {
  ContractMissingError,
  PageHealthError,
  TimeoutError,
} from './cdp-driver.mjs';

export { ContractMissingError, PageHealthError, TimeoutError };

const SHORTCUT_MAP = {
  'Ctrl+K': { key: 'k', modifiers: 2 },
  'Ctrl+O': { key: 'o', modifiers: 2 },
  'Ctrl+Shift+O': { key: 'O', modifiers: 2 | 8 },
  'Ctrl+Shift+F': { key: 'F', modifiers: 2 | 8 },
  'Ctrl+F': { key: 'f', modifiers: 2 },
  'Ctrl+Alt+F': { key: 'f', modifiers: 2 | 1 },
  'Ctrl+Shift+C': { key: 'C', modifiers: 2 | 8 },
  'Ctrl+Shift+N': { key: 'N', modifiers: 2 | 8 },
  'Ctrl+Alt+Shift+H': { key: 'H', modifiers: 2 | 1 | 8 },
  'Ctrl+D': { key: 'd', modifiers: 2 },
  'Ctrl+Alt+T': { key: 't', modifiers: 2 | 1 },
  'Ctrl+\\': { key: '\\', modifiers: 2 },
  'Ctrl+E': { key: 'e', modifiers: 2 },
  'Ctrl+S': { key: 's', modifiers: 2 },
  'Ctrl+Enter': { key: 'Enter', modifiers: 2 },
  'Ctrl+B': { key: 'b', modifiers: 2 },
  'Ctrl+I': { key: 'i', modifiers: 2 },
  'Ctrl+M': { key: 'm', modifiers: 2 },
  'Ctrl+,': { key: ',', modifiers: 2 },
  Escape: { key: 'Escape', modifiers: 0 },
  Enter: { key: 'Enter', modifiers: 0 },
  F2: { key: 'F2', modifiers: 0 },
  Tab: { key: 'Tab', modifiers: 0 },
};

export class ClarityPadPage {
  constructor(cdpPage, baseUrl) {
    this.page = cdpPage;
    this.baseUrl = baseUrl;
  }

  async open(urlPath = '/') {
    const target = urlPath.startsWith('http') ? urlPath : `${this.baseUrl}${urlPath}`;
    await this.page.goto(target);
    await this.waitForAppBoot();
  }

  async reload() {
    await this.page.evaluate(async () => {
      if (typeof window.__waitStorageIdle === 'function') {
        await window.__waitStorageIdle();
      }
    }).catch(() => {});
    await this.page.reload();
    await this.waitForAppBoot();
  }

  async waitForAppBoot(timeoutMs = 12000) {
    await this.page.waitFor(() => {
      return (
        document.readyState === 'complete' &&
        window.__clarityPadReady !== false &&
        (typeof window.marked === 'function' || typeof window.marked?.parse === 'function')
      );
    }, { timeoutMs, label: 'app boot & storage hydration ready' });
  }

  async waitForLibraries(timeoutMs = 15000) {
    await this.page.waitFor(() => {
      return (
        (typeof window.marked === 'function' || typeof window.marked?.parse === 'function') &&
        typeof window.DOMPurify?.sanitize === 'function' &&
        typeof window.MathJax?.typesetPromise === 'function' &&
        typeof window.mermaid?.render === 'function' &&
        typeof window.hljs?.highlightElement === 'function'
      );
    }, { timeoutMs, label: 'CDN libraries (marked, DOMPurify, MathJax, mermaid, hljs)' });
  }

  async getDomSnapshot() {
    return this.page.evaluate(() => {
      const isVis = sel => {
        const el = document.querySelector(sel);
        if (!el) return false;
        const st = window.getComputedStyle(el);
        if (st.display === 'none' || st.visibility === 'hidden' || st.opacity === '0') return false;
        const r = el.getBoundingClientRect();
        return r.width > 0 && r.height > 0;
      };
      const exists = sel => Boolean(document.querySelector(sel));
      return {
        url: location.href,
        title: document.title,
        appShellVisible: isVis('#appShell'),
        workspaceEmptyExists: exists('#workspaceEmptyState'),
        workspaceEmptyVisible: isVis('#workspaceEmptyState'),
        folderEmptyExists: exists('#folderEmptyState'),
        folderEmptyVisible: isVis('#folderEmptyState'),
        wrapVisible: isVis('#wrap'),
        readingOnly: document.getElementById('wrap')?.classList.contains('reading-only') || false,
        sidebarExists: exists('#librarySidebar'),
        sidebarVisible: isVis('#librarySidebar'),
        sidebarBackdropVisible: isVis('#sidebarBackdrop'),
        allNotesActive: document.getElementById('allNotesBtn')?.classList.contains('active') || false,
        librarySearchValue: document.getElementById('librarySearchInput')?.value || '',
        movePopoverExists: exists('#moveNotePopover'),
        movePopoverVisible: isVis('#moveNotePopover'),
        activeSidebarNote: document.querySelector('#noteList [data-note-id].active [data-role="note-title"]')?.textContent?.trim() || '',
        folderListCount: document.querySelectorAll('#folderList > *').length,
        noteListCount: document.querySelectorAll('#noteList > *').length,
        selectCount: document.querySelectorAll('select').length,
        dark: document.body.classList.contains('dark'),
        undoToastVisible: document.getElementById('undoToast')?.classList.contains('show') || false,
        undoToastMessage: document.getElementById('undoToastMessage')?.textContent?.trim() || '',
      };
    });
  }

  async exists(selector) {
    return this.page.evaluate(sel => Boolean(document.querySelector(sel)), selector);
  }

  async isVisible(selector) {
    return this.page.evaluate(sel => {
      const el = document.querySelector(sel);
      if (!el) return false;
      const st = window.getComputedStyle(el);
      if (st.display === 'none' || st.visibility === 'hidden' || st.opacity === '0') return false;
      const r = el.getBoundingClientRect();
      return r.width > 0 && r.height > 0;
    }, selector);
  }

  async requireContract(selector, label = selector) {
    const ok = await this.exists(selector);
    if (!ok) {
      throw new ContractMissingError(`Missing required v6.0 DOM contract: ${label} (${selector})`, selector);
    }
  }

  async requireVisible(selector, label = selector) {
    await this.requireContract(selector, label);
    const vis = await this.isVisible(selector);
    assert.equal(vis, true, `Expected ${label} (${selector}) to be visible`);
  }

  async requireHidden(selector, label = selector) {
    const vis = await this.isVisible(selector);
    assert.equal(vis, false, `Expected ${label} (${selector}) to be hidden`);
  }

  async assertZeroSelects(contextLabel = 'DOM') {
    const count = await this.page.evaluate(() => document.querySelectorAll('select').length);
    assert.equal(count, 0, `Expected 0 <select> elements in ${contextLabel}, found ${count}`);
  }

  assertZeroPageErrors() {
    const issues = this.page.getHealthIssues();
    const total =
      issues.pageErrors.length +
      issues.consoleErrors.length +
      issues.dialogs.length +
      issues.networkFailures.length;
    if (total > 0) {
      throw new PageHealthError(
        `Page health check failed: ${issues.pageErrors.length} exceptions, ${issues.consoleErrors.length} console errors, ${issues.dialogs.length} dialogs, ${issues.networkFailures.length} network failures`,
        issues
      );
    }
  }

  async pressShortcut(combo) {
    const spec = SHORTCUT_MAP[combo];
    if (!spec) throw new Error(`Unknown shortcut: ${combo}`);
    await this.page.pressKey(spec.key, spec.modifiers);
  }

  async click(selector, label = selector) {
    await this.requireContract(selector, label);
    await this.page.clickSelector(selector);
  }

  async fillInput(selector, value, label = selector) {
    await this.requireContract(selector, label);
    const ok = await this.page.evaluate((sel, val) => {
      const el = document.querySelector(sel);
      if (!el) return false;
      el.focus();
      el.value = '';
      el.dispatchEvent(new Event('input', { bubbles: true }));
      return true;
    }, selector, value);
    if (!ok) throw new ContractMissingError(`Input not found: ${selector}`, selector);
    if (value.length > 0) {
      await this.page.insertText(value);
    }
  }

  // ---- Apple Notes Direct Compose, Import & View Helpers ----

  async selectAllNotesView() {
    await this.requireContract('#allNotesBtn', 'All Notes button');
    if (!(await this.isVisible('#librarySidebar'))) {
      await this.toggleSidebarViaButton();
    }
    await this.click('#allNotesBtn', 'All Notes button');
    await this.waitForSaveIdle();
  }

  async searchLibraryNotes(query) {
    if (!(await this.isVisible('#librarySidebar'))) {
      await this.toggleSidebarViaButton();
    }
    await this.requireContract('#librarySearchInput', 'Library search input');
    await this.fillInput('#librarySearchInput', query, 'Library search input');
  }

  async clearLibrarySearch() {
    if (await this.isVisible('#librarySearchClearBtn')) {
      await this.click('#librarySearchClearBtn', 'Clear library search');
    } else {
      await this.fillInput('#librarySearchInput', '', 'Library search input');
    }
  }

  async getLibraryMeta() {
    return this.page.evaluate(() => ({
      notesHeading: document.getElementById('sidebarNotesHeading')?.textContent?.trim() || '',
      noteCountLabel: document.getElementById('noteCountLabel')?.textContent?.trim() || '',
      allNotesCountLabel: document.getElementById('allNotesCountLabel')?.textContent?.trim() || '',
      emptyListText: document.querySelector('#noteList [data-empty]')?.textContent?.trim() || '',
    }));
  }

  async getNoteCards() {
    await this.requireContract('#noteList', 'Note list');
    return this.page.evaluate(() => {
      const list = document.getElementById('noteList');
      if (!list) return { dateGroups: [], notes: [] };
      const dateGroups = Array.from(list.querySelectorAll('.sidebar-date-group'))
        .map(el => el.textContent.trim())
        .filter(Boolean);
      const rows = Array.from(list.querySelectorAll('[data-note-id]'));
      const notes = rows.map(row => {
        const folderTag = row.querySelector('.note-row-folder');
        const folderBadgeVisible = Boolean(
          folderTag &&
          !folderTag.hidden &&
          getComputedStyle(folderTag).display !== 'none' &&
          getComputedStyle(folderTag).visibility !== 'hidden'
        );
        return {
          title: row.querySelector('[data-role="note-title"]')?.textContent?.trim() || '',
          dateText: row.querySelector('.note-row-date')?.textContent?.trim() || '',
          snippetText: row.querySelector('.note-row-snippet')?.textContent?.trim() || '',
          folderBadgeVisible,
          folderLabel: folderBadgeVisible
            ? (folderTag.querySelector('.note-row-folder-label, [data-role="note-folder-name"]')?.textContent?.trim() || '')
            : '',
          active: row.classList.contains('active'),
        };
      });
      return { dateGroups, notes };
    });
  }

  async createTextNote({ title = '', folderName = null, newFolderName = null, from = 'auto', autoTitleContent = null } = {}) {
    const startOnEmpty = from === 'empty' || (from === 'auto' && await this.isVisible('#emptyAddContentBtn'));
    let renamedInitialFolder = false;

    if (startOnEmpty) {
      await this.requireVisible('#emptyAddContentBtn', 'Workspace empty Add content CTA');
      await this.click('#emptyAddContentBtn', 'Workspace empty Add content CTA');
      await this.page.waitFor(() => {
        const ws = document.getElementById('wrap');
        return ws && getComputedStyle(ws).display !== 'none';
      }, { timeoutMs: 4000, label: 'workspace active after Add content' });
      await this.waitForSaveIdle();

      const needsRenameFolder = newFolderName !== null && newFolderName !== 'Notes';
      const needsRenameNote = autoTitleContent === null && title && title !== 'New Note';
      if (needsRenameFolder || needsRenameNote) {
        const prevMode = await this.getSidebarMode();
        if (prevMode !== 'all-open') await this.setSidebarMode('all-open');
        if (needsRenameFolder) {
          const folders = await this.getFolders();
          if (folders.some(f => f.name === 'Notes')) {
            await this.renameFolder('Notes', newFolderName);
            renamedInitialFolder = true;
          }
        }
        if (needsRenameNote) {
          await this.renameNote('New Note', title);
        }
        if (prevMode !== 'all-open') {
          await this.setSidebarMode(prevMode);
        }
      }
      if (autoTitleContent !== null) {
        await this.typeInEditor(autoTitleContent);
      }
      return;
    }

    if (from === 'header' || from === 'sidebar' || from === 'auto') {
      const prevMode = await this.getSidebarMode();
      if (prevMode !== 'all-open' && (newFolderName !== null || folderName)) {
        await this.setSidebarMode('all-open');
      }
      if (newFolderName !== null) {
        const folders = await this.getFolders();
        if (!folders.some(f => f.name === newFolderName)) {
          await this.createFolder(newFolderName);
        }
        await this.selectFolder(newFolderName);
      } else if (folderName) {
        await this.selectFolder(folderName);
      }
      if (prevMode !== 'all-open' && (newFolderName !== null || folderName)) {
        await this.setSidebarMode(prevMode);
      }
      if (await this.isVisible('#headerAddContentBtn')) {
        await this.click('#headerAddContentBtn', 'Compose note button');
      } else {
        await this.runCommandPaletteQuery('New Note (First Line = Title)');
      }
      await this.waitForSaveIdle();
    } else {
      throw new Error(`Unsupported createTextNote "from" option: ${from}`);
    }

    if (autoTitleContent !== null) {
      await this.typeInEditor(autoTitleContent);
    } else if (title && title !== 'New Note') {
      const prevMode = await this.getSidebarMode();
      if (prevMode !== 'all-open') await this.setSidebarMode('all-open');
      await this.renameNote('New Note', title);
      if (prevMode !== 'all-open') {
        await this.setSidebarMode(prevMode);
      }
    }
  }

  async _waitForImportSeq(prevSeq) {
    await this.page.waitFor((prev) => {
      const seq = Number(document.body.getAttribute('data-import-seq') || '0');
      return seq > prev && !document.body.hasAttribute('data-importing');
    }, { timeoutMs: 6000, label: 'importMarkdownFiles completed' }, prevSeq);
    await this.waitForSaveIdle();
  }

  async importFiles(filePaths, { folderName = null, newFolderName = null, from = 'auto' } = {}) {
    const allowedFrom = new Set(['auto', 'empty', 'header', 'sidebar']);
    if (!allowedFrom.has(from)) {
      throw new Error(`Unsupported importFiles "from" option: ${from}`);
    }
    const paths = (Array.isArray(filePaths) ? filePaths : [filePaths]).map(p => path.resolve(p));
    if (paths.length > 1) {
      const supportsMultiple = await this.page.evaluate(() => {
        const fi = document.getElementById('fileInput');
        return Boolean(fi && fi.multiple);
      });
      if (!supportsMultiple) {
        throw new ContractMissingError('File input lacks multiple attribute for batch import', '#fileInput[multiple]');
      }
    }

    const startOnEmpty = from === 'empty' || (from === 'auto' && await this.isVisible('#emptyImportBtn'));
    if (startOnEmpty) {
      await this.requireVisible('#emptyImportBtn', 'Workspace empty Import button');
      const prevSeq = await this.page.evaluate(() => Number(document.body.getAttribute('data-import-seq') || '0'));
      await this.page.triggerFileChooser(
        () => this.page.clickSelector('#emptyImportBtn'),
        paths
      );
      await this._waitForImportSeq(prevSeq);
      if (newFolderName !== null && newFolderName !== 'Notes') {
        const prevMode = await this.getSidebarMode();
        if (prevMode !== 'all-open') await this.setSidebarMode('all-open');
        if (await this.isVisible('#folderList')) {
          const folders = await this.getFolders();
          if (folders.length === 1 && folders[0].name === 'Notes') {
            await this.renameFolder('Notes', newFolderName);
          }
        }
        if (prevMode !== 'all-open') {
          await this.setSidebarMode(prevMode);
        }
      }
      return;
    }

    const prevMode = await this.getSidebarMode();
    if (prevMode !== 'all-open' && (newFolderName !== null || folderName)) {
      await this.setSidebarMode('all-open');
    }
    if (newFolderName !== null) {
      const folders = await this.getFolders();
      if (!folders.some(f => f.name === newFolderName)) {
        await this.createFolder(newFolderName);
      }
      await this.selectFolder(newFolderName);
    } else if (folderName) {
      await this.selectFolder(folderName);
    }

    await this.importFileViaHeader(paths);
    if (prevMode !== 'all-open' && (newFolderName !== null || folderName)) {
      await this.setSidebarMode(prevMode);
    }
  }

  async importFileViaHeader(filePaths) {
    const paths = (Array.isArray(filePaths) ? filePaths : [filePaths]).map(p => path.resolve(p));
    if (paths.length > 1) {
      const supportsMultiple = await this.page.evaluate(() => {
        const fi = document.getElementById('fileInput');
        return Boolean(fi && fi.multiple);
      });
      if (!supportsMultiple) {
        throw new ContractMissingError('File input lacks multiple attribute for batch import', '#fileInput[multiple]');
      }
    }
    const prevSeq = await this.page.evaluate(() => Number(document.body.getAttribute('data-import-seq') || '0'));
    if (await this.isVisible('#headerImportBtn')) {
      await this.page.triggerFileChooser(
        () => this.page.clickSelector('#headerImportBtn'),
        paths
      );
    } else {
      await this.page.triggerFileChooser(
        () => this.pressShortcut('Ctrl+O'),
        paths
      );
    }
    await this._waitForImportSeq(prevSeq);
  }

  async importFileViaShortcut(filePaths) {
    const paths = (Array.isArray(filePaths) ? filePaths : [filePaths]).map(p => path.resolve(p));
    await this.page.triggerFileChooser(
      () => this.pressShortcut('Ctrl+O'),
      paths
    );
    await this.waitForSaveIdle();
  }

  // ---- Folder List Operations ----

  async getFolders() {
    await this.requireContract('#folderList', 'Folder list');
    return this.page.evaluate(() => {
      const list = document.getElementById('folderList');
      if (!list) return [];
      const isPlaceholder = el =>
        el.matches('.empty, .empty-state, .folder-empty, .note-empty, .list-empty, .placeholder, [data-empty], [data-placeholder], [aria-hidden="true"]');
      const items = Array.from(list.querySelectorAll('[data-folder-id], .folder-item, li')).filter(el => !isPlaceholder(el));
      const rows = items.length
        ? items
        : Array.from(list.children).filter(el =>
            !isPlaceholder(el) &&
            (el.hasAttribute('data-folder-id') ||
              el.classList.contains('folder-item') ||
              el.tagName === 'LI' ||
              el.getAttribute('role') === 'listitem' ||
              el.getAttribute('role') === 'option' ||
              el.getAttribute('role') === 'button' ||
              Boolean(el.querySelector('[data-role="folder-name"], .folder-name, .folder-title, button')))
          );
      return rows.map((el, idx) => {
        const nameEl = el.querySelector('[data-role="folder-name"], .folder-name, .folder-title, .item-title, .item-name');
        const countEl = el.querySelector('[data-role="folder-count"], .folder-count, .count, .badge');
        let name = nameEl ? nameEl.textContent.trim() : '';
        if (!name) {
          const clone = el.cloneNode(true);
          clone.querySelectorAll('button, svg, .count, .badge, .folder-count, .row-actions, .chevron, .caret, .icon').forEach(n => n.remove());
          name = clone.textContent.trim();
        }
        const countText = countEl ? countEl.textContent.trim() : '';
        const active =
          el.classList.contains('active') ||
          el.classList.contains('selected') ||
          el.getAttribute('aria-current') === 'true' ||
          el.getAttribute('aria-selected') === 'true';
        return { index: idx, name, countText, active };
      });
    });
  }

  async openNewFolderInline() {
    await this.requireContract('#newFolderBtn', 'New Folder button');
    await this.page.clickSelector('#newFolderBtn');

    const outcome = await this.page.waitFor(() => {
      const menu = document.getElementById('folderActionMenu');
      if (menu && !menu.hidden && getComputedStyle(menu).display !== 'none') {
        const rect = menu.getBoundingClientRect();
        if (rect.width > 0 && rect.height > 0) return 'menu';
      }
      const row = document.getElementById('newFolderInlineRow');
      const el = document.getElementById('newFolderInput');
      if (row && el && !row.hidden && !row.hasAttribute('hidden')) {
        const st = getComputedStyle(el);
        const r = el.getBoundingClientRect();
        if (st.display !== 'none' && st.visibility !== 'hidden' && st.opacity !== '0' && r.width > 0 && r.height > 0 && !el.closest('[aria-hidden="true"], [hidden]')) {
          return 'input';
        }
      }
      return false;
    }, { timeoutMs: 3000, label: '#folderActionMenu or #newFolderInput after clicking #newFolderBtn' }).catch(() => false);

    if (outcome === 'menu') {
      await this.page.clickSelector('#folderActionMenu [data-action="new-folder"]');
      const inputVisible = await this.page.waitFor(() => {
        const row = document.getElementById('newFolderInlineRow');
        const el = document.getElementById('newFolderInput');
        if (!row || !el || row.hidden || row.hasAttribute('hidden')) return false;
        const st = getComputedStyle(el);
        const r = el.getBoundingClientRect();
        return st.display !== 'none' && st.visibility !== 'hidden' && st.opacity !== '0' && r.width > 0 && r.height > 0 && !el.closest('[aria-hidden="true"], [hidden]');
      }, { timeoutMs: 3000, label: '#newFolderInput inside #newFolderInlineRow' }).catch(() => false);
      if (!inputVisible) {
        throw new ContractMissingError('Clicking New Folder menu item did not reveal #newFolderInput', '#newFolderInput');
      }
      return;
    }

    if (!outcome) {
      throw new ContractMissingError('Clicking #newFolderBtn did not reveal #folderActionMenu or #newFolderInput', '#newFolderInput');
    }
  }

  async createFolder(name) {
    await this.openNewFolderInline();

    await this.page.evaluate(() => {
      const el = document.getElementById('newFolderInput');
      if (el) {
        el.focus();
        el.value = '';
        el.dispatchEvent(new Event('input', { bubbles: true }));
      }
    });

    if (name.length > 0) {
      await this.page.insertText(name);
    }

    await this.pressShortcut('Enter');
    await this.waitForSaveIdle();
  }

  async selectFolder(name) {
    await this.requireContract('#folderList', 'Folder list');
    const clicked = await this.page.evaluate((targetName) => {
      const list = document.getElementById('folderList');
      const isPlaceholder = el =>
        el.matches('.empty, .empty-state, .folder-empty, .note-empty, .list-empty, .placeholder, [data-empty], [data-placeholder], [aria-hidden="true"]');
      const items = Array.from(list.querySelectorAll('[data-folder-id], .folder-item, li')).filter(el => !isPlaceholder(el));
      const rows = items.length
        ? items
        : Array.from(list.children).filter(el =>
            !isPlaceholder(el) &&
            (el.hasAttribute('data-folder-id') ||
              el.classList.contains('folder-item') ||
              el.tagName === 'LI' ||
              el.getAttribute('role') === 'listitem' ||
              el.getAttribute('role') === 'option' ||
              el.getAttribute('role') === 'button' ||
              Boolean(el.querySelector('[data-role="folder-name"], .folder-name, .folder-title, button')))
          );
      for (const el of rows) {
        const nameEl = el.querySelector('[data-role="folder-name"], .folder-name, .folder-title, .item-title, .item-name');
        let text = nameEl ? nameEl.textContent.trim() : '';
        if (!text) {
          const clone = el.cloneNode(true);
          clone.querySelectorAll('button, svg, .count, .badge, .folder-count, .row-actions, .chevron, .caret, .icon').forEach(n => n.remove());
          text = clone.textContent.trim();
        }
        if (text === targetName) {
          el.scrollIntoView({ block: 'center' });
          el.click();
          return true;
        }
      }
      return false;
    }, name);
    assert.equal(clicked, true, `Folder "${name}" not found in #folderList`);
    await this.waitForSaveIdle();
  }

  async _triggerRowAction(listSelector, rowType, itemName, actionMatchers) {
    await this.requireContract(listSelector, listSelector);
    const result = await this.page.evaluate((listSel, rType, targetName, matchers) => {
      const list = document.querySelector(listSel);
      if (!list) return { foundRow: false, clickedDirect: false, openedMenu: false };
      const isPlaceholder = el =>
        el.matches('.empty, .empty-state, .folder-empty, .note-empty, .list-empty, .placeholder, [data-empty], [data-placeholder], [aria-hidden="true"]');
      const itemSel = rType === 'folder'
        ? '[data-folder-id], .folder-item, li'
        : '[data-note-id], .note-item, li';
      const items = Array.from(list.querySelectorAll(itemSel)).filter(el => !isPlaceholder(el));
      const rows = items.length
        ? items
        : Array.from(list.children).filter(el => !isPlaceholder(el));

      const getTitle = el => {
        const nameEl = el.querySelector(
          rType === 'folder'
            ? '[data-role="folder-name"], .folder-name, .folder-title, .item-title, .item-name'
            : '[data-role="note-title"], .note-title, .item-title, .item-name'
        );
        if (nameEl) return nameEl.textContent.trim();
        const clone = el.cloneNode(true);
        clone.querySelectorAll('button, svg, .count, .badge, .folder-count, .note-meta, .row-actions, .chevron, .caret, .icon').forEach(n => n.remove());
        return clone.textContent.trim();
      };

      const row = rows.find(el => getTitle(el) === targetName);
      if (!row) return { foundRow: false, clickedDirect: false, openedMenu: false };
      row.scrollIntoView({ block: 'center' });

      const findMatchingButton = (buttons, matcherList) => {
        for (const raw of matcherList) {
          const m = raw.toLowerCase();
          const exact = buttons.find(btn => {
            const actionAttr = (btn.getAttribute('data-action') || '').trim().toLowerCase();
            const aria = (btn.getAttribute('aria-label') || '').trim().toLowerCase();
            const title = (btn.getAttribute('title') || '').trim().toLowerCase();
            const text = (btn.textContent || '').trim().toLowerCase();
            return actionAttr === m || text === m || aria === m || title === m;
          });
          if (exact) return exact;
          const partial = buttons.find(btn => {
            const actionAttr = (btn.getAttribute('data-action') || '').trim().toLowerCase();
            const aria = (btn.getAttribute('aria-label') || '').trim().toLowerCase();
            const title = (btn.getAttribute('title') || '').trim().toLowerCase();
            const text = (btn.textContent || '').trim().toLowerCase();
            return actionAttr.includes(m) || aria.includes(m) || title.includes(m) || text.includes(m);
          });
          if (partial) return partial;
        }
        return null;
      };

      const directBtns = Array.from(row.querySelectorAll('button, [role="button"]')).filter(btn => {
        if (btn.closest('[role="menu"], .row-menu, .dropdown-menu, .note-swipe-bg')) return false;
        const st = getComputedStyle(btn);
        return st.display !== 'none' && !btn.hidden;
      });
      const direct = findMatchingButton(directBtns, matchers);
      if (direct) {
        direct.click();
        return { foundRow: true, clickedDirect: true, openedMenu: false };
      }

      // Look for overflow "..." menu trigger inside row
      const moreBtn = directBtns.find(btn => {
        const aria = (btn.getAttribute('aria-label') || '').toLowerCase();
        const title = (btn.getAttribute('title') || '').toLowerCase();
        const text = (btn.textContent || '').trim();
        return (
          btn.getAttribute('data-action') === 'menu' ||
          aria.includes('more') ||
          aria.includes('action') ||
          aria.includes('option') ||
          title.includes('more') ||
          title.includes('action') ||
          text === '…' ||
          text === '...' ||
          text === '⋮'
        );
      });
      if (moreBtn) {
        moreBtn.click();
        return { foundRow: true, clickedDirect: false, openedMenu: true };
      }

      return { foundRow: true, clickedDirect: false, openedMenu: false };
    }, listSelector, rowType, itemName, actionMatchers);

    if (!result.foundRow) {
      throw new Error(`${rowType} "${itemName}" not found in ${listSelector}`);
    }
    if (result.clickedDirect) return true;

    if (result.openedMenu) {
      const clickedInMenu = await this.page.evaluate((matchers) => {
        const findMatchingButton = (buttons, matcherList) => {
          for (const raw of matcherList) {
            const m = raw.toLowerCase();
            const exact = buttons.find(btn => {
              const actionAttr = (btn.getAttribute('data-action') || '').trim().toLowerCase();
              const aria = (btn.getAttribute('aria-label') || '').trim().toLowerCase();
              const title = (btn.getAttribute('title') || '').trim().toLowerCase();
              const text = (btn.textContent || '').trim().toLowerCase();
              return actionAttr === m || text === m || aria === m || title === m;
            });
            if (exact) return exact;
            const partial = buttons.find(btn => {
              const actionAttr = (btn.getAttribute('data-action') || '').trim().toLowerCase();
              const aria = (btn.getAttribute('aria-label') || '').trim().toLowerCase();
              const title = (btn.getAttribute('title') || '').trim().toLowerCase();
              const text = (btn.textContent || '').trim().toLowerCase();
              return actionAttr.includes(m) || aria.includes(m) || title.includes(m) || text.includes(m);
            });
            if (partial) return partial;
          }
          return null;
        };

        const menus = Array.from(document.querySelectorAll('[role="menu"], .row-menu, .context-menu, .action-menu, .popover.open, .dropdown-menu, .menu.open')).filter(m => {
          const st = getComputedStyle(m);
          return !m.hidden && st.display !== 'none' && st.visibility !== 'hidden';
        });
        const scopes = menus.length ? menus : [document.body];
        for (const scope of scopes) {
          const btns = Array.from(scope.querySelectorAll('button, [role="menuitem"], .menu-item')).filter(btn => {
            const st = getComputedStyle(btn);
            return !btn.hidden && st.display !== 'none' && st.visibility !== 'hidden';
          });
          const hit = findMatchingButton(btns, matchers);
          if (hit) {
            hit.click();
            return true;
          }
        }
        return false;
      }, actionMatchers);
      if (clickedInMenu) return true;
    }

    return false;
  }

  async _openInlineRename(listSelector, rowType, itemName, inlineSel) {
    const waitForInlineInput = (timeoutMs) => this.page.waitFor((sel) => {
      const els = Array.from(document.querySelectorAll(sel));
      return els.some(el => {
        const st = getComputedStyle(el);
        const r = el.getBoundingClientRect();
        return st.display !== 'none' && st.visibility !== 'hidden' && r.width > 0 && r.height > 0;
      });
    }, { timeoutMs, label: `${rowType} inline rename input` }, inlineSel).catch(() => false);

    const ok = await this._triggerRowAction(listSelector, rowType, itemName, ['rename', 'edit']);
    if (ok) {
      const inputActive = await waitForInlineInput(2500);
      if (!inputActive) {
        throw new ContractMissingError(`Triggering ${rowType} rename did not display inline <input>`, `${listSelector} input`);
      }
      return;
    }

    const getTargetPoint = () => this.page.evaluate((listSel, rType, targetName) => {
      const list = document.querySelector(listSel);
      if (!list) return null;
      const isPlaceholder = el =>
        el.matches('.empty, .empty-state, .folder-empty, .note-empty, .list-empty, .placeholder, [data-empty], [data-placeholder], [aria-hidden="true"]');
      const itemSel = rType === 'folder'
        ? '[data-folder-id], .folder-item, li'
        : '[data-note-id], .note-item, li';
      const items = Array.from(list.querySelectorAll(itemSel)).filter(el => !isPlaceholder(el));
      const rows = items.length ? items : Array.from(list.children).filter(el => !isPlaceholder(el));
      const titleSel = rType === 'folder'
        ? '[data-role="folder-name"], .folder-name, .folder-title, .item-title, .item-name'
        : '[data-role="note-title"], .note-title, .item-title, .item-name';
      const getTitle = el => {
        const nameEl = el.querySelector(titleSel);
        if (nameEl) return nameEl.textContent.trim();
        const clone = el.cloneNode(true);
        clone.querySelectorAll('button, svg, .count, .badge, .folder-count, .note-meta, .row-actions, .chevron, .caret, .icon').forEach(n => n.remove());
        return clone.textContent.trim();
      };
      const row = rows.find(el => getTitle(el) === targetName);
      if (!row) return null;
      row.scrollIntoView({ block: 'center' });
      const target = row.querySelector(titleSel) || row;
      const r = target.getBoundingClientRect();
      if (r.width <= 0 || r.height <= 0) return null;
      return { x: r.left + r.width / 2, y: r.top + r.height / 2 };
    }, listSelector, rowType, itemName);

    // Fallback 1: double-click title/row
    const pt1 = await getTargetPoint();
    if (pt1) {
      await this.page.clickPoint(pt1.x, pt1.y, { clickCount: 1 });
      await this.page.clickPoint(pt1.x, pt1.y, { clickCount: 2 });
      if (await waitForInlineInput(800)) return;
    }

    // Fallback 2: focus/click row and press F2
    const pt2 = await getTargetPoint();
    if (pt2) {
      await this.page.clickPoint(pt2.x, pt2.y, { clickCount: 1 });
      await this.page.evaluate((listSel, rType, targetName) => {
        const list = document.querySelector(listSel);
        if (!list) return;
        const itemSel = rType === 'folder' ? '[data-folder-id], .folder-item, li' : '[data-note-id], .note-item, li';
        const rows = Array.from(list.querySelectorAll(itemSel));
        const titleSel = rType === 'folder'
          ? '[data-role="folder-name"], .folder-name, .folder-title, .item-title, .item-name'
          : '[data-role="note-title"], .note-title, .item-title, .item-name';
        const row = rows.find(el => (el.querySelector(titleSel)?.textContent?.trim() || '') === targetName);
        if (row && typeof row.focus === 'function') row.focus();
      }, listSelector, rowType, itemName);
      await this.pressShortcut('F2');
      if (await waitForInlineInput(1200)) return;
    }

    throw new ContractMissingError(`Missing rename control for ${rowType} "${itemName}"`, `${listSelector} [data-action="rename"]`);
  }

  async renameFolder(oldName, newName, { cancel = false } = {}) {
    const inlineSel = '#folderList input[type="text"], #folderList input:not([type="hidden"]), #librarySidebar input.inline-rename';
    await this._openInlineRename('#folderList', 'folder', oldName, inlineSel);

    await this.page.evaluate((sel) => {
      const els = Array.from(document.querySelectorAll(sel));
      const el = els.find(e => {
        const st = getComputedStyle(e);
        const r = e.getBoundingClientRect();
        return st.display !== 'none' && st.visibility !== 'hidden' && r.width > 0 && r.height > 0;
      });
      if (el) {
        el.focus();
        el.value = '';
        el.dispatchEvent(new Event('input', { bubbles: true }));
      }
    }, inlineSel);
    if (newName.length > 0) {
      await this.page.insertText(newName);
    }
    await this.pressShortcut(cancel ? 'Escape' : 'Enter');
    await this.waitForSaveIdle();
  }

  async deleteFolder(name) {
    const ok = await this._triggerRowAction('#folderList', 'folder', name, ['delete', 'remove', 'trash']);
    if (!ok) {
      throw new ContractMissingError(`Missing delete control for folder "${name}"`, '#folderList [data-action="delete"]');
    }
    await this.waitForSaveIdle();
  }

  // ---- Note List & Organization Operations ----

  async getNotes() {
    await this.requireContract('#noteList', 'Note list');
    return this.page.evaluate(() => {
      const list = document.getElementById('noteList');
      if (!list) return [];
      const isPlaceholder = el =>
        el.matches('.empty, .empty-state, .folder-empty, .note-empty, .list-empty, .placeholder, [data-empty], [data-placeholder], [aria-hidden="true"]');
      const items = Array.from(list.querySelectorAll('[data-note-id], .note-item, li')).filter(el => !isPlaceholder(el));
      const rows = items.length
        ? items
        : Array.from(list.children).filter(el =>
            !isPlaceholder(el) &&
            (el.hasAttribute('data-note-id') ||
              el.classList.contains('note-item') ||
              el.tagName === 'LI' ||
              el.getAttribute('role') === 'listitem' ||
              el.getAttribute('role') === 'option' ||
              el.getAttribute('role') === 'button' ||
              Boolean(el.querySelector('[data-role="note-title"], .note-title, .item-title, .item-name, button')))
          );
      return rows.map((el, idx) => {
        const nameEl = el.querySelector('[data-role="note-title"], .note-title, .item-title, .item-name');
        let title = nameEl ? nameEl.textContent.trim() : '';
        if (!title) {
          const clone = el.cloneNode(true);
          clone.querySelectorAll('button, svg, .note-meta, .badge, .row-actions, .chevron, .caret, .icon').forEach(n => n.remove());
          title = clone.textContent.trim();
        }
        const active =
          el.classList.contains('active') ||
          el.classList.contains('selected') ||
          el.getAttribute('aria-current') === 'true' ||
          el.getAttribute('aria-selected') === 'true';
        return { index: idx, title, active, draggable: el.draggable === true };
      });
    });
  }

  async selectNote(title) {
    await this.requireContract('#noteList', 'Note list');
    const clicked = await this.page.evaluate((targetTitle) => {
      const list = document.getElementById('noteList');
      const isPlaceholder = el =>
        el.matches('.empty, .empty-state, .folder-empty, .note-empty, .list-empty, .placeholder, [data-empty], [data-placeholder], [aria-hidden="true"]');
      const items = Array.from(list.querySelectorAll('[data-note-id], .note-item, li')).filter(el => !isPlaceholder(el));
      const rows = items.length
        ? items
        : Array.from(list.children).filter(el =>
            !isPlaceholder(el) &&
            (el.hasAttribute('data-note-id') ||
              el.classList.contains('note-item') ||
              el.tagName === 'LI' ||
              el.getAttribute('role') === 'listitem' ||
              el.getAttribute('role') === 'option' ||
              el.getAttribute('role') === 'button' ||
              Boolean(el.querySelector('[data-role="note-title"], .note-title, .item-title, .item-name, button')))
          );
      for (const el of rows) {
        const nameEl = el.querySelector('[data-role="note-title"], .note-title, .item-title, .item-name');
        let text = nameEl ? nameEl.textContent.trim() : '';
        if (!text) {
          const clone = el.cloneNode(true);
          clone.querySelectorAll('button, svg, .note-meta, .badge, .row-actions, .chevron, .caret, .icon').forEach(n => n.remove());
          text = clone.textContent.trim();
        }
        if (text === targetTitle) {
          el.scrollIntoView({ block: 'center' });
          el.click();
          return true;
        }
      }
      return false;
    }, title);
    assert.equal(clicked, true, `Note "${title}" not found in #noteList`);
    await this.waitForSaveIdle();
  }

  async renameNote(oldTitle, newTitle, { cancel = false } = {}) {
    const inlineSel = '#noteList input[type="text"], #noteList input:not([type="hidden"]), #librarySidebar input.inline-rename';
    await this._openInlineRename('#noteList', 'note', oldTitle, inlineSel);

    await this.page.evaluate((sel) => {
      const els = Array.from(document.querySelectorAll(sel));
      const el = els.find(e => {
        const st = getComputedStyle(e);
        const r = e.getBoundingClientRect();
        return st.display !== 'none' && st.visibility !== 'hidden' && r.width > 0 && r.height > 0;
      });
      if (el) {
        el.focus();
        el.value = '';
        el.dispatchEvent(new Event('input', { bubbles: true }));
      }
    }, inlineSel);
    if (newTitle.length > 0) {
      await this.page.insertText(newTitle);
    }
    await this.pressShortcut(cancel ? 'Escape' : 'Enter');
    await this.waitForSaveIdle();
  }

  async moveNoteUp(title) {
    const ok = await this._triggerRowAction('#noteList', 'note', title, ['move-up', 'move up', 'up']);
    if (!ok) {
      throw new ContractMissingError(`Missing Move Up control for note "${title}"`, '#noteList [data-action="move-up"]');
    }
    await this.waitForSaveIdle();
  }

  async moveNoteDown(title) {
    const ok = await this._triggerRowAction('#noteList', 'note', title, ['move-down', 'move down', 'down']);
    if (!ok) {
      throw new ContractMissingError(`Missing Move Down control for note "${title}"`, '#noteList [data-action="move-down"]');
    }
    await this.waitForSaveIdle();
  }

  async deleteNote(title) {
    const ok = await this._triggerRowAction('#noteList', 'note', title, ['delete', 'remove', 'trash']);
    if (!ok) {
      throw new ContractMissingError(`Missing delete control for note "${title}"`, '#noteList [data-action="delete"]');
    }
    await this.waitForSaveIdle();
  }

  async openMoveToFolderPopover(noteTitle) {
    const ok = await this._triggerRowAction('#noteList', 'note', noteTitle, ['move-to', 'move to folder', 'move note']);
    if (!ok) {
      throw new ContractMissingError(`Missing "Move to folder…" control for note "${noteTitle}"`, '#moveNotePopover');
    }
    await this.requireContract('#moveNotePopover', 'Move Note popover');
    await this.page.waitFor(() => {
      const pop = document.querySelector('#moveNotePopover');
      if (!pop) return false;
      const st = getComputedStyle(pop);
      return st.display !== 'none' && st.visibility !== 'hidden' && pop.getBoundingClientRect().width > 0;
    }, { timeoutMs: 3000, label: '#moveNotePopover visible' });
  }

  async moveNoteToFolder(noteTitle, targetFolderName, { newFolderName = null } = {}) {
    await this.openMoveToFolderPopover(noteTitle);
    await this.assertZeroSelects('#moveNotePopover');

    if (newFolderName) {
      const handledNew = await this.page.evaluate(async (newName) => {
        const pop = document.getElementById('moveNotePopover');
        if (!pop) return false;
        let inputEl = pop.querySelector('input[type="text"], input:not([type="hidden"])');
        if (!inputEl) {
          const trigger = Array.from(pop.querySelectorAll('button')).find(b => /new folder/i.test(b.textContent || ''));
          if (trigger) trigger.click();
          inputEl = pop.querySelector('input[type="text"], input:not([type="hidden"])');
        }
        if (!inputEl) return false;
        inputEl.focus();
        inputEl.value = newName;
        inputEl.dispatchEvent(new Event('input', { bubbles: true }));
        const submitBtn = Array.from(pop.querySelectorAll('button')).find(b => /create|move|add|save/i.test(b.textContent || '') && !/new folder/i.test(b.textContent || ''));
        if (submitBtn) {
          submitBtn.click();
        } else {
          inputEl.dispatchEvent(new KeyboardEvent('keydown', { key: 'Enter', bubbles: true }));
        }
        return true;
      }, newFolderName);
      if (!handledNew) {
        throw new ContractMissingError('Missing "+ New folder & move" input in #moveNotePopover', '#moveNotePopover input');
      }
    } else {
      const moved = await this.page.evaluate((targetFolder) => {
        const pop = document.getElementById('moveNotePopover');
        if (!pop) return false;
        const extractName = el => {
          const labelEl = el.querySelector('[data-role="folder-name"], .folder-name, .option-label, .picker-label, .label');
          if (labelEl) return labelEl.textContent.trim();
          const clone = el.cloneNode(true);
          clone.querySelectorAll('button, svg, .count, .badge, .folder-count, .chevron, .caret, .icon, .arrow').forEach(n => n.remove());
          return clone.textContent.replace(/[▾▼▸▶⌄]+$/g, '').trim();
        };
        const btns = Array.from(pop.querySelectorAll('button, [role="menuitem"], [role="option"], .popover-item, li'))
          .filter(el => {
            const st = getComputedStyle(el);
            return st.display !== 'none' && st.visibility !== 'hidden';
          });
        let hit = btns.find(el => extractName(el) === targetFolder);
        if (!hit) hit = btns.find(el => el.textContent.trim() === targetFolder);
        if (!hit) hit = btns.find(el => extractName(el).startsWith(targetFolder));
        if (!hit) return false;
        hit.click();
        return true;
      }, targetFolderName);
      assert.equal(moved, true, `Destination folder "${targetFolderName}" not found in #moveNotePopover`);
    }
    await this.waitForSaveIdle();
  }

  async dragNoteToNote(sourceTitle, targetTitle) {
    await this.requireContract('#noteList', 'Note list');
    const res = await this.page.evaluate((srcTitle, dstTitle) => {
      const list = document.getElementById('noteList');
      const isPlaceholder = el =>
        el.matches('.empty, .empty-state, .folder-empty, .note-empty, .list-empty, .placeholder, [data-empty], [data-placeholder], [aria-hidden="true"]');
      const items = Array.from(list.querySelectorAll('[data-note-id], .note-item, li')).filter(el => !isPlaceholder(el));
      const rows = items.length ? items : Array.from(list.children).filter(el => !isPlaceholder(el));
      const getTitle = el => {
        const nameEl = el.querySelector('[data-role="note-title"], .note-title, .item-title, .item-name');
        if (nameEl) return nameEl.textContent.trim();
        const clone = el.cloneNode(true);
        clone.querySelectorAll('button, svg, .note-meta, .badge, .row-actions, .chevron, .caret, .icon').forEach(n => n.remove());
        return clone.textContent.trim();
      };
      const src = rows.find(r => getTitle(r) === srcTitle);
      const dst = rows.find(r => getTitle(r) === dstTitle);
      if (!src || !dst) return { error: 'NOT_FOUND' };
      if (src.draggable !== true) return { error: 'NOT_DRAGGABLE' };

      const dt = new DataTransfer();
      const overlayActivated = [];
      const checkOverlay = () => {
        const ov = document.getElementById('dropOverlay');
        if (ov && ov.classList.contains('active')) overlayActivated.push(true);
      };

      src.dispatchEvent(new DragEvent('dragstart', { bubbles: true, cancelable: true, dataTransfer: dt }));
      checkOverlay();
      const dstRect = dst.getBoundingClientRect();
      dst.dispatchEvent(new DragEvent('dragenter', { bubbles: true, cancelable: true, dataTransfer: dt, clientY: dstRect.top + 2 }));
      checkOverlay();
      dst.dispatchEvent(new DragEvent('dragover', { bubbles: true, cancelable: true, dataTransfer: dt, clientY: dstRect.top + 2 }));
      checkOverlay();
      dst.dispatchEvent(new DragEvent('drop', { bubbles: true, cancelable: true, dataTransfer: dt, clientY: dstRect.top + 2 }));
      checkOverlay();
      src.dispatchEvent(new DragEvent('dragend', { bubbles: true, cancelable: true, dataTransfer: dt }));
      checkOverlay();

      return {
        ok: true,
        types: Array.from(dt.types || []),
        overlayTriggered: overlayActivated.length > 0,
      };
    }, sourceTitle, targetTitle);

    if (res.error === 'NOT_FOUND') {
      throw new Error(`dragNoteToNote could not find "${sourceTitle}" or "${targetTitle}"`);
    }
    if (res.error === 'NOT_DRAGGABLE') {
      throw new ContractMissingError('Note row is not HTML5 draggable="true"', '#noteList [draggable="true"]');
    }
    assert.equal(res.overlayTriggered, false, '#dropOverlay must NOT activate during internal note drag');
    await this.waitForSaveIdle();
    return res;
  }

  async dragNoteToFolder(noteTitle, targetFolderName) {
    await this.requireContract('#noteList', 'Note list');
    await this.requireContract('#folderList', 'Folder list');
    const res = await this.page.evaluate((nTitle, fName) => {
      const noteList = document.getElementById('noteList');
      const folderList = document.getElementById('folderList');
      const isPlaceholder = el =>
        el.matches('.empty, .empty-state, .folder-empty, .note-empty, .list-empty, .placeholder, [data-empty], [data-placeholder], [aria-hidden="true"]');
      const noteRows = Array.from(noteList.querySelectorAll('[data-note-id], .note-item, li')).filter(el => !isPlaceholder(el));
      const nRows = noteRows.length ? noteRows : Array.from(noteList.children).filter(el => !isPlaceholder(el));
      const folderRows = Array.from(folderList.querySelectorAll('[data-folder-id], .folder-item, li')).filter(el => !isPlaceholder(el));
      const fRows = folderRows.length ? folderRows : Array.from(folderList.children).filter(el => !isPlaceholder(el));

      const getText = (el, sel) => {
        const t = el.querySelector(sel);
        if (t) return t.textContent.trim();
        const clone = el.cloneNode(true);
        clone.querySelectorAll('button, svg, .count, .badge, .folder-count, .note-meta, .row-actions, .chevron, .caret, .icon').forEach(n => n.remove());
        return clone.textContent.trim();
      };

      const src = nRows.find(r => getText(r, '[data-role="note-title"], .note-title, .item-title, .item-name') === nTitle);
      const dst = fRows.find(r => getText(r, '[data-role="folder-name"], .folder-name, .folder-title, .item-title, .item-name') === fName);
      if (!src || !dst) return { error: 'NOT_FOUND' };
      if (src.draggable !== true) return { error: 'NOT_DRAGGABLE' };

      const dt = new DataTransfer();
      src.dispatchEvent(new DragEvent('dragstart', { bubbles: true, cancelable: true, dataTransfer: dt }));
      dst.dispatchEvent(new DragEvent('dragenter', { bubbles: true, cancelable: true, dataTransfer: dt }));
      dst.dispatchEvent(new DragEvent('dragover', { bubbles: true, cancelable: true, dataTransfer: dt }));
      dst.dispatchEvent(new DragEvent('drop', { bubbles: true, cancelable: true, dataTransfer: dt }));
      src.dispatchEvent(new DragEvent('dragend', { bubbles: true, cancelable: true, dataTransfer: dt }));
      return { ok: true };
    }, noteTitle, targetFolderName);

    if (res.error === 'NOT_FOUND') {
      throw new Error(`dragNoteToFolder could not find note "${noteTitle}" or folder "${targetFolderName}"`);
    }
    if (res.error === 'NOT_DRAGGABLE') {
      throw new ContractMissingError('Note row is not HTML5 draggable="true"', '#noteList [draggable="true"]');
    }
    await this.waitForSaveIdle();
  }

  // ---- Editor & Preview Helpers ----

  async typeInEditor(text, { replace = false, waitSave = true, preserveCursor = false, atEnd = false } = {}) {
    const editorVisible = await this.isVisible('#input');
    if (!editorVisible) {
      const hasSplitTrigger = await this.page.evaluate(() => {
        const wrap = document.getElementById('wrap');
        return Boolean(wrap && (wrap.classList.contains('reading-only') || wrap.classList.contains('editor-only')));
      });
      if (hasSplitTrigger) {
        await this.page.evaluate(() => {
          if (typeof setEditorLayout === 'function') setEditorLayout('split', { persist: true, focusEditor: true });
        });
      }
    }
    await this.requireVisible('#input', 'Markdown editor textarea');
    if (atEnd) {
      await this.page.evaluate(() => {
        const el = document.getElementById('input');
        if (el) {
          el.focus();
          const len = el.value.length;
          el.setSelectionRange(len, len);
        }
      });
    } else if (preserveCursor) {
      await this.page.evaluate(() => {
        const el = document.getElementById('input');
        if (el && document.activeElement !== el) {
          el.focus();
        }
      });
    } else {
      await this.page.clickSelector('#input');
    }
    if (replace) {
      await this.page.evaluate(() => {
        const el = document.getElementById('input');
        el.focus();
        el.value = '';
        el.dispatchEvent(new Event('input', { bubbles: true }));
      });
    }
    if (text.length > 0) {
      // Input.insertText dispatches native browser input event cleanly for any string length
      await this.page.insertText(text);
    }
    if (waitSave) {
      await this.waitForSaveIdle();
    }
  }

  async getEditorValue() {
    return this.page.evaluate(() => document.getElementById('input')?.value ?? '');
  }

  async waitForSaveIdle(timeoutMs = 5000) {
    // Allow microtask for input event to schedule saving dot or async file import
    await this.page.waitFor(() => {
      const dot = document.getElementById('saveDot');
      const importing = document.body && document.body.hasAttribute('data-importing');
      return !importing && (!dot || !dot.classList.contains('saving'));
    }, { timeoutMs, label: '#saveDot idle (not .saving / importing)' });
    await this.page.evaluate(async () => {
      if (typeof window.__waitStorageIdle === 'function') {
        await window.__waitStorageIdle();
      }
    }).catch(() => {});
  }

  async waitForPreviewReady({
    expectMath = false,
    expectMermaid = false,
    expectMathError = false,
    expectMermaidError = false,
    timeoutMs = 15000,
  } = {}) {
    await this.page.waitFor((opts) => {
      const dot = document.getElementById('saveDot');
      if (dot && dot.classList.contains('saving')) return false;
      const preview = document.getElementById('preview');
      if (!preview) return false;
      if (opts.expectMath) {
        if (preview.querySelectorAll('mjx-container svg').length === 0) return false;
      }
      if (opts.expectMathError) {
        if (preview.querySelectorAll('mjx-merror').length === 0) return false;
      }
      if (opts.expectMermaid) {
        const cards = Array.from(preview.querySelectorAll('.mermaid-card'));
        if (cards.length === 0) return false;
        const allReady = cards.every(c =>
          c.getAttribute('data-view') === 'svg' &&
          Boolean(c.querySelector('.mermaid-viewport svg'))
        );
        if (!allReady) return false;
      }
      if (opts.expectMermaidError) {
        if (preview.querySelectorAll('.mermaid-card .mermaid-error-banner').length === 0) return false;
      }
      return true;
    }, { timeoutMs, label: 'preview render settled' }, {
      expectMath,
      expectMermaid,
      expectMathError,
      expectMermaidError,
    });
  }

  // ---- Menus, Toasts, Command Palette ----

  async openMoreMenu() {
    const isOpen = await this.page.evaluate(() => document.getElementById('settingsBackdrop')?.classList.contains('open') || false);
    if (!isOpen) {
      if (await this.isVisible('#settingsBtn')) {
        await this.click('#settingsBtn', 'Settings gear button');
      } else if (await this.isVisible('#emptySettingsBtn')) {
        await this.click('#emptySettingsBtn', 'Empty state settings button');
      } else {
        await this.pressShortcut('Ctrl+,');
      }
      await this.page.waitFor(() => document.getElementById('settingsBackdrop')?.classList.contains('open'), {
        timeoutMs: 2500,
        label: '#settingsBackdrop open',
      });
    }
  }

  async clickMoreMenuItem(labelSubstring) {
    await this.openMoreMenu();
    const clicked = await this.page.evaluate((sub) => {
      const modal = document.getElementById('settingsModal');
      if (!modal) return false;
      const needle = String(sub || '').toLowerCase();
      if (needle.includes('toggle dark') || needle === 'theme') {
        const isDark = document.body.classList.contains('dark');
        const targetBtn = document.getElementById(isDark ? 'settingsThemeLightBtn' : 'settingsThemeDarkBtn');
        if (!targetBtn) return false;
        targetBtn.click();
        if (typeof closeSettingsModal === 'function') closeSettingsModal();
        return true;
      }
      const btns = Array.from(modal.querySelectorAll('button'));
      const hit = btns.find(b => {
        const hay = `${b.textContent || ''} ${b.getAttribute('aria-label') || ''} ${b.getAttribute('title') || ''}`.toLowerCase();
        return hay.includes(needle);
      });
      if (!hit) return false;
      hit.click();
      if (!needle.includes('sync scroll') && !needle.includes('storage') && typeof closeSettingsModal === 'function') {
        closeSettingsModal();
      }
      return true;
    }, labelSubstring);
    assert.equal(clicked, true, `Settings action "${labelSubstring}" not found`);
  }

  async clickUndoToast() {
    await this.page.waitFor(() => document.getElementById('undoToast')?.classList.contains('show'), {
      timeoutMs: 3000,
      label: '#undoToast.show',
    });
    await this.click('#undoBtnAction', 'Undo button in toast');
    await this.waitForSaveIdle();
  }

  async openCommandPalette() {
    await this.pressShortcut('Ctrl+K');
    await this.page.waitFor(() => document.getElementById('cmdBackdrop')?.classList.contains('open'), {
      timeoutMs: 2500,
      label: '#cmdBackdrop.open',
    });
  }

  async runCommandPaletteQuery(query) {
    await this.openCommandPalette();
    if (query) {
      await this.page.insertText(query);
    }
    await this.page.waitFor(() => {
      const items = Array.from(document.querySelectorAll('#cmdBackdrop .cmd-item'));
      return items.some(it => getComputedStyle(it).display !== 'none');
    }, { timeoutMs: 2000, label: 'visible command item' });
    await this.pressShortcut('Enter');
  }

  async getSidebarMode() {
    return this.page.evaluate(() => (typeof getSidebarMode === 'function' ? getSidebarMode() : 'all-open'));
  }

  async setSidebarMode(mode) {
    const prev = await this.getSidebarMode();
    if (prev === mode) return;
    await this.page.evaluate((target) => {
      if (target === 'all-open') {
        if (typeof toggleLibrarySidebar === 'function') toggleLibrarySidebar(true);
      } else if (target === 'collapsed') {
        if (typeof toggleLibrarySidebar === 'function') toggleLibrarySidebar(false);
      } else {
        if (typeof toggleLibrarySidebar === 'function') {
          toggleLibrarySidebar(true);
          toggleLibrarySidebar();
        }
      }
    }, mode);
  }

  async toggleSidebarViaButton() {
    for (const sel of ['#libraryToggleBtn', '#notesSidebarToggleBtn', '#stageSidebarToggleBtn']) {
      if (await this.isVisible(sel)) {
        await this.click(sel, `Sidebar toggle button (${sel})`);
        return;
      }
    }
    if (await this.isVisible('#mobileNoteBackBtn')) {
      await this.click('#mobileNoteBackBtn', 'Mobile Note back button (#mobileNoteBackBtn)');
      if (await this.isVisible('#mobileBackToFoldersBtn')) {
        await this.click('#mobileBackToFoldersBtn', 'Mobile Folders back button (#mobileBackToFoldersBtn)');
      }
      return;
    }
    throw new ContractMissingError('Visible sidebar toggle button not found', '#libraryToggleBtn / #notesSidebarToggleBtn / #stageSidebarToggleBtn / #mobileNoteBackBtn');
  }
}
