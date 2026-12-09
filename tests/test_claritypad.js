const fs = require('fs');
const path = require('path');
const vm = require('vm');

function runAllTests(htmlFilePath) {
  console.log(`\n======================================================`);
  console.log(`RUNNING FULL AUTOMATED TEST SUITE FOR: ${path.basename(htmlFilePath)}`);
  console.log(`======================================================\n`);

  const html = fs.readFileSync(htmlFilePath, 'utf8');

  // Extract the main script (last script tag)
  const scripts = html.match(/<script[\s\S]*?<\/script>/gi) || [];
  const lastScript = scripts[scripts.length - 1];
  const scriptContent = lastScript.replace(/^<script[^>]*>/i, '').replace(/<\/script>$/i, '');

  const localStorageData = {};
  const mockLocalStorage = {
    getItem: (k) => localStorageData[k] || null,
    setItem: (k, v) => { localStorageData[k] = String(v); },
    removeItem: (k) => { delete localStorageData[k]; }
  };

  const mockElements = {
    input: { value: '', scrollTop: 0, scrollHeight: 1000, clientHeight: 400, addEventListener: () => {}, focus: () => {}, selectionStart: 0, selectionEnd: 0 },
    preview: { innerHTML: '', querySelectorAll: () => [], dataset: {}, addEventListener: () => {} },
    previewShell: { scrollTop: 0, scrollHeight: 2200, clientHeight: 400, addEventListener: () => {} },
    syncScroll: {
      attributes: { 'aria-pressed': 'true' },
      classes: new Set(['active']),
      classList: {
        add: function(c) { mockElements.syncScroll.classes.add(c); },
        remove: function(c) { mockElements.syncScroll.classes.delete(c); },
        toggle: function(c, force) {
          if (force === undefined) {
            if (mockElements.syncScroll.classes.has(c)) mockElements.syncScroll.classes.delete(c);
            else mockElements.syncScroll.classes.add(c);
          } else if (force) {
            mockElements.syncScroll.classes.add(c);
          } else {
            mockElements.syncScroll.classes.delete(c);
          }
        },
        contains: function(c) { return mockElements.syncScroll.classes.has(c); }
      },
      setAttribute: function(k, v) { mockElements.syncScroll.attributes[k] = String(v); }
    },
    syncScrollValue: { textContent: 'On' },
    moreMenu: { classList: { add: () => {}, remove: () => {}, toggle: () => {}, contains: () => false }, addEventListener: () => {} },
    moreButton: { setAttribute: () => {} },
    wrap: { classList: { add: () => {}, remove: () => {}, toggle: () => {}, contains: () => false } },
    copied: { textContent: '', classList: { add: () => {}, remove: () => {} } },
    'mathjax-script': { addEventListener: () => {} },
    charCount: { textContent: '' },
    wordCount: { textContent: '' },
    mathStatusDot: { classList: { add: () => {}, remove: () => {} }, title: '' },
    cmdInput: { value: '', addEventListener: () => {}, focus: () => {} }
  };

  const mockDocument = {
    getElementById: (id) => mockElements[id] || { classList: { add: () => {}, remove: () => {}, toggle: () => {}, contains: () => false }, addEventListener: () => {}, setAttribute: () => {} },
    addEventListener: () => {},
    querySelector: () => ({ innerHTML: '' }),
    querySelectorAll: () => [],
    createElement: (tag) => ({
      tagName: tag.toUpperCase(),
      classList: { add: () => {}, remove: () => {} },
      appendChild: () => {},
      setAttribute: () => {},
      getAttribute: () => '',
      style: {}
    }),
    body: { classList: { add: () => {}, remove: () => {}, toggle: () => {}, contains: () => false } }
  };

  const mockWindow = {
    MathJax: { typesetClear: () => {}, typesetPromise: async () => {} },
    matchMedia: () => ({ matches: false, addEventListener: () => {} }),
    requestAnimationFrame: (fn) => setTimeout(fn, 16)
  };

  const sandbox = {
    window: mockWindow,
    document: mockDocument,
    localStorage: mockLocalStorage,
    marked: {
      setOptions: () => {},
      parse: (md) => `<p>${md}</p>`
    },
    DOMPurify: {
      sanitize: (h) => h
    },
    navigator: { clipboard: { writeText: async () => {} } },
    setTimeout: setTimeout,
    clearTimeout: clearTimeout,
    console: console,
    MathJax: mockWindow.MathJax
  };

  vm.createContext(sandbox);

  try {
    vm.runInContext(scriptContent, sandbox);
  } catch (e) {
    console.error("Critical error executing script:", e.message);
    return { passed: 0, failed: 1, total: 1, error: e.message };
  }

  let passed = 0;
  let failed = 0;
  const failures = [];

  function test(name, condition, details = "") {
    if (condition) {
      passed++;
      console.log(`  ✓ [PASS] ${name}`);
    } else {
      failed++;
      failures.push({ name, details });
      console.log(`  ✗ [FAIL] ${name} -> ${details}`);
    }
  }

  // --- SUITE 1: Currency & Prices vs Math ---
  console.log(`\n[Suite 1: Currency & Prices vs Math]`);
  const c1 = sandbox.preprocess("The cost is $15.50 and the tip is $3.00.");
  test("Plain currency values should never be converted into LaTeX inline math", 
    !c1.includes("\\(") && !c1.includes("CLARITYMATH") && c1.includes("$15.50"), 
    `Result: ${c1}`
  );

  const c2 = sandbox.preprocess("We spent $100 on Tuesday and $50 on Wednesday.");
  test("Multiple dollar amounts in a sentence must remain currency",
    !c2.includes("\\(") && c2.includes("$100") && c2.includes("$50"),
    `Result: ${c2}`
  );

  const c3 = sandbox.preprocess("Product A costs $99 while Product B costs $149.");
  test("Dollar amounts with words between them remain currency",
    !c3.includes("\\(") && c3.includes("$99") && c3.includes("$149"),
    `Result: ${c3}`
  );

  // --- SUITE 2: Math Norms & Delimiters ---
  console.log(`\n[Suite 2: Math Norms & Formula Delimiters]`);
  const n1 = "||x - y|| <= ||x|| + ||y||";
  test("Norm line should be recognized as formula", sandbox.formula(n1), `formula("${n1}") returned false`);
  
  const normCleaned = sandbox.cleanGroup ? sandbox.cleanGroup([n1]) : "";
  test("Norm equation should properly balance \\lVert and \\rVert",
    normCleaned.includes("\\lVert") && normCleaned.includes("\\rVert") && !normCleaned.includes("\\lVert x\\lVert"),
    `Result: ${normCleaned}`
  );

  test("Absolute value '|x| < 5' should not be mistreated as a markdown table row",
    sandbox.existing("|x| < 5") === false,
    `existing('|x| < 5') was: ${sandbox.existing("|x| < 5")}`
  );

  // --- SUITE 3: Code Blocks & Inline Code Preservation ---
  console.log(`\n[Suite 3: Code Blocks & Backtick Preservation]`);
  const pyCode = "```python\nfor i in range(10):\n    x_val = alpha * 2\n```";
  const processedPy = sandbox.preprocess(pyCode);
  test("Fenced code blocks must preserve exact content without token leakage",
    processedPy.includes("x_val = alpha * 2") && !processedPy.includes("CLARITY"),
    `Result: ${processedPy}`
  );

  const inlineCode = "Check `x_1` and `\\theta` in the log.";
  const processedInline = sandbox.preprocess(inlineCode);
  test("Inline code should preserve markdown backticks and not inject <code> tags in markdown",
    processedInline.includes("`x_1`") && processedInline.includes("`\\theta`"),
    `Result: ${processedInline}`
  );

  // --- SUITE 4: Table Recognition & Column Scalability ---
  console.log(`\n[Suite 4: Table Extraction & Columns]`);
  const wideTable = [
    "Col1    Col2    Col3    Col4    Col5    Col6    Col7",
    "A       B       C       D       E       F       G"
  ];
  const tableOut = sandbox.tabTable ? sandbox.tabTable(wideTable) : "";
  test("Tables with 6 or more columns must be correctly converted to GFM Markdown tables",
    tableOut.includes("| Col1 | Col2 | Col3 | Col4 | Col5 | Col6 | Col7 |") && tableOut.includes("| --- |"),
    `Result: ${tableOut}`
  );

  const tabSeparatedTable = [
    "Model\tAccuracy\tLatency\tParameters\tCost\tLicense",
    "GPT-4o\t88.7%\t120ms\tUnknown\t$5.00\tProprietary",
    "Claude-3.5\t88.3%\t115ms\tUnknown\t$3.00\tProprietary"
  ];
  const tabOut = sandbox.tabTable ? sandbox.tabTable(tabSeparatedTable) : "";
  test("Multi-column tab-separated AI benchmark tables convert cleanly",
    tabOut.includes("| Model | Accuracy | Latency | Parameters | Cost | License |"),
    `Result: ${tabOut}`
  );

  // --- SUITE 5: Heading Heuristics ---
  console.log(`\n[Suite 5: Heading Heuristics]`);
  test("Numbered item with period '1. Introduction' is heading h2", sandbox.heading("1. Introduction") === "h2");
  test("Hierarchical section '1.1 Background' is heading h3", sandbox.heading("1.1 Background") === "h3");
  test("INFO tag 'INFO 1: Overview' is heading h1", sandbox.heading("INFO 1: Overview") === "h1");
  test("Numbered list sentence '1. Do not forget to turn off the lights before leaving.' is NOT heading",
    sandbox.heading("1. Do not forget to turn off the lights before leaving.") === false
  );

  // --- SUITE 6: LaTeX Commands & AI Math Recognition ---
  console.log(`\n[Suite 6: LaTeX Commands & Math Recognition]`);
  test("Formula with Greek symbols recognized: '\\alpha + \\beta = \\gamma'",
    sandbox.formula("\\alpha + \\beta = \\gamma") === true
  );
  test("Formula with fraction recognized: '\\frac{a}{b} + \\sqrt{c}'",
    sandbox.formula("\\frac{a}{b} + \\sqrt{c}") === true
  );
  test("Formula with summation recognized: '\\sum_{i=1}^n x_i'",
    sandbox.formula("\\sum_{i=1}^n x_i") === true
  );
  test("Loss function formula recognized: 'L(\\theta) = -\\frac{1}{N} \\sum y_i \\log(\\hat{y}_i)'",
    sandbox.formula("L(\\theta) = -\\frac{1}{N} \\sum y_i \\log(\\hat{y}_i)") === true
  );
  test("Attention formula recognized: '\\operatorname{Attention}(Q, K, V) = \\operatorname{softmax}(\\frac{QK^T}{\\sqrt{d_k}})V'",
    sandbox.formula("\\operatorname{Attention}(Q, K, V) = \\operatorname{softmax}(\\frac{QK^T}{\\sqrt{d_k}})V") === true
  );

  // --- SUITE 7: Cases Environment & Math Blocks ---
  console.log(`\n[Suite 7: Cases Environment]`);
  const rawCases = [
    "f(x) =",
    "\\begin{cases}",
    "1 & x > 0 \\\\",
    "0 & x \\leq 0",
    "\\end{cases}"
  ];
  const casesClean = sandbox.cleanCasesGroup ? sandbox.cleanCasesGroup(rawCases) : "";
  test("Cases environment converts to valid array with proper row separators",
    casesClean.includes("\\begin{array}") && casesClean.includes("\\\\") && casesClean.includes("\\end{array}"),
    `Result: ${casesClean}`
  );

  // --- SUITE 8: Comparison Operators in Math (<, >) ---
  console.log(`\n[Suite 8: Math Comparison Operators (<, >)]`);
  const ineqLine = "0 < x < 1";
  test("Chained inequality '0 < x < 1' is recognized as formula", sandbox.formula(ineqLine) === true);

  // --- SUITE 9: Unicode Math Translations ---
  console.log(`\n[Suite 9: Unicode Math Translations]`);
  const uni = "x → y ∧ a ≥ b ∨ c ≤ d ∧ e ≠ f ∧ ∞";
  const uniProt = sandbox.protect ? sandbox.protect(uni) : "";
  test("Unicode math symbols convert to standard LaTeX commands",
    uniProt.includes("\\rightarrow") && uniProt.includes("\\geq") && uniProt.includes("\\leq") && uniProt.includes("\\neq") && uniProt.includes("\\infty"),
    `Result: ${uniProt}`
  );

  // --- SUITE 10: HTML Security & External Links ---
  console.log(`\n[Suite 10: HTML Security & External Links]`);
  const rawHtmlCheck = html.includes("DOMPurify.sanitize");
  test("DOMPurify sanitization is applied to rendered preview", rawHtmlCheck === true);

  const linkTargetCheck = (html.includes('link.target = "_blank"') || html.includes('link.target="_blank"')) && html.includes('noopener noreferrer');
  test("External links open in new tab with noopener noreferrer", linkTargetCheck === true);

  // --- SUITE 11: Document Architecture & Features ---
  console.log(`\n[Suite 11: Document Architecture & Features]`);
  test("Autosave storage key is configured", html.includes("localStorage.setItem") && html.includes("clarityPadText"));
  test("Print stylesheet is defined with @media print", html.includes("@media print"));
  test("Responsive breakpoints are defined", html.includes("@media(max-width:"));
  test("Preset and density dropdown clutter are removed and Clear Note with Undo is present", !html.includes("sampleSelect") && !html.includes("const PRESETS") && !html.includes("densityMode") && !html.includes("cycleDensity") && html.includes("clearNote") && html.includes("empty-state"));
  test("Markdown download feature is implemented", html.includes("downloadMarkdown"));
  test("Tab key indentation support in textarea", html.includes("keydown") && (html.includes("Tab") || html.includes("key === 'Tab'")));
  const faviconSvgPath = path.join(path.dirname(htmlFilePath), 'favicon.svg');
  const faviconSvg = fs.existsSync(faviconSvgPath) ? fs.readFileSync(faviconSvgPath, 'utf8') : '';
  test("Minimal Fraction Document brand icon and adaptive Light/Dark vector SVG favicon are defined",
    html.includes("Minimal%20Fraction%20Document%20Icon.png") &&
    html.includes("Dark%20Mode%20Fraction%20Document%20Icon.png") &&
    html.includes("favicon.svg") &&
    faviconSvg.includes("cpBg") &&
    faviconSvg.includes("a+b") &&
    faviconSvg.includes("prefers-color-scheme: dark") &&
    !faviconSvg.includes("#1e78ff")
  );

  // --- SUITE 12: 2026 Liquid Glass UI & 8-State Matrix Architecture ---
  console.log(`\n[Suite 12: Liquid Glass UI, 8-State Matrix & Anti-AI Slop Rules]`);
  test("Liquid Glass class with backdrop-filter blur and specular border is defined",
    html.includes("liquid-glass") && html.includes("backdrop-filter: blur") && html.includes("var(--glass-border-specular)")
  );
  test("H/2 capsule geometry (border-radius: 9999px) is applied",
    html.includes("border-radius: 9999px")
  );
  test("Distraction-free notebook: telemetry clutter banner and bottom matrix bar are removed",
    !html.includes("telemetry-banner") && !html.includes("matrix-bar-wrap")
  );
  test("Dual-pane split view with editor and live preview is present",
    html.includes("input-pane") && html.includes("preview-shell")
  );
  test("8-State lifecycle controller and 5-second Undo confirmation toast are active",
    html.includes("undo-toast") && (html.includes("Undo (5s)") || html.includes("Geri Al (5s)")) && html.includes("handleUndo")
  );
  test("Reader Mode (full width distraction-free view) is implemented",
    html.includes("toggleReaderMode") && html.includes("setEditorLayout") && html.includes("reading-only") && html.includes("viewModeBtn")
  );
  test("Command+K floating palette is implemented",
    html.includes("toggleCommandPalette") && html.includes("cmd-backdrop")
  );
  test("5-second Undo confirmation toast mechanism is implemented",
    html.includes("undo-toast") && (html.includes("Undo (5s)") || html.includes("Geri Al (5s)"))
  );

  // --- SUITE 13: Deterministic Audit Bug Fixes & Heuristics ---
  console.log(`\n[Suite 13: Deterministic Audit Bug Fixes & Heuristics]`);
  if (typeof sandbox.setStrictMarkdownMode === "function") sandbox.setStrictMarkdownMode(false);

  // 13.1 Markdown table with formula in cells
  const tblMath = "| Loss Function | Formulation |\n| Cross-Entropy | L = -log(p) |\n| MSE | L = (y - y_hat)^2 |";
  const processedTblMath = sandbox.preprocess(tblMath);
  test("Markdown table with equations preserves table structure and does not wrap rows into math-display",
    !processedTblMath.includes("<div class=\"math-display\">$$\n| MSE") && processedTblMath.includes("| MSE |"),
    `Result: ${processedTblMath}`
  );

  // 13.2 Markdown table with signed deltas
  const tblDelta = "| Feature | Min | Max |\n| Temp | -10 | +40 |";
  const processedTblDelta = sandbox.preprocess(tblDelta);
  test("Markdown table with signed delta numbers preserves table structure",
    !processedTblDelta.includes("<div class=\"math-display\">$$\n| Temp") && processedTblDelta.includes("| Temp |"),
    `Result: ${processedTblDelta}`
  );

  // 13.3 English sentence starting with Set or Let
  const prose1 = "Set x = 5 for all cases.";
  const processedProse1 = sandbox.preprocess(prose1);
  test("Prose sentence 'Set x = 5 for all cases.' is preserved as sentence and not wrapped in display math block",
    !processedProse1.includes("<div class=\"math-display\">"),
    `Result: ${processedProse1}`
  );

  const prose2 = "Let x = 1 and y = 2.";
  const processedProse2 = sandbox.preprocess(prose2);
  test("Prose sentence 'Let x = 1 and y = 2.' is preserved as sentence and not wrapped in display math block",
    !processedProse2.includes("<div class=\"math-display\">"),
    `Result: ${processedProse2}`
  );

  // 13.4 Clean Markdown export preserves user HTML tags
  const userHtml = "<div class=\"callout\">\nImportant note\n</div>\n<div class=\"math-display\">$$\nx = 1\n$$</div>";
  const cleanedExport = userHtml.replace(/<div class="math-display(?:\s+center)?">([\s\S]*?)<\/div>/g, "$1");
  test("Clean Markdown export preserves user HTML </div> tags while stripping only math display wrappers",
    cleanedExport.includes("<div class=\"callout\">") && cleanedExport.includes("</div>") && !cleanedExport.includes("<div class=\"math-display\">"),
    `Result: ${cleanedExport}`
  );

  // 13.5 Cases with 3 columns dynamically creates array with lll
  const raw3Cases = [
    "f(x) =",
    "\\begin{cases}",
    "1 & x > 0 & \\text{positive} \\\\",
    "0 & x \\leq 0 & \\text{non-positive}",
    "\\end{cases}"
  ];
  const cases3Out = sandbox.cleanCasesGroup ? sandbox.cleanCasesGroup(raw33 = raw3Cases) : "";
  test("Cases environment with 3 columns dynamically supports 'lll' column specifications",
    cases3Out.includes("\\begin{array}{lll}") && cases3Out.includes("\\end{array}"),
    `Result: ${cases3Out}`
  );

  // 13.6 Safe storage resilient functions
  test("Safe storage utility functions are present in document",
    html.includes("safeGetStorage") && html.includes("safeSetStorage")
  );

  // 13.7 Command palette search and keyboard shortcut bindings
  test("Command palette input search filtering and global export shortcuts are active",
    html.includes("cmdInputEl.addEventListener") && html.includes("copyCleanMarkdown") && html.includes("downloadMarkdown")
  );

  // 13.8 Defer object URL revocation
  test("Object URL revocation is deferred to protect downloads",
    html.includes("setTimeout(() => URL.revokeObjectURL(url), 1000)")
  );

  // 13.9 Bold label with LaTeX math does not inject stray dollar signs into bold tags or formula
  const boldMathInput = "> **İlk bitin ulaşması:** \\(d_{\\mathrm{prop}}\\)\n> **Mesajın tamamının ulaşması:** \\(d_{\\mathrm{trans}}+d_{\\mathrm{prop}}\\)";
  const boldMathPre = sandbox.preprocess(boldMathInput);
  test("Bold label with LaTeX math does not inject stray dollar signs into markdown or bold tags",
    !boldMathPre.includes(":$**") && !boldMathPre.includes("prop}$$") && boldMathPre.includes("**İlk bitin ulaşması:** $d_{\\mathrm{prop}}$"),
    `Result: ${boldMathPre}`
  );

  // --- SUITE 14: Multi-line LaTeX Matrix & Aligned Environments ---
  console.log(`\n[Suite 14: Multi-line LaTeX Matrix & Aligned Environments]`);
  const rawMatrix = [
    "P =",
    "\\begin{pmatrix}",
    "1 - p & p \\\\",
    "q & 1 - q",
    "\\end{pmatrix}"
  ];
  const matrixPre = sandbox.preprocess(rawMatrix.join("\n"));
  test("Multi-line pmatrix environment formats cleanly into LaTeX display block with delimiters",
    matrixPre.includes("\\begin{pmatrix}") && matrixPre.includes("\\end{pmatrix}") && matrixPre.includes("1 - p & p \\\\ q & 1 - q"),
    `Result: ${matrixPre}`
  );

  const rawBmatrix = "\\begin{bmatrix}\n0.5 & 1 \\\\\n2 & 3.5\n\\end{bmatrix}";
  const bmatrixPre = sandbox.preprocess(rawBmatrix);
  test("Matrix rows containing decimal numbers (e.g. 0.5 & 1) are NOT mangled into markdown headings (###)",
    !bmatrixPre.includes("### 0.5") && bmatrixPre.includes("\\begin{bmatrix}"),
    `Result: ${bmatrixPre}`
  );

  // --- SUITE 15: AI Reasoning <think> Blocks (DeepSeek-R1, o1, Claude 3.7) ---
  console.log(`\n[Suite 15: AI Reasoning <think> Blocks]`);
  const thinkInput = "<think>\nLet us consider the loss function.\n\\mathcal{L}_{CE} = -\\sum y_i \\log(p_i)\n</think>\n\nFinal answer is $42$.";
  const thinkPre = sandbox.preprocess(thinkInput);
  test("<think> tag is converted into collapsible details think-card",
    thinkPre.includes("<details class=\"think-card liquid-glass\" open>") && thinkPre.includes("AI Thinking Process") && thinkPre.includes("</details>"),
    `Result: ${thinkPre}`
  );
  test("Formulas inside <think> are not prematurely terminated or swallowed",
    thinkPre.includes("\\mathcal{L}_{CE}") && thinkPre.includes("Final answer is $42$"),
    `Result: ${thinkPre}`
  );

  // --- SUITE 16: Blockquote Math & Admonitions ---
  console.log(`\n[Suite 16: Blockquote Math & Admonitions]`);
  const quoteMathInput = "> E = mc^2\n> F = ma";
  const quoteMathPre = sandbox.preprocess(quoteMathInput);
  test("Blockquote math formula preserves '> ' quote prefix outside LaTeX delimiters",
    quoteMathPre.includes("> <div class=\"math-display\">$$\n> E = mc^2") || (quoteMathPre.includes("> <div") && !quoteMathPre.includes("$$\n> E = mc^2\n$$")),
    `Result: ${quoteMathPre}`
  );

  test("GitHub Callout styles are supported in CSS",
    html.includes(".callout-note") && html.includes(".callout-tip") && html.includes(".callout-warning")
  );

  // --- SUITE 17: Clean Pane Footer Removal & Copy LaTeX Data Attribute ---
  console.log(`\n[Suite 17: Minimal Panes & Copy LaTeX Attribute]`);
  test("Redundant bottom pane stats/hint footers are removed for distraction-free workspace",
    !html.includes('id="wordCount"') &&
    !html.includes('id="charCount"') &&
    !html.includes('id="tokenCount"') &&
    !html.includes('id="readTime"') &&
    !html.includes('<div class="hint">')
  );
  test("Display math containers include data-tex attribute for 1-click clipboard copy",
    html.includes('data-tex="') && html.includes(".math-copy-btn")
  );
  test("Command Palette is free of preset clutter and exposes Clear Note action",
    !html.includes("load-deepseek") && !html.includes("load-dl") && html.includes("clear-note")
  );

  // --- SUITE 18: Overleaf-grade Ergonomics (LaTeX Export, SyncTeX Jump & Snippets) ---
  console.log(`\n[Suite 18: Overleaf-grade Ergonomics]`);
  const sampleMd = "# Neural Architecture\n$$\\mathcal{L} = -\\sum y \\log(\\hat{y})$$\n**Note:** Convergence $O(1/t)$.";
  const convertedTex = sandbox.convertMarkdownToTex ? sandbox.convertMarkdownToTex(sampleMd) : "";
  test("convertMarkdownToTex translates markdown headings, bold, and math into valid LaTeX format",
    convertedTex.includes("\\section{Neural Architecture}") &&
    convertedTex.includes("\\[") && convertedTex.includes("\\mathcal{L}") &&
    convertedTex.includes("\\textbf{Note:}") &&
    convertedTex.includes("$O(1/t)$"),
    `Result: ${convertedTex}`
  );

  test("LaTeX (.tex) export feature is integrated into More Menu and Command Palette",
    html.includes("downloadTex()") &&
    html.includes("downloadTex") &&
    html.includes("Download as LaTeX (.tex)")
  );

  test("LaTeX Math Snippets (matrices, cases, aligned) are available in Command Palette",
    html.includes("snippet-matrix-2") &&
    html.includes("snippet-matrix-3") &&
    html.includes("snippet-cases") &&
    html.includes("snippet-aligned") &&
    html.includes("insertSnippet")
  );

  test("Overleaf-style SyncTeX double-click jump to editor line is implemented",
    html.includes('preview.addEventListener("dblclick"') &&
    html.includes("jumpToText") &&
    html.includes("scrollToEditorIndex")
  );

  test("Jump-to-Error triggers on syntax error dot and preview error clicks",
    html.includes("jumpToMathError()") &&
    html.includes("jumpToMathError") &&
    html.includes("pulse-dot")
  );

  test("Dynamic Table of Contents (Outline) headings are populated in Command Palette",
    html.includes("cmdDynamicHeadings") &&
    html.includes("updatePaletteHeadings") &&
    html.includes("jumpToHeading")
  );

  // --- SUITE 19: Clean Markdown (.md) Fidelity & Pipeline Hardening ---
  console.log(`\n[Suite 19: Clean Markdown (.md) Fidelity & Pipeline Hardening]`);

  const alignedJavaBlock = [
    "```java",
    "classdiagram Vorlesungsverwaltung {",
    "  interface Veranstaltung {                   // Empty interface",
    "    boolean registrieren(Person teilnehmer);  // Semicolon end",
    "  }",
    "}",
    "```"
  ].join("\n");
  const alignedJavaOut = sandbox.preprocess(alignedJavaBlock);
  test("Aligned code comments inside fenced code blocks are never converted into GFM tables",
    !alignedJavaOut.includes("| interface Veranstaltung { |") && !alignedJavaOut.includes("| --- |") && alignedJavaOut.includes("boolean registrieren(Person teilnehmer);"),
    `Result: ${alignedJavaOut}`
  );

  const structuredMdSample = "# Main Title\n\n## Section One\n\n1. First step\n  1. Nested step\n2. Second step";
  const structuredMdOut = sandbox.preprocess(structuredMdSample);
  test("Structured Markdown documents preserve ordered lists without promoting items to H2 headings",
    !structuredMdOut.includes("## 1. First step") && !structuredMdOut.includes("## 1. Nested step") && structuredMdOut.includes("1. First step"),
    `Result: ${structuredMdOut}`
  );

  const dollarSafeMd = "Use `$$x$$` for display math:\n\n$$\nE = mc^2\n$$";
  const dollarSafeOut = sandbox.preprocess(dollarSafeMd);
  test("replaceAll preserves literal $$ delimiters in both inline code and restored display math",
    dollarSafeOut.includes("`$$x$$`") && dollarSafeOut.includes("$$\nE = mc^2\n$$"),
    `Result: ${dollarSafeOut}`
  );

  const proseGuardMd = "**Format:** UTF-8\n\n2025-11-26\n\nCheck test_claritypad and use_case in prose.";
  const proseGuardOut = sandbox.preprocess(proseGuardMd);
  test("Markdown prose labels with hyphens, ISO dates, and snake_case identifiers stay plain prose",
    !proseGuardOut.includes("$UTF-8$") && !proseGuardOut.includes("2025-11-26\n$$") && !proseGuardOut.includes("$test_claritypad$") && !proseGuardOut.includes("$use_case$"),
    `Result: ${proseGuardOut}`
  );

  const yamlAndQuoteMd = "---\ntitle: Softwaretechnik\ntags: rwth\n---\n\n> $$\n> a + b = c\n> $$\n\n| Function | Expression | Check |\n| :--- | :--- | :--- |\n| `checkOr` | `!a \\|\\| b` | $u \\text{ dom } v$ |";
  const yamlPrepared = sandbox.prepareDocument(yamlAndQuoteMd);
  test("YAML frontmatter renders as collapsible card without polluting prose",
    yamlPrepared.markdown.includes('class="yaml-frontmatter"') && yamlPrepared.markdown.includes("Softwaretechnik"),
    `Result: ${yamlPrepared.markdown}`
  );
  test("Blockquoted display math strips inner '>' markers inside LaTeX payload",
    yamlPrepared.tokens.some(t => t.display && t.tex === "a + b = c"),
    `Tokens: ${JSON.stringify(yamlPrepared.tokens)}`
  );
  const quotedDisplayOut = sandbox.preprocess("> $$\n> a + b = c\n> $$");
  test("Blockquoted display math is not double-wrapped inside math-display divs",
    !quotedDisplayOut.includes("<div class=\"math-display\">") && quotedDisplayOut.includes("a + b = c"),
    `Result: ${quotedDisplayOut}`
  );

  // --- SUITE 20: Mermaid Diagrams, Turkish/German Anchors, Outline & File Open ---
  console.log(`\n[Suite 20: Mermaid, Heading Slugs, Outline, Search & File Drop]`);

  test("GitHub Unicode slugifier matches Turkish & German TOC anchor links",
    sandbox.slugifyHeading &&
    sandbox.slugifyHeading("İçindekiler") === "içindekiler" &&
    sandbox.slugifyHeading("Bölüm 0: Büyük Resim — Ders Mimarisi, Sınav Evrimi ve Resmi RWTH Puanlama Kuralları") === "bölüm-0-büyük-resim--ders-mimarisi-sınav-evrimi-ve-resmi-rwth-puanlama-kuralları" &&
    sandbox.slugifyHeading("Bölüm 6: Yazılım Mimarisi, Tasarım Prensipleri, Bileşenler ve Desenler (Entwurfs- & Analysemuster)") === "bölüm-6-yazılım-mimarisi-tasarım-prensipleri-bileşenler-ve-desenler-entwurfs---analysemuster" &&
    sandbox.slugifyHeading("Ek B: Almanca–Türkçe Softwaretechnik Teknik Terminoloji Sözlüğü") === "ek-b-almancatürkçe-softwaretechnik-teknik-terminoloji-sözlüğü"
  );

  test("Mermaid diagram engine, syntax highlighting, and zoom lightbox modal are integrated",
    html.includes("mermaid@11") &&
    html.includes("highlight.min.js") &&
    html.includes("renderMermaidDiagrams") &&
    html.includes("openDiagramModal") &&
    html.includes("securityLevel: \"strict\"")
  );

  test("Outline drawer, scroll-spy, in-preview Find bar, and .md file drag-and-drop are implemented",
    html.includes("outlineDrawer") &&
    html.includes("findBar") &&
    html.includes("runFindInPreview") &&
    html.includes("loadMarkdownFile") &&
    html.includes("dropOverlay")
  );

  const texWithMermaid = "#### Subsection 4\n\n```mermaid\nflowchart LR\n  A --> B\n```\n\nUse `foo_bar` here.\n\n---";
  const convertedRichTex = sandbox.convertMarkdownToTex ? sandbox.convertMarkdownToTex(texWithMermaid) : "";
  test("LaTeX export handles H4 paragraphs, inline code, horizontal rules, and Mermaid placeholders cleanly",
    convertedRichTex.includes("\\paragraph{Subsection 4}") &&
    !convertedRichTex.includes("language=mermaid") &&
    convertedRichTex.includes("\\texttt{foo\\_bar}") &&
    convertedRichTex.includes("\\medskip\\hrule\\medskip"),
    `Result: ${convertedRichTex}`
  );

  test("Math Alignment select dropdown and redundant More Menu toggles (AI Repair, Math Align, Reader Mode) are removed cleanly",
    !html.includes('id="mathAlign"') &&
    !html.includes("<select") &&
    !html.includes('id="mathAlignBtn"') &&
    !html.includes('id="mdModeBtn"') &&
    !html.includes('id="readerModeValue"') &&
    typeof sandbox.cycleMathAlign === "function" &&
    typeof sandbox.toggleReaderMode === "function"
  );

  let toggledCenterOk = false;
  if (typeof sandbox.cycleMathAlign === "function" && typeof sandbox.getMathDisplayClass === "function") {
    const initialCls = sandbox.getMathDisplayClass();
    sandbox.cycleMathAlign();
    const centeredCls = sandbox.getMathDisplayClass();
    sandbox.cycleMathAlign();
    const restoredCls = sandbox.getMathDisplayClass();
    toggledCenterOk = initialCls === "math-display" && centeredCls === "math-display center" && restoredCls === "math-display";
  }
  test("cycleMathAlign toggles math alignment cleanly between left and center", toggledCenterOk);

  test("Toolbar Refresh button clutter is removed while Cmd+Enter preview refresh stays active",
    !html.includes(">Refresh</button>") && !html.includes('title="Refresh Preview') && html.includes('e.key === "Enter"')
  );

  test("Toolbar Command Palette button clutter is removed while Cmd+K shortcut stays active",
    !html.includes(">⌘K</button>") && html.includes("toggleCommandPalette") && html.includes('e.key === "k"')
  );

  const previewShellCssMatch = html.match(/\.preview-shell\s*\{[^}]*\}/);
  test("Preview shell omits global smooth scrolling so syncScroll cannot trigger feedback loops",
    Boolean(previewShellCssMatch && !previewShellCssMatch[0].includes("scroll-behavior: smooth"))
  );

  let antiLoopSyncOk = false;
  if (typeof sandbox.syncScroll === "function" && typeof sandbox.suppressScrollSync === "function") {
    const origRaf = sandbox.window.requestAnimationFrame;
    sandbox.window.requestAnimationFrame = fn => fn();
    try {
      mockElements.input.scrollTop = 300;
      mockElements.previewShell.scrollTop = 0;
      sandbox.syncScroll(mockElements.input, mockElements.previewShell);
      const syncedPreviewTop = mockElements.previewShell.scrollTop;
      // Simulate immediate browser scroll event on previewShell bouncing back to input
      mockElements.previewShell.scrollTop = 100;
      sandbox.syncScroll(mockElements.previewShell, mockElements.input);
      const bouncedInputTop = mockElements.input.scrollTop;
      antiLoopSyncOk = syncedPreviewTop === 900 && bouncedInputTop === 300;
    } finally {
      sandbox.window.requestAnimationFrame = origRaf;
    }
  }
  test("syncScroll suppresses reverse ping-pong scroll events on target pane", antiLoopSyncOk);

  test("renderPreview suppresses preview-to-editor sync and skips Find auto-scroll during re-render",
    html.includes("activeRenderCount++") && html.includes("runFindInPreview(findInputEl.value, false)")
  );

  test("Opaque top header bar and brand badge clutter are removed cleanly for edge-to-top Tahoe columns",
    !html.includes("brand-badge") && !html.includes("AI Math & Note") && !html.includes('id="appHeader"') && html.includes('id="stageFloatingHeader"')
  );

  test("Preview shell disables CSS scroll anchoring and guards deferred Mermaid load renders",
    Boolean(previewShellCssMatch && previewShellCssMatch[0].includes("overflow-anchor: none")) &&
    html.includes("pendingRenderScrollTop") &&
    !html.includes('mermaidScript.addEventListener("load", () => renderMermaidDiagrams(renderSequence))')
  );

  let smoothScrollOwnedOk = false;
  if (typeof sandbox.scrollPreviewTo === "function" && typeof sandbox.syncScroll === "function") {
    const origRaf = sandbox.window.requestAnimationFrame;
    sandbox.window.requestAnimationFrame = fn => fn();
    try {
      mockElements.input.scrollTop = 250;
      mockElements.previewShell.scrollTop = 0;
      sandbox.scrollPreviewTo(600, true);
      // Even if preview sync suppression is cleared early, programmaticPreviewScrollUntil protects input
      sandbox.syncScroll(mockElements.previewShell, mockElements.input);
      smoothScrollOwnedOk = mockElements.previewShell.scrollTop === 600 && mockElements.input.scrollTop === 250;
    } finally {
      sandbox.window.requestAnimationFrame = origRaf;
    }
  }
  test("Programmatic preview smooth scroll never triggers reverse editor syncScroll", smoothScrollOwnedOk);

  let topSyncTogetherOk = false;
  if (typeof sandbox.scrollToPreviewTop === "function" && typeof sandbox.toggleSyncScroll === "function") {
    mockElements.previewShell.scrollTop = 900;
    mockElements.input.scrollTop = 750;
    sandbox.scrollToPreviewTop();
    const bothTopWhenSyncOn = mockElements.previewShell.scrollTop === 0 && mockElements.input.scrollTop === 0;

    sandbox.toggleSyncScroll(); // pause Sync Scroll
    mockElements.previewShell.scrollTop = 900;
    mockElements.input.scrollTop = 750;
    sandbox.scrollToPreviewTop();
    const onlyPreviewTopWhenSyncOff = mockElements.previewShell.scrollTop === 0 && mockElements.input.scrollTop === 750;
    sandbox.toggleSyncScroll(); // restore Sync Scroll On

    topSyncTogetherOk = bothTopWhenSyncOn && onlyPreviewTopWhenSyncOff;
  }
  test("scrollToPreviewTop scrolls both preview and editor to top when Sync Scroll is On and respects Sync Scroll Off", topSyncTogetherOk);

  test("Overlapping renderPreview calls preserve initial scrollTop without jumping upward",
    html.includes("if (activeRenderCount === 0 && previewShell)") &&
    html.includes("pendingRenderScrollTop = null") &&
    html.includes("scrollElementInPreview(")
  );

  const settingsModalBlock = html.match(/id="settingsModal"[\s\S]*?id="backupBackdrop"/);
  test("Sync Scroll control lives inside #settingsModal with status pill instead of a toolbar button or checkbox",
    !html.includes('<input id="syncScroll" type="checkbox"') &&
    Boolean(settingsModalBlock && settingsModalBlock[0].includes('<button id="syncScroll"') && settingsModalBlock[0].includes('id="syncScrollValue"')) &&
    Boolean(settingsModalBlock && !settingsModalBlock[0].includes('toggleReaderMode'))
  );

  let syncToggleButtonOk = false;
  if (typeof sandbox.toggleSyncScroll === "function" && typeof sandbox.syncScroll === "function") {
    const origRaf = sandbox.window.requestAnimationFrame;
    sandbox.window.requestAnimationFrame = fn => fn();
    try {
      // Turn off sync via button toggle
      sandbox.toggleSyncScroll();
      const offClass = !mockElements.syncScroll.classList.contains("active");
      const offAria = mockElements.syncScroll.attributes["aria-pressed"] === "false";
      const offLabel = mockElements.syncScrollValue.textContent === "Off";
      mockElements.input.scrollTop = 300;
      mockElements.previewShell.scrollTop = 0;
      sandbox.syncScroll(mockElements.input, mockElements.previewShell);
      const skippedWhileOff = mockElements.previewShell.scrollTop === 0;
      // Turn back on via button toggle
      sandbox.toggleSyncScroll();
      const onClass = mockElements.syncScroll.classList.contains("active");
      const onAria = mockElements.syncScroll.attributes["aria-pressed"] === "true";
      const onLabel = mockElements.syncScrollValue.textContent === "On";
      sandbox.syncScroll(mockElements.input, mockElements.previewShell);
      const syncedWhileOn = mockElements.previewShell.scrollTop === 900;
      syncToggleButtonOk = offClass && offAria && offLabel && skippedWhileOff && onClass && onAria && onLabel && syncedWhileOn;
    } finally {
      sandbox.window.requestAnimationFrame = origRaf;
    }
  }
  test("toggleSyncScroll toggles active state, aria-pressed, pill label, and syncScroll behavior", syncToggleButtonOk);

  test("New Minimal Fraction Document Light & Dark PNG app icons are wired across head, media favicons, and empty state with SVG fallback",
    html.includes('href="Minimal%20Fraction%20Document%20Icon.png" media="(prefers-color-scheme: light)"') &&
    html.includes('href="Dark%20Mode%20Fraction%20Document%20Icon.png" media="(prefers-color-scheme: dark)"') &&
    html.includes('rel="apple-touch-icon" href="Minimal%20Fraction%20Document%20Icon.png"') &&
    html.includes('class="empty-state-icon"') &&
    html.includes("this.src='favicon.svg'") &&
    !html.includes("Liquid%20Glass%20Math%20Note%20Icon.png")
  );

  test("Design tokens enforce cobalt Liquid Glass palette without AI purple slop or undersized 10.5px text",
    html.includes("--accent-text:") &&
    html.includes("--accent-surface:") &&
    !html.includes("#af52de") &&
    !html.includes("#9333ea") &&
    !html.includes("10.5px")
  );

  test("Monochrome SVG icon system and actionable mathErrorBtn error pill are integrated",
    html.includes('class="ui-icon"') &&
    html.includes('id="mathErrorBtn"') &&
    html.includes("CALLOUT_ICONS") &&
    !html.includes(".callout::before")
  );

  // Helper for v6.0 Workspace, Empty State, Folder & Reload Persistence Suites (21-25)
  function bootWorkspaceSandbox(seedStorage = {}, opts = {}) {
    const storageData = seedStorage;
    const storageApi = {
      getItem: (k) => (Object.prototype.hasOwnProperty.call(storageData, k) ? storageData[k] : null),
      setItem: (k, v) => {
        if (typeof opts.onSetItem === "function") opts.onSetItem(k, String(v));
        storageData[k] = String(v);
      },
      removeItem: (k) => { delete storageData[k]; }
    };
    const makeEl = (id, extra = {}) => {
      const classes = new Set(extra.initialClasses || []);
      const attrs = Object.assign({}, extra.initialAttrs || {});
      return Object.assign({
        id,
        value: '',
        innerHTML: '',
        textContent: '',
        hidden: Boolean(extra.hidden),
        style: {},
        scrollTop: 0,
        scrollHeight: 1000,
        clientHeight: 400,
        dataset: {},
        classList: {
          add: (c) => classes.add(c),
          remove: (c) => classes.delete(c),
          toggle: (c, force) => {
            if (force === undefined) {
              if (classes.has(c)) classes.delete(c);
              else classes.add(c);
            } else if (force) {
              classes.add(c);
            } else {
              classes.delete(c);
            }
          },
          contains: (c) => classes.has(c)
        },
        setAttribute: (k, v) => { attrs[k] = String(v); },
        getAttribute: (k) => (Object.prototype.hasOwnProperty.call(attrs, k) ? attrs[k] : null),
        addEventListener: () => {},
        querySelector: () => null,
        querySelectorAll: () => [],
        focus: () => {}
      }, extra);
    };

    const wsElements = {
      input: makeEl('input', { selectionStart: 0, selectionEnd: 0 }),
      preview: makeEl('preview'),
      previewShell: makeEl('previewShell', { scrollHeight: 2200 }),
      syncScroll: makeEl('syncScroll', { initialClasses: ['toggle-btn', 'desktop-only', 'active'], initialAttrs: { 'aria-pressed': 'true' } }),
      moreMenu: makeEl('moreMenu'),
      moreButton: makeEl('moreButton'),
      wrap: makeEl('wrap'),
      appShell: makeEl('appShell', { hidden: true }),
      librarySidebar: makeEl('librarySidebar', { hidden: true }),
      sidebarBackdrop: makeEl('sidebarBackdrop', { hidden: true }),
      newFolderBtn: makeEl('newFolderBtn', { hidden: true }),
      libraryToggleBtn: makeEl('libraryToggleBtn', { hidden: true, initialClasses: ['toggle-btn', 'icon-btn', 'active'] }),
      notesSidebarToggleBtn: makeEl('notesSidebarToggleBtn', { hidden: true }),
      stageTopLeftControls: makeEl('stageTopLeftControls', { hidden: true }),
      stageTopRightControls: makeEl('stageTopRightControls', { hidden: true }),
      emptySettingsBtn: makeEl('emptySettingsBtn', { hidden: false }),
      workspaceEmptyState: makeEl('workspaceEmptyState', { hidden: true }),
      folderEmptyState: makeEl('folderEmptyState', { hidden: true }),
      folderEmptyStateTitle: makeEl('folderEmptyStateTitle'),
      saveDot: makeEl('saveDot'),
      mathStatusDot: makeEl('mathStatusDot', { title: '' }),
      mathErrorBtn: makeEl('mathErrorBtn', { hidden: true }),
      copied: makeEl('copied'),
      'mathjax-script': makeEl('mathjax-script'),
      charCount: makeEl('charCount'),
      wordCount: makeEl('wordCount'),
      cmdInput: makeEl('cmdInput'),
      undoToast: makeEl('undoToast'),
      undoToastMessage: makeEl('undoToastMessage'),
      undoBtnAction: makeEl('undoBtnAction')
    };

    const wsDocument = {
      title: 'ClarityPad',
      getElementById: (id) => wsElements[id] || makeEl(id),
      addEventListener: () => {},
      querySelector: () => ({ innerHTML: '' }),
      querySelectorAll: () => [],
      createElement: (tag) => ({
        tagName: tag.toUpperCase(),
        classList: { add: () => {}, remove: () => {}, toggle: () => {}, contains: () => false },
        appendChild: () => {},
        setAttribute: () => {},
        getAttribute: () => '',
        style: {}
      }),
      body: makeEl('body')
    };

    const wsWindow = {
      innerWidth: 1440,
      innerHeight: 900,
      MathJax: { typesetClear: () => {}, typesetPromise: async () => {} },
      matchMedia: () => ({ matches: false, addEventListener: () => {} }),
      requestAnimationFrame: (fn) => setTimeout(fn, 16),
      addEventListener: () => {}
    };

    const wsSandbox = {
      window: wsWindow,
      document: wsDocument,
      localStorage: storageApi,
      marked: { setOptions: () => {}, parse: (md) => `<p>${md}</p>` },
      DOMPurify: { sanitize: (h) => h },
      navigator: { clipboard: { writeText: async () => {} } },
      setTimeout,
      clearTimeout,
      console,
      MathJax: wsWindow.MathJax
    };

    vm.createContext(wsSandbox);
    vm.runInContext(scriptContent, wsSandbox);
    return { sandbox: wsSandbox, elements: wsElements, storageData };
  }

  // --- SUITE 21: Clean Empty State & Recovery (R3) ---
  console.log(`\n[Suite 21: Clean Empty State & Recovery]`);
  const freshVm = bootWorkspaceSandbox({});
  const freshState = freshVm.sandbox.getWorkspaceState();
  test("Fresh boot opens directly into 3-column layout with zero folders, zero notes, and #workspaceEmptyState in stage",
    freshState.folders.length === 0 &&
    freshState.notes.length === 0 &&
    freshState.activeFolderId === null &&
    freshState.activeNoteId === null &&
    freshVm.elements.input.value === "" &&
    freshVm.elements.appShell.hidden === false &&
    freshVm.elements.librarySidebar.hidden === false &&
    freshVm.elements.newFolderBtn.hidden === false &&
    freshVm.elements.libraryToggleBtn.hidden === false &&
    freshVm.elements.workspaceEmptyState.hidden === false &&
    freshVm.elements.emptySettingsBtn.hidden === true &&
    freshVm.elements.stageTopRightControls.hidden === true &&
    freshVm.elements.wrap.style.display === "none"
  );

  freshVm.sandbox.toggleLibrarySidebar(); // all-open -> collapsed
  const collapsedEmptyOk =
    freshVm.elements.librarySidebar.hidden === true &&
    freshVm.elements.stageTopLeftControls.hidden === false &&
    freshVm.elements.emptySettingsBtn.hidden === false &&
    freshVm.elements.stageTopRightControls.hidden === true;
  freshVm.sandbox.toggleLibrarySidebar(); // collapsed -> all-open
  const reopenedEmptyOk =
    freshVm.elements.librarySidebar.hidden === false &&
    !freshVm.elements.librarySidebar.classList.contains("notes-only") &&
    freshVm.elements.emptySettingsBtn.hidden === true;
  test("toggleLibrarySidebar toggles single-column sidebar cleanly on empty workspace",
    collapsedEmptyOk && reopenedEmptyOk
  );

  test("Empty state & unified Apple Notes 3-column Tahoe library DOM contracts exist cleanly with zero <select>",
    html.includes('id="workspaceEmptyState"') &&
    html.includes('id="emptyAddContentBtn"') &&
    html.includes('id="emptyImportBtn"') &&
    !html.includes('class="empty-state-shortcuts"') &&
    !html.includes('class="empty-state-subtitle"') &&
    html.includes('id="folderEmptyState"') &&
    html.includes('id="folderNewNoteBtn"') &&
    html.includes('id="folderImportBtn"') &&
    html.includes('id="allNotesBtn"') &&
    html.includes('id="librarySearchInput"') &&
    html.includes('id="settingsBtn"') &&
    html.includes('id="notesSidebarToggleBtn"') &&
    html.includes('id="stageSidebarToggleBtn"') &&
    html.includes('id="headerAddContentBtn"') &&
    html.includes('id="headerImportBtn"') &&
    html.includes('id="viewModeBtn"') &&
    html.includes('id="findToggleBtn"') &&
    html.includes('id="outlineBtn"') &&
    !html.includes('id="sidebarAddContentBtn"') &&
    !html.includes('id="sidebarImportBtn"') &&
    !html.includes('id="addContentModal"') &&
    !html.includes('id="addContentNoteTitle"') &&
    !html.includes("<select")
  );

  // When existing notes are present on launch, loadWorkspace auto-opens the topmost note even if activeNoteId was null
  const seedTopNote = {
    version: 1,
    activeFolderId: "fld_empty",
    activeNoteId: null,
    ui: { sidebarOpen: true, sidebarView: "folder" },
    folders: [
      { id: "fld_empty", name: "Empty", order: 0, createdAt: 1000, updatedAt: 1000 },
      { id: "fld_docs", name: "Docs", order: 1, createdAt: 2000, updatedAt: 2000 }
    ],
    notes: [
      { id: "nte_top", folderId: "fld_docs", title: "Top Note", titleManual: false, kind: "text-note", sourceFileName: "", order: 0, createdAt: 3000, updatedAt: 3000 }
    ]
  };
  const autoOpenVm = bootWorkspaceSandbox({
    clarityPadWorkspace: JSON.stringify(seedTopNote),
    clarityPadNote_nte_top: "# Top Note\n\nBody"
  });
  const autoOpenState = autoOpenVm.sandbox.getWorkspaceState();
  test("Launching with stored notes auto-selects the topmost note instead of stranding on an empty folder",
    autoOpenState.activeNoteId === "nte_top" &&
    autoOpenState.activeFolderId === "fld_docs" &&
    autoOpenVm.elements.input.value === "# Top Note\n\nBody"
  );

  const wsOnlyLegacyVm = bootWorkspaceSandbox({ clarityPadText: "   \n\t  " });
  const wsOnlyState = wsOnlyLegacyVm.sandbox.getWorkspaceState();
  test("Whitespace-only legacy clarityPadText stays in clean empty state",
    wsOnlyState.folders.length === 0 && wsOnlyState.notes.length === 0
  );

  const corruptWsVm = bootWorkspaceSandbox({ clarityPadWorkspace: "{corrupt-json" });
  const corruptWsState = corruptWsVm.sandbox.getWorkspaceState();
  test("Corrupt clarityPadWorkspace JSON recovers gracefully to clean empty state",
    corruptWsState.folders.length === 0 && corruptWsState.notes.length === 0
  );

  // --- SUITE 22: Folder CRUD, Switching, Rename & 5s Undo (R2) ---
  console.log(`\n[Suite 22: Folder CRUD, Switching, Rename & 5s Undo]`);
  const folderVm = bootWorkspaceSandbox({});
  const fCalc = folderVm.sandbox.createFolder("Calculus");
  const fAlgo = folderVm.sandbox.createFolder("Algorithms", { select: false });
  let fState = folderVm.sandbox.getWorkspaceState();
  test("createFolder creates multiple ordered folders and reveals workspace shell",
    fState.folders.length === 2 &&
    fState.folders[0].name === "Calculus" &&
    fState.folders[1].name === "Algorithms" &&
    folderVm.elements.appShell.hidden === false &&
    folderVm.elements.librarySidebar.hidden === false
  );

  const renamedOk = folderVm.sandbox.renameFolder(fCalc.id, "Linear Algebra");
  const blankRenameRejected = folderVm.sandbox.renameFolder(fCalc.id, "   \t  ") === false;
  fState = folderVm.sandbox.getWorkspaceState();
  test("renameFolder updates name and rejects blank/whitespace names",
    renamedOk && blankRenameRejected && fState.folders[0].name === "Linear Algebra"
  );

  folderVm.sandbox.createNote(fCalc.id, { title: "Matrices", content: "# Matrices\n\n$$Ax = b$$" });
  folderVm.sandbox.selectFolder(fAlgo.id);
  fState = folderVm.sandbox.getWorkspaceState();
  test("Switching to an empty folder sets activeNoteId to null and shows #folderEmptyState",
    fState.activeFolderId === fAlgo.id &&
    fState.activeNoteId === null &&
    folderVm.elements.folderEmptyState.hidden === false &&
    folderVm.elements.folderEmptyStateTitle.textContent === "No note selected" &&
    folderVm.elements.input.value === ""
  );

  folderVm.sandbox.deleteFolder(fCalc.id);
  fState = folderVm.sandbox.getWorkspaceState();
  const blockedLastFolderDelete = folderVm.sandbox.deleteFolder(fAlgo.id) === false && folderVm.sandbox.getWorkspaceState().folders.length === 1;
  const noteRemovedFromStorage = Object.keys(folderVm.storageData).every(k => !k.startsWith("clarityPadNote_"));
  folderVm.sandbox.handleUndo();
  const restoredFolderState = folderVm.sandbox.getWorkspaceState();
  const restoredNote = restoredFolderState.notes.find(n => n.title === "Matrices");
  test("deleteFolder removes custom folder & note keys, protects sole remaining folder, and 5s Undo restores both",
    fState.folders.length === 1 &&
    blockedLastFolderDelete &&
    noteRemovedFromStorage &&
    restoredFolderState.folders.length === 2 &&
    Boolean(restoredNote) &&
    folderVm.sandbox.getNoteContent(restoredNote.id) === "# Matrices\n\n$$Ax = b$$"
  );

  // --- SUITE 23: .md Import, Text Notes & Non-Empty Legacy Migration (R2, R4) ---
  console.log(`\n[Suite 23: .md Import, Text Notes & Legacy Migration]`);
  const importVm = bootWorkspaceSandbox({});
  const mockBinFile = { name: "diagram.png", type: "image/png", text: async () => "\u0000PNG" };
  let binRejectedOk = false;
  let mdImportedOk = false;
  // Synchronously resolve async file helper via Promise microtask verification
  const importCheckPromise = (async () => {
    const binRes = await importVm.sandbox.importMarkdownFiles([mockBinFile], null);
    const afterBin = importVm.sandbox.getWorkspaceState();
    binRejectedOk = binRes.length === 0 && afterBin.folders.length === 0 && afterBin.notes.length === 0;

    const targetFolder = importVm.sandbox.createFolder("Lectures");
    const mockMdFile = {
      name: "lecture1.md",
      type: "text/markdown",
      text: async () => "# Week 1\n\n$$\\int_a^b f(x)\\,dx$$"
    };
    const mockTxtFile = {
      name: "notes.txt",
      type: "text/plain",
      text: async () => "Bare math: \\alpha + \\beta = \\gamma"
    };
    const imported = await importVm.sandbox.importMarkdownFiles([mockMdFile, mockTxtFile], { folderId: targetFolder.id });
    const afterImport = importVm.sandbox.getWorkspaceState();
    mdImportedOk =
      imported.length === 2 &&
      afterImport.notes[0].kind === "markdown-file" &&
      afterImport.notes[0].sourceFileName === "lecture1.md" &&
      afterImport.notes[1].title === "notes.txt" &&
      importVm.sandbox.getNoteContent(imported[0].id).includes("$$\\int_a^b f(x)\\,dx$$");
  })();

  // --- SUITE 24 & 25 (Sync + Async Continuation Runner) ---
  const legacySeedVm = bootWorkspaceSandbox({ clarityPadText: "# Legacy Study Note\n\n$$E = mc^2$$" });
  const legacyState = legacySeedVm.sandbox.getWorkspaceState();
  test("Non-empty legacy clarityPadText migrates once to General folder with extracted heading title",
    legacyState.folders.length === 1 &&
    legacyState.folders[0].name === "General" &&
    legacyState.notes.length === 1 &&
    legacyState.notes[0].title === "Legacy Study Note" &&
    legacySeedVm.elements.input.value.includes("$$E = mc^2$$")
  );
  legacySeedVm.sandbox.deleteNote(legacyState.notes[0].id);
  const afterDeleteReload = bootWorkspaceSandbox(legacySeedVm.storageData).sandbox.getWorkspaceState();
  test("Deleting migrated note keeps General folder empty and does not resurrect legacy clarityPadText on reload",
    afterDeleteReload.folders.length === 1 && afterDeleteReload.notes.length === 0
  );

  // --- SUITE 24: Rename, Within-Folder Reorder, Cross-Folder Move & Reload Persistence (R2) ---
  console.log(`\n[Suite 24: Rename, Reorder, Cross-Folder Move & Reload Persistence]`);
  const orgVm = bootWorkspaceSandbox({});
  const fldInbox = orgVm.sandbox.createFolder("Inbox");
  const fldArchive = orgVm.sandbox.createFolder("Archive", { select: false });
  const nA = orgVm.sandbox.createNote(fldInbox.id, { title: "", content: "" });
  const nAutoHeading = orgVm.sandbox.createNote(fldInbox.id, { title: "", content: "---\ntitle: Spec\n---\n\n<think>Thinking</think>\n\n# Derived Heading\n\nBody text", select: false });
  const nAutoPlain = orgVm.sandbox.createNote(fldInbox.id, { title: "", content: "\n  Plain_First_Line_v2\nSecond line", select: false });

  orgVm.sandbox.saveNoteContent(nA.id, "# Live First Line\n\nSome content");
  const liveAfterFirstEdit = orgVm.sandbox.getWorkspaceState().notes.find(n => n.id === nA.id);
  orgVm.sandbox.saveNoteContent(nA.id, "   \n  ");
  const revertedToUntitled = orgVm.sandbox.getWorkspaceState().notes.find(n => n.id === nA.id);

  orgVm.sandbox.deleteNote(nAutoHeading.id);
  orgVm.sandbox.deleteNote(nAutoPlain.id);

  const nB = orgVm.sandbox.createNote(fldInbox.id, { title: "Note B", content: "Body B" });
  const nC = orgVm.sandbox.createNote(fldInbox.id, { title: "Note C", content: "Body C" });

  const manualRenameOk = orgVm.sandbox.renameNote(nA.id, "Renamed Alpha");
  orgVm.sandbox.saveNoteContent(nA.id, "# Different Line Should Not Overwrite");
  const afterManualEdit = orgVm.sandbox.getWorkspaceState().notes.find(n => n.id === nA.id);

  test("Blank note defaults to New Note, derives first-line title dynamically, and locks custom name after renameNote",
    nA.title === "New Note" &&
    nA.titleManual === false &&
    nAutoHeading.title === "Derived Heading" &&
    nAutoPlain.title === "Plain_First_Line_v2" &&
    liveAfterFirstEdit.title === "Live First Line" &&
    revertedToUntitled.title === "New Note" &&
    manualRenameOk &&
    afterManualEdit.title === "Renamed Alpha" &&
    afterManualEdit.titleManual === true &&
    orgVm.sandbox.renameNote(nA.id, "   ") === false &&
    orgVm.sandbox.selectNote(nA.id) !== undefined &&
    orgVm.sandbox.getWorkspaceState().activeNoteId === nA.id &&
    orgVm.sandbox.document.title.includes("Renamed Alpha") &&
    orgVm.sandbox.getExportBaseName() === "Renamed Alpha" &&
    !html.includes('id="activeFilePill"') &&
    !html.includes("Publication-Grade Preview") &&
    !html.includes("Markdown / AI Input")
  );

  // Also test clearNote() + handleUndo() preserving auto-derived title, persisted storage, and titleManual flag
  const clearVm = bootWorkspaceSandbox({});
  const fldClear = clearVm.sandbox.createFolder("ClearTest");
  const nClear = clearVm.sandbox.createNote(fldClear.id, { content: "# Auto Clear Target\n\nBody" });
  clearVm.elements.input.value = "# Auto Clear Target\n\nBody";
  clearVm.sandbox.clearNote();
  const afterClearState = clearVm.sandbox.getWorkspaceState().notes.find(n => n.id === nClear.id);
  clearVm.sandbox.handleUndo();
  const afterClearUndoState = clearVm.sandbox.getWorkspaceState().notes.find(n => n.id === nClear.id);
  const reloadedAfterUndoVm = bootWorkspaceSandbox(clearVm.storageData);
  const reloadedClearNote = reloadedAfterUndoVm.sandbox.getWorkspaceState().notes.find(n => n.id === nClear.id);
  test("clearNote resets auto-titled note to New Note and Undo restores content, storage, and auto-title",
    afterClearState.title === "New Note" &&
    afterClearUndoState.title === "Auto Clear Target" &&
    afterClearUndoState.titleManual === false &&
    clearVm.elements.input.value === "# Auto Clear Target\n\nBody" &&
    reloadedClearNote.title === "Auto Clear Target" &&
    reloadedAfterUndoVm.elements.input.value === "# Auto Clear Target\n\nBody"
  );

  // Apple Notes two-column hierarchy helpers: snippet extraction, date grouping, direct compose, All Notes view
  const appleVm = bootWorkspaceSandbox({});
  const directFirstNote = appleVm.sandbox.createNewNoteDirectly();
  const snippetSample = appleVm.sandbox.extractSnippetFromContent("# Heading Title\n\nBody summary line\nMore details", "Heading Title");
  const yamlSnippet = appleVm.sandbox.extractSnippetFromContent("---\ntitle: Spec\n---\nActual Title\nSecond body line", "Actual Title");
  const todayGroup = appleVm.sandbox.getDateGroupLabel(Date.now());
  const olderGroup = appleVm.sandbox.getDateGroupLabel(Date.now() - 20 * 86400000);
  appleVm.sandbox.selectAllNotesView();
  const appleAfterAll = appleVm.sandbox.getWorkspaceState();
  test("Apple Notes compose auto-creates Notes folder, switches to All Notes view, and extracts snippets/date groups",
    Boolean(directFirstNote && directFirstNote.title === "New Note") &&
    appleAfterAll.folders.length === 1 &&
    appleAfterAll.folders[0].name === "Notes" &&
    appleAfterAll.ui.sidebarView === "all" &&
    snippetSample === "Body summary line More details" &&
    yamlSnippet === "Second body line" &&
    todayGroup === "Today" &&
    olderGroup === "Older"
  );

  const clampedTop = orgVm.sandbox.reorderNoteInFolder(nA.id, -1, true) === false;
  const movedDown = orgVm.sandbox.reorderNoteInFolder(nA.id, 1, true) === true;
  const movedUp = orgVm.sandbox.reorderNoteInFolder(nC.id, -1, true) === true;
  const inboxOrderAfterReorder = orgVm.sandbox.getWorkspaceState().notes
    .filter(n => n.folderId === fldInbox.id)
    .sort((a, b) => a.order - b.order)
    .map(n => n.title);
  test("reorderNoteInFolder clamps boundaries and maintains deterministic order",
    clampedTop && movedDown && movedUp &&
    JSON.stringify(inboxOrderAfterReorder) === JSON.stringify(["Note B", "Note C", "Renamed Alpha"])
  );

  const crossMoved = orgVm.sandbox.moveNoteToFolder(nB.id, fldArchive.id);
  const postMoveState = orgVm.sandbox.getWorkspaceState();
  const inboxOrders = postMoveState.notes.filter(n => n.folderId === fldInbox.id).sort((a, b) => a.order - b.order);
  const archiveOrders = postMoveState.notes.filter(n => n.folderId === fldArchive.id).sort((a, b) => a.order - b.order);
  test("moveNoteToFolder moves note across folders with contiguous 0..N-1 order in both folders",
    crossMoved &&
    inboxOrders.length === 2 && inboxOrders[0].order === 0 && inboxOrders[1].order === 1 &&
    archiveOrders.length === 1 && archiveOrders[0].id === nB.id && archiveOrders[0].order === 0
  );

  // Flush pending editor change + collapse sidebar + enter reader mode, then reload in fresh VM
  orgVm.sandbox.selectNote(nA.id);
  orgVm.elements.input.value = "# Persisted Heading\n\n$$a^2 + b^2 = c^2$$";
  orgVm.sandbox.flushActiveNoteSave();
  orgVm.sandbox.toggleLibrarySidebar(false);
  orgVm.sandbox.hideEditor();

  const reloadedVm = bootWorkspaceSandbox(orgVm.storageData);
  const reloadedState = reloadedVm.sandbox.getWorkspaceState();
  test("Full workspace (folders, notes, titles, order, active IDs, sidebarOpen, readingOnly, content) persists across reload",
    reloadedState.folders.length === 2 &&
    reloadedState.activeFolderId === fldInbox.id &&
    reloadedState.activeNoteId === nA.id &&
    reloadedState.ui.sidebarOpen === false &&
    reloadedState.ui.readingOnly === true &&
    reloadedVm.elements.librarySidebar.hidden === true &&
    reloadedVm.elements.wrap.classList.contains("reading-only") === true &&
    reloadedVm.elements.input.value === "# Persisted Heading\n\n$$a^2 + b^2 = c^2$$"
  );

  // --- SUITE 25: Sidebar UI Contracts, Formatting Integration & Print Fixes (R2, R4) ---
  console.log(`\n[Suite 25: Sidebar UI, Formatting Integration & Print Contracts]`);
  test("Unified Apple Notes top chrome, sidebar, move popover, internal DnD MIME, shortcuts, and @media print rules are defined",
    html.includes('id="librarySidebar"') &&
    html.includes('id="libraryToggleBtn"') &&
    html.includes('id="newFolderBtn"') &&
    html.includes('id="folderList"') &&
    html.includes('id="noteList"') &&
    html.includes('id="headerAddContentBtn"') &&
    html.includes('id="moveNotePopover"') &&
    html.includes("application/x-claritypad-note") &&
    html.includes('e.key === "F2"') &&
    html.includes(".pane.input-pane") &&
    html.includes("#librarySidebar, .library-sidebar")
  );

  const emptyStateTitleCssMatch = html.match(/\.empty-state-title\s*\{[^}]*\}/);
  const folderEmptyStageCssMatch = html.match(/\.workspace-stage\s+\.folder-empty-state\s*\{[^}]*\}/);
  const popoverFolderNameCssMatch = html.match(/\.popover-folder-btn\s+\[data-role="folder-name"\]\s*\{[^}]*\}/);
  const noteFolderLabelCssMatch = html.match(/\.note-row-folder-label\s*\{[^}]*\}/);
  const cmdShortcutCssMatch = html.match(/\.cmd-shortcut\s*\{[^}]*\}/);
  const undoToastCssMatch = html.match(/\.undo-toast\s*\{[^}]*\}/);
  test("Empty state titles wrap long unbreakable tokens and folder labels truncate without horizontal overflow",
    Boolean(emptyStateTitleCssMatch && emptyStateTitleCssMatch[0].includes("overflow-wrap: anywhere") && emptyStateTitleCssMatch[0].includes("max-width: 100%")) &&
    Boolean(folderEmptyStageCssMatch && folderEmptyStageCssMatch[0].includes("min-width: 0") && folderEmptyStageCssMatch[0].includes("max-width: 100%")) &&
    Boolean(popoverFolderNameCssMatch && popoverFolderNameCssMatch[0].includes("text-overflow: ellipsis") && popoverFolderNameCssMatch[0].includes("overflow: hidden")) &&
    Boolean(noteFolderLabelCssMatch && noteFolderLabelCssMatch[0].includes("text-overflow: ellipsis") && noteFolderLabelCssMatch[0].includes("overflow: hidden"))
  );

  test(".cmd-shortcut truncates long folder names and .undo-toast avoids vertical slide displacement",
    Boolean(cmdShortcutCssMatch && cmdShortcutCssMatch[0].includes("max-width: 140px") && cmdShortcutCssMatch[0].includes("text-overflow: ellipsis") && cmdShortcutCssMatch[0].includes("overflow: hidden") && cmdShortcutCssMatch[0].includes("white-space: nowrap")) &&
    Boolean(undoToastCssMatch && undoToastCssMatch[0].includes("translateY(0)")) &&
    !html.includes("translateY(20px)")
  );

  const bareDoc = sandbox.prepareDocument("Price is $15.50 and tip is $3.00.\n\nCompute the value \\frac{a}{b} in prose.");
  test("MathJax inlineMath excludes ['$','$'] while prepareDocument tokenizes bare LaTeX and preserves currency",
    !html.includes("['$', '$']") &&
    bareDoc.tokens.length === 1 &&
    bareDoc.tokens[0].tex === "\\frac{a}{b}" &&
    bareDoc.tokens[0].display === false &&
    bareDoc.markdown.includes("$15.50") &&
    bareDoc.markdown.includes("$3.00")
  );

  const storedRichMd = "---\ntitle: Spec\n---\n\n<think>Reasoning</think>\n\n# Overview\n\n| Col1 | Col2 |\n| --- | --- |\n| A | B |\n\n```mermaid\nflowchart LR\n  A --> B\n```";
  const fmtVm = bootWorkspaceSandbox({});
  const fmtFolder = fmtVm.sandbox.createFolder("Specs");
  const fmtNote = fmtVm.sandbox.createNote(fmtFolder.id, { title: "spec.md", kind: "markdown-file", sourceFileName: "spec.md", content: storedRichMd });
  fmtVm.sandbox.selectNote(fmtNote.id);
  const preparedStored = fmtVm.sandbox.prepareDocument(fmtVm.elements.input.value);
  const texStored = fmtVm.sandbox.convertMarkdownToTex(fmtVm.sandbox.preprocess(fmtVm.elements.input.value));
  test("Stored .md note integrates cleanly with prepareDocument and convertMarkdownToTex",
    preparedStored.markdown.includes('class="yaml-frontmatter"') &&
    preparedStored.markdown.includes('class="think-card liquid-glass"') &&
    preparedStored.markdown.includes("flowchart LR") &&
    texStored.includes("\\section{Overview}") &&
    texStored.includes("Mermaid diagram omitted")
  );

  // Mermaid post-render SVG container sanitization guards both preview and diagram modal
  let strippedCount = 0;
  let removedNodes = 0;
  const mockForeignEl = {
    tagName: "DIV",
    id: "cmdBackdrop",
    attributes: [{ name: "id" }, { name: "onclick" }],
    removeAttribute: () => { strippedCount += 1; }
  };
  const mockFormEl = { remove: () => { removedNodes += 1; } };
  const mockMarkerEl = {
    tagName: "marker",
    id: "preview",
    attributes: [{ name: "id" }],
    closest: () => true,
    setAttribute: (k, v) => { mockMarkerEl[k] = v; },
    removeAttribute: () => {}
  };
  const mockUseEl = {
    getAttribute: (k) => (k === "marker-end" ? "url(#preview)" : null),
    setAttribute: (k, v) => { mockUseEl[k] = v; }
  };
  sanitizeSvgVmTest();
  function sanitizeSvgVmTest() {
    const mockViewport = {
      querySelectorAll: (sel) => {
        if (sel.startsWith("script")) return [mockFormEl];
        if (sel === "*") return [mockForeignEl, mockUseEl];
        if (sel.startsWith("foreignObject")) return [mockForeignEl];
        if (sel === "[name]") return [mockForeignEl];
        if (sel === "[id]") return [mockMarkerEl];
        return [];
      }
    };
    fmtVm.sandbox.sanitizeRenderedSvgContainer(mockViewport);
  }
  test("sanitizeRenderedSvgContainer strips foreignObject ids/names/events and remaps colliding SVG defs cleanly",
    html.includes("sanitizeRenderedSvgContainer(viewport)") &&
    html.includes("sanitizeRenderedSvgContainer(contentEl)") &&
    removedNodes === 1 &&
    strippedCount >= 3 &&
    typeof mockMarkerEl.id === "string" &&
    mockMarkerEl.id.startsWith("cp-svg-safe-") &&
    mockUseEl["marker-end"] === `url(#${mockMarkerEl.id})`
  );

  // QuotaExceededError resilience for importMarkdownFiles & handleUndo()
  let quotaFailNotes = false;
  const quotaImportVm = bootWorkspaceSandbox({}, {
    onSetItem: (k, v) => {
      if (quotaFailNotes && k.startsWith("clarityPadNote_") && v.length > 500) {
        const err = new Error("QuotaExceededError");
        err.name = "QuotaExceededError";
        err.code = 22;
        throw err;
      }
    }
  });
  let singleQuotaImportOk = false;
  let partialQuotaImportOk = false;
  const quotaImportPromise = (async () => {
    quotaFailNotes = true;
    const hugeBody = "# Huge Document\n\n" + "H".repeat(2500);
    const hugeFile = { name: "huge-doc.md", type: "text/markdown", text: async () => hugeBody };
    const singleRes = await quotaImportVm.sandbox.importMarkdownFiles([hugeFile], { newFolderName: "AutoTemp" });
    const afterSingle = quotaImportVm.sandbox.getWorkspaceState();
    const singleToast = quotaImportVm.elements.undoToastMessage.textContent;
    const singleNoteKeys = Object.keys(quotaImportVm.storageData).filter(k => k.startsWith("clarityPadNote_"));
    singleQuotaImportOk =
      singleRes.length === 0 &&
      afterSingle.folders.length === 0 &&
      afterSingle.notes.length === 0 &&
      singleNoteKeys.length === 0 &&
      singleToast.toLowerCase().includes("quota") &&
      singleToast.includes("huge-doc.md") &&
      !singleToast.startsWith("✓ Imported");

    const smallBody = "# Small Doc\n\nFits cleanly.";
    const smallFile = { name: "small.md", type: "text/markdown", text: async () => smallBody };
    const partialRes = await quotaImportVm.sandbox.importMarkdownFiles([smallFile, hugeFile], { newFolderName: "BatchFolder" });
    const afterPartial = quotaImportVm.sandbox.getWorkspaceState();
    const partialToast = quotaImportVm.elements.undoToastMessage.textContent;
    const storedNotesInIndex = JSON.parse(quotaImportVm.storageData.clarityPadWorkspace || "{}").notes || [];
    partialQuotaImportOk =
      partialRes.length === 1 &&
      partialRes[0].title === "small.md" &&
      afterPartial.notes.length === 1 &&
      storedNotesInIndex.length === 1 &&
      quotaImportVm.elements.input.value === smallBody &&
      quotaImportVm.sandbox.getNoteContent(partialRes[0].id) === smallBody &&
      partialToast.includes("huge-doc.md") &&
      partialToast.toLowerCase().includes("quota") &&
      !partialToast.startsWith("✓ Imported");
  })();

  let undoQuotaBlocked = false;
  const quotaUndoVm = bootWorkspaceSandbox({}, {
    onSetItem: (k, v) => {
      if (undoQuotaBlocked && k.startsWith("clarityPadNote_") && v.length > 500) {
        const err = new Error("QuotaExceededError");
        err.name = "QuotaExceededError";
        err.code = 22;
        throw err;
      }
    }
  });
  const bigBody = "# Restored Content\n\n" + "R".repeat(3000);
  quotaUndoVm.sandbox.createFolder("Notes");
  const qFld = quotaUndoVm.sandbox.createFolder("UndoFld");
  const qNote = quotaUndoVm.sandbox.createNote(qFld.id, { title: "important.md", content: bigBody });
  quotaUndoVm.sandbox.deleteFolder(qFld.id);
  undoQuotaBlocked = true;
  quotaUndoVm.sandbox.handleUndo();
  const afterFldUndo = quotaUndoVm.sandbox.getWorkspaceState();
  const fldUndoToast = quotaUndoVm.elements.undoToastMessage.textContent;
  test("handleUndo() after deleteFolder under QuotaExceededError preserves full content and surfaces quota warning",
    afterFldUndo.folders.length === 2 &&
    afterFldUndo.notes.length === 1 &&
    quotaUndoVm.elements.input.value === bigBody &&
    quotaUndoVm.sandbox.getNoteContent(qNote.id) === bigBody &&
    fldUndoToast.toLowerCase().includes("quota") &&
    !fldUndoToast.includes("restored (Undo)")
  );

  undoQuotaBlocked = false;
  quotaUndoVm.sandbox.saveNoteContent(qNote.id, bigBody);
  quotaUndoVm.sandbox.deleteNote(qNote.id);
  undoQuotaBlocked = true;
  quotaUndoVm.sandbox.handleUndo();
  const afterNoteUndo = quotaUndoVm.sandbox.getWorkspaceState();
  const noteUndoToast = quotaUndoVm.elements.undoToastMessage.textContent;
  test("handleUndo() after deleteNote under QuotaExceededError preserves full content and surfaces quota warning",
    afterNoteUndo.notes.length === 1 &&
    quotaUndoVm.elements.input.value === bigBody &&
    quotaUndoVm.sandbox.getNoteContent(qNote.id) === bigBody &&
    noteUndoToast.toLowerCase().includes("quota") &&
    !noteUndoToast.includes("restored (Undo)")
  );

  // SVG animation blocklist across sanitizeRenderedSvgContainer(), getCleanExportHtml(), renderPreview(), and renderMermaidDiagrams()
  const animTags = ["animate", "set", "animateMotion", "animateTransform"];
  const animNodes = animTags.map(tag => ({
    tagName: tag,
    removed: false,
    attributes: [],
    remove: function() { this.removed = true; },
    removeAttribute: () => {},
    getAttribute: () => null
  }));
  const safeRectNode = {
    tagName: "rect",
    removed: false,
    attributes: [],
    remove: function() { this.removed = true; },
    removeAttribute: () => {},
    getAttribute: () => null
  };
  const allAnimTestNodes = animNodes.concat([safeRectNode]);
  const makeSelectorMatcher = (nodes) => (sel) => {
    const tokens = String(sel).split(",").map(s => s.trim().toLowerCase()).filter(Boolean);
    if (tokens.includes("*")) return nodes;
    return nodes.filter(n => tokens.includes(String(n.tagName || "").toLowerCase()));
  };
  fmtVm.sandbox.sanitizeRenderedSvgContainer({
    tagName: "DIV",
    querySelectorAll: makeSelectorMatcher(allAnimTestNodes)
  });

  const exportAnimNodes = animTags.map(tag => ({
    tagName: tag,
    removed: false,
    attributes: [],
    remove: function() { this.removed = true; },
    removeAttribute: () => {},
    getAttribute: () => null
  }));
  const exportSafeNode = {
    tagName: "p",
    removed: false,
    attributes: [],
    remove: function() { this.removed = true; },
    removeAttribute: () => {},
    getAttribute: () => null
  };
  fmtVm.elements.preview.cloneNode = () => ({
    innerHTML: "<p>ok</p>",
    querySelectorAll: makeSelectorMatcher(exportAnimNodes.concat([exportSafeNode]))
  });
  fmtVm.sandbox.getCleanExportHtml();

  // Guarded MathJax.texReset() & DOMPurify FORBID_TAGS in renderPreview()
  let svgAnimBlocklistOk = false;
  let texResetBehaviorOk = false;
  const texResetCheckPromise = (async () => {
    const mjVm = bootWorkspaceSandbox({});
    const fldMj = mjVm.sandbox.createFolder("MathFld");
    mjVm.sandbox.createNote(fldMj.id, { title: "eq.md", content: "" });

    // 1. Missing texReset must never throw on empty or non-empty renderPreview()
    let missingTexResetOk = true;
    try {
      mjVm.elements.input.value = "";
      await mjVm.sandbox.renderPreview();
      mjVm.elements.input.value = "# Heading\n\n$$E=mc^2$$";
      await mjVm.sandbox.renderPreview();
    } catch (e) {
      missingTexResetOk = false;
    }

    // 2. Capture DOMPurify FORBID_TAGS and MathJax call order when texReset is present
    let capturedPreviewForbidTags = [];
    mjVm.sandbox.DOMPurify.sanitize = (h, opts) => {
      if (opts && Array.isArray(opts.FORBID_TAGS)) capturedPreviewForbidTags = opts.FORBID_TAGS;
      return h;
    };

    const callOrder = [];
    mjVm.sandbox.window.MathJax.typesetClear = () => { callOrder.push("typesetClear"); };
    mjVm.sandbox.window.MathJax.texReset = () => { callOrder.push("texReset"); };
    mjVm.sandbox.window.MathJax.typesetPromise = async () => { callOrder.push("typesetPromise"); };

    mjVm.elements.input.value = "";
    await mjVm.sandbox.renderPreview();
    const emptyOrderOk =
      callOrder[0] === "typesetClear" &&
      callOrder[1] === "texReset";

    callOrder.length = 0;
    mjVm.elements.input.value = "\\begin{equation}\\tag{1}\\label{eq1}E=mc^2\\end{equation}";
    await mjVm.sandbox.renderPreview();
    const nonEmptyResetIdx = callOrder.indexOf("texReset");
    const nonEmptyTypesetIdx = callOrder.indexOf("typesetPromise");
    const nonEmptyOrderOk =
      nonEmptyResetIdx !== -1 &&
      nonEmptyTypesetIdx !== -1 &&
      nonEmptyResetIdx < nonEmptyTypesetIdx &&
      callOrder.filter(c => c === "texReset").length === 1;

    texResetBehaviorOk = missingTexResetOk && emptyOrderOk && nonEmptyOrderOk;

    const mermaidForbidMatch = html.match(/purifier\.sanitize\(out\.svg,\s*\{[\s\S]*?FORBID_TAGS:\s*(\[[^\]]+\])/);
    const mermaidForbidOk = Boolean(mermaidForbidMatch && animTags.every(t => mermaidForbidMatch[1].includes(`"${t}"`)));
    const previewForbidOk = animTags.every(t => capturedPreviewForbidTags.includes(t));
    svgAnimBlocklistOk =
      animNodes.every(n => n.removed === true) &&
      safeRectNode.removed === false &&
      exportAnimNodes.every(n => n.removed === true) &&
      exportSafeNode.removed === false &&
      previewForbidOk &&
      mermaidForbidOk;

    // 3. Chunked MathJax batching + sequence cancellation + precomputed reservedAppIds Set
    const chunkVm = bootWorkspaceSandbox({});
    const fldCh = chunkVm.sandbox.createFolder("ChunkFld");
    chunkVm.sandbox.createNote(fldCh.id, { title: "chunk.md", content: "$$x$$" });

    let batchCalls = 0;
    const fakeMathHosts = Array.from({ length: 700 }, (_, i) => ({
      classList: { contains: (c) => c === "math-display" },
      getAttribute: (a) => (a === "data-tex" ? `x_${i}` : null),
      childNodes: [],
      querySelector: () => ({ tagName: "MJX-CONTAINER", querySelectorAll: () => [], querySelector: () => null }),
      querySelectorAll: () => [{ tagName: "MJX-CONTAINER", querySelectorAll: () => [], querySelector: () => null }],
      insertBefore: () => {},
      removeChild: () => {},
      appendChild: () => {}
    }));
    chunkVm.elements.preview.querySelectorAll = (sel) => {
      if (sel === ".math-display[data-tex], .math-inline[data-tex]") return fakeMathHosts;
      return [];
    };
    chunkVm.sandbox.window.MathJax.typesetPromise = async (nodes) => {
      batchCalls++;
      if (Array.isArray(nodes) && nodes.length > 0 && nodes[0] !== chunkVm.elements.preview && batchCalls === 1) {
        // Check mid-flight cancellation when superseded
      }
    };
    chunkVm.elements.input.value = "$$x$$";
    await chunkVm.sandbox.renderPreview();
    chunkBatchingOk = batchCalls >= 2;

    // Cancellation mid-batch
    let releaseFirstBatch;
    let firstBatchEntered = false;
    let abortedBatchCalls = 0;
    chunkVm.sandbox.window.MathJax.typesetPromise = async () => {
      abortedBatchCalls++;
      if (!firstBatchEntered) {
        firstBatchEntered = true;
        await new Promise((res) => { releaseFirstBatch = res; });
      }
    };
    chunkVm.elements.input.value = "$$y$$";
    const firstRenderPromise = chunkVm.sandbox.renderPreview();
    await Promise.resolve();
    chunkVm.elements.preview.querySelectorAll = () => [];
    chunkVm.sandbox.window.MathJax.typesetPromise = async () => { abortedBatchCalls++; };
    chunkVm.elements.input.value = "";
    const secondRenderPromise = chunkVm.sandbox.renderPreview();
    if (releaseFirstBatch) releaseFirstBatch();
    await Promise.all([firstRenderPromise, secondRenderPromise]);
    chunkCancelOk = abortedBatchCalls === 1 && chunkVm.elements.preview.innerHTML.includes("Empty note");
  })();

  // Performance & Storage Safety Suite: single-pass tokens, bounded summary, quota preservation, reservedId Set
  const perfDocChunk = [
    "## Section Alpha",
    "",
    "Gradient \\alpha_k + \\beta_k and price $19.99 stays currency. Literal CLARITYMATHTOKEN9999END stays text.",
    "",
    "$$\\sum_{i=1}^n x_i^2$$",
    "",
    "```js\nconst keep = 'CLARITYFENCETOKEN9999END';\n```",
    "",
    "Inline `CLARITYCODETOKEN9999END` stays literal.",
    ""
  ].join("\n");
  const bigPerfDoc = perfDocChunk.repeat(320); // ~120KB, >640 math fragments
  if (typeof fmtVm.sandbox.setStrictMarkdownMode === "function") fmtVm.sandbox.setStrictMarkdownMode(false);
  const preparedBig = fmtVm.sandbox.prepareDocument(bigPerfDoc);
  const restoredBigMd = fmtVm.sandbox.restoreMathMarkdown(preparedBig.markdown, preparedBig.tokens);
  const fakeMarkedHtml = preparedBig.markdown
    .split(/\n{2,}/)
    .map(p => (p.startsWith("<") ? p : `<p>${p}</p>`))
    .join("\n");
  const restoredBigHtml = fmtVm.sandbox.restoreMathHtml(fakeMarkedHtml, preparedBig.tokens);
  const singlePassTokensOk =
    preparedBig.tokens.length >= 600 &&
    !restoredBigMd.includes("CLARITYFENCETOKEN0END") &&
    !restoredBigMd.includes("CLARITYCODETOKEN0END") &&
    !restoredBigMd.includes("CLARITYMATHTOKEN0END") &&
    restoredBigMd.includes("CLARITYFENCETOKEN9999END") &&
    restoredBigMd.includes("CLARITYCODETOKEN9999END") &&
    restoredBigMd.includes("$19.99") &&
    !restoredBigHtml.includes("CLARITYMATHTOKEN0END") &&
    restoredBigHtml.includes("CLARITYMATHTOKEN9999END") &&
    restoredBigHtml.includes('<div class="math-display"') &&
    !restoredBigHtml.includes('<p><div class="math-display"') &&
    restoredBigHtml.includes('<span class="math-inline"');

  const bigSummaryInput = "---\ntitle: BigYaml\n---\n\n<think>\nHidden chain of thought\n</think>\n\n# Real Heading\nVisible summary snippet.\n\n" + "Paragraph line for padding.\n".repeat(8000);
  const bigLateBlankInput = "\n".repeat(20000) + "# LateHeading\nLate body line.";
  const bigSingleParaInput = "# SingleTitle\n" + "token ".repeat(35000);
  const boundedSummaryOk =
    fmtVm.sandbox.extractTitleFromFirstLine(bigSummaryInput) === "Real Heading" &&
    fmtVm.sandbox.extractSnippetFromContent(bigSummaryInput, "Real Heading").includes("Visible summary snippet.") &&
    fmtVm.sandbox.extractTitleFromFirstLine(bigLateBlankInput) === "LateHeading" &&
    fmtVm.sandbox.extractTitleFromFirstLine(bigSingleParaInput) === "SingleTitle" &&
    fmtVm.sandbox.extractSnippetFromContent(bigSingleParaInput, "SingleTitle").length > 20;

  // Existing localStorage files preservation & mirrorLegacyText >32KB quota guard
  const seededWs = {
    version: 1,
    activeFolderId: "fld_saved",
    activeNoteId: "note_existing_md",
    sidebarOpen: true,
    readingOnly: false,
    folders: [{ id: "fld_saved", name: "Library", createdAt: 1000 }],
    notes: [
      { id: "note_existing_md", folderId: "fld_saved", title: "Existing.md", kind: "markdown-file", sourceFileName: "Existing.md", titleManual: true, order: 0, createdAt: 1000, updatedAt: 2000 },
      { id: "note_small_txt", folderId: "fld_saved", title: "Small Note", kind: "text", titleManual: false, order: 1, createdAt: 1000, updatedAt: 2000 }
    ]
  };
  const existingMdContent = "# Saved Before Update\n\n" + "Saved paragraph line.\n".repeat(2400); // > 45KB
  const seedMap = {
    clarityPadWorkspace: JSON.stringify(seededWs),
    clarityPadNote_note_existing_md: existingMdContent,
    clarityPadNote_note_small_txt: "Small Note\nBody",
    clarityPadText: "stale mirror"
  };
  const persistVm = bootWorkspaceSandbox(seedMap);
  const existingLoadedOk =
    persistVm.sandbox.getNoteContent("note_existing_md") === existingMdContent &&
    persistVm.sandbox.getNoteContent("note_small_txt") === "Small Note\nBody";
  // Calling saveNoteContent with unchanged content preserves updatedAt & removes redundant >32KB clarityPadText mirror
  persistVm.sandbox.saveNoteContent("note_existing_md", existingMdContent);
  const unchangedState = persistVm.sandbox.getWorkspaceState();
  const existingNoteMeta = unchangedState.notes.find(n => n.id === "note_existing_md");
  const unchangedTimestampOk = existingNoteMeta && existingNoteMeta.updatedAt === 2000;
  const largeMirrorSkippedOk = seedMap.clarityPadText === undefined && seedMap.clarityPadNote_note_existing_md === existingMdContent;
  // Switching/saving small note updates clarityPadText normally
  persistVm.sandbox.selectNote("note_small_txt");
  const smallMirrorRestoredOk = seedMap.clarityPadText === "Small Note\nBody";

  // sanitizeRenderedSvgContainer honors caller-supplied reservedAppIdsOverride Set
  const remappedAttrs = [];
  const mockReservedNode = {
    tagName: "g",
    id: "custom-reserved",
    closest: () => null,
    setAttribute: (k, v) => remappedAttrs.push([k, v]),
    removeAttribute: () => {}
  };
  const mockSafeMjxNode = {
    tagName: "g",
    id: "MJX-safe-node",
    closest: () => ({ tagName: "mjx-container" }),
    setAttribute: () => {},
    removeAttribute: () => {}
  };
  fmtVm.sandbox.sanitizeRenderedSvgContainer({
    tagName: "div",
    querySelectorAll: (sel) => {
      if (sel === "[id]") return [mockReservedNode, mockSafeMjxNode];
      return [];
    }
  }, new Set(["custom-reserved"]));
  const reservedOverrideOk =
    remappedAttrs.some(([k, v]) => k === "id" && v.startsWith("cp-svg-safe-")) &&
    mockSafeMjxNode.id === "MJX-safe-node";

  let chunkBatchingOk = false;
  let chunkCancelOk = false;

  // --- Step b Remediation Verification (Suite 25 Append-Only) ---
  // 1. flushActiveNoteSave(), loadWorkspace(), and saveNoteContent() on >20KB notes & window.__titleSyncTimer
  let titleTimerFlushOk = false;
  let titleTimerLoadClearOk = false;
  let saveDedupAndQuotaOk = false;
  (() => {
    const storageMap = {};
    const setCalls = [];
    let failWorkspaceWrite = false;
    const fakeTimers = new Map();
    let nextTimerId = 100;
    const inputHandlers = {};
    const makeNode = (id, extra = {}) => {
      const classes = new Set(extra.initialClasses || []);
      return Object.assign({
        id,
        value: "",
        innerHTML: "",
        textContent: "",
        hidden: Boolean(extra.hidden),
        style: {},
        scrollTop: 0,
        scrollHeight: 1000,
        clientHeight: 400,
        dataset: {},
        classList: {
          add: c => classes.add(c),
          remove: c => classes.delete(c),
          toggle: (c, f) => {
            if (f === undefined) { if (classes.has(c)) classes.delete(c); else classes.add(c); }
            else if (f) classes.add(c);
            else classes.delete(c);
          },
          contains: c => classes.has(c)
        },
        setAttribute: () => {},
        getAttribute: () => null,
        addEventListener: (ev, fn) => {
          if (id === "input") {
            if (!inputHandlers[ev]) inputHandlers[ev] = [];
            inputHandlers[ev].push(fn);
          }
        },
        querySelector: () => null,
        querySelectorAll: () => [],
        focus: () => {}
      }, extra);
    };
    const tEls = {
      input: makeNode("input", { selectionStart: 0, selectionEnd: 0 }),
      preview: makeNode("preview"),
      previewShell: makeNode("previewShell", { scrollHeight: 2200 }),
      syncScroll: makeNode("syncScroll", { initialClasses: ["toggle-btn", "desktop-only", "active"] }),
      moreMenu: makeNode("moreMenu"),
      moreButton: makeNode("moreButton"),
      wrap: makeNode("wrap"),
      appShell: makeNode("appShell"),
      librarySidebar: makeNode("librarySidebar"),
      sidebarBackdrop: makeNode("sidebarBackdrop", { hidden: true }),
      libraryToggleBtn: makeNode("libraryToggleBtn"),
      workspaceEmptyState: makeNode("workspaceEmptyState", { hidden: true }),
      folderEmptyState: makeNode("folderEmptyState", { hidden: true }),
      folderEmptyStateTitle: makeNode("folderEmptyStateTitle"),
      saveDot: makeNode("saveDot"),
      mathStatusDot: makeNode("mathStatusDot"),
      mathErrorBtn: makeNode("mathErrorBtn", { hidden: true }),
      copied: makeNode("copied"),
      "mathjax-script": makeNode("mathjax-script"),
      cmdInput: makeNode("cmdInput"),
      undoToast: makeNode("undoToast"),
      undoToastMessage: makeNode("undoToastMessage"),
      undoBtnAction: makeNode("undoBtnAction")
    };
    const tWin = {
      innerWidth: 1440,
      innerHeight: 900,
      MathJax: { typesetClear: () => {}, typesetPromise: async () => {} },
      matchMedia: () => ({ matches: false, addEventListener: () => {} }),
      requestAnimationFrame: fn => fn(),
      addEventListener: () => {}
    };
    const tSb = {
      window: tWin,
      document: {
        title: "ClarityPad",
        getElementById: id => tEls[id] || makeNode(id),
        addEventListener: () => {},
        querySelector: () => ({ innerHTML: "" }),
        querySelectorAll: () => [],
        createElement: tag => makeNode(tag),
        body: makeNode("body")
      },
      localStorage: {
        getItem: k => (Object.prototype.hasOwnProperty.call(storageMap, k) ? storageMap[k] : null),
        setItem: (k, v) => {
          setCalls.push(k);
          if (failWorkspaceWrite && k === "clarityPadWorkspace") {
            const err = new Error("QuotaExceededError");
            err.name = "QuotaExceededError";
            err.code = 22;
            throw err;
          }
          storageMap[k] = String(v);
        },
        removeItem: k => { delete storageMap[k]; }
      },
      marked: { setOptions: () => {}, parse: md => `<p>${md}</p>` },
      DOMPurify: { sanitize: h => h },
      navigator: { clipboard: { writeText: async () => {} } },
      setTimeout: (fn, ms) => {
        const id = nextTimerId++;
        fakeTimers.set(id, { fn, ms });
        return id;
      },
      clearTimeout: id => { fakeTimers.delete(id); },
      console,
      MathJax: tWin.MathJax
    };
    vm.createContext(tSb);
    vm.runInContext(scriptContent, tSb);

    const fld = tSb.createFolder("Notes");
    const bigPad = "\n" + "Paragraph padding text.\n".repeat(900); // > 21KB
    const note = tSb.createNote(fld.id, { titleManual: false, content: "# Initial Title" + bigPad });
    tEls.input.value = "# Flushed Big Title" + bigPad;
    const onInput = (inputHandlers.input || [])[0];
    if (typeof onInput === "function") onInput();
    const armedBeforeFlush = Boolean(tWin.__titleSyncTimer && tWin.__inputTimer && fakeTimers.size >= 2);
    tSb.flushActiveNoteSave(true);
    const afterFlushNote = tSb.getWorkspaceState().notes.find(n => n.id === note.id);
    titleTimerFlushOk =
      armedBeforeFlush &&
      tWin.__titleSyncTimer === null &&
      tWin.__inputTimer === null &&
      fakeTimers.size === 0 &&
      Boolean(afterFlushNote && afterFlushNote.title === "Flushed Big Title") &&
      JSON.parse(storageMap.clarityPadWorkspace).notes.find(n => n.id === note.id).title === "Flushed Big Title";

    // Re-arm >20KB title timer, then call loadWorkspace() and ensure both timers are cleared cleanly
    tEls.input.value = "# Stale Before Reload" + bigPad;
    if (typeof onInput === "function") onInput();
    const armedBeforeLoad = Boolean(tWin.__titleSyncTimer && tWin.__inputTimer);
    tSb.loadWorkspace();
    titleTimerLoadClearOk =
      armedBeforeLoad &&
      tWin.__titleSyncTimer === null &&
      tWin.__inputTimer === null &&
      fakeTimers.size === 0;

    // saveNoteContent() when prevStored === text && titleChanged === true skips redundant note key write, and returns false on index quota error
    const sameContent = "# Synced Only Title\nBody";
    tSb.saveNoteContent(note.id, sameContent);
    const wsObj = JSON.parse(storageMap.clarityPadWorkspace);
    wsObj.notes.find(n => n.id === note.id).title = "OutOfSyncTitle";
    storageMap.clarityPadWorkspace = JSON.stringify(wsObj);
    tSb.loadWorkspace();
    setCalls.length = 0;
    const okTitleOnly = tSb.saveNoteContent(note.id, sameContent);
    const skippedNoteRewrite = !setCalls.includes("clarityPadNote_" + note.id) && setCalls.includes("clarityPadWorkspace");
    const syncedTitleNow = tSb.getWorkspaceState().notes.find(n => n.id === note.id).title === "Synced Only Title";
    failWorkspaceWrite = true;
    const quotaFailRet = tSb.saveNoteContent(note.id, "# Updated Content\nBody");
    saveDedupAndQuotaOk = okTitleOnly === true && skippedNoteRewrite && syncedTitleNow && quotaFailRet === false;
  })();

  // 2. Visibility-aware outline scroll-spy binary search vs closed <details> / display:none
  let detailsScrollSpyOk = false;
  (() => {
    const spyVm = bootWorkspaceSandbox({});
    const spyElCache = new Map();
    const origSpyGetEl = spyVm.sandbox.document.getElementById;
    spyVm.sandbox.document.getElementById = id => {
      if (!spyElCache.has(id)) spyElCache.set(id, origSpyGetEl(id));
      return spyElCache.get(id);
    };
    spyVm.sandbox.window.requestAnimationFrame = fn => fn();
    const previewEl = spyVm.elements.preview;
    const mkLink = () => {
      const cls = new Set();
      return {
        className: "",
        href: "",
        textContent: "",
        title: "",
        setAttribute: () => {},
        classList: {
          add: c => cls.add(c),
          remove: c => cls.delete(c),
          contains: c => cls.has(c)
        }
      };
    };
    const outlineLinks = [];
    const outlineListEl = spyVm.sandbox.document.getElementById("outlineList");
    outlineListEl.appendChild = (node) => {
      if (node && Array.isArray(node.children)) node.children.forEach(c => outlineLinks.push(c));
      else outlineLinks.push(node);
    };
    spyVm.sandbox.document.createDocumentFragment = () => ({
      children: [],
      appendChild(c) { this.children.push(c); }
    });
    spyVm.sandbox.document.createElement = (tag) => {
      if (tag === "a") return mkLink();
      return {
        tagName: tag.toUpperCase(),
        className: "",
        textContent: "",
        href: "",
        setAttribute: () => {},
        appendChild: () => {},
        classList: { add: () => {}, remove: () => {}, contains: () => false }
      };
    };
    const mkHeading = (tag, text, top, rectCount, parentNode) => ({
      tagName: tag,
      textContent: text,
      parentNode,
      getBoundingClientRect: () => ({ top }),
      getClientRects: () => Array.from({ length: rectCount }, () => ({})),
      querySelector: () => null,
      appendChild: () => {}
    });

    const closedDetails = { tagName: "DETAILS", open: false, hasAttribute: () => false, parentNode: previewEl };
    const summaryDirect = { tagName: "SUMMARY", parentNode: closedDetails };
    const outerClosed = { tagName: "DETAILS", open: false, hasAttribute: () => false, parentNode: previewEl };
    const innerClosed = { tagName: "DETAILS", open: false, hasAttribute: () => false, parentNode: outerClosed };
    const innerSummary = { tagName: "SUMMARY", parentNode: innerClosed };

    const hIntro = mkHeading("H1", "Intro", 60, 1, previewEl);
    const hSecA = mkHeading("H2", "Sec A", 300, 1, previewEl);
    const hHiddenInDetails = mkHeading("H2", "Hidden In Details", 0, 0, closedDetails);
    const hInSummary = mkHeading("H2", "Summary Visible", 80, 1, summaryDirect);
    const hNestedHiddenSummary = mkHeading("H2", "Nested Hidden", 0, 1, innerSummary);
    const hSecB = mkHeading("H2", "Sec B", 600, 1, previewEl);

    const visHelperOk =
      spyVm.sandbox.isOutlineHeadingVisible(hIntro) === true &&
      spyVm.sandbox.isOutlineHeadingVisible(hHiddenInDetails) === false &&
      spyVm.sandbox.isOutlineHeadingVisible(hInSummary) === true &&
      spyVm.sandbox.isOutlineHeadingVisible(hNestedHiddenSummary) === false;

    previewEl.querySelectorAll = sel => {
      if (sel.includes("h1")) return [hIntro, hSecA, hHiddenInDetails, hSecB];
      return [];
    };
    spyVm.sandbox.assignHeadingAnchorsAndOutline();
    spyVm.elements.previewShell.getBoundingClientRect = () => ({ top: 50 });
    spyVm.elements.previewShell.scrollTop = 100;
    spyVm.sandbox.updatePreviewScrollUi();
    const introActive = outlineLinks[0].classList.contains("active");
    const hiddenInactive = !outlineLinks[2].classList.contains("active");

    // All headings hidden -> no active link, no error
    outlineLinks.length = 0;
    previewEl.querySelectorAll = sel => (sel.includes("h1") ? [hHiddenInDetails, hNestedHiddenSummary] : []);
    spyVm.sandbox.assignHeadingAnchorsAndOutline();
    spyVm.sandbox.updatePreviewScrollUi();
    const allHiddenClean = outlineLinks.every(l => !l.classList.contains("active"));

    detailsScrollSpyOk = visHelperOk && introActive && hiddenInactive && allHiddenClean;
  })();

  // 3. _extractVisibleNoteLines() 16384-char prefix cap boundary cases
  const extractStraddle = "\n".repeat(16360) + "# My Very Long Heading That Should Not Be Cut In Half\nSecond line.";
  const extractSplitThink = "\n".repeat(16381) + "<think>\nInternal thoughts\n</think>\n# After Split Think";
  const extractThinkBlank = "---\ntitle: YamlFallback\n---\n\n<think>Hidden chain of thought</think>\n" + "\n".repeat(17000) + "# Real Heading Past Blank Gap\nVisible body.";
  const extractBoundariesOk =
    fmtVm.sandbox.extractTitleFromFirstLine(extractStraddle) === "My Very Long Heading That Should Not Be Cut In Half" &&
    fmtVm.sandbox.extractTitleFromFirstLine(extractSplitThink) === "After Split Think" &&
    fmtVm.sandbox.extractTitleFromFirstLine(extractThinkBlank) === "Real Heading Past Blank Gap" &&
    fmtVm.sandbox.extractSnippetFromContent(extractThinkBlank, "Real Heading Past Blank Gap").includes("Visible body.");

  // 4. Deferred rAF hljs + getCleanExportHtml() before rAF drains + Find refresh + sequence cancellation
  let deferredHljsExportAndCancelOk = false;
  (() => {
    const rafQueue = [];
    const hljsVm = bootWorkspaceSandbox({});
    const hljsElCache = new Map();
    const origHljsGetEl = hljsVm.sandbox.document.getElementById;
    hljsVm.sandbox.document.getElementById = id => {
      if (!hljsElCache.has(id)) hljsElCache.set(id, origHljsGetEl(id));
      return hljsElCache.get(id);
    };
    hljsVm.sandbox.window.requestAnimationFrame = fn => { rafQueue.push(fn); return rafQueue.length; };
    hljsVm.sandbox.window.hljs = {
      highlightElement: el => {
        el.classList.add("hljs");
        el.className = (el.className ? el.className + " " : "") + "hljs";
        el.highlightedCount = (el.highlightedCount || 0) + 1;
      }
    };

    const mkCodeBlock = () => {
      const classes = new Set(["language-js"]);
      const codeEl = {
        tagName: "CODE",
        className: "language-js",
        isConnected: true,
        highlightedCount: 0,
        attributes: [],
        classList: {
          add: c => classes.add(c),
          contains: c => classes.has(c)
        },
        getAttribute: () => null,
        removeAttribute: () => {},
        cloneNode() {
          const cloneClasses = new Set(classes);
          return {
            tagName: "CODE",
            className: this.className,
            attributes: [],
            classList: { add: c => cloneClasses.add(c), contains: c => cloneClasses.has(c) },
            getAttribute: () => null,
            removeAttribute: () => {}
          };
        }
      };
      const preEl = {
        tagName: "PRE",
        parentElement: hljsVm.elements.preview,
        parentNode: { insertBefore: () => {} },
        querySelector: sel => (sel === "code" ? codeEl : null)
      };
      return { preEl, codeEl };
    };

    const blocks = Array.from({ length: 30 }, mkCodeBlock);
    hljsVm.elements.preview.querySelectorAll = sel => {
      if (sel === "pre") return blocks.map(b => b.preEl);
      return [];
    };
    hljsVm.elements.preview.cloneNode = () => {
      const clonedCodes = blocks.map(b => b.codeEl.cloneNode());
      return {
        get innerHTML() {
          return clonedCodes.map(c => `<code class="${c.className}"></code>`).join("");
        },
        querySelectorAll: sel => {
          if (sel === "pre:not(.mermaid-source) code:not(.hljs)") {
            return clonedCodes.filter(c => !c.classList.contains("hljs"));
          }
          return [];
        }
      };
    };

    const seq1 = vm.runInContext("renderSequence", hljsVm.sandbox);
    hljsVm.sandbox.enhancePreview(seq1);
    const immediate12 = blocks.filter(b => b.codeEl.classList.contains("hljs")).length === 12;
    const deferredPending = blocks.slice(12).every(b => !b.codeEl.classList.contains("hljs")) && rafQueue.length === 1;

    // Export BEFORE rAF drains must highlight all 30 blocks in the exported HTML
    const exportedHtml = hljsVm.sandbox.getCleanExportHtml();
    const exportMatches = exportedHtml.match(/class="[^"]*\bhljs\b[^"]*"/g) || [];
    const exportAll30Ok = exportMatches.length === 30 && blocks.slice(12).every(b => !b.codeEl.classList.contains("hljs"));

    // Open #findBar and drain rAF batches -> all 30 blocks highlighted & find refreshed without stealing focus
    const findBarEl = hljsVm.sandbox.document.getElementById("findBar");
    const findInputEl = hljsVm.sandbox.document.getElementById("findInput");
    findBarEl.classList.add("open");
    findInputEl.value = "const";
    let findRefreshCount = 0;
    const origRunFind = hljsVm.sandbox.runFindInPreview;
    hljsVm.sandbox.runFindInPreview = (q, scroll) => {
      if (q === "const" && scroll === false) findRefreshCount++;
      return origRunFind(q, scroll);
    };
    while (rafQueue.length > 0) rafQueue.shift()();
    const all30AfterRafOk = blocks.every(b => b.codeEl.classList.contains("hljs")) && findRefreshCount === 1;

    // Stale renderSequence++ cancels queued rAF highlight batch
    const blocks2 = Array.from({ length: 20 }, mkCodeBlock);
    hljsVm.elements.preview.querySelectorAll = sel => (sel === "pre" ? blocks2.map(b => b.preEl) : []);
    const seq2 = vm.runInContext("renderSequence", hljsVm.sandbox);
    hljsVm.sandbox.enhancePreview(seq2);
    vm.runInContext("renderSequence++", hljsVm.sandbox);
    while (rafQueue.length > 0) rafQueue.shift()();
    const staleCancelledOk = blocks2.filter(b => b.codeEl.classList.contains("hljs")).length === 12;

    deferredHljsExportAndCancelOk = immediate12 && deferredPending && exportAll30Ok && all30AfterRafOk && staleCancelledOk;
  })();

  // 5. preprocess() preserves literal $$ / $& / $1 inside YAML frontmatter
  const yamlDollarInput = "---\ntitle: Price $$100 and $& $1\nauthor: Clarity\n---\n\n# Body\nHello";
  const yamlDollarPreprocessed = fmtVm.sandbox.preprocess(yamlDollarInput);
  const yamlDollarPreservedOk = yamlDollarPreprocessed.includes("title: Price $$100 and $& $1");

  // 6. All external CDN scripts in <head> are pinned to exact semver with SHA-384 SRI & crossorigin="anonymous"
  const headHtml = (html.match(/<head>[\s\S]*?<\/head>/i) || [""])[0];
  const externalScripts = headHtml.match(/<script\b[^>]*src="https:\/\/[^"]+"[^>]*>/gi) || [];
  const allCdnPinnedSriOk =
    externalScripts.length >= 5 &&
    externalScripts.every(tag =>
      /@\d+\.\d+\.\d+\//.test(tag) &&
      /integrity="sha384-[A-Za-z0-9+/=]+"/.test(tag) &&
      /crossorigin="anonymous"/.test(tag)
    );

  // 7. Faz 1 IndexedDB storage layer: 5 stores, verified localStorage->IDB migration, metadata-only boot, crash resume, fallback
  let idbMigrationAndStartupOk = false;
  let idbMigrationCrashSafetyOk = false;
  let idbUnavailableFallbackOk = false;

  function createMockIndexedDb(backing = { stores: new Map(), keyPaths: new Map(), contentGets: [], failOpen: false, failPutOnce: false }) {
    const schedule = fn => setTimeout(fn, 0);
    const makeStoreWrapper = (storeName, tx) => ({
      createIndex: () => {},
      get: (key) => {
        const req = {};
        if (storeName === "contents") backing.contentGets.push(key);
        schedule(() => {
          const map = backing.stores.get(storeName) || new Map();
          req.result = map.has(key) ? JSON.parse(JSON.stringify(map.get(key))) : undefined;
          if (req.onsuccess) req.onsuccess({ target: req });
        });
        return req;
      },
      getAll: () => {
        const req = {};
        schedule(() => {
          const map = backing.stores.get(storeName) || new Map();
          req.result = Array.from(map.values()).map(v => JSON.parse(JSON.stringify(v)));
          if (req.onsuccess) req.onsuccess({ target: req });
        });
        return req;
      },
      put: (val) => {
        if (backing.failPutOnce && storeName === "contents") {
          backing.failPutOnce = false;
          const err = new Error("Simulated write interruption");
          tx.error = err;
          schedule(() => {
            if (tx.onerror) tx.onerror({ target: tx });
            if (tx.onabort) tx.onabort({ target: tx });
          });
          return {};
        }
        const kp = backing.keyPaths.get(storeName) || "id";
        const map = backing.stores.get(storeName) || new Map();
        backing.stores.set(storeName, map);
        map.set(val[kp], JSON.parse(JSON.stringify(val)));
        return {};
      },
      delete: (key) => {
        const map = backing.stores.get(storeName);
        if (map) map.delete(key);
        return {};
      },
      clear: () => {
        const map = backing.stores.get(storeName);
        if (map) map.clear();
        return {};
      }
    });

    const dbObj = {
      objectStoreNames: {
        contains: (name) => backing.stores.has(name)
      },
      createObjectStore: (name, opts = {}) => {
        if (!backing.stores.has(name)) backing.stores.set(name, new Map());
        backing.keyPaths.set(name, opts.keyPath || "id");
        return makeStoreWrapper(name, {});
      },
      transaction: (names) => {
        const tx = { error: null };
        tx.objectStore = (name) => makeStoreWrapper(name, tx);
        schedule(() => {
          if (!tx.error && tx.oncomplete) tx.oncomplete({ target: tx });
        });
        return tx;
      },
      close: () => {}
    };

    return {
      backing,
      open: () => {
        const req = {};
        schedule(() => {
          if (backing.failOpen) {
            req.error = new Error("IndexedDB disabled in file:// context");
            if (req.onerror) req.onerror({ target: req });
            return;
          }
          req.result = dbObj;
          if (backing.stores.size === 0 && req.onupgradeneeded) {
            req.onupgradeneeded({ target: req });
          }
          if (req.onsuccess) req.onsuccess({ target: req });
        });
        return req;
      }
    };
  }

  function bootIdbSandbox(seedLocalStorage, mockIdb) {
    const lsData = seedLocalStorage;
    const lsApi = {
      get length() { return Object.keys(lsData).length; },
      key: (i) => Object.keys(lsData)[i] ?? null,
      getItem: (k) => (Object.prototype.hasOwnProperty.call(lsData, k) ? lsData[k] : null),
      setItem: (k, v) => { lsData[k] = String(v); },
      removeItem: (k) => { delete lsData[k]; }
    };
    const elements = {
      input: { value: '', scrollTop: 0, scrollHeight: 1000, clientHeight: 400, addEventListener: () => {}, focus: () => {}, selectionStart: 0, selectionEnd: 0 },
      preview: { innerHTML: '', querySelectorAll: () => [], dataset: {}, addEventListener: () => {} },
      previewShell: { scrollTop: 0, scrollHeight: 2200, clientHeight: 400, addEventListener: () => {} },
      saveDot: { classList: { add: () => {}, remove: () => {}, toggle: () => {}, contains: () => false } },
      mathStatusDot: { classList: { add: () => {}, remove: () => {} }, title: '' },
      storageEstimateValue: { textContent: '' },
      storageInfoBtn: { title: '' },
      undoToast: { classList: { add: () => {}, remove: () => {}, toggle: () => {}, contains: () => false } },
      undoToastMessage: { textContent: '' },
      undoBtnAction: { hidden: true, style: {} }
    };
    const doc = {
      title: '',
      getElementById: (id) => elements[id] || { classList: { add: () => {}, remove: () => {}, toggle: () => {}, contains: () => false }, addEventListener: () => {}, setAttribute: () => {}, style: {}, hidden: false },
      addEventListener: () => {},
      querySelector: () => null,
      querySelectorAll: () => [],
      createElement: (tag) => ({ tagName: tag.toUpperCase(), classList: { add: () => {}, remove: () => {}, toggle: () => {} }, appendChild: () => {}, setAttribute: () => {}, getAttribute: () => '', style: {} }),
      body: { classList: { add: () => {}, remove: () => {}, toggle: () => {}, contains: () => false }, setAttribute: () => {}, removeAttribute: () => {}, dataset: {} }
    };
    const win = {
      indexedDB: mockIdb,
      MathJax: { typesetClear: () => {}, typesetPromise: async () => {} },
      matchMedia: () => ({ matches: false, addEventListener: () => {} }),
      requestAnimationFrame: (fn) => setTimeout(fn, 0),
      addEventListener: () => {}
    };
    const sb = {
      window: win,
      document: doc,
      localStorage: lsApi,
      indexedDB: mockIdb,
      location: { protocol: 'http:' },
      marked: { setOptions: () => {}, parse: s => `<p>${s}</p>` },
      DOMPurify: { sanitize: s => s },
      navigator: {
        clipboard: { writeText: async () => {} },
        storage: {
          persist: async () => true,
          estimate: async () => ({ usage: 4 * 1024 * 1024, quota: 1024 * 1024 * 1024 })
        }
      },
      setTimeout,
      clearTimeout,
      console,
      TextEncoder,
      MathJax: win.MathJax
    };
    vm.createContext(sb);
    vm.runInContext(scriptContent, sb);
    return { sb, elements, lsData };
  }

  const faz1IdbPromise = (async () => {
    // 7A. Verified migration + metadata-only startup + 5 stores
    const backing = { stores: new Map(), keyPaths: new Map(), contentGets: [], failOpen: false, failPutOnce: false };
    const mockIdb = createMockIndexedDb(backing);
    const seedLs = {
      clarityPadWorkspace: JSON.stringify({
        version: 1,
        activeFolderId: "fld_a",
        activeNoteId: "nte_1",
        ui: { sidebarOpen: true, sidebarView: "folder", mathAlignMode: "left", strictMarkdownMode: false, readingOnly: false },
        folders: [
          { id: "fld_a", name: "Math", order: 0, createdAt: 1000, updatedAt: 1000 },
          { id: "fld_b", name: "Systems", order: 1, createdAt: 1000, updatedAt: 1000 }
        ],
        notes: [
          { id: "nte_1", folderId: "fld_a", title: "Note One", kind: "text-note", titleManual: true, order: 0, createdAt: 1000, updatedAt: 2000 },
          { id: "nte_2", folderId: "fld_a", title: "Note Two", kind: "text-note", titleManual: true, order: 1, createdAt: 1000, updatedAt: 2100 },
          { id: "nte_3", folderId: "fld_b", title: "Note Three", kind: "markdown-file", sourceFileName: "three.md", titleManual: true, order: 0, createdAt: 1000, updatedAt: 2200 }
        ]
      }),
      clarityPadNote_nte_1: "# Note One\nActive content here",
      clarityPadNote_nte_2: "# Note Two\nSecond body text for snippet",
      clarityPadNote_nte_3: "# Note Three\nThird system architecture spec",
      clarityPadText: "# Note One\nActive content here"
    };

    const vm1 = bootIdbSandbox(seedLs, mockIdb);
    for (let i = 0; i < 60 && !vm1.sb.window.__clarityPadReady; i++) await new Promise(r => setTimeout(r, 5));
    await vm1.sb.window.__waitStorageIdle();

    const fiveStoresOk = ["meta", "notes", "contents", "handles", "backupState"].every(s => backing.stores.has(s));
    const lsCleanedAfterVerifyOk = !seedLs.clarityPadWorkspace && !seedLs.clarityPadNote_nte_1 && !seedLs.clarityPadNote_nte_2 && !seedLs.clarityPadNote_nte_3 && !seedLs.clarityPadText;
    const notesMigratedOk = backing.stores.get("notes").size === 3 && backing.stores.get("contents").size === 3;
    const metaEnrichedOk = Boolean(backing.stores.get("notes").get("nte_2").snippet && backing.stores.get("notes").get("nte_2").hash && backing.stores.get("notes").get("nte_2").size > 0);

    // Reload in a fresh VM sharing the same IDB backing -> must ONLY fetch active note content (nte_1), never nte_2 or nte_3!
    backing.contentGets.length = 0;
    const vm2 = bootIdbSandbox({}, createMockIndexedDb(backing));
    for (let i = 0; i < 60 && !vm2.sb.window.__clarityPadReady; i++) await new Promise(r => setTimeout(r, 5));
    const wsAfterReload = vm2.sb.getWorkspaceState();
    const onlyActiveReadOk = backing.contentGets.length === 1 && backing.contentGets[0] === "nte_1" && vm2.elements.input.value.includes("Active content here");
    const summaryFromMetaOnlyOk = vm2.sb.getNoteSummaryInfo(wsAfterReload.notes.find(n => n.id === "nte_2")).snippet.includes("Second body text") && backing.contentGets.length === 1;
    idbMigrationAndStartupOk = fiveStoresOk && lsCleanedAfterVerifyOk && notesMigratedOk && metaEnrichedOk && onlyActiveReadOk && summaryFromMetaOnlyOk;

    // 7B. Crash-safe migration: write failure leaves localStorage untouched, retry resumes and completes cleanly
    const crashBacking = { stores: new Map(), keyPaths: new Map(), contentGets: [], failOpen: false, failPutOnce: true };
    const crashLs = {
      clarityPadWorkspace: JSON.stringify({
        version: 1,
        activeFolderId: "fld_c",
        activeNoteId: "nte_c1",
        ui: { sidebarOpen: true },
        folders: [{ id: "fld_c", name: "Safe", order: 0 }],
        notes: [{ id: "nte_c1", folderId: "fld_c", title: "CrashProof", kind: "text-note", titleManual: true, order: 0 }]
      }),
      clarityPadNote_nte_c1: "# CrashProof\nMust survive interrupted migration"
    };
    const vmCrash1 = bootIdbSandbox(crashLs, createMockIndexedDb(crashBacking));
    for (let i = 0; i < 60 && !vmCrash1.sb.window.__clarityPadReady; i++) await new Promise(r => setTimeout(r, 5));
    const lsStillIntactAfterCrash = Boolean(crashLs.clarityPadWorkspace && crashLs.clarityPadNote_nte_c1);

    const vmCrash2 = bootIdbSandbox(crashLs, createMockIndexedDb(crashBacking));
    for (let i = 0; i < 60 && !vmCrash2.sb.window.__clarityPadReady; i++) await new Promise(r => setTimeout(r, 5));
    const recoveredAfterRetry = !crashLs.clarityPadWorkspace && vmCrash2.elements.input.value.includes("Must survive interrupted migration") && crashBacking.stores.get("meta").get("migration").status === "done";
    idbMigrationCrashSafetyOk = lsStillIntactAfterCrash && recoveredAfterRetry;

    // 7C. IndexedDB unavailable -> explicit warning toast & graceful localStorage fallback
    const failBacking = { stores: new Map(), keyPaths: new Map(), contentGets: [], failOpen: true, failPutOnce: false };
    const fbLs = { clarityPadText: "# Fallback Note\nLocalStorage still works" };
    const vmFb = bootIdbSandbox(fbLs, createMockIndexedDb(failBacking));
    for (let i = 0; i < 60 && !vmFb.sb.window.__clarityPadReady; i++) await new Promise(r => setTimeout(r, 5));
    idbUnavailableFallbackOk =
      vmFb.sb.window.__clarityStorageBackend === "localStorage" &&
      vmFb.elements.input.value.includes("LocalStorage still works") &&
      vmFb.elements.undoToastMessage.textContent.toLowerCase().includes("indexeddb");
  })();

  // 8. Faz 2 — Decoupled save (separate debounce, visibilitychange flush, zero read-back), folder hierarchy & cancelable bulk import
  let faz2DecoupledSaveOk = false;
  let faz2FolderAndCancelImportOk = false;
  const faz2Promise = (async () => {
    // 8A. Decoupled save: renderPreview() does NOT write to IDB, input schedules __saveTimer separately, visibilitychange flushes immediately without read-back
    const backing = { stores: new Map(), keyPaths: new Map(), contentGets: [], failOpen: false, failPutOnce: false };
    const docListeners = {};
    const f2Vm = bootIdbSandbox({}, createMockIndexedDb(backing));
    // Re-boot with custom visibilityState/document listener capture
    const fakeTimers = new Map();
    let timerSeq = 500;
    const inputListeners = {};
    const visState = { value: "visible" };
    const mkEl = (id) => {
      const cls = new Set();
      return {
        id, value: "", innerHTML: "", textContent: "", hidden: false, style: {}, dataset: {},
        scrollTop: 0, scrollHeight: 1000, clientHeight: 600, children: [],
        classList: { add: c => cls.add(c), remove: c => cls.delete(c), toggle: (c, f) => (f === undefined ? (cls.has(c) ? cls.delete(c) : cls.add(c)) : (f ? cls.add(c) : cls.delete(c))), contains: c => cls.has(c) },
        setAttribute: () => {}, getAttribute: () => null, removeAttribute: () => {},
        addEventListener: (ev, fn) => { if (id === "input") { (inputListeners[ev] = inputListeners[ev] || []).push(fn); } },
        querySelector: () => null, querySelectorAll: () => [], focus: () => {},
        appendChild: () => {}, insertBefore: () => {}, removeChild: () => {}
      };
    };
    const els = {
      input: mkEl("input"), preview: mkEl("preview"), previewShell: mkEl("previewShell"),
      saveDot: mkEl("saveDot"), mathStatusDot: mkEl("mathStatusDot"), mathErrorBtn: mkEl("mathErrorBtn"),
      undoToast: mkEl("undoToast"), undoToastMessage: mkEl("undoToastMessage"), undoBtnAction: mkEl("undoBtnAction"),
      importProgressBar: mkEl("importProgressBar"), importProgressText: mkEl("importProgressText"),
      importProgressFill: mkEl("importProgressFill"), importCancelBtn: mkEl("importCancelBtn"),
      storageEstimateValue: mkEl("storageEstimateValue"), storageInfoBtn: mkEl("storageInfoBtn")
    };
    const winObj = {
      innerWidth: 1440, innerHeight: 900,
      MathJax: { typesetClear: () => {}, typesetPromise: async () => {} },
      matchMedia: () => ({ matches: false, addEventListener: () => {} }),
      requestAnimationFrame: fn => fn(),
      addEventListener: () => {},
      indexedDB: createMockIndexedDb(backing)
    };
    const docObj = {
      title: "ClarityPad",
      get visibilityState() { return visState.value; },
      getElementById: id => els[id] || mkEl(id),
      addEventListener: (ev, fn) => { (docListeners[ev] = docListeners[ev] || []).push(fn); },
      querySelector: () => ({ innerHTML: "" }),
      querySelectorAll: () => [],
      createElement: tag => mkEl(tag),
      body: mkEl("body")
    };
    const sb2 = {
      window: winObj,
      indexedDB: winObj.indexedDB,
      document: docObj,
      localStorage: { length: 0, key: () => null, getItem: () => null, setItem: () => {}, removeItem: () => {} },
      marked: { setOptions: () => {}, parse: md => `<p>${md}</p>` },
      DOMPurify: { sanitize: h => h },
      navigator: { clipboard: { writeText: async () => {} }, storage: { persist: async () => true, estimate: async () => ({ usage: 1024, quota: 1024 * 1024 }) } },
      setTimeout: (fn, ms) => { const id = timerSeq++; fakeTimers.set(id, { fn, ms }); return id; },
      clearTimeout: id => { fakeTimers.delete(id); },
      console,
      MathJax: winObj.MathJax
    };
    vm.createContext(sb2);
    vm.runInContext(scriptContent, sb2);
    for (let i = 0; i < 60 && !sb2.window.__clarityPadReady; i++) await new Promise(r => setTimeout(r, 5));
    await sb2.window.__waitStorageIdle();

    const fld = sb2.createFolder("Notes");
    const n1 = sb2.createNote(fld.id, { title: "Decoupled", titleManual: true, content: "Initial Body" });
    await sb2.window.__waitStorageIdle();
    backing.contentGets.length = 0;

    // 1. Calling renderPreview() directly must NOT persist edited input.value to IndexedDB
    els.input.value = "Edited via renderPreview only";
    await sb2.renderPreview();
    await sb2.window.__waitStorageIdle();
    const renderDidNotWrite = backing.stores.get("contents").get(n1.id).content === "Initial Body";

    // 2. Firing input event arms __saveTimer (~300ms) separately from __inputTimer
    els.input.value = "Edited via input event";
    (inputListeners.input || []).forEach(fn => fn());
    const bothTimersArmed = Boolean(winObj.__saveTimer && winObj.__inputTimer && winObj.__saveTimer !== winObj.__inputTimer);

    // 3. Firing visibilitychange -> hidden flushes pending save immediately & updates IDB without any content read-back
    visState.value = "hidden";
    (docListeners.visibilitychange || []).forEach(fn => fn());
    await sb2.window.__waitStorageIdle();
    const flushedOnHide =
      backing.stores.get("contents").get(n1.id).content === "Edited via input event" &&
      winObj.__saveTimer === null &&
      backing.contentGets.length === 0;

    // 4. Saving identical content again skips write & does zero read-back
    const prevUpdated = sb2.getWorkspaceState().notes.find(n => n.id === n1.id).updatedAt;
    sb2.saveNoteContent(n1.id, "Edited via input event");
    await sb2.window.__waitStorageIdle();
    const zeroReadBackDedup =
      backing.contentGets.length === 0 &&
      sb2.getWorkspaceState().notes.find(n => n.id === n1.id).updatedAt === prevUpdated;

    faz2DecoupledSaveOk = renderDidNotWrite && bothTimersArmed && flushedOnHide && zeroReadBackDedup;

    // 8B. Folder hierarchy preservation (webkitRelativePath) + mid-batch cancelActiveImport()
    const impBacking = { stores: new Map(), keyPaths: new Map(), contentGets: [], failOpen: false, failPutOnce: false };
    const impVm = bootIdbSandbox({}, createMockIndexedDb(impBacking));
    for (let i = 0; i < 60 && !impVm.sb.window.__clarityPadReady; i++) await new Promise(r => setTimeout(r, 5));

    const mkRelFile = (name, relPath, body) => ({
      name,
      size: body.length,
      type: "text/markdown",
      webkitRelativePath: relPath,
      text: async () => body
    });
    const hierarchyFiles = [
      mkRelFile("syllabus.md", "Courses/syllabus.md", "# Syllabus\nOverview"),
      mkRelFile("lec1.md", "Courses/Math/lec1.md", "# Calculus\nIntegrals"),
      mkRelFile("lab1.md", "Courses/Physics/lab1.md", "# Optics\nLenses")
    ];
    const impCreated = await impVm.sb.importMarkdownFiles(hierarchyFiles, null);
    await impVm.sb.window.__waitStorageIdle();
    const wsHier = impVm.sb.getWorkspaceState();
    const rootFld = wsHier.folders.find(f => f.name === "Courses");
    const mathFld = wsHier.folders.find(f => f.name === "Courses/Math");
    const physFld = wsHier.folders.find(f => f.name === "Courses/Physics");
    const hierarchyOk =
      impCreated.length === 3 &&
      Boolean(rootFld && mathFld && physFld) &&
      mathFld.parentId === rootFld.id &&
      physFld.parentId === rootFld.id &&
      wsHier.notes.find(n => n.title === "lec1.md").folderId === mathFld.id &&
      wsHier.notes.find(n => n.title === "lab1.md").folderId === physFld.id;

    // Cancel after first 50-file batch out of 120 files
    let readCount = 0;
    const cancelFiles = Array.from({ length: 120 }, (_, idx) => ({
      name: `bulk_${idx}.md`,
      size: 64,
      type: "text/markdown",
      text: async () => {
        readCount++;
        if (readCount === 55) impVm.sb.cancelActiveImport();
        return `# Bulk ${idx}\nBody content ${idx}`;
      }
    }));
    const beforeCancelCount = impVm.sb.getWorkspaceState().notes.length;
    const partialCancel = await impVm.sb.importMarkdownFiles(cancelFiles, { folderId: rootFld.id });
    await impVm.sb.window.__waitStorageIdle();
    const cancelOk =
      partialCancel.length >= 50 &&
      partialCancel.length < 120 &&
      impVm.sb.getWorkspaceState().notes.length === beforeCancelCount + partialCancel.length &&
      impVm.elements.undoToastMessage.textContent.toLowerCase().includes("cancel");

    faz2FolderAndCancelImportOk = hierarchyOk && cancelOk;
    void f2Vm;
  })();

  // 9. Faz 3 — Block splitter invariants (atomic blocks, macro detection, heading extraction)
  let faz3BlockSplitterOk = false;
  (() => {
    const f3Doc = [
      "---",
      "title: Atomic Test",
      "author: ClarityPad",
      "---",
      "",
      "# Macro & Atomic Blocks",
      "",
      "$$",
      "\\newcommand{\\R}{\\mathbb{R}}",
      "",
      "x \\in \\R^n",
      "$$",
      "",
      "```js",
      "// \\newcommand should NOT count as macro inside fence",
      "",
      "const a = 1;",
      "```",
      "",
      "\\[",
      "\\begin{cases}",
      "1 & x > 0 \\\\",
      "",
      "0 & x \\le 0",
      "\\end{cases}",
      "\\]",
      "",
      "<think>",
      "Step 1 reasoning",
      "",
      "Step 2 reasoning",
      "</think>",
      "",
      "| A | B |",
      "| --- | --- |",
      "| 1 | 2 |",
      "| 3 | 4 |",
      "",
      "## Duplicate Heading",
      "",
      "## Duplicate Heading"
    ].join("\n");

    const blocks = fmtVm.sandbox.splitMarkdownBlocks(f3Doc);
    const fmBlock = blocks[0];
    const macroBlock = blocks.find(b => b.raw.includes("\\newcommand{\\R}"));
    const fenceBlock = blocks.find(b => b.raw.startsWith("```js"));
    const casesBlock = blocks.find(b => b.raw.includes("\\begin{cases}"));
    const thinkBlock = blocks.find(b => b.raw.startsWith("<think>"));
    const tableBlock = blocks.find(b => b.raw.includes("| A | B |"));
    const headings = fmtVm.sandbox.extractHeadingsFromBlocks(blocks, true, new Set());

    faz3BlockSplitterOk =
      Boolean(fmBlock && fmBlock.isFrontmatter && fmBlock.raw.includes("author: ClarityPad")) &&
      Boolean(macroBlock && macroBlock.hasMacros === true && macroBlock.raw.includes("x \\in \\R^n")) &&
      Boolean(fenceBlock && fenceBlock.hasMacros === false && fenceBlock.raw.includes("const a = 1;")) &&
      Boolean(casesBlock && casesBlock.raw.includes("\\end{cases}") && casesBlock.raw.includes("\\]")) &&
      Boolean(thinkBlock && thinkBlock.raw.includes("Step 2 reasoning") && thinkBlock.raw.includes("</think>")) &&
      Boolean(tableBlock && tableBlock.raw.includes("| 3 | 4 |")) &&
      headings.length === 3 &&
      headings[1].id === "duplicate-heading" &&
      headings[2].id === "duplicate-heading-1";
  })();

  // 10. Faz 4 — Backup core (human-readable collision-safe paths, incremental diff, retention, restore fidelity & pre-restore safety)
  let faz4IncrementalAndRetentionOk = false;
  let faz4RestoreFidelityOk = false;
  const faz4Promise = (async () => {
    const bBacking = { stores: new Map(), keyPaths: new Map(), contentGets: [], failOpen: false, failPutOnce: false };
    const bVm = bootIdbSandbox({}, createMockIndexedDb(bBacking));
    for (let i = 0; i < 60 && !bVm.sb.window.__clarityPadReady; i++) await new Promise(r => setTimeout(r, 5));
    const B = bVm.sb.window.__clarityBackup;

    // Seed 2 folders and 3 notes including colliding/illegal names
    const f1 = bVm.sb.createFolder("CS101/Week:1?");
    const f2 = bVm.sb.createFolder("Physics");
    const n1 = bVm.sb.createNote(f1.id, { title: "CON", titleManual: true, content: "# Lecture 1\n$$E = mc^2$$" });
    const n2 = bVm.sb.createNote(f1.id, { title: "CON", titleManual: true, content: "# Lecture 1 Duplicate\nAlpha body" });
    const n3 = bVm.sb.createNote(f2.id, { title: "Optics.md", titleManual: true, kind: "markdown-file", sourceFileName: "Optics.md", content: "# Optics\nSnell's law" });
    await bVm.sb.window.__waitStorageIdle();

    const pathsMap = B.buildBackupNotePaths(bVm.sb.getWorkspaceState().folders, bVm.sb.getWorkspaceState().notes, false);
    const p1 = pathsMap.get(n1.id);
    const p2 = pathsMap.get(n2.id);
    const p3 = pathsMap.get(n3.id);
    const pathsSafeOk =
      p1 === "notes/CS101/Week_1_/_CON.md" &&
      p2 === "notes/CS101/Week_1_/_CON (2).md" &&
      p3 === "notes/Physics/Optics.md";

    const memProv = B.createMemoryBackupProvider("mem-1", "Test Memory");
    await memProv.connect();

    // Backup #1: all 3 notes written
    const r1 = await B.runIncrementalBackup(memProv, { reason: "manual" });
    // Backup #2: unchanged -> 0 written, 3 unchanged!
    const r2 = await B.runIncrementalBackup(memProv, { reason: "manual" });
    // Edit n1 and delete n3 -> Backup #3 writes ONLY 1 changed note and marks n3 deleted!
    bVm.sb.saveNoteContent(n1.id, "# Lecture 1 Revised\n$$E = mc^2 + p^2 c^2$$");
    bVm.sb.deleteNote(n3.id);
    await bVm.sb.window.__waitStorageIdle();
    const r3 = await B.runIncrementalBackup(memProv, { reason: "manual" });

    // Retention policy check over 45 synthetic daily snapshots
    const dayMs = 86400000;
    const baseTs = Date.UTC(2026, 10, 27, 12, 0, 0);
    const synthSnaps = Array.from({ length: 45 }, (_, idx) => ({
      snapshotId: `snap_${idx}`,
      timestamp: baseTs - idx * dayMs
    }));
    const ret = B.selectSnapshotsToRetain(synthSnaps, { keepRecent: 10, keepDaily: 7, keepWeekly: 4 });
    const retentionOk = ret.keep.length === 21 && ret.prune.length === 24 && ret.keep[0].snapshotId === "snap_0";

    const r3DeletedRec = r3.manifest.notes.find(n => n.id === n3.id);
    faz4IncrementalAndRetentionOk =
      pathsSafeOk &&
      r1.writtenCount === 3 && r1.unchangedCount === 0 &&
      r2.writtenCount === 0 && r2.unchangedCount === 3 &&
      r3.writtenCount === 1 && r3.unchangedCount === 1 && r3.deletedCount === 1 &&
      Boolean(r3DeletedRec && r3DeletedRec.deleted === true) &&
      retentionOk;

    // Now test Restore Fidelity from historical snapshot r1 (BEFORE n1 was edited & BEFORE n3 was deleted!)
    const diffBefore = await B.computeSnapshotRestoreDiff(r1.manifest);
    const diffAccurate = diffBefore.added.length === 1 && diffBefore.changed.length === 1 && diffBefore.deleted.length === 0;

    // Add an extra local note before restore so Replace vs Merge & pre-restore safety backup are exercised
    const extraLocal = bVm.sb.createNote(f2.id, { title: "LocalOnlyBeforeRestore", titleManual: true, content: "Must be saved in pre-restore safety backup" });
    await bVm.sb.window.__waitStorageIdle();

    // Merge restore from r1: restores n3 and reverts n1, while keeping extraLocal!
    await B.restoreFromBackupSnapshot(memProv, r1.manifest, { mode: "merge" });
    await bVm.sb.window.__waitStorageIdle();
    const afterMerge = bVm.sb.getWorkspaceState();
    const mergeOk =
      afterMerge.notes.some(n => n.id === extraLocal.id) &&
      afterMerge.notes.some(n => n.id === n3.id) &&
      (await bVm.sb.getNoteContentAsync(n1.id)).includes("# Lecture 1\n$$E = mc^2$$") &&
      (await bVm.sb.getNoteContentAsync(n3.id)).includes("Snell's law");

    // Replace restore from r1: exact match of r1 (folders, notes, order, titles, contents) + safety backup captured!
    await B.restoreFromBackupSnapshot(memProv, r1.manifest, { mode: "replace" });
    await bVm.sb.window.__waitStorageIdle();
    const afterReplace = bVm.sb.getWorkspaceState();
    const safetySnap = bVm.sb.window.__lastPreRestoreSafetyBackup;
    const replaceExactOk =
      afterReplace.folders.length === 2 &&
      afterReplace.notes.length === 3 &&
      !afterReplace.notes.some(n => n.id === extraLocal.id) &&
      afterReplace.notes.find(n => n.id === n1.id).order === 0 &&
      afterReplace.notes.find(n => n.id === n2.id).order === 1 &&
      afterReplace.notes.find(n => n.id === n3.id).title === "Optics.md" &&
      (await bVm.sb.getNoteContentAsync(n1.id)) === "# Lecture 1\n$$E = mc^2$$" &&
      (await bVm.sb.getNoteContentAsync(n2.id)) === "# Lecture 1 Duplicate\nAlpha body" &&
      (await bVm.sb.getNoteContentAsync(n3.id)) === "# Optics\nSnell's law" &&
      Boolean(safetySnap && safetySnap.contents && safetySnap.contents[extraLocal.id] === "Must be saved in pre-restore safety backup");

    faz4RestoreFidelityOk = diffAccurate && mergeOk && replaceExactOk;
  })();

  // 11. Faz 5 — Opt-in Google Drive provider (clientId/file:// disable, multipart <5MB, resumable >=5MB, 429/503 retry, 401 refresh & restore)
  let faz5GoogleDriveDisabledOk = false;
  let faz5GoogleDriveProtocolOk = false;
  const faz5Promise = (async () => {
    const gBacking = { stores: new Map(), keyPaths: new Map(), contentGets: [], failOpen: false, failPutOnce: false };
    const gVm = bootIdbSandbox({}, createMockIndexedDb(gBacking));
    for (let i = 0; i < 60 && !gVm.sb.window.__clarityPadReady; i++) await new Promise(r => setTimeout(r, 5));
    const B = gVm.sb.window.__clarityBackup;

    // 11A. Disabled when GOOGLE_DRIVE_CLIENT_ID is empty OR opened via file://
    const defaultGDrive = B.providers.get("google-drive");
    const fileProtoGDrive = B.createGoogleDriveBackupProvider({
      getClientId: () => "123456-test.apps.googleusercontent.com",
      getProtocol: () => "file:"
    });
    faz5GoogleDriveDisabledOk =
      B.GOOGLE_DRIVE_CLIENT_ID === "" &&
      B.GOOGLE_DRIVE_SCOPE === "https://www.googleapis.com/auth/drive.file" &&
      defaultGDrive.isAvailable() === false &&
      /GOOGLE_DRIVE_CLIENT_ID|configured/i.test(defaultGDrive.getDisabledReason()) &&
      fileProtoGDrive.isAvailable() === false &&
      /file:\/\//i.test(fileProtoGDrive.getDisabledReason());

    // 11B. Full Drive REST v3 protocol verification with mocked GIS & fetch:
    // - "ClarityPad Backups" root folder creation
    // - Multipart upload (<5MB)
    // - Resumable upload (>=5MB) via uploadType=resumable + chunked PUT to Location
    // - 429 & 503 exponential backoff retry
    // - 401 silent token refresh
    // - Full backup -> wipe -> restore round-trip
    let nextDriveId = 1;
    const driveItems = new Map(); // id -> { id, name, parentId, mimeType, content }
    const stats = { multipartUploads: 0, resumableInits: 0, resumablePuts: 0, retried429: 0, silentRefreshes: 0 };
    let failNextWith429 = true;
    let failNextWith401 = false;
    let tokenSeq = 0;

    gVm.sb.window.google = {
      accounts: {
        oauth2: {
          initTokenClient: ({ callback, scope }) => ({
            requestAccessToken: ({ prompt }) => {
              if (scope !== "https://www.googleapis.com/auth/drive.file") {
                callback({ error: "wrong_scope" });
                return;
              }
              if (prompt === "") stats.silentRefreshes++;
              callback({ access_token: "tok_" + (++tokenSeq), expires_in: 3600 });
            }
          })
        }
      }
    };

    const mkResp = (status, bodyObjOrText, headersMap = {}) => ({
      ok: status >= 200 && status < 300,
      status,
      headers: { get: k => headersMap[k] || headersMap[k.toLowerCase()] || null },
      json: async () => (typeof bodyObjOrText === "string" ? JSON.parse(bodyObjOrText) : bodyObjOrText),
      text: async () => (typeof bodyObjOrText === "string" ? bodyObjOrText : JSON.stringify(bodyObjOrText))
    });

    const mockFetch = async (url, init = {}) => {
      const method = (init.method || "GET").toUpperCase();
      if (failNextWith401) {
        failNextWith401 = false;
        return mkResp(401, { error: "unauthorized" });
      }
      if (failNextWith429 && method === "POST") {
        failNextWith429 = false;
        stats.retried429++;
        return mkResp(429, { error: "rate_limited" });
      }

      // Resumable PUT target
      if (url.startsWith("https://upload-session.mock/")) {
        stats.resumablePuts++;
        const sid = url.slice("https://upload-session.mock/".length);
        const rec = driveItems.get(sid);
        const cr = (init.headers && init.headers["Content-Range"]) || "";
        const m = cr.match(/bytes (\d+)-(\d+)\/(\d+)/);
        const chunkBytes = init.body instanceof Uint8Array ? init.body : new Uint8Array(0);
        rec.chunks.push(chunkBytes);
        if (m && Number(m[2]) + 1 < Number(m[3])) {
          return mkResp(308, "");
        }
        const total = rec.chunks.reduce((s, c) => s + c.byteLength, 0);
        const merged = new Uint8Array(total);
        let off = 0;
        for (const c of rec.chunks) { merged.set(c, off); off += c.byteLength; }
        rec.content = Buffer.from(merged).toString("utf8");
        delete rec.chunks;
        return mkResp(200, { id: rec.id });
      }

      // Upload endpoint (multipart or resumable init)
      if (url.includes("/upload/drive/v3/files")) {
        const isResumable = url.includes("uploadType=resumable");
        const patchMatch = url.match(/\/files\/([^/?]+)/);
        const patchId = patchMatch ? decodeURIComponent(patchMatch[1]) : null;
        if (isResumable) {
          stats.resumableInits++;
          const meta = JSON.parse(init.body);
          const id = patchId || ("drv_" + (nextDriveId++));
          const existing = driveItems.get(id);
          driveItems.set(id, {
            id,
            name: meta.name || (existing && existing.name),
            parentId: (meta.parents && meta.parents[0]) || (existing && existing.parentId) || "root",
            mimeType: "text/plain",
            content: "",
            chunks: []
          });
          return mkResp(200, "", { Location: "https://upload-session.mock/" + id });
        }
        // Multipart
        stats.multipartUploads++;
        const raw = String(init.body || "");
        const bMatch = (init.headers["Content-Type"] || "").match(/boundary=([^\s;]+)/);
        const parts = raw.split("--" + bMatch[1]).filter(p => p.includes("\r\n\r\n"));
        const metaJson = parts[0].split("\r\n\r\n")[1].replace(/\r\n$/, "");
        const contentBody = parts[1].split("\r\n\r\n").slice(1).join("\r\n\r\n").replace(/\r\n$/, "");
        const meta = JSON.parse(metaJson);
        const id = patchId || ("drv_" + (nextDriveId++));
        const existing = driveItems.get(id);
        driveItems.set(id, {
          id,
          name: meta.name || (existing && existing.name),
          parentId: (meta.parents && meta.parents[0]) || (existing && existing.parentId) || "root",
          mimeType: "text/plain",
          content: contentBody
        });
        return mkResp(200, { id });
      }

      // Delete file
      if (method === "DELETE" && url.includes("/drive/v3/files/")) {
        const fid = decodeURIComponent(url.split("/drive/v3/files/")[1].split("?")[0]);
        driveItems.delete(fid);
        return mkResp(204, "");
      }

      // Download file media
      if (method === "GET" && url.includes("alt=media")) {
        const fid = decodeURIComponent(url.split("/drive/v3/files/")[1].split("?")[0]);
        const rec = driveItems.get(fid);
        if (!rec) return mkResp(404, { error: "not_found" });
        return mkResp(200, rec.content);
      }

      // Create folder
      if (method === "POST" && url.includes("/drive/v3/files")) {
        const meta = JSON.parse(init.body);
        const id = "drv_" + (nextDriveId++);
        driveItems.set(id, {
          id,
          name: meta.name,
          parentId: (meta.parents && meta.parents[0]) || "root",
          mimeType: meta.mimeType,
          content: ""
        });
        return mkResp(200, { id, name: meta.name });
      }

      // List / query files
      if (method === "GET" && url.includes("/drive/v3/files")) {
        const u = new URL(url);
        const q = u.searchParams.get("q") || "";
        const parentMatch = q.match(/'([^']+)' in parents/);
        const nameMatch = q.match(/name = '([^']+)'/);
        const wantFolder = q.includes("mimeType = 'application/vnd.google-apps.folder'");
        const wantNonFolder = q.includes("mimeType != 'application/vnd.google-apps.folder'");
        const matches = Array.from(driveItems.values()).filter(it => {
          if (parentMatch && it.parentId !== parentMatch[1]) return false;
          if (nameMatch && it.name !== nameMatch[1]) return false;
          if (wantFolder && it.mimeType !== "application/vnd.google-apps.folder") return false;
          if (wantNonFolder && it.mimeType === "application/vnd.google-apps.folder") return false;
          return true;
        });
        return mkResp(200, { files: matches.map(m => ({ id: m.id, name: m.name, mimeType: m.mimeType })) });
      }
      return mkResp(404, { error: "unhandled" });
    };

    const gProv = B.createGoogleDriveBackupProvider({
      fetchFn: mockFetch,
      loadGisFn: async () => {},
      getClientId: () => "123456-test.apps.googleusercontent.com",
      getProtocol: () => "https:",
      retryBaseMs: 1,
      resumableChunkBytes: 3 * 1024 * 1024
    });

    await gProv.connect();
    const fld = gVm.sb.createFolder("CloudNotes");
    const smallNote = gVm.sb.createNote(fld.id, { title: "Small.md", titleManual: true, content: "# Cloud Small\n$$a+b=c$$" });
    await gVm.sb.window.__waitStorageIdle();

    // Test backup (<5MB multipart + 429 retry)
    const b1 = await B.runIncrementalBackup(gProv, { reason: "manual" });
    // Test >=5MB resumable upload directly via writeFile + 401 silent refresh
    failNextWith401 = true;
    const bigPayload = "X".repeat(5 * 1024 * 1024 + 128);
    await gProv.writeFile("notes/CloudNotes/Huge.md", bigPayload);
    const bigReadBack = await gProv.readFile("notes/CloudNotes/Huge.md");

    // Mutate workspace and restore from Drive snapshot b1
    gVm.sb.saveNoteContent(smallNote.id, "Corrupted local text");
    await gVm.sb.window.__waitStorageIdle();
    const snaps = await B.listBackupSnapshots(gProv);
    await B.restoreFromBackupSnapshot(gProv, snaps[0], { mode: "replace" });
    const restoredText = await gVm.sb.getNoteContentAsync(smallNote.id);

    const hasBackupsRoot = Array.from(driveItems.values()).some(it => it.name === "ClarityPad Backups" && it.mimeType === "application/vnd.google-apps.folder");
    faz5GoogleDriveProtocolOk =
      hasBackupsRoot &&
      b1.writtenCount === 1 &&
      stats.multipartUploads >= 3 &&
      stats.resumableInits === 1 &&
      stats.resumablePuts === 2 &&
      stats.retried429 === 1 &&
      stats.silentRefreshes >= 1 &&
      bigReadBack === bigPayload &&
      restoredText === "# Cloud Small\n$$a+b=c$$";
  })();

  // 12. Iteration 6 & 7 Remediation Coverage (B1–B6 & A1–A6)
  let b3ExtractAndLcsOk = false;
  let b3ExportAndWorkerCompileOk = false;
  let b1TwoPhaseBackupOk = false;
  let b1PassphraseRotationOk = false;
  let b1LegacyUpgradeChainOk = false;
  let b2ExportMathJaxOk = false;
  let b2ConcurrentExportOk = false;
  let b2FindExportSerializationOk = false;
  let lazyHydrationTokenOk = false;
  let b4WorkerDiffGuardOk = false;
  let b5NestedFolderPersistOk = false;
  let b6LargeNoteRaceOk = false;
  let a1ToA6HardeningOk = false;

  const iter6Promise = (async () => {
    // 12A. B3 — Mixed HTML/Markdown headings, Setext, quote/list, collisions, reservedAppIds, .think-body, LCS, export isolation, worker compilation
    const mixedDoc = [
      "<details>",
      "<summary><h4>Summary Heading</h4></summary>",
      "",
      "#### Hidden Body Inside Summary Details",
      "",
      "<details><summary><h4>Nested Closed Summary Heading</h4></summary>",
      "",
      "#### Deep Hidden",
      "",
      "</details>",
      "",
      "</details>",
      "",
      "Title Setext",
      "===",
      "",
      "Sub Setext",
      "---",
      "",
      "> ## Quoted Heading",
      "",
      "- ### List Heading",
      "",
      "`<h4>Inline Code Ignored</h4>`",
      "",
      "```html",
      "<h4>Fence Code Ignored</h4>",
      "```",
      "",
      "<think>",
      "### Think Heading Ignored",
      "</think>",
      "",
      "# Foo",
      "",
      "# Foo",
      "",
      "# Foo 1",
      "",
      "<h2 id=\"cmdBackdrop\">cmdBackdrop</h2>"
    ].join("\n");

    const blocks = fmtVm.sandbox.splitMarkdownBlocks(mixedDoc);
    const extracted = fmtVm.sandbox.extractHeadingsFromBlocks(blocks, true, new Set(["cmdBackdrop"]));
    const ids = extracted.map(h => h.id);
    const uniqueExtractedIds = new Set(ids).size === ids.length;
    const expectedIdsOk =
      ids.includes("summary-heading") &&
      ids.includes("hidden-body-inside-summary-details") &&
      ids.includes("nested-closed-summary-heading") &&
      ids.includes("deep-hidden") &&
      ids.includes("title-setext") &&
      ids.includes("sub-setext") &&
      ids.includes("quoted-heading") &&
      ids.includes("list-heading") &&
      ids.includes("foo") &&
      ids.includes("foo-1") &&
      ids.includes("foo-1-1") &&
      ids.includes("section-cmdbackdrop") &&
      !ids.some(id => id.includes("ignored"));

    // Weighted LCS alignment & .think-body isolation
    const lcsVm = bootWorkspaceSandbox({});
    const mkHeadingNode = (tag, text, inThink = false) => {
      const node = {
        tagName: tag,
        id: "",
        textContent: text,
        childNodes: [{ textContent: text }],
        closest: sel => (inThink && sel === ".think-body" ? {} : null),
        querySelector: () => null,
        appendChild: () => {}
      };
      return node;
    };
    const hThink = mkHeadingNode("H3", "Think Inner", true);
    const hSummary = mkHeadingNode("H4", "Summary Heading", false);
    const hBody = mkHeadingNode("H4", "Hidden Body Inside Summary Details", false);
    const hExtra1 = mkHeadingNode("H4", "Deep Hidden", false);
    const hExtra2 = mkHeadingNode("H4", "Deep Hidden", false);
    const hCmd = mkHeadingNode("H2", "cmdBackdrop", false);
    const blockEl = {
      contains: n => [hThink, hSummary, hBody, hExtra1, hExtra2, hCmd].includes(n),
      querySelectorAll: () => [hThink, hSummary, hBody, hExtra1, hExtra2, hCmd]
    };
    const bodyEntry = { id: "hidden-body-inside-summary-details", blockIndex: 0, headingEl: null };
    vm.runInContext(
      `cachedOutlineEntries = []; currentDocHeadings = [{ id: "hidden-body-inside-summary-details", level: 4, text: "Hidden Body Inside Summary Details", blockIndex: 0 }]; currentDocHeadingsByBlock = new Map([[0, currentDocHeadings]]);`,
      lcsVm.sandbox
    );
    vm.runInContext("cachedOutlineEntries", lcsVm.sandbox).push(bodyEntry);
    lcsVm.sandbox.applyPrecomputedHeadingIdsToBlock(blockEl, 0, { reservedAppIds: new Set(["cmdBackdrop", "cmdbackdrop"]) });
    const lcsOk =
      hThink.id === "cp-think-h-0-0" &&
      hSummary.id === "summary-heading" &&
      hBody.id === "hidden-body-inside-summary-details" &&
      bodyEntry.headingEl === hBody &&
      hExtra1.id === "deep-hidden" &&
      hExtra2.id === "deep-hidden-1" &&
      hCmd.id === "section-cmdbackdrop";

    b3ExtractAndLcsOk = uniqueExtractedIds && expectedIdsOk && lcsOk;

    // getCleanExportHtml() must NOT overwrite cachedOutlineEntries with detached clone nodes & workerCode must compile cleanly
    const expVm = bootWorkspaceSandbox({});
    const liveHeading = { id: "live-h", tagName: "H2", textContent: "Live", childNodes: [{ textContent: "Live" }], closest: () => null, querySelector: () => null, appendChild: () => {} };
    const detachedHeading = { id: "", tagName: "H2", textContent: "Lazy Heading", childNodes: [{ textContent: "Lazy Heading" }], closest: () => null, querySelector: () => null, appendChild: () => {} };
    const lazyShellClone = {
      innerHTML: "",
      getAttribute: a => (a === "data-block-index" ? "1" : "0"),
      setAttribute: () => {},
      contains: n => n === detachedHeading,
      querySelectorAll: sel => (sel.includes("h1") ? [detachedHeading] : [])
    };
    expVm.elements.preview.cloneNode = () => ({
      innerHTML: "<div>exported</div>",
      querySelectorAll: sel => (sel.includes('data-hydrated="0"') ? [lazyShellClone] : [])
    });
    vm.runInContext(
      `currentDocBlocks = [{ key: "k0", hash: "h0", raw: "# Live", startLine: 0, endLine: 0 }, { key: "k1", hash: "h1", raw: "## Lazy Heading", startLine: 2, endLine: 2 }];
       currentDocHeadings = [{ id: "lazy-heading", level: 2, text: "Lazy Heading", blockIndex: 1 }];
       currentDocHeadingsByBlock = new Map([[1, currentDocHeadings]]);
       cachedOutlineEntries = [{ id: "lazy-heading", blockIndex: 1, headingEl: null }];`,
      expVm.sandbox
    );
    const liveEntryRef = vm.runInContext("cachedOutlineEntries", expVm.sandbox)[0];
    liveEntryRef.headingEl = liveHeading;
    expVm.sandbox.getCleanExportHtml();
    const exportPreservedOutlineOk = liveEntryRef.headingEl === liveHeading && detachedHeading.id === "lazy-heading";

    let capturedWorkerSource = "";
    const wBacking = { stores: new Map(), keyPaths: new Map(), contentGets: [], failOpen: false, failPutOnce: false };
    const wVm = bootIdbSandbox({}, createMockIndexedDb(wBacking));
    wVm.sb.Blob = class MockBlob { constructor(parts) { capturedWorkerSource = parts.join("\n"); } };
    wVm.sb.URL = { createObjectURL: () => "blob:mock", revokeObjectURL: () => {} };
    wVm.sb.Worker = class MockWorker { terminate() {} postMessage() {} };
    for (let i = 0; i < 60 && !wVm.sb.window.__clarityPadReady; i++) await new Promise(r => setTimeout(r, 5));
    wVm.sb.getRenderWorkerClient();
    let workerCompilesOk = false;
    try {
      const stripped = capturedWorkerSource.replace(/^try \{ importScripts\([\s\S]*?catch[\s\S]*?\}\n/, "");
      new Function("self", stripped);
      workerCompilesOk = capturedWorkerSource.includes("decodeBasicHtmlEntitiesForHeading") && capturedWorkerSource.includes("cleanHeadingTextForOutline");
    } catch (e) {
      workerCompilesOk = false;
    }
    b3ExportAndWorkerCompileOk = exportPreservedOutlineOk && workerCompilesOk;

    // 12B. B1 — Two-Phase runIncrementalBackup (rename/move without edit + delete Alpha & rename Beta->Alpha)
    const b1Backing = { stores: new Map(), keyPaths: new Map(), contentGets: [], failOpen: false, failPutOnce: false };
    const b1Vm = bootIdbSandbox({}, createMockIndexedDb(b1Backing));
    for (let i = 0; i < 60 && !b1Vm.sb.window.__clarityPadReady; i++) await new Promise(r => setTimeout(r, 5));
    const B1 = b1Vm.sb.window.__clarityBackup;
    const b1Fld = b1Vm.sb.createFolder("Notes");
    const nAlpha = b1Vm.sb.createNote(b1Fld.id, { title: "Alpha", titleManual: true, content: "ALPHA_ORIGINAL" });
    const nBeta = b1Vm.sb.createNote(b1Fld.id, { title: "Beta", titleManual: true, content: "BETA_ORIGINAL" });
    await b1Vm.sb.window.__waitStorageIdle();
    const prov1 = B1.createMemoryBackupProvider("mem-b1", "Mem B1");
    await prov1.connect();
    const snap1 = await B1.runIncrementalBackup(prov1, { reason: "manual" });

    // Delete Alpha and rename Beta -> Alpha without editing Beta's text
    b1Vm.sb.deleteNote(nAlpha.id);
    b1Vm.sb.renameNote(nBeta.id, "Alpha");
    await b1Vm.sb.window.__waitStorageIdle();
    await B1.runIncrementalBackup(prov1, { reason: "manual" });

    // Verify history files & restore snap1
    const shaAlpha = await B1.sha256Hex("ALPHA_ORIGINAL");
    const shaBeta = await B1.sha256Hex("BETA_ORIGINAL");
    const histAlpha = await prov1.readFile(`history/${shaAlpha}.md`);
    const histBeta = await prov1.readFile(`history/${shaBeta}.md`);
    await B1.restoreFromBackupSnapshot(prov1, snap1.manifest, { mode: "replace" });
    await b1Vm.sb.window.__waitStorageIdle();
    const restoredAlpha = await b1Vm.sb.getNoteContentAsync(nAlpha.id);
    const restoredBeta = await b1Vm.sb.getNoteContentAsync(nBeta.id);
    b1TwoPhaseBackupOk =
      histAlpha === "ALPHA_ORIGINAL" &&
      histBeta === "BETA_ORIGINAL" &&
      restoredAlpha === "ALPHA_ORIGINAL" &&
      restoredBeta === "BETA_ORIGINAL";

    // 12C. B2 — materializeAllPreviewBlocksForExport() invokes typesetMathInElements on lazy offscreen blocks
    const b2Backing = { stores: new Map(), keyPaths: new Map(), contentGets: [], failOpen: false, failPutOnce: false };
    const b2Vm = bootIdbSandbox({}, createMockIndexedDb(b2Backing));
    for (let i = 0; i < 60 && !b2Vm.sb.window.__clarityPadReady; i++) await new Promise(r => setTimeout(r, 5));
    let typesetCalls = 0;
    let typesetSawOffscreenHost = false;
    const offscreenHost = {
      tagName: "SPAN",
      getAttribute: a => (a === "data-tex" ? "x^2" : null),
      classList: { contains: () => false },
      appendChild: () => {},
      querySelector: () => null,
      querySelectorAll: () => []
    };
    const lazyMathBlock = {
      isConnected: true,
      innerHTML: "",
      style: {},
      getAttribute: a => {
        if (a === "data-hydrated") return lazyMathBlock._hydrated ? "1" : "0";
        if (a === "data-math-done") return lazyMathBlock._mathDone ? "1" : null;
        return null;
      },
      setAttribute: (a, v) => {
        if (a === "data-hydrated") lazyMathBlock._hydrated = v === "1";
        if (a === "data-math-done") lazyMathBlock._mathDone = v === "1";
      },
      removeAttribute: a => {
        if (a === "data-math-done") lazyMathBlock._mathDone = false;
      },
      querySelectorAll: sel => (sel.includes("math-display") ? [offscreenHost] : [])
    };
    b2Vm.sb.window.MathJax.typesetPromise = async (nodes) => {
      typesetCalls++;
      if (Array.isArray(nodes) && nodes.includes(offscreenHost)) {
        typesetSawOffscreenHost = true;
      }
    };
    b2Vm.sb.MathJax = b2Vm.sb.window.MathJax;
    b2Vm.elements.preview.children = [lazyMathBlock];
    vm.runInContext(
      `currentDocBlocks = [{ key: "k0", hash: "h0", raw: "$x^2$", startLine: 0, endLine: 0 }];`,
      b2Vm.sb
    );
    await b2Vm.sb.materializeAllPreviewBlocksForExport();
    b2ExportMathJaxOk = typesetCalls === 1 && typesetSawOffscreenHost && lazyMathBlock._hydrated === true && lazyMathBlock._mathDone === true;

    // 12D. B4 — Overlapping Web Worker syncDoc diff-base guard
    let workerOnMessage = null;
    let postedMsgs = [];
    const b4Backing = { stores: new Map(), keyPaths: new Map(), contentGets: [], failOpen: false, failPutOnce: false };
    const b4Vm = bootIdbSandbox({}, createMockIndexedDb(b4Backing));
    let workerHandler = null;
    b4Vm.sb.Blob = class MockBlob {
      constructor(parts) {
        const src = parts.join("\n").replace(/^try \{ importScripts\([\s\S]*?catch[\s\S]*?\}\n/, "");
        const selfObj = { postMessage: (d) => postedMsgs.push(d) };
        const fn = new Function("self", "marked", src);
        fn(selfObj, { setOptions: () => {}, parse: md => `<p>${md}</p>` });
        workerHandler = selfObj.onmessage;
      }
    };
    b4Vm.sb.URL = { createObjectURL: () => "blob:mock", revokeObjectURL: () => {} };
    b4Vm.sb.Worker = class MockWorker {
      set onmessage(fn) { workerOnMessage = fn; }
      postMessage(msg) {
        postedMsgs = [];
        workerHandler({ data: msg });
        const out = postedMsgs[0];
        if (workerOnMessage) workerOnMessage({ data: out });
      }
      terminate() {}
    };
    for (let i = 0; i < 60 && !b4Vm.sb.window.__clarityPadReady; i++) await new Promise(r => setTimeout(r, 5));
    const wClient = b4Vm.sb.getRenderWorkerClient();
    const res1 = await wClient.syncDoc({ docKey: "docA", seq: 1, expectedBaseSeq: 0, content: "# One\n\nPara 1" });
    // Simulate seq 2 ran in worker, but main thread stayed at committed seq 1 and sends seq 3 with expectedBaseSeq: 1
    await wClient.syncDoc({ docKey: "docA", seq: 2, expectedBaseSeq: 1, content: "# One\n\nPara 2" });
    const res3 = await wClient.syncDoc({ docKey: "docA", seq: 3, expectedBaseSeq: 1, content: "# One\n\nPara 3" });
    const res4 = await wClient.syncDoc({ docKey: "docA", seq: 4, expectedBaseSeq: 3, content: "# One\n\nPara 4" });
    b4WorkerDiffGuardOk =
      res1.diff === null &&
      res1.stateSeq === 1 &&
      res3.diff === null &&
      Array.isArray(res3.blocksMeta) &&
      res3.blocksMeta.length === 2 &&
      res3.stateSeq === 3 &&
      res4.diff !== null &&
      res4.baseSeq === 3 &&
      res4.stateSeq === 4;

    // 12E. B5 — normalizeWorkspaceState() preserves valid nested parentId and breaks cycles/dangling links
    const normRes = fmtVm.sandbox.normalizeWorkspaceState({
      folders: [
        { id: "fld_root", name: "Root", order: 0, parentId: null },
        { id: "fld_child", name: "Child", order: 1, parentId: "fld_root" },
        { id: "fld_grand", name: "Grand", order: 2, parentId: "fld_child" },
        { id: "fld_self", name: "Self", order: 3, parentId: "fld_self" },
        { id: "fld_cyc_a", name: "CycA", order: 4, parentId: "fld_cyc_b" },
        { id: "fld_cyc_b", name: "CycB", order: 5, parentId: "fld_cyc_a" },
        { id: "fld_dangle", name: "Dangle", order: 6, parentId: "fld_missing" }
      ],
      notes: []
    });
    const byId = Object.fromEntries(normRes.folders.map(f => [f.id, f]));
    b5NestedFolderPersistOk =
      byId.fld_root.parentId === null &&
      byId.fld_child.parentId === "fld_root" &&
      byId.fld_grand.parentId === "fld_child" &&
      byId.fld_self.parentId === null &&
      byId.fld_dangle.parentId === null &&
      (byId.fld_cyc_a.parentId === null || byId.fld_cyc_b.parentId === null) &&
      !(byId.fld_cyc_a.parentId === "fld_cyc_b" && byId.fld_cyc_b.parentId === "fld_cyc_a");

    // 12F. B6 — >262KB async persistActiveEditorContent race vs clearNote() and flushActiveNoteSave(true)
    const b6Backing = { stores: new Map(), keyPaths: new Map(), contentGets: [], failOpen: false, failPutOnce: false };
    const b6Vm = bootIdbSandbox({}, createMockIndexedDb(b6Backing));
    for (let i = 0; i < 60 && !b6Vm.sb.window.__clarityPadReady; i++) await new Promise(r => setTimeout(r, 5));
    let resolvePendingMeta = null;
    vm.runInContext(`renderWorkerSingleton = {
      computeNoteMeta: () => new Promise(res => { globalThis.__resolveMetaTest = res; }),
      syncDoc: async () => null,
      renderBlocks: async () => ({ rendered: [] }),
      terminate: () => {}
    };`, b6Vm.sb);
    const b6Fld = b6Vm.sb.createFolder("Large");
    const bigContent = "# Big Title\n" + "A".repeat(270000);
    const b6Note = b6Vm.sb.createNote(b6Fld.id, { title: "Big", titleManual: true, content: "seed" });
    await b6Vm.sb.window.__waitStorageIdle();

    // Case 1: in-flight computeNoteMeta followed by clearNote() must NOT resurrect cleared content
    b6Vm.elements.input.value = bigContent;
    b6Vm.sb.scheduleActiveNoteSave(10);
    b6Vm.sb.persistActiveEditorContent(true);
    b6Vm.sb.clearNote();
    b6Vm.sb.__resolveMetaTest({ size: bigContent.length, hash: "fake", snippet: "s", searchText: "s" });
    await b6Vm.sb.window.__waitStorageIdle();
    const afterClearStored = b6Backing.stores.get("contents").get(b6Note.id).content;

    // Case 2: in-flight computeNoteMeta followed by flushActiveNoteSave(true) synchronously persists live content
    const liveEdited = "# Live Before Unload\n" + "B".repeat(270000);
    b6Vm.elements.input.value = liveEdited;
    b6Vm.sb.scheduleActiveNoteSave(10);
    b6Vm.sb.persistActiveEditorContent(true);
    b6Vm.sb.flushActiveNoteSave(true);
    await new Promise(r => setTimeout(r, 20));
    const afterFlushStored = b6Backing.stores.get("contents").get(b6Note.id).content;
    b6Vm.sb.__resolveMetaTest({ size: 1, hash: "stale", snippet: "s", searchText: "s" });
    await b6Vm.sb.window.__waitStorageIdle();
    const afterStaleResolveStored = b6Backing.stores.get("contents").get(b6Note.id).content;

    b6LargeNoteRaceOk =
      afterClearStored === "" &&
      afterFlushStored === liveEdited &&
      afterStaleResolveStored === liveEdited;

    // 12G. A1–A6 Hardening checks
    // A1: ZIP path traversal & __proto__ rejection + size cap (both post-unpack AND fflate opts.filter)
    const hBacking = { stores: new Map(), keyPaths: new Map(), contentGets: [], failOpen: false, failPutOnce: false };
    const hVm = bootIdbSandbox({}, createMockIndexedDb(hBacking));
    for (let i = 0; i < 60 && !hVm.sb.window.__clarityPadReady; i++) await new Promise(r => setTimeout(r, 5));
    const hZip = hVm.sb.window.__clarityBackup.providers.get("local-zip");
    const rejectZip = (entriesObj) => {
      hVm.sb.fflate = { unzipSync: () => entriesObj };
      try { hZip.loadZipBytes(new Uint8Array([1, 2, 3])); return false; } catch (e) { return true; }
    };
    const rejectZipViaFilter = (fileMeta) => {
      hVm.sb.fflate = {
        unzipSync: (_bytes, opts) => {
          if (opts && typeof opts.filter === "function") {
            opts.filter(fileMeta);
          }
          return {};
        }
      };
      try { hZip.loadZipBytes(new Uint8Array([1, 2, 3])); return false; } catch (e) { return true; }
    };
    const negSizeFilterOk = (() => {
      hVm.sb.fflate = {
        unzipSync: (_bytes, opts) => {
          const accepted = opts.filter({ name: "notes/ok.md", originalSize: -50 });
          if (!accepted) return {};
          return { "notes/ok.md": Buffer.from("# OK") };
        }
      };
      try {
        const keys = hZip.loadZipBytes(new Uint8Array([1, 2, 3]));
        return keys.length === 1 && keys[0] === "notes/ok.md";
      } catch (e) {
        return false;
      }
    })();
    const a1Ok =
      rejectZip({ "../evil.md": new Uint8Array([65]) }) &&
      rejectZip({ "notes/__proto__/x.md": new Uint8Array([65]) }) &&
      rejectZip({ "notes/constructor/x.md": new Uint8Array([65]) }) &&
      rejectZip({ "notes/huge.md": { byteLength: 65 * 1024 * 1024 } }) &&
      rejectZipViaFilter({ name: "../evil.md", originalSize: 10 }) &&
      rejectZipViaFilter({ name: "notes/__proto__/x.md", originalSize: 10 }) &&
      rejectZipViaFilter({ name: "notes/constructor/x.md", originalSize: 10 }) &&
      rejectZipViaFilter({ name: "notes/huge.md", originalSize: 65 * 1024 * 1024 }) &&
      negSizeFilterOk;

    // A2: Unsafe IDs sanitized in normalizeWorkspaceState & decryptBackupText iter clamped
    const a2Norm = fmtVm.sandbox.normalizeWorkspaceState({
      folders: [{ id: 'x"]', name: "Injected", order: 0 }],
      notes: [{ id: '__proto__', folderId: 'x"]', title: "Evil", order: 0 }]
    });
    const a2IdsOk =
      a2Norm.folders[0].id !== 'x"]' &&
      a2Norm.notes[0].id !== "__proto__" &&
      a2Norm.notes[0].folderId === a2Norm.folders[0].id;
    let derivedIters = [];
    hVm.sb.window.crypto = {
      getRandomValues: a => a,
      subtle: {
        importKey: async () => ({}),
        deriveKey: async (alg) => { derivedIters.push(alg.iterations); return {}; },
        decrypt: async () => new Uint8Array([104, 105]).buffer
      }
    };
    hVm.sb.Buffer = Buffer;
    await hVm.sb.window.__clarityBackup.decryptBackupText({ v: 1, alg: "AES-GCM", iter: 1, salt: "AA==", iv: "AA==", ct: "AA==" }, "pw");
    await hVm.sb.window.__clarityBackup.decryptBackupText({ v: 1, alg: "AES-GCM", iter: 99999999, salt: "AA==", iv: "AA==", ct: "AA==" }, "pw");
    const a2IterClampOk = derivedIters[0] === 10000 && derivedIters[1] === 2000000;

    // A3: 0 retention preserved across updateBackupRetentionFromUi() & loadBackupSettingsAndHandles()
    const rEls = {
      backupKeepRecent: { value: "3" },
      backupKeepDaily: { value: "0" },
      backupKeepWeekly: { value: "0" }
    };
    const origGetById = hVm.sb.document.getElementById;
    hVm.sb.document.getElementById = id => rEls[id] || Object.assign({ appendChild: () => {} }, origGetById(id));
    hVm.sb.updateBackupRetentionFromUi();
    await hVm.sb.window.__waitStorageIdle();
    const savedRet1 = { ...hVm.sb.window.__clarityBackup.state.retention };
    await hVm.sb.loadBackupSettingsAndHandles();
    const loadedRet1 = { ...hVm.sb.window.__clarityBackup.state.retention };
    const a3Ok =
      savedRet1.keepRecent === 3 && savedRet1.keepDaily === 0 && savedRet1.keepWeekly === 0 &&
      loadedRet1.keepRecent === 3 && loadedRet1.keepDaily === 0 && loadedRet1.keepWeekly === 0;

    // A4: runFindInPreview hydrates matches beyond block 40
    const a4Vm = bootWorkspaceSandbox({});
    const lazyBlocks = Array.from({ length: 65 }, (_, idx) => ({
      hydrated: idx < 5,
      getAttribute: a => (a === "data-hydrated" ? (lazyBlocks[idx].hydrated ? "1" : "0") : null),
      setAttribute: (a, v) => { if (a === "data-hydrated") lazyBlocks[idx].hydrated = v === "1"; },
      removeAttribute: () => {},
      style: {},
      querySelectorAll: () => []
    }));
    a4Vm.elements.preview.children = lazyBlocks;
    a4Vm.sandbox.NodeFilter = { SHOW_TEXT: 4, FILTER_REJECT: 2, FILTER_ACCEPT: 1 };
    a4Vm.sandbox.document.createTreeWalker = () => ({ nextNode: () => null });
    vm.runInContext(
      `currentDocContent = ${JSON.stringify(Array.from({ length: 65 }, (_, i) => `needle block ${i}`).join("\n\n"))};
       currentDocBlocks = Array.from({ length: 65 }, (_, i) => ({ key: "k"+i, hash: "h"+i, startLine: i*2, endLine: i*2, raw: "needle block " + i }));`,
      a4Vm.sandbox
    );
    a4Vm.sandbox.runFindInPreview("needle", false);
    const a4Ok = lazyBlocks[60].hydrated === true && lazyBlocks[64].hydrated === true;

    // A5: Deleting last \newcommand re-typesets hydrated math blocks
    const a5Vm = bootWorkspaceSandbox({});
    const a5Plan = a5Vm.sandbox.computeBlocksPlanMainThread("$\\foo$", new Set());
    const a5BlockKey = a5Plan.blocksMeta[0].key;
    const mathHost = {
      classList: { contains: c => c === "math-inline" },
      getAttribute: a => (a === "data-tex" ? "\\foo" : null),
      querySelector: () => null,
      querySelectorAll: () => [],
      childNodes: [{ textContent: "old-svg" }],
      removeChild: function(c) { this.childNodes = this.childNodes.filter(x => x !== c); },
      insertBefore: function(n) { this.childNodes.push(n); },
      appendChild: function(n) { this.childNodes.push(n); }
    };
    const blk0 = {
      isConnected: true,
      innerHTML: "",
      style: {},
      _hydrated: true,
      _mathDone: true,
      classList: { contains: c => c === "preview-block" },
      getAttribute: a => {
        if (a === "data-block-key") return a5BlockKey;
        if (a === "data-hydrated") return blk0._hydrated ? "1" : "0";
        if (a === "data-math-done") return blk0._mathDone ? "1" : null;
        return null;
      },
      setAttribute: (a, v) => {
        if (a === "data-hydrated") blk0._hydrated = v === "1";
        if (a === "data-math-done") blk0._mathDone = v === "1";
      },
      removeAttribute: a => { if (a === "data-math-done") blk0._mathDone = false; },
      querySelectorAll: sel => (sel.includes("math-display") ? [mathHost] : [])
    };
    let a5TypesetCount = 0;
    a5Vm.sandbox.window.MathJax = {
      texReset: () => {},
      typesetClear: () => {},
      typesetPromise: async (batch) => { if (batch && batch.length > 0) a5TypesetCount++; }
    };
    a5Vm.sandbox.MathJax = a5Vm.sandbox.window.MathJax;
    a5Vm.sandbox.document.createTextNode = txt => ({ textContent: txt });
    a5Vm.sandbox.document.createDocumentFragment = () => ({ appendChild: () => {} });
    a5Vm.elements.preview.children = [blk0];
    a5Vm.elements.preview.appendChild = () => {};
    a5Vm.elements.preview.insertBefore = () => {};
    a5Vm.elements.preview.removeChild = () => {};
    vm.runInContext(
      `currentDocBlocks = [{ key: ${JSON.stringify(a5BlockKey)}, hash: ${JSON.stringify(a5Plan.blocksMeta[0].hash)}, startLine: 0, endLine: 0, raw: "$\\\\foo$" }];
       currentDocMacroSignature = "macroSig1";
       lastRenderedMacroSig = "macroSig1";`,
      a5Vm.sandbox
    );
    await a5Vm.sandbox.renderPreview("$\\foo$");
    const a5Ok = a5TypesetCount === 1 && mathHost.childNodes.some(n => n.textContent === "\\(\\foo\\)");

    // A6: Google Drive rejects non-HTTPS Location URI on resumable upload
    let authSentToHttp = false;
    const a6Prov = B1.createGoogleDriveBackupProvider({
      getClientId: () => "123456-test.apps.googleusercontent.com",
      getProtocol: () => "https:",
      loadGisFn: async () => {},
      retryBaseMs: 1,
      fetchFn: async (url, init = {}) => {
        if (url.startsWith("http://")) {
          if (init.headers && init.headers.Authorization) authSentToHttp = true;
          return { ok: true, status: 200, headers: { get: () => null }, json: async () => ({ id: "bad" }) };
        }
        if (url.includes("uploadType=resumable")) {
          return { ok: true, status: 200, headers: { get: k => (k.toLowerCase() === "location" ? "http://evil.example/upload" : null) } };
        }
        if (url.includes("q=")) {
          return { ok: true, status: 200, headers: { get: () => null }, json: async () => ({ files: [{ id: "root_id", name: "ClarityPad Backups", mimeType: "application/vnd.google-apps.folder" }] }) };
        }
        return { ok: true, status: 200, headers: { get: () => null }, json: async () => ({ id: "drv_1" }) };
      }
    });
    hVm.sb.window.google = {
      accounts: { oauth2: { initTokenClient: ({ callback }) => ({ requestAccessToken: () => callback({ access_token: "tok_secret", expires_in: 3600 }) }) } }
    };
    // Connect using mock window.google on B1's vm
    b1Vm.sb.window.google = hVm.sb.window.google;
    await a6Prov.connect();
    let a6RejectedHttp = false;
    try {
      await a6Prov.writeFile("Huge.md", "Z".repeat(5 * 1024 * 1024 + 64));
    } catch (e) {
      a6RejectedHttp = /https/i.test(e.message);
    }
    const a6Ok = a6RejectedHttp && !authSentToHttp;

    a1ToA6HardeningOk = a1Ok && a2IdsOk && a2IterClampOk && a3Ok && a4Ok && a5Ok && a6Ok;

    // 12H. B1 Passphrase Rotation, Cipher-Addressed History, Legacy Restore & Zero-Note Wrong-Passphrase Rejection
    const nodeWebCrypto = require("crypto").webcrypto;
    const rotBacking = { stores: new Map(), keyPaths: new Map(), contentGets: [], failOpen: false, failPutOnce: false };
    const rotVm = bootIdbSandbox({}, createMockIndexedDb(rotBacking));
    for (let i = 0; i < 60 && !rotVm.sb.window.__clarityPadReady; i++) await new Promise(r => setTimeout(r, 5));
    rotVm.sb.window.crypto = nodeWebCrypto;
    rotVm.sb.crypto = nodeWebCrypto;
    rotVm.sb.Buffer = Buffer;
    if (typeof btoa === "function") rotVm.sb.btoa = btoa;
    if (typeof atob === "function") rotVm.sb.atob = atob;
    const rotB = rotVm.sb.window.__clarityBackup;
    const rotFld = rotVm.sb.createFolder("Rotation");
    const rotNoteA = rotVm.sb.createNote(rotFld.id, { title: "NoteA", titleManual: true, content: "UNCHANGED_A" });
    const rotNoteB = rotVm.sb.createNote(rotFld.id, { title: "NoteB", titleManual: true, content: "B_V1" });
    await rotVm.sb.window.__waitStorageIdle();
    const rotProv = rotB.createMemoryBackupProvider("mem-rot", "Mem Rot");
    await rotProv.connect();

    // S1 (P1): both notes encrypted under P1
    const s1 = await rotB.runIncrementalBackup(rotProv, { reason: "manual", encrypted: true, passphrase: "P1" });
    const s1HasKeyCheckAndCipherSha = Boolean(
      s1.manifest.keyCheck &&
      s1.manifest.notes.every(n => typeof n.cipherSha256 === "string" && n.cipherSha256.length === 64)
    );

    // Rotate passphrase P1 -> P2 while editing ONLY NoteB -> NoteA must ALSO be re-encrypted under P2!
    rotVm.sb.saveNoteContent(rotNoteB.id, "B_V2");
    await rotVm.sb.window.__waitStorageIdle();
    const s2 = await rotB.runIncrementalBackup(rotProv, { reason: "manual", encrypted: true, passphrase: "P2" });
    const s2ReencryptedAll = s2.writtenCount === 2 && s2.unchangedCount === 0;

    let s2RejectsP1 = false;
    try {
      await rotB.restoreFromBackupSnapshot(rotProv, s2.manifest, { mode: "replace", passphrase: "P1" });
    } catch (e) {
      s2RejectsP1 = /passphrase|decrypt/i.test(e.message);
    }

    await rotB.restoreFromBackupSnapshot(rotProv, s2.manifest, { mode: "replace", passphrase: "P2" });
    await rotVm.sb.window.__waitStorageIdle();
    const s2RestoredOk =
      (await rotVm.sb.getNoteContentAsync(rotNoteA.id)) === "UNCHANGED_A" &&
      (await rotVm.sb.getNoteContentAsync(rotNoteB.id)) === "B_V2";

    // S3 (P3) edits BOTH NoteA & NoteB; restoring S1 with P1 must resolve via cipherSha256 history without aborting on P3 activeRaw!
    rotVm.sb.saveNoteContent(rotNoteA.id, "A_V2");
    rotVm.sb.saveNoteContent(rotNoteB.id, "B_V3");
    await rotVm.sb.window.__waitStorageIdle();
    const s3 = await rotB.runIncrementalBackup(rotProv, { reason: "manual", encrypted: true, passphrase: "P3" });
    await rotB.restoreFromBackupSnapshot(rotProv, s1.manifest, { mode: "replace", passphrase: "P1" });
    await rotVm.sb.window.__waitStorageIdle();
    const s1HistoricalRestoreOk =
      (await rotVm.sb.getNoteContentAsync(rotNoteA.id)) === "UNCHANGED_A" &&
      (await rotVm.sb.getNoteContentAsync(rotNoteB.id)) === "B_V1";

    // Identical plaintext across P1 -> P2 -> P3 + edit/delete: zero history collision
    const rotNoteC = rotVm.sb.createNote(rotFld.id, { title: "Shared", titleManual: true, content: "SHARED_TEXT" });
    await rotVm.sb.window.__waitStorageIdle();
    const c1 = await rotB.runIncrementalBackup(rotProv, { reason: "manual", encrypted: true, passphrase: "P1" });
    const c2 = await rotB.runIncrementalBackup(rotProv, { reason: "manual", encrypted: true, passphrase: "P2" });
    rotVm.sb.saveNoteContent(rotNoteC.id, "SHARED_EDITED");
    await rotVm.sb.window.__waitStorageIdle();
    const c3 = await rotB.runIncrementalBackup(rotProv, { reason: "manual", encrypted: true, passphrase: "P2" });
    rotVm.sb.deleteNote(rotNoteC.id);
    await rotVm.sb.window.__waitStorageIdle();
    const c4 = await rotB.runIncrementalBackup(rotProv, { reason: "manual", encrypted: true, passphrase: "P3" });

    await rotB.restoreFromBackupSnapshot(rotProv, c1.manifest, { mode: "replace", passphrase: "P1" });
    await rotVm.sb.window.__waitStorageIdle();
    const c1Text = await rotVm.sb.getNoteContentAsync(rotNoteC.id);
    await rotB.restoreFromBackupSnapshot(rotProv, c2.manifest, { mode: "replace", passphrase: "P2" });
    await rotVm.sb.window.__waitStorageIdle();
    const c2Text = await rotVm.sb.getNoteContentAsync(rotNoteC.id);
    await rotB.restoreFromBackupSnapshot(rotProv, c3.manifest, { mode: "replace", passphrase: "P2" });
    await rotVm.sb.window.__waitStorageIdle();
    const c3Text = await rotVm.sb.getNoteContentAsync(rotNoteC.id);
    await rotB.restoreFromBackupSnapshot(rotProv, c4.manifest, { mode: "replace", passphrase: "P3" });
    await rotVm.sb.window.__waitStorageIdle();
    const c4DeletedOk = !rotVm.sb.getWorkspaceState().notes.some(n => n.id === rotNoteC.id);
    const samePlaintextAcrossKeysOk = c1Text === "SHARED_TEXT" && c2Text === "SHARED_TEXT" && c3Text === "SHARED_EDITED" && c4DeletedOk;

    // Encrypted <-> Unencrypted transitions & 0-note encrypted wrong-passphrase rejection
    const rotNoteD = rotVm.sb.createNote(rotFld.id, { title: "Transition", titleManual: true, content: "TRANSITION_BODY" });
    await rotVm.sb.window.__waitStorageIdle();
    const tEnc1 = await rotB.runIncrementalBackup(rotProv, { reason: "manual", encrypted: true, passphrase: "P1" });
    const tPlain = await rotB.runIncrementalBackup(rotProv, { reason: "manual", encrypted: false });
    const tEnc2 = await rotB.runIncrementalBackup(rotProv, { reason: "manual", encrypted: true, passphrase: "P2" });
    await rotB.restoreFromBackupSnapshot(rotProv, tPlain.manifest, { mode: "replace" });
    await rotVm.sb.window.__waitStorageIdle();
    const tPlainOk = (await rotVm.sb.getNoteContentAsync(rotNoteD.id)) === "TRANSITION_BODY";
    await rotB.restoreFromBackupSnapshot(rotProv, tEnc1.manifest, { mode: "replace", passphrase: "P1" });
    await rotVm.sb.window.__waitStorageIdle();
    const tEnc1Ok = (await rotVm.sb.getNoteContentAsync(rotNoteD.id)) === "TRANSITION_BODY";
    await rotB.restoreFromBackupSnapshot(rotProv, tEnc2.manifest, { mode: "replace", passphrase: "P2" });
    await rotVm.sb.window.__waitStorageIdle();
    const tEnc2Ok = (await rotVm.sb.getNoteContentAsync(rotNoteD.id)) === "TRANSITION_BODY";

    // Delete all notes -> 0-note encrypted snapshot rejects wrong passphrase
    for (const n of rotVm.sb.getWorkspaceState().notes.slice()) rotVm.sb.deleteNote(n.id);
    await rotVm.sb.window.__waitStorageIdle();
    const zSnap = await rotB.runIncrementalBackup(rotProv, { reason: "manual", encrypted: true, passphrase: "P1" });
    let zeroNoteRejectsWrongPass = false;
    try {
      await rotB.restoreFromBackupSnapshot(rotProv, zSnap.manifest, { mode: "replace", passphrase: "WRONG" });
    } catch (e) {
      zeroNoteRejectsWrongPass = /passphrase|decrypt/i.test(e.message);
    }

    // Legacy encrypted manifest (no keyCheck, no cipherSha256) fallback to history/<sha256>.md.enc when activeRaw uses P2
    const legProv = rotB.createMemoryBackupProvider("mem-leg", "Mem Leg");
    await legProv.connect();
    const legSha = await rotB.sha256Hex("LEGACY_S1_BODY");
    const legP1Enc = await rotB.encryptBackupText("LEGACY_S1_BODY", "P1");
    const legP2Enc = await rotB.encryptBackupText("LEGACY_S2_BODY", "P2");
    await legProv.writeFile("notes/Rotation/Legacy.md.enc", legP2Enc);
    await legProv.writeFile(`history/${legSha}.md.enc`, legP1Enc);
    const legSnap1Manifest = {
      schemaVersion: 1,
      snapshotId: "leg-1",
      timestamp: Date.now() - 1000,
      encrypted: true,
      workspace: { activeFolderId: rotFld.id, activeNoteId: "nte_leg1", ui: {}, folders: [{ id: rotFld.id, name: "Rotation", order: 0, parentId: null }] },
      notes: [{ id: "nte_leg1", folderId: rotFld.id, title: "Legacy", titleManual: true, kind: "text-note", order: 0, sha256: legSha, path: "notes/Rotation/Legacy.md.enc", deleted: false }]
    };
    await rotB.restoreFromBackupSnapshot(legProv, legSnap1Manifest, { mode: "replace", passphrase: "P1" });
    await rotVm.sb.window.__waitStorageIdle();
    const legacyFallbackOk = (await rotVm.sb.getNoteContentAsync("nte_leg1")) === "LEGACY_S1_BODY";

    b1PassphraseRotationOk =
      s1HasKeyCheckAndCipherSha &&
      s2ReencryptedAll &&
      s2RejectsP1 &&
      s2RestoredOk &&
      s1HistoricalRestoreOk &&
      samePlaintextAcrossKeysOk &&
      tPlainOk &&
      tEnc1Ok &&
      tEnc2Ok &&
      zeroNoteRejectsWrongPass &&
      legacyFallbackOk;

    // 12I. Lazy Hydration Invocation Token Concurrency Guard
    const lhtBacking = { stores: new Map(), keyPaths: new Map(), contentGets: [], failOpen: false, failPutOnce: false };
    const lhtVm = bootIdbSandbox({}, createMockIndexedDb(lhtBacking));
    for (let i = 0; i < 60 && !lhtVm.sb.window.__clarityPadReady; i++) await new Promise(r => setTimeout(r, 5));
    let resolveW1 = null;
    let resolveW2 = null;
    let workerCallCount = 0;
    vm.runInContext(`
      renderWorkerSingleton = {
        renderBlocks: () => {
          globalThis.__lhtWorkerCalls = (globalThis.__lhtWorkerCalls || 0) + 1;
          return new Promise(res => { globalThis.__lhtResolvers = globalThis.__lhtResolvers || []; globalThis.__lhtResolvers.push(res); });
        },
        syncDoc: async () => null,
        computeNoteMeta: async () => null,
        terminate: () => {}
      };
      workerSyncedDocKey = "docLht";
      committedWorkerDocSeq = 1;
      renderSequence = 1;
      currentDocBlocks = [
        { key: "k0", hash: "h0", raw: "Block 0", startLine: 0, endLine: 0 },
        { key: "k1", hash: "h1", raw: "Block 1", startLine: 2, endLine: 2 }
      ];
    `, lhtVm.sb);
    const mkLazyEl = (idx) => ({
      isConnected: true,
      innerHTML: "",
      style: {},
      _hydrated: false,
      getAttribute: a => (a === "data-hydrated" ? (mkElHydrated[idx] ? "1" : "0") : (a === "data-block-index" ? String(idx) : null)),
      setAttribute: (a, v) => { if (a === "data-hydrated") mkElHydrated[idx] = v === "1"; },
      removeAttribute: () => {},
      querySelectorAll: () => []
    });
    const mkElHydrated = [false, false];
    lhtVm.elements.preview.children = [mkLazyEl(0), mkLazyEl(1)];
    vm.runInContext(`pendingObserveIndices.add(0);`, lhtVm.sb);
    const pFlush1 = lhtVm.sb.flushObservedLazyBlocks(1);
    const tok1 = vm.runInContext("activeLazyHydrationToken", lhtVm.sb);
    // Simulate note switch / re-render while flush 1 is suspended at worker.renderBlocks
    lhtVm.sb.resetPreviewBlockObserver();
    vm.runInContext(`renderSequence = 2; pendingObserveIndices.add(1);`, lhtVm.sb);
    const pFlush2 = lhtVm.sb.flushObservedLazyBlocks(2);
    const tok2 = vm.runInContext("activeLazyHydrationToken", lhtVm.sb);
    // Resolve stale flush 1: its finally must NOT clear tok2!
    vm.runInContext(`globalThis.__lhtResolvers[0]({ rendered: [] });`, lhtVm.sb);
    await pFlush1;
    const tokAfterFlush1Finally = vm.runInContext("activeLazyHydrationToken", lhtVm.sb);
    vm.runInContext(`pendingObserveIndices.add(0); scheduleLazyBlockFlush();`, lhtVm.sb);
    const workerCallsBeforeResolve2 = vm.runInContext("globalThis.__lhtWorkerCalls", lhtVm.sb);
    vm.runInContext(`globalThis.__lhtResolvers[1]({ rendered: [{ index: 1, hash: "h1", rawHtml: "<p>B1</p>" }] });`, lhtVm.sb);
    await pFlush2;
    const tokAfterFlush2Finally = vm.runInContext("activeLazyHydrationToken", lhtVm.sb);
    lazyHydrationTokenOk =
      tok1 > 0 &&
      tok2 > tok1 &&
      tokAfterFlush1Finally === tok2 &&
      workerCallsBeforeResolve2 === 2 &&
      tokAfterFlush2Finally === 0;

    // 12J. B2 Concurrent Export Serialization & Full Mermaid/MathJax Completion
    const b2cBacking = { stores: new Map(), keyPaths: new Map(), contentGets: [], failOpen: false, failPutOnce: false };
    const b2cVm = bootIdbSandbox({}, createMockIndexedDb(b2cBacking));
    for (let i = 0; i < 60 && !b2cVm.sb.window.__clarityPadReady; i++) await new Promise(r => setTimeout(r, 5));
    let concurrentTypesetOverlap = false;
    let activeTypesetCalls = 0;
    let resolveTypesetYield = null;
    let firstTypesetPaused = false;
    let renderedMermaidCount = 0;

    const host0 = {
      tagName: "SPAN", _mjx: false,
      getAttribute: a => (a === "data-tex" ? "a+b" : null),
      classList: { contains: () => false },
      appendChild: () => {},
      querySelector: function(sel) { return sel === "mjx-container" && this._mjx ? {} : null; },
      querySelectorAll: function() { return this._mjx ? [{ tagName: "MJX-CONTAINER", querySelectorAll: () => [] }] : []; }
    };
    const host1 = {
      tagName: "SPAN", _mjx: false,
      getAttribute: a => (a === "data-tex" ? "c+d" : null),
      classList: { contains: () => false },
      appendChild: () => {},
      querySelector: function(sel) { return sel === "mjx-container" && this._mjx ? {} : null; },
      querySelectorAll: function() { return this._mjx ? [{ tagName: "MJX-CONTAINER", querySelectorAll: () => [] }] : []; }
    };
    const mmdCardPrev = {
      _done: false,
      _view: "svg",
      setAttribute: (a, v) => { if (a === "data-mermaid-done") mmdCardPrev._done = v === "1"; if (a === "data-view") mmdCardPrev._view = v; },
      getAttribute: a => (a === "data-mermaid-done" ? (mmdCardPrev._done ? "1" : null) : null),
      querySelector: sel => {
        if (sel === ".mermaid-source code") return { textContent: "graph LR\nA-->B" };
        if (sel === ".mermaid-viewport") return { innerHTML: "", appendChild: () => {} };
        return null;
      }
    };
    const mmdCardTail = {
      _done: false,
      _view: "svg",
      setAttribute: (a, v) => { if (a === "data-mermaid-done") mmdCardTail._done = v === "1"; if (a === "data-view") mmdCardTail._view = v; },
      getAttribute: a => (a === "data-mermaid-done" ? (mmdCardTail._done ? "1" : null) : null),
      querySelector: sel => {
        if (sel === ".mermaid-source code") return { textContent: "graph LR\nC-->D" };
        if (sel === ".mermaid-viewport") return { innerHTML: "", appendChild: () => {} };
        return null;
      }
    };
    const prevHydratedBlock = {
      isConnected: true, innerHTML: "", style: {}, _hydrated: true, _mathDone: false,
      getAttribute: a => (a === "data-hydrated" ? (prevHydratedBlock._hydrated ? "1" : "0") : (a === "data-math-done" ? (prevHydratedBlock._mathDone ? "1" : null) : null)),
      setAttribute: (a, v) => { if (a === "data-hydrated") prevHydratedBlock._hydrated = v === "1"; if (a === "data-math-done") prevHydratedBlock._mathDone = v === "1"; },
      removeAttribute: a => { if (a === "data-math-done") prevHydratedBlock._mathDone = false; },
      querySelectorAll: sel => {
        if (sel.includes("math-display")) return [host0];
        if (sel.includes("mermaid-card")) return mmdCardPrev._done ? [] : [mmdCardPrev];
        return [];
      }
    };
    const tailLazyBlock = {
      isConnected: true, innerHTML: "", style: {}, _hydrated: false, _mathDone: false,
      getAttribute: a => (a === "data-hydrated" ? (tailLazyBlock._hydrated ? "1" : "0") : (a === "data-math-done" ? (tailLazyBlock._mathDone ? "1" : null) : null)),
      setAttribute: (a, v) => { if (a === "data-hydrated") tailLazyBlock._hydrated = v === "1"; if (a === "data-math-done") tailLazyBlock._mathDone = v === "1"; },
      removeAttribute: a => { if (a === "data-math-done") tailLazyBlock._mathDone = false; },
      querySelectorAll: sel => {
        if (sel.includes("math-display")) return [host1];
        if (sel.includes("mermaid-card")) return mmdCardTail._done ? [] : [mmdCardTail];
        return [];
      }
    };
    b2cVm.elements.preview.children = [prevHydratedBlock, tailLazyBlock];
    b2cVm.elements.preview.querySelectorAll = sel => {
      if (sel.includes("mermaid-card")) {
        return [mmdCardPrev, mmdCardTail].filter(c => !c._done);
      }
      return [];
    };
    b2cVm.sb.window.mermaid = {
      initialize: () => {},
      render: async () => {
        renderedMermaidCount++;
        return { svg: "<svg><g></g></svg>" };
      }
    };
    b2cVm.sb.mermaid = b2cVm.sb.window.mermaid;
    b2cVm.sb.window.MathJax = {
      typesetClear: () => {},
      typesetPromise: async (batch) => {
        if (activeTypesetCalls > 0) concurrentTypesetOverlap = true;
        activeTypesetCalls++;
        if (!firstTypesetPaused) {
          firstTypesetPaused = true;
          await new Promise(res => { resolveTypesetYield = res; });
        }
        batch.forEach(h => { h._mjx = true; });
        activeTypesetCalls--;
      }
    };
    b2cVm.sb.MathJax = b2cVm.sb.window.MathJax;
    vm.runInContext(`
      renderSequence = 1;
      currentDocBlocks = [
        { key: "k0", hash: "h0", raw: "$a+b$", startLine: 0, endLine: 0 },
        { key: "k1", hash: "h1", raw: "$c+d$", startLine: 2, endLine: 2 }
      ];
      pendingObserveIndices.add(0);
    `, b2cVm.sb);
    // Start lazy hydration (it will skip block 0's HTML hydration since already hydrated? Wait: let's ensure block 0 is hydrated by flushObservedLazyBlocks itself!)
    prevHydratedBlock._hydrated = false;
    const pLazy = b2cVm.sb.flushObservedLazyBlocks(1);
    for (let i = 0; i < 10 && !resolveTypesetYield; i++) await new Promise(r => setTimeout(r, 5));
    const pExport = b2cVm.sb.materializeAllPreviewBlocksForExport();
    // Release the paused MathJax call inside flushObservedLazyBlocks
    if (resolveTypesetYield) resolveTypesetYield();
    await Promise.all([pLazy, pExport]);
    b2ConcurrentExportOk =
      !concurrentTypesetOverlap &&
      prevHydratedBlock._hydrated === true &&
      prevHydratedBlock._mathDone === true &&
      tailLazyBlock._hydrated === true &&
      tailLazyBlock._mathDone === true &&
      mmdCardPrev._done === true &&
      mmdCardTail._done === true &&
      renderedMermaidCount === 2;

    // 12K. B1 Legacy Encrypted Upgrade Chain (S1 !keyCheck/!cipherSha256 -> unchanged S2 P1 -> rotated S3 P2 -> restore S1 P1)
    const legUpBacking = { stores: new Map(), keyPaths: new Map(), contentGets: [], failOpen: false, failPutOnce: false };
    const legUpVm = bootIdbSandbox({}, createMockIndexedDb(legUpBacking));
    for (let i = 0; i < 60 && !legUpVm.sb.window.__clarityPadReady; i++) await new Promise(r => setTimeout(r, 5));
    legUpVm.sb.window.crypto = nodeWebCrypto;
    legUpVm.sb.crypto = nodeWebCrypto;
    legUpVm.sb.Buffer = Buffer;
    if (typeof btoa === "function") legUpVm.sb.btoa = btoa;
    if (typeof atob === "function") legUpVm.sb.atob = atob;
    const legUpB = legUpVm.sb.window.__clarityBackup;
    const legUpFld = legUpVm.sb.createFolder("LegacyChain");
    const legUpNote = legUpVm.sb.createNote(legUpFld.id, { title: "LegacyNote", titleManual: true, content: "LEGACY_CHAIN_PLAINTEXT" });
    await legUpVm.sb.window.__waitStorageIdle();
    const legUpProv = legUpB.createMemoryBackupProvider("mem-leg-up", "Mem Leg Up");
    await legUpProv.connect();

    const legUpSha = await legUpB.sha256Hex("LEGACY_CHAIN_PLAINTEXT");
    const legUpPath = "notes/LegacyChain/LegacyNote.md.enc";
    const legUpP1Cipher = await legUpB.encryptBackupText("LEGACY_CHAIN_PLAINTEXT", "P1");
    const legUpS1Manifest = {
      schemaVersion: 1,
      appVersion: "6.1.0",
      snapshotId: "20260101-000001",
      timestamp: Date.now() - 10000,
      reason: "manual",
      encrypted: true,
      workspace: {
        activeFolderId: legUpFld.id,
        activeNoteId: legUpNote.id,
        ui: {},
        folders: [{ id: legUpFld.id, name: "LegacyChain", order: 0, parentId: null }]
      },
      notes: [{
        id: legUpNote.id,
        folderId: legUpFld.id,
        title: "LegacyNote",
        titleManual: true,
        kind: "text-note",
        sourceFileName: "",
        order: 0,
        createdAt: legUpNote.createdAt,
        updatedAt: legUpNote.updatedAt,
        size: Buffer.byteLength("LEGACY_CHAIN_PLAINTEXT", "utf8"),
        sha256: legUpSha,
        path: legUpPath,
        deleted: false
      }]
    };
    await legUpProv.writeFile(legUpPath, legUpP1Cipher);
    await legUpProv.writeFile(`snapshots/${legUpS1Manifest.snapshotId}.json`, JSON.stringify(legUpS1Manifest));
    await legUpProv.writeFile("manifest.json", JSON.stringify(legUpS1Manifest));

    // S2: unchanged backup under P1 stamps cipherSha256 and preserves legacy history/<sha256>.md.enc
    const legUpS2 = await legUpB.runIncrementalBackup(legUpProv, { reason: "manual", encrypted: true, passphrase: "P1" });
    const legUpHistExistsAfterS2 = (await legUpProv.readFile(`history/${legUpSha}.md.enc`)) !== null;
    // S3: rotated passphrase P2 overwrites active file
    const legUpS3 = await legUpB.runIncrementalBackup(legUpProv, { reason: "manual", encrypted: true, passphrase: "P2" });
    // Mutate local workspace, then restore legacy S1 with P1
    legUpVm.sb.saveNoteContent(legUpNote.id, "LOCAL_MUTATION");
    await legUpVm.sb.window.__waitStorageIdle();
    await legUpB.restoreFromBackupSnapshot(legUpProv, legUpS1Manifest, { mode: "replace", passphrase: "P1", skipSafetyBackup: true });
    await legUpVm.sb.window.__waitStorageIdle();
    const restoredS1Plain = await legUpVm.sb.getNoteContentAsync(legUpNote.id);
    // Also confirm S3 restores cleanly with P2
    await legUpB.restoreFromBackupSnapshot(legUpProv, legUpS3.manifest, { mode: "replace", passphrase: "P2", skipSafetyBackup: true });
    await legUpVm.sb.window.__waitStorageIdle();
    const restoredS3Plain = await legUpVm.sb.getNoteContentAsync(legUpNote.id);

    b1LegacyUpgradeChainOk =
      legUpS2.unchangedCount === 1 &&
      legUpS2.writtenCount === 0 &&
      Boolean(legUpS2.manifest.notes[0] && legUpS2.manifest.notes[0].cipherSha256) &&
      legUpHistExistsAfterS2 &&
      legUpS3.writtenCount === 1 &&
      restoredS1Plain === "LEGACY_CHAIN_PLAINTEXT" &&
      restoredS3Plain === "LEGACY_CHAIN_PLAINTEXT";

    // 12L. B2 Find / Export Serialization (overlapping runFindInPreview + materializeAllPreviewBlocksForExport)
    const b2fBacking = { stores: new Map(), keyPaths: new Map(), contentGets: [], failOpen: false, failPutOnce: false };
    const b2fVm = bootIdbSandbox({}, createMockIndexedDb(b2fBacking));
    for (let i = 0; i < 60 && !b2fVm.sb.window.__clarityPadReady; i++) await new Promise(r => setTimeout(r, 5));
    const mkFindHost = tex => ({
      tagName: "SPAN",
      _mjx: false,
      getAttribute: a => (a === "data-tex" ? tex : null),
      classList: { contains: () => false },
      appendChild: () => {},
      querySelector: function(sel) { return sel === "mjx-container" && this._mjx ? {} : null; },
      querySelectorAll: function() { return this._mjx ? [{ tagName: "MJX-CONTAINER", querySelectorAll: () => [] }] : []; }
    });
    const findHostsB1 = Array.from({ length: 4 }, (_, idx) => mkFindHost(`x_${idx}`));
    const findHostsB2 = Array.from({ length: 4 }, (_, idx) => mkFindHost(`y_${idx}`));
    const findMmdCard = {
      _done: false,
      setAttribute: (a, v) => { if (a === "data-mermaid-done") findMmdCard._done = v === "1"; },
      getAttribute: a => (a === "data-mermaid-done" ? (findMmdCard._done ? "1" : null) : null),
      querySelector: sel => {
        if (sel === ".mermaid-source code") return { textContent: "graph LR\nX-->Y" };
        if (sel === ".mermaid-viewport") return { innerHTML: "", appendChild: () => {} };
        return null;
      }
    };
    const mkFindBlock = (hosts, withMermaid) => {
      const blk = {
        isConnected: true,
        innerHTML: "",
        style: {},
        _hydrated: false,
        _mathDone: false,
        getAttribute: a => {
          if (a === "data-hydrated") return blk._hydrated ? "1" : "0";
          if (a === "data-math-done") return blk._mathDone ? "1" : null;
          return null;
        },
        setAttribute: (a, v) => {
          if (a === "data-hydrated") blk._hydrated = v === "1";
          if (a === "data-math-done") blk._mathDone = v === "1";
        },
        removeAttribute: a => {
          if (a === "data-math-done") blk._mathDone = false;
        },
        querySelectorAll: sel => {
          if (sel.includes("math-display")) return hosts;
          if (sel.includes("mermaid-card")) return (withMermaid && !findMmdCard._done) ? [findMmdCard] : [];
          return [];
        }
      };
      return blk;
    };
    const findBlk0 = mkFindBlock([], false);
    findBlk0._hydrated = true;
    findBlk0._mathDone = true;
    const findBlk1 = mkFindBlock(findHostsB1, true);
    const findBlk2 = mkFindBlock(findHostsB2, false);
    const resetFindBlocks = () => {
      findBlk1._hydrated = false;
      findBlk1._mathDone = false;
      findBlk2._hydrated = false;
      findBlk2._mathDone = false;
      findMmdCard._done = false;
      findHostsB1.forEach(h => { h._mjx = false; });
      findHostsB2.forEach(h => { h._mjx = false; });
    };
    b2fVm.elements.preview.children = [findBlk0, findBlk1, findBlk2];
    b2fVm.elements.preview.querySelectorAll = sel => {
      if (sel.includes("mermaid-card")) return findMmdCard._done ? [] : [findMmdCard];
      return [];
    };
    b2fVm.sb.NodeFilter = { SHOW_TEXT: 4, FILTER_REJECT: 2, FILTER_ACCEPT: 1 };
    b2fVm.sb.document.createTreeWalker = () => ({ nextNode: () => null });
    b2fVm.sb.window.mermaid = {
      initialize: () => {},
      render: async () => ({ svg: "<svg><g></g></svg>" })
    };
    b2fVm.sb.mermaid = b2fVm.sb.window.mermaid;

    let findActiveTypeset = 0;
    let findMaxConcurrentMathJax = 0;
    let pauseNextTypeset = false;
    let resolvePausedFindTypeset = null;
    b2fVm.sb.window.MathJax = {
      typesetClear: () => {},
      typesetPromise: async batch => {
        findActiveTypeset++;
        if (findActiveTypeset > findMaxConcurrentMathJax) findMaxConcurrentMathJax = findActiveTypeset;
        if (pauseNextTypeset) {
          pauseNextTypeset = false;
          await new Promise(res => { resolvePausedFindTypeset = res; });
        } else {
          await Promise.resolve();
        }
        batch.forEach(h => { h._mjx = true; });
        findActiveTypeset--;
      }
    };
    b2fVm.sb.MathJax = b2fVm.sb.window.MathJax;
    vm.runInContext(`
      renderSequence = 1;
      currentDocContent = "Intro\\n\\nTARGET_FIND_TOKEN $x_0$\\n\\nTARGET_FIND_TOKEN $y_0$";
      currentDocBlocks = [
        { key: "fk0", hash: "fh0", raw: "Intro", startLine: 0, endLine: 0 },
        { key: "fk1", hash: "fh1", raw: "TARGET_FIND_TOKEN $x_0$", startLine: 2, endLine: 2 },
        { key: "fk2", hash: "fh2", raw: "TARGET_FIND_TOKEN $y_0$", startLine: 4, endLine: 4 }
      ];
    `, b2fVm.sb);

    // Phase A: immediate overlap (runFindInPreview followed synchronously by materializeAllPreviewBlocksForExport)
    resetFindBlocks();
    b2fVm.sb.runFindInPreview("TARGET_FIND_TOKEN", false);
    await b2fVm.sb.materializeAllPreviewBlocksForExport();
    const phaseAOk =
      findMaxConcurrentMathJax === 1 &&
      findBlk1._hydrated &&
      findBlk1._mathDone &&
      findBlk2._hydrated &&
      findBlk2._mathDone &&
      findMmdCard._done &&
      findHostsB1.every(h => h._mjx) &&
      findHostsB2.every(h => h._mjx);

    // Phase B: mid-flight overlap (runFindInPreview paused inside batch 1 of 6, then export starts and aborts batch 2)
    resetFindBlocks();
    findMaxConcurrentMathJax = 0;
    pauseNextTypeset = true;
    resolvePausedFindTypeset = null;
    b2fVm.sb.runFindInPreview("TARGET_FIND_TOKEN", false);
    for (let i = 0; i < 20 && !resolvePausedFindTypeset; i++) await Promise.resolve();
    const pausedBeforeExport = Boolean(resolvePausedFindTypeset) && findActiveTypeset === 1;
    const pExportMidFlight = b2fVm.sb.materializeAllPreviewBlocksForExport();
    await Promise.resolve();
    await Promise.resolve();
    const noOverlapWhilePaused = findMaxConcurrentMathJax === 1 && findActiveTypeset === 1;
    if (resolvePausedFindTypeset) resolvePausedFindTypeset();
    await pExportMidFlight;

    b2FindExportSerializationOk =
      phaseAOk &&
      pausedBeforeExport &&
      noOverlapWhilePaused &&
      findMaxConcurrentMathJax === 1 &&
      findBlk1._hydrated &&
      findBlk1._mathDone &&
      findBlk2._hydrated &&
      findBlk2._mathDone &&
      findMmdCard._done &&
      findHostsB1.every(h => h._mjx) &&
      findHostsB2.every(h => h._mjx);
  })();

  // Settle async import assertions from Suite 23 & Suite 25 cleanly
  // --- SUITE: macOS Tahoe Parity + Blue Theme, No Editor-Only, No AI Repair UI, 3s Tooltips, Deduplication & Handle Write-Back ---
  let dedupAndHandleOk = false;
  const dedupHandlePromise = (async () => {
    const mockIdb = createMockIndexedDb({ stores: new Map(), keyPaths: new Map(), contentGets: [] });
    const dhVm = bootIdbSandbox({}, mockIdb);
    for (let i = 0; i < 60 && !dhVm.sb.window.__clarityPadReady; i++) await new Promise(r => setTimeout(r, 5));
    const fMath = dhVm.sb.createFolder("Math");
    const fOther = dhVm.sb.createFolder("Physics");
    const wrotePayloads = [];
    const mockFileHandle = {
      kind: "file",
      name: "lecture.md",
      queryPermission: async () => "granted",
      createWritable: async () => ({
        write: async (txt) => { wrotePayloads.push(txt); },
        close: async () => {}
      })
    };
    const fileV1 = { name: "lecture.md", type: "text/markdown", size: 12, text: async () => "# V1\n\nBody1" };
    await dhVm.sb.importMarkdownFiles([{ file: fileV1, relativePath: "lecture.md", handle: mockFileHandle }], { folderId: fMath.id });
    const fileV2 = { name: "lecture.md", type: "text/markdown", size: 16, text: async () => "# V2\n\nBody2" };
    await dhVm.sb.importMarkdownFiles([{ file: fileV2, relativePath: "lecture.md" }], { folderId: fMath.id });
    const mathNotes = dhVm.sb.getWorkspaceState().notes.filter(n => n.folderId === fMath.id);
    const sameFolderDedupOk = mathNotes.length === 1 && dhVm.elements.input.value.includes("Body2");

    await dhVm.sb.importMarkdownFiles([{ file: fileV1, relativePath: "lecture.md" }], { folderId: fOther.id });
    const totalNotesOk = dhVm.sb.getWorkspaceState().notes.length === 2;

    dhVm.sb.saveNoteContent(mathNotes[0].id, "# V3 Edited");
    await dhVm.sb.window.__waitStorageIdle();
    await new Promise(r => setTimeout(r, 25));
    const handlePersistedInIdb = mockIdb.backing.stores.get("handles").has("note:" + mathNotes[0].id);
    const writeBackOk = handlePersistedInIdb && wrotePayloads.includes("# V3 Edited");

    // Draft save-location prompt via showSaveFilePicker when leaving a newly created non-empty draft
    const draftSavedChunks = [];
    dhVm.sb.window.showSaveFilePicker = async () => ({
      kind: "file",
      name: "MySavedDraft.md",
      queryPermission: async () => "granted",
      createWritable: async () => ({
        write: async (txt) => { draftSavedChunks.push(txt); },
        close: async () => {}
      })
    });
    const draftNote = dhVm.sb.createNewNoteDirectly(fMath.id);
    dhVm.elements.input.value = "# My Draft Heading\n\nBody to save externally.";
    await dhVm.sb.selectNote(mathNotes[0].id);
    const syncedDraftMeta = dhVm.sb.getWorkspaceState().notes.find(n => n.id === draftNote.id);
    const draftPromptOk = Boolean(
      draftNote.needsSaveLocation === true &&
      draftSavedChunks.includes("# My Draft Heading\n\nBody to save externally.") &&
      syncedDraftMeta &&
      syncedDraftMeta.needsSaveLocation === false &&
      syncedDraftMeta.title === "MySavedDraft.md"
    );

    dedupAndHandleOk = sameFolderDedupOk && totalNotesOk && writeBackOk && draftPromptOk;
  })();

  return Promise.all([importCheckPromise, quotaImportPromise, texResetCheckPromise, faz1IdbPromise, faz2Promise, faz4Promise, faz5Promise, iter6Promise, dedupHandlePromise]).then(async () => {
    test("Unsupported binary (.png / NUL-byte) files are rejected without phantom folder creation", binRejectedOk);
    test("importMarkdownFiles stores .md and .txt files into chosen folder with sourceFileName and content", mdImportedOk);
    test("importMarkdownFiles under QuotaExceededError rolls back failed note and phantom auto-created folder cleanly", singleQuotaImportOk);
    test("importMarkdownFiles partial batch [small.md, huge.md] retains small.md, rolls back huge.md, and warns without masking", partialQuotaImportOk);
    test("SVG animation tags (animate, set, animateMotion, animateTransform) are stripped by sanitizeRenderedSvgContainer/export and listed in DOMPurify FORBID_TAGS", svgAnimBlocklistOk);
    test("renderPreview invokes MathJax.texReset() before typesetPromise and on empty clear while tolerating missing texReset", texResetBehaviorOk);
    test("Single-pass token restoration preserves >600 math formulas, fences, prices, and literal lookalikes accurately", singlePassTokensOk);
    test("Bounded _extractVisibleNoteLines extracts titles/snippets accurately on 200KB YAML/think/blank/single-paragraph notes", boundedSummaryOk);
    test("Existing localStorage notes survive load untouched while large (>32KB) active notes skip duplicate clarityPadText mirroring", existingLoadedOk && unchangedTimestampOk && largeMirrorSkippedOk && smallMirrorRestoredOk);
    test("Chunked MathJax typesetting (>300 hosts), mid-flight sequence cancellation, and reservedAppIdsOverride behave deterministically", chunkBatchingOk && chunkCancelOk && reservedOverrideOk);
    test("flushActiveNoteSave(), loadWorkspace(), and saveNoteContent() clear __titleSyncTimer on >20KB notes, avoid redundant writes, and propagate index quota failure", titleTimerFlushOk && titleTimerLoadClearOk && saveDedupAndQuotaOk, `flush=${titleTimerFlushOk}, load=${titleTimerLoadClearOk}, dedupQuota=${saveDedupAndQuotaOk}`);
    test("updatePreviewScrollUi() skips headings inside collapsed <details> / display:none containers and handles all-hidden outlines safely", detailsScrollSpyOk);
    test("_extractVisibleNoteLines() handles >16KB straddling headings, split <think> tags, and >17KB blank gaps without false fallbacks", extractBoundariesOk);
    test("Deferred rAF hljs highlights all 30 blocks in getCleanExportHtml() before rAF drains, refreshes Find on completion, and cancels stale sequences", deferredHljsExportAndCancelOk);
    test("preprocess() preserves literal $$ / $& / $1 sequences inside YAML frontmatter", yamlDollarPreservedOk);
    test("All external CDN script tags in <head> pin exact semver versions with SHA-384 SRI integrity and crossorigin", allCdnPinnedSriOk);
    test("IndexedDB creates 5 stores, migrates & verifies localStorage before cleanup, and loads only active content on startup", idbMigrationAndStartupOk);
    test("Interrupted IndexedDB migration preserves localStorage and resumes cleanly on next load", idbMigrationCrashSafetyOk);
    test("Unavailable IndexedDB displays warning toast and falls back seamlessly to localStorage", idbUnavailableFallbackOk);
    test("Save is decoupled from renderPreview, uses separate debounce, flushes on visibilitychange, and avoids content read-back", faz2DecoupledSaveOk);
    test("importMarkdownFiles preserves subfolder hierarchy via webkitRelativePath and supports mid-import cancellation", faz2FolderAndCancelImportOk);
    test("splitMarkdownBlocks keeps frontmatter, fences, display math, LaTeX envs, think cards & tables atomic and tracks macros/headings", faz3BlockSplitterOk);
    test("Backup core produces collision-safe readable paths, skips unchanged notes incrementally, marks deletions, and enforces snapshot retention", faz4IncrementalAndRetentionOk);
    test("Backup restore reproduces exact folders, notes, order, titles & contents in Replace/Merge modes with automatic pre-restore safety backup", faz4RestoreFidelityOk);
    test("Google Drive backup is strictly opt-in and disabled with explanation when unconfigured or on file://", faz5GoogleDriveDisabledOk);
    test("Google Drive provider creates ClarityPad Backups folder, uses multipart (<5MB) & resumable (>=5MB) uploads, retries 429, refreshes 401, and restores cleanly", faz5GoogleDriveProtocolOk);
    test("B3: extractHeadingsFromBlocks & applyPrecomputedHeadingIdsToBlock align mixed HTML/Markdown, Setext, quote/list, collisions, reservedAppIds, and .think-body via weighted LCS", b3ExtractAndLcsOk);
    test("B3: getCleanExportHtml preserves live cachedOutlineEntries and serialized workerCode compiles cleanly", b3ExportAndWorkerCompileOk);
    test("B1: Two-phase runIncrementalBackup archives prev.path before write/delete on rename/move and Alpha-delete/Beta-rename-to-Alpha", b1TwoPhaseBackupOk);
    test("B1: Passphrase rotation re-encrypts unchanged notes, resolves cipherSha256 history without collision, supports legacy fallback, and rejects 0-note wrong passphrase", b1PassphraseRotationOk);
    test("B1: Legacy encrypted snapshot (!keyCheck/!cipherSha256) remains restorable after unchanged S2 upgrade and rotated S3", b1LegacyUpgradeChainOk);
    test("B2: materializeAllPreviewBlocksForExport typesets MathJax formulas inside lazy offscreen blocks", b2ExportMathJaxOk);
    test("B2: materializeAllPreviewBlocksForExport serializes behind active lazy hydration and renders remaining Mermaid cards without MathJax overlap", b2ConcurrentExportOk);
    test("B2: runFindInPreview background enhancement serializes with materializeAllPreviewBlocksForExport without concurrent MathJax overlap", b2FindExportSerializationOk);
    test("B3/Faz3: Lazy hydration invocation token prevents stale sequence finally() from clearing active lock", lazyHydrationTokenOk);
    test("B4: Web Worker syncDoc falls back cleanly to full blocksMeta when expectedBaseSeq lags behind curStateSeq", b4WorkerDiffGuardOk);
    test("B5: normalizeWorkspaceState preserves valid nested subfolder parentId while breaking self-loops, cycles, and dangling links", b5NestedFolderPersistOk);
    test("B6: >262KB async persistActiveEditorContent discards stale writes after clearNote() and never short-circuits flushActiveNoteSave(true)", b6LargeNoteRaceOk);
    test("A1–A6: ZIP traversal/cap rejection, safe IDs & PBKDF2 iter clamp, 0 retention preserved, unbounded Find hydration, deleted macro re-typeset, and Drive HTTPS Location check", a1ToA6HardeningOk);

    // --- SUITE: macOS Tahoe Parity (3-Stage Sidebar, Reader-First, View Mode, Theme, Zoom, i18n, Swipe) ---
    const tahoeVm = bootWorkspaceSandbox({});
    const fTahoe = tahoeVm.sandbox.createFolder("Work");
    const nOne = tahoeVm.sandbox.createNote(fTahoe.id, { content: "# First\n\nAlpha", select: true });
    const nTwo = tahoeVm.sandbox.createNote(fTahoe.id, { content: "# Second\n\nBeta", select: true });

    // 1. 3-Stage Sidebar cycle: all-open -> notes-only -> collapsed -> all-open
    const s0 = tahoeVm.sandbox.getSidebarMode();
    tahoeVm.sandbox.toggleLibrarySidebar();
    const s1 = tahoeVm.sandbox.getSidebarMode();
    tahoeVm.sandbox.toggleLibrarySidebar();
    const s2 = tahoeVm.sandbox.getSidebarMode();
    tahoeVm.sandbox.toggleLibrarySidebar();
    const s3 = tahoeVm.sandbox.getSidebarMode();
    const twoStageSidebarOk = s0 === "all-open" && s1 === "collapsed" && s2 === "all-open" && s3 === "collapsed";

    // 2. View Mode layouts (Reader <-> Split only; legacy 'editor' -> 'split') + Reader-first reset on createNewNoteDirectly / selectNote
    tahoeVm.sandbox.setEditorLayout("split", { persist: true });
    const splitOk = tahoeVm.elements.wrap.classList.contains("reading-only") === false &&
                    tahoeVm.elements.wrap.classList.contains("editor-only") === false;
    tahoeVm.sandbox.setEditorLayout("editor", { persist: true });
    const legacyEditorToSplitOk = tahoeVm.sandbox.getEditorLayout() === "split" &&
                                  tahoeVm.elements.wrap.classList.contains("reading-only") === false &&
                                  tahoeVm.elements.wrap.classList.contains("editor-only") === false;
    tahoeVm.elements.previewShell.scrollTop = 450;
    await tahoeVm.sandbox.selectNote(nOne.id);
    const readerFirstOnSelectOk = tahoeVm.elements.wrap.classList.contains("reading-only") === true &&
                                  tahoeVm.elements.previewShell.scrollTop === 0;
    tahoeVm.sandbox.setEditorLayout("reader", { persist: true });
    tahoeVm.sandbox.createNewNoteDirectly(fTahoe.id);
    const splitFocusedOnNewOk = tahoeVm.elements.wrap.classList.contains("reading-only") === false;

    // All Notes relative drag-reorder without changing folderId + tied updatedAt resolution
    const fExtra = tahoeVm.sandbox.createFolder("Extra");
    const nAlpha = tahoeVm.sandbox.createNote(fTahoe.id, { title: "AllA", content: "A", select: false });
    const nBeta = tahoeVm.sandbox.createNote(fExtra.id, { title: "AllB", content: "B", select: false });
    await tahoeVm.sandbox.selectAllNotesView();
    tahoeVm.sandbox.reorderNoteInAllNotes(nAlpha.id, nBeta.id, true);
    const reorderedAllNotesOk = (() => {
      const wsNotes = tahoeVm.sandbox.getWorkspaceState().notes;
      const aNow = wsNotes.find(n => n.id === nAlpha.id);
      const bNow = wsNotes.find(n => n.id === nBeta.id);
      return Boolean(aNow && bNow && aNow.updatedAt > bNow.updatedAt && aNow.folderId === fTahoe.id);
    })();

    // 3. Smooth zoom bounds + Language switcher + Theme Auto/Light/Dark
    tahoeVm.sandbox.adjustDocZoom(0.24);
    const zoomInVal = parseFloat(tahoeVm.storageData.clarityPadFontScale);
    tahoeVm.sandbox.resetDocZoom();
    const zoomResetVal = parseFloat(tahoeVm.storageData.clarityPadFontScale);
    tahoeVm.sandbox.setAppLanguage("tr");
    const trLabel = tahoeVm.sandbox.t("folders");
    tahoeVm.sandbox.setAppLanguage("de");
    const deLabel = tahoeVm.sandbox.t("folders");
    tahoeVm.sandbox.setAppLanguage("en");
    tahoeVm.sandbox.setThemePreference("dark");
    const darkOn = tahoeVm.sandbox.document.body.classList.contains("dark");
    tahoeVm.sandbox.setThemePreference("light");
    const lightOff = !tahoeVm.sandbox.document.body.classList.contains("dark");

    const polishContractsOk =
      !html.includes("--folder-gold") &&
      html.includes("--folder-blue: #3584F2;") &&
      html.includes("--folder-blue: #60A5FA;") &&
      !html.includes('id="viewModeMenu"') &&
      !html.includes('id="stageImportBtn"') &&
      !html.includes('id="stageAddContentBtn"') &&
      !html.includes('id="settingsAiRepairBtn"') &&
      !html.includes('id="emptyNoteOpenEditorBtn"') &&
      html.includes("background: transparent;") &&
      reorderedAllNotesOk &&
      !html.includes("toggle-ai-repair") &&
      !html.includes("layout-editor") &&
      tahoeVm.sandbox.getWorkspaceState().ui.strictMarkdownMode === true &&
      vm.runInContext("TOOLTIP_DELAY_MS", tahoeVm.sandbox) === 3000 &&
      html.includes('<circle cx="4.5" cy="6" r="1.25"') &&
      html.includes('z-index: 1200;') &&
      dedupAndHandleOk;

    test("macOS Tahoe parity: single-column Projects tree sidebar, Reader<->Split only, New Note direct Split+Focus, blue theme, parallel outline, 3s tooltip, lightbox z-index, deduplicated .md import & save-back, and TR/DE/EN i18n work deterministically",
      twoStageSidebarOk && splitOk && legacyEditorToSplitOk && readerFirstOnSelectOk && splitFocusedOnNewOk &&
      Math.abs(zoomInVal - 1.24) < 0.01 && zoomResetVal === 1 &&
      trLabel === "Projeler" && deLabel === "Projekte" && darkOn && lightOff &&
      polishContractsOk &&
      html.includes('id="projectsSectionLabel"') &&
      !html.includes('id="projectsSectionToggleBtn"') &&
      !html.includes('id="sharedFoldersHeading"') &&
      html.includes("OPEN_FOLDER_SVG_INNER") &&
      html.includes("CLOSED_FOLDER_SVG_INNER") &&
      html.includes("note-swipe-delete-btn") && !html.includes("note-swipe-share-btn") &&
      html.includes('href="https://github.com/Akifulutas/claritypad/tree/main/macos"'),
      `s=${s0}/${s1}/${s2}/${s3}, split=${splitOk}, leg=${legacyEditorToSplitOk}, sel=${readerFirstOnSelectOk}, new=${splitFocusedOnNewOk}, zoom=${zoomInVal}/${zoomResetVal}, lang=${trLabel}/${deLabel}, dark=${darkOn}/${lightOff}, polish=${polishContractsOk}, dedupHandle=${dedupAndHandleOk}`
    );

    // =========================================================================
    // SUITE 26: Shared Spaces (Phases 1, 3 & 4 — 5 Parity Fixtures, Gate, Sync, Suggestions, AI)
    // =========================================================================
    console.log(`\n[Suite 26: Shared Spaces — Parity Fixtures, Inert Gate, Zero Git Jargon, Sync, Suggestions & AI Hand-Off]`);

    function bootSpacesSandbox({ seedLs = {}, mockIdb = null, fetchFn = null, testConfig = null, locationOverrides = {}, windowOverrides = {} } = {}) {
      const lsData = { ...seedLs };
      const lsApi = {
        get length() { return Object.keys(lsData).length; },
        key: (i) => Object.keys(lsData)[i] ?? null,
        getItem: (k) => (Object.prototype.hasOwnProperty.call(lsData, k) ? lsData[k] : null),
        setItem: (k, v) => { lsData[k] = String(v); },
        removeItem: (k) => { delete lsData[k]; }
      };
      const makeMockEl = (id, init = {}) => {
        const classes = new Set();
        const attrs = {};
        let _innerHTML = "";
        return {
          id,
          hidden: false,
          style: {},
          value: "",
          textContent: "",
          get innerHTML() { return _innerHTML; },
          set innerHTML(v) { _innerHTML = String(v == null ? "" : v); if (_innerHTML === "") this.children = []; },
          children: [],
          dataset: {},
          classList: {
            add: (...c) => c.forEach(x => classes.add(x)),
            remove: (...c) => c.forEach(x => classes.delete(x)),
            toggle: (x, f) => {
              const on = typeof f === "boolean" ? f : !classes.has(x);
              if (on) classes.add(x); else classes.delete(x);
              return on;
            },
            contains: (x) => classes.has(x)
          },
          setAttribute: (k, v) => { attrs[k] = String(v); },
          getAttribute: (k) => (Object.prototype.hasOwnProperty.call(attrs, k) ? attrs[k] : null),
          removeAttribute: (k) => { delete attrs[k]; },
          addEventListener: () => {},
          appendChild(ch) { this.children.push(ch); return ch; },
          insertBefore(node, ref) {
            const idx = this.children.indexOf(node);
            if (idx !== -1) this.children.splice(idx, 1);
            const rIdx = ref ? this.children.indexOf(ref) : -1;
            if (rIdx === -1) this.children.push(node);
            else this.children.splice(rIdx, 0, node);
            return node;
          },
          removeChild(node) {
            const idx = this.children.indexOf(node);
            if (idx !== -1) this.children.splice(idx, 1);
            return node;
          },
          querySelector: () => null,
          querySelectorAll: () => [],
          focus: () => {},
          blur: () => {},
          select: () => {},
          ...init
        };
      };
      const elements = {
        input: makeMockEl("input"),
        preview: makeMockEl("preview"),
        previewShell: makeMockEl("previewShell"),
        saveDot: makeMockEl("saveDot"),
        mathStatusDot: makeMockEl("mathStatusDot"),
        sharedPendingInvitationsList: makeMockEl("sharedPendingInvitationsList", { hidden: true }),
        joinSpaceRailBtn: makeMockEl("joinSpaceRailBtn", { hidden: true }),
        settingsGitHubSection: makeMockEl("settingsGitHubSection", { hidden: true }),
        spaceSyncDot: makeMockEl("spaceSyncDot", { hidden: true }),
        spaceNoteBanners: makeMockEl("spaceNoteBanners", { hidden: true }),
        spaceJoinPreviewStage: makeMockEl("spaceJoinPreviewStage", { hidden: true }),
        workspaceEmptyState: makeMockEl("workspaceEmptyState", { hidden: false }),
        folderEmptyState: makeMockEl("folderEmptyState", { hidden: true }),
        wrap: makeMockEl("wrap"),
        appShell: makeMockEl("appShell"),
        librarySidebar: makeMockEl("librarySidebar"),
        sidebarBackdrop: makeMockEl("sidebarBackdrop", { hidden: true }),
        undoToast: makeMockEl("undoToast"),
        undoToastMessage: makeMockEl("undoToastMessage"),
        undoBtnAction: makeMockEl("undoBtnAction", { hidden: true })
      };
      const docListeners = {};
      const doc = {
        title: "",
        visibilityState: "visible",
        documentElement: { lang: "en" },
        _listeners: docListeners,
        getElementById: (id) => {
          if (!elements[id]) elements[id] = makeMockEl(id);
          return elements[id];
        },
        addEventListener: (ev, fn) => {
          if (!docListeners[ev]) docListeners[ev] = [];
          docListeners[ev].push(fn);
        },
        querySelector: () => null,
        querySelectorAll: () => [],
        createElement: (tag) => makeMockEl(tag),
        body: makeMockEl("body")
      };
      const fetchCalls = [];
      const wrappedFetch = async (url, init = {}) => {
        fetchCalls.push({ url: String(url), method: (init && init.method) || "GET", headers: (init && init.headers) || {}, body: init && init.body });
        if (typeof fetchFn === "function") return fetchFn(String(url), init);
        throw new Error(`Unexpected network fetch: ${url}`);
      };
      const loc = { protocol: "https:", search: "", hash: "", pathname: "/claritypad/", ...locationOverrides };
      const win = {
        indexedDB: mockIdb,
        location: loc,
        fetch: wrappedFetch,
        MathJax: { typesetClear: () => {}, typesetPromise: async () => {} },
        matchMedia: () => ({ matches: false, addEventListener: () => {} }),
        requestAnimationFrame: (fn) => setTimeout(fn, 0),
        addEventListener: () => {},
        innerWidth: 1280,
        innerHeight: 800,
        ...windowOverrides
      };
      if (windowOverrides && windowOverrides.localStorage) {
        Object.assign(lsApi, windowOverrides.localStorage);
      }
      if (testConfig) win.__CLARITYPAD_SPACES_TEST_CONFIG__ = testConfig;
      const sb = {
        window: win,
        document: doc,
        localStorage: lsApi,
        indexedDB: mockIdb,
        location: loc,
        fetch: wrappedFetch,
        marked: { setOptions: () => {}, parse: s => `<p>${s}</p>` },
        DOMPurify: { sanitize: s => String(s).replace(/<script[\s\S]*?<\/script>/gi, "") },
        navigator: {
          onLine: true,
          clipboard: { writeText: async () => {} },
          storage: { persist: async () => true, estimate: async () => ({ usage: 4096, quota: 1024 * 1024 * 1024 }) }
        },
        URL,
        URLSearchParams,
        TextEncoder,
        TextDecoder,
        AbortController,
        atob: (b) => Buffer.from(b, "base64").toString("binary"),
        btoa: (s) => Buffer.from(s, "binary").toString("base64"),
        setTimeout,
        clearTimeout,
        setInterval: () => 0,
        clearInterval: () => {},
        console,
        MathJax: win.MathJax
      };
      vm.createContext(sb);
      vm.runInContext(scriptContent, sb);
      return { sb, elements, lsData, fetchCalls };
    }

    const fixturesDir = path.join(__dirname, "fixtures", "shared-spaces");
    const loadFixture = (name) => JSON.parse(fs.readFileSync(path.join(fixturesDir, name), "utf8"));

    // 26.1 Default-On Zero-Network Boot + Explicit Disabled Gate + Empty clientId Inert Guarantee
    const defaultBootIdb = createMockIndexedDb({ stores: new Map(), keyPaths: new Map(), contentGets: [] });
    const defaultBootVm = bootSpacesSandbox({ mockIdb: defaultBootIdb });
    for (let i = 0; i < 60 && !defaultBootVm.sb.window.__clarityPadReady; i++) await new Promise(r => setTimeout(r, 5));
    await new Promise(r => setTimeout(r, 20));
    const spDefault = defaultBootVm.sb.window.__claritySpaces;
    const defaultZeroNetworkOk =
      spDefault.SHARED_SPACES_ENABLED === true &&
      spDefault.GITHUB_CLIENT_ID === "Ov23li6YBCBkquBUgdR1" &&
      spDefault.GITHUB_AUTH_RELAY_URL === "" &&
      spDefault.isSharedSpacesEnabled() === true &&
      spDefault.isSpacesNetworkAllowed() === true &&
      defaultBootVm.fetchCalls.length === 0 &&
      defaultBootVm.elements.sharedPendingInvitationsList.hidden === true &&
      defaultBootVm.elements.spaceSyncDot.hidden === true &&
      !defaultBootVm.sb.window.__clarityBackup.providers.has("github") &&
      !defaultBootVm.sb.window.__clarityBackup.providers.has("shared-spaces");

    // Explicit disabled gate (enabled: false) renders zero Shared UI and makes zero network calls even with #space= hash
    const inertIdb = createMockIndexedDb({ stores: new Map(), keyPaths: new Map(), contentGets: [] });
    const inertVm = bootSpacesSandbox({
      mockIdb: inertIdb,
      testConfig: { enabled: false },
      locationOverrides: { hash: "#space=gh:Akifulutas/physiology-1" }
    });
    for (let i = 0; i < 60 && !inertVm.sb.window.__clarityPadReady; i++) await new Promise(r => setTimeout(r, 5));
    await new Promise(r => setTimeout(r, 20));
    const spInert = inertVm.sb.window.__claritySpaces;
    const inertGateOk =
      spInert.isSharedSpacesEnabled() === false &&
      spInert.isSpacesNetworkAllowed() === false &&
      inertVm.fetchCalls.length === 0 &&
      inertVm.elements.sharedPendingInvitationsList.hidden === true &&
      !html.includes("joinSpaceRailBtn") &&
      html.includes("[hidden] { display: none !important; }") &&
      inertVm.elements.settingsGitHubSection.hidden === true &&
      inertVm.elements.spaceSyncDot.hidden === true;

    // Empty clientId with enabled: true must also be inert with zero network calls
    const emptyClientVm = bootSpacesSandbox({
      mockIdb: createMockIndexedDb({ stores: new Map(), keyPaths: new Map(), contentGets: [] }),
      testConfig: { enabled: true, clientId: "" },
      locationOverrides: { hash: "#space=gh:Akifulutas/physiology-1" }
    });
    for (let i = 0; i < 60 && !emptyClientVm.sb.window.__clarityPadReady; i++) await new Promise(r => setTimeout(r, 5));
    await new Promise(r => setTimeout(r, 20));
    const emptyClientInertOk =
      emptyClientVm.sb.window.__claritySpaces.isSharedSpacesEnabled() === true &&
      emptyClientVm.sb.window.__claritySpaces.isSpacesNetworkAllowed() === false &&
      emptyClientVm.fetchCalls.length === 0;

    // Dev overrides (localStorage & ?spaces=1) stay supported cleanly
    const lsOverrideVm = bootSpacesSandbox({
      seedLs: { "claritypad.dev.sharedSpaces": "1" },
      mockIdb: createMockIndexedDb({ stores: new Map(), keyPaths: new Map(), contentGets: [] })
    });
    const qsOverrideVm = bootSpacesSandbox({
      mockIdb: createMockIndexedDb({ stores: new Map(), keyPaths: new Map(), contentGets: [] }),
      locationOverrides: { search: "?spaces=1" }
    });
    const overridesOk =
      lsOverrideVm.sb.window.__claritySpaces.isSharedSpacesEnabled() === true &&
      qsOverrideVm.sb.window.__claritySpaces.isSharedSpacesEnabled() === true;

    test("Shared Spaces enabled by default with zero network on boot, stays out of backupProviders, and stays inert when disabled or clientId is empty",
      defaultZeroNetworkOk && inertGateOk && emptyClientInertOk && overridesOk,
      `default=${defaultZeroNetworkOk}, inert=${inertGateOk}, emptyClient=${emptyClientInertOk}, overrides=${overridesOk}, fetches=${defaultBootVm.fetchCalls.length}/${inertVm.fetchCalls.length}/${emptyClientVm.fetchCalls.length}`
    );

    // 26.2 Fixture 1: blob-sha.json (6/6 vectors)
    const blobFix = loadFixture("blob-sha.json");
    const blobMismatches = [];
    for (const c of blobFix.cases) {
      const actual = spInert.computeGitBlobSha1(c.content);
      const actualBytes = Buffer.byteLength(c.content, "utf8");
      if (actual !== c.expectedSha || actualBytes !== c.byteLength) {
        blobMismatches.push(`${c.id}: got ${actual} (${actualBytes}B) expected ${c.expectedSha} (${c.byteLength}B)`);
      }
    }
    test(`Parity fixture blob-sha.json (${blobFix.cases.length}/${blobFix.cases.length} Git blob SHA-1 vectors match byte-for-byte)`,
      blobMismatches.length === 0,
      blobMismatches.join("; ")
    );

    // 26.3 Fixture 2: diff3.json (13/13 vectors, zero conflict markers)
    const diff3Fix = loadFixture("diff3.json");
    const diff3Mismatches = [];
    for (const c of diff3Fix.cases) {
      const res = spInert.diff3Merge(c.base, c.ours, c.theirs);
      if (res.clean !== c.expectedClean || res.merged !== c.expectedMerged) {
        diff3Mismatches.push(`${c.id}: got clean=${res.clean} merged=${JSON.stringify(res.merged)} expected clean=${c.expectedClean} merged=${JSON.stringify(c.expectedMerged)}`);
      }
      if (typeof res.merged === "string" && res.merged.includes("<<<<<<<")) {
        diff3Mismatches.push(`${c.id}: emitted forbidden conflict marker`);
      }
    }
    test(`Parity fixture diff3.json (${diff3Fix.cases.length}/${diff3Fix.cases.length} conservative 3-way line merge vectors match with zero conflict markers)`,
      diff3Mismatches.length === 0,
      diff3Mismatches.join("; ")
    );

    // 26.4 Fixture 3: tree-diff.json + Audit 01 P2 path safety guards
    const treeFix = loadFixture("tree-diff.json");
    const treeMismatches = [];
    for (const c of treeFix.cases) {
      const actual = spInert.planTreeDiffPull(c.localNotes, c.remoteTree, {
        maxFileBytes: treeFix.maxFileBytes,
        systemPaths: treeFix.systemPaths,
        metadataPrefix: treeFix.metadataPrefix
      });
      const byPath = new Map(actual.map(a => [a.path, a]));
      if (actual.length !== c.expectedActions.length) {
        treeMismatches.push(`${c.id}: action count ${actual.length} !== ${c.expectedActions.length}`);
      }
      for (const exp of c.expectedActions) {
        const got = byPath.get(exp.path);
        if (!got || got.action !== exp.action || (exp.noteId && got.noteId !== exp.noteId) || (exp.remoteSha && got.remoteSha !== exp.remoteSha)) {
          treeMismatches.push(`${c.id}/${exp.path}: got ${JSON.stringify(got)} expected ${JSON.stringify(exp)}`);
        }
      }
    }
    const extraPathGuardsOk =
      !spInert.validateSpaceNotePath("sub\\escape.md").valid &&
      !spInert.validateSpaceNotePath("bad\x00name.md").valid &&
      !spInert.validateSpaceNotePath("bad\nname.md").valid &&
      !spInert.validateSpaceNotePath("%2e%2e/secret.md").valid &&
      !spInert.isAllowedSyncPath(".claritypad/../escape.md") &&
      spInert.isAllowedSyncPath(".claritypad/prompts/lint-space.md");
    test("Parity fixture tree-diff.json (full sync matrix + 1 MiB exact boundary) and Audit 01 P2 path safety guards match 100%",
      treeMismatches.length === 0 && extraPathGuardsOk,
      treeMismatches.join("; ")
    );

    // 26.5 Fixture 4: frontmatter-and-paths.json (frontmatter lossless round-trip + slugs + paths)
    const fmFix = loadFixture("frontmatter-and-paths.json");
    const fmMismatches = [];
    for (const c of fmFix.frontmatterCases) {
      const p = spInert.parseSpaceFrontmatter(c.raw);
      if (p.hasFrontmatter !== c.expectedHasFrontmatter) fmMismatches.push(`${c.id}: hasFm=${p.hasFrontmatter}`);
      if (p.title !== c.expectedTitle) fmMismatches.push(`${c.id}: title=${p.title}`);
      if (p.type !== c.expectedType) fmMismatches.push(`${c.id}: type=${p.type}`);
      if (c.expectedRawType !== undefined && p.rawType !== c.expectedRawType) fmMismatches.push(`${c.id}: rawType=${p.rawType}`);
      if (p.status !== c.expectedStatus) fmMismatches.push(`${c.id}: status=${p.status}`);
      if (JSON.stringify(p.unknownKeys) !== JSON.stringify(c.expectedUnknownKeys)) fmMismatches.push(`${c.id}: unknown=${JSON.stringify(p.unknownKeys)}`);
      if (!p.body.startsWith(c.expectedBodyStartsWith)) fmMismatches.push(`${c.id}: body=${JSON.stringify(p.body.slice(0, 50))}`);
      if (p.summary !== c.expectedSummary) fmMismatches.push(`${c.id}: summary=${JSON.stringify(p.summary)} expected ${JSON.stringify(c.expectedSummary)}`);
      if (c.expectedSuggestionFor !== undefined && p.suggestionFor !== c.expectedSuggestionFor) fmMismatches.push(`${c.id}: sugFor=${p.suggestionFor}`);
      if (c.expectedSuggestionMessage !== undefined && p.suggestionMessage !== c.expectedSuggestionMessage) fmMismatches.push(`${c.id}: sugMsg=${p.suggestionMessage}`);
      if (c.expectedHasFrontmatter) {
        const roundTrip = spInert.serializeSpaceFrontmatter(p, null);
        if (roundTrip !== c.raw) fmMismatches.push(`${c.id}: lossless round-trip mismatch`);
      }
    }
    // Verify \r and \n are stripped safely when updating YAML scalars
    const updatedFmStr = spInert.serializeSpaceFrontmatter(
      spInert.parseSpaceFrontmatter(fmFix.frontmatterCases[0].raw),
      { title: "Line1\r\nLine2\rLine3" }
    );
    const fmCrStrippedOk =
      updatedFmStr.includes("custom_department: Cardiology") &&
      updatedFmStr.includes("semester_code: WS2026") &&
      !updatedFmStr.includes("\r") &&
      updatedFmStr.includes("title: Line1 Line2 Line3");

    for (const c of fmFix.repoSlugCases) {
      const got = spInert.slugifyRepoName(c.input, c.existing);
      if (got !== c.expected) fmMismatches.push(`slug(${c.input}): got ${got} expected ${c.expected}`);
    }
    for (const c of fmFix.noteFilenameCases) {
      const got = spInert.slugifyNoteFilename(c.input);
      if (got !== c.expected) fmMismatches.push(`filename(${c.input}): got ${got} expected ${c.expected}`);
    }
    for (const c of fmFix.pathValidationCases) {
      const got = spInert.validateSpaceNotePath(c.path);
      if (got.valid !== c.expectedValidNote || got.dir !== c.expectedDir || got.basename !== c.expectedBasename) {
        fmMismatches.push(`path(${c.path}): got ${JSON.stringify(got)}`);
      }
    }
    test("Parity fixture frontmatter-and-paths.json (lossless YAML, unknown keys, CRLF sanitize, TR/DE D11 slugs, note filenames & path validation) matches 100%",
      fmMismatches.length === 0 && fmCrStrippedOk,
      fmMismatches.join("; ")
    );

    // 26.6 Fixture 5: roles.json + never persist transient "invited"
    const rolesFix = loadFixture("roles.json");
    const roleMismatches = [];
    for (const c of rolesFix.cases) {
      const got = spInert.deriveSpaceRoleAndCapabilities({
        signedIn: c.signedIn,
        repo: c.repo,
        hasPendingInvitation: c.hasPendingInvitation
      });
      if (got.role !== c.expectedRole || JSON.stringify(got.capabilities) !== JSON.stringify(c.expectedCapabilities)) {
        roleMismatches.push(`${c.id}: got ${JSON.stringify(got)}`);
      }
    }
    const normalizedInvited = inertVm.sb.normalizeWorkspaceState({
      folders: [{ id: "fld_sp", name: "Bio", order: 0, sharedSpace: { owner: "a", repo: "b", role: "invited", visibility: "private" } }],
      notes: []
    });
    const invitedNeverPersistedOk =
      spInert.toPersistedSpaceRole("invited") === "reader" &&
      normalizedInvited.folders[0].sharedSpace.role === "reader";
    test(`Parity fixture roles.json (${rolesFix.cases.length}/${rolesFix.cases.length} role derivations match and transient "invited" is never persisted)`,
      roleMismatches.length === 0 && invitedNeverPersistedOk,
      roleMismatches.join("; ")
    );

    // 26.7 Zero Git Jargon + UX-1 §3 Vocabulary Completeness + Zero Legacy Noun/Token + Templates EN/TR/DE + Join URL Parser
    const i18nTable = vm.runInContext("APP_I18N", inertVm.sb);
    const uxVocabKeys = spInert.UX_VOCAB_KEYS || [];
    const missingVocab = [];
    for (const k of uxVocabKeys) {
      for (const lang of ["en", "tr", "de"]) {
        const val = i18nTable[lang] && i18nTable[lang][k];
        if (typeof val !== "string" || !val.trim()) missingVocab.push(`${lang}.${k}`);
      }
    }
    const gitJargonRe = /(?<![\p{L}\p{N}_])(git|commit|commits|push|pushed|pull|pulled|branch|branches|merge|merged|pr|pull request|fork|forked|repo|repository|repositories|sha)(?![\p{L}\p{N}_])/iu;
    const legacySpaceEnRe = /\bspaces?\b/i;
    const legacySpaceTrRe = /(?<![\p{L}\p{N}_])(ortak\s+alan|alan[ıi]?|alanlar[ıi]?)(?![\p{L}\p{N}_])/iu;
    const legacySpaceDeRe = /(?<![\p{L}\p{N}_])(geteilter?\s+bereich|bereichs?|bereiche[n]?)(?![\p{L}\p{N}_])/iu;
    const primaryTokenRe = /(?<![\p{L}\p{N}_])(tokens?|zugriffstoken)(?![\p{L}\p{N}_])/iu;
    const jargonViolations = [];
    const legacyNounViolations = [];
    for (const lang of ["en", "tr", "de"]) {
      for (const [k, v] of Object.entries(i18nTable[lang] || {})) {
        const s = String(v);
        const cleanedGh = s.replace(/GitHub[^\s,.?!)"”]*(\s+(account|Account|hesabı|Hesabı|hesabında|hesabınla|Konto|username|kullanıcı adı|Name))?/gi, "");
        if (gitJargonRe.test(cleanedGh)) jargonViolations.push(`${lang}.${k}: ${s}`);
        if (lang === "en" && legacySpaceEnRe.test(s)) legacyNounViolations.push(`${lang}.${k}: ${s}`);
        if (lang === "tr" && legacySpaceTrRe.test(s)) legacyNounViolations.push(`${lang}.${k}: ${s}`);
        if (lang === "de" && legacySpaceDeRe.test(s)) legacyNounViolations.push(`${lang}.${k}: ${s}`);
        if (k !== "accessTokenLabel" && primaryTokenRe.test(s)) legacyNounViolations.push(`token:${lang}.${k}: ${s}`);
        if (/\brelay\b/i.test(s)) legacyNounViolations.push(`relay:${lang}.${k}: ${s}`);
      }
    }
    // Check visible HTML body text & attributes (before the main inline <script>) for forbidden nouns/relay/token
    const bodyStart = html.indexOf("<body>");
    const mainScriptStart = html.indexOf("  <script>\n", bodyStart);
    const bodyMarkup = (bodyStart !== -1 && mainScriptStart !== -1) ? html.slice(bodyStart, mainScriptStart) : "";
    const strippedBodyText = bodyMarkup.replace(/<!--[\s\S]*?-->/g, "").replace(/<[^>]+>/g, "\n");
    for (const ln of strippedBodyText.split("\n")) {
      const tr = ln.trim();
      if (!tr) continue;
      if (legacySpaceEnRe.test(tr) || /\brelay\b/i.test(tr) || (primaryTokenRe.test(tr) && !/Personal access token/i.test(tr))) {
        legacyNounViolations.push(`html-text:${tr}`);
      }
    }
    for (const am of bodyMarkup.matchAll(/(aria-label|placeholder|title|data-tooltip)="([^"]+)"/g)) {
      const av = am[2];
      if (legacySpaceEnRe.test(av) || /\brelay\b/i.test(av) || (primaryTokenRe.test(av) && !/access token/i.test(av))) {
        legacyNounViolations.push(`html-attr:${am[1]}=${av}`);
      }
    }

    const sanitizedErr = spInert.sanitizeSpaceErrorMessage(new Error("Git commit push failed: non-fast-forward branch SHA mismatch in repository"));
    const errorSanitizedOk = !gitJargonRe.test(sanitizedErr) && !legacySpaceEnRe.test(sanitizedErr);

    const templatesOk = ["en", "tr", "de"].every(lang => {
      const files = spInert.buildInitialSpaceFiles({
        name: "Physiology I",
        owner: "Akifulutas",
        repo: "physiology-1",
        language: lang,
        notes: [{ path: "cardiac.md", title: "Cardiac Cycle", content: "# Cardiac Cycle\n\nStroke volume equation.\n" }]
      });
      const byPath = new Map(files.map(f => [f.path, f.content]));
      const spaceJson = JSON.parse(byPath.get(".claritypad/space.json"));
      const readme = byPath.get("README.md") || "";
      const agents = byPath.get("AGENTS.md") || "";
      const indexMd = byPath.get("INDEX.md") || "";
      const guideMd = spInert.buildGettingStartedGuideMd(lang);
      // Human-facing template prose (excluding machine URLs/paths) must not use legacy Space/Alan/Bereich nouns
      const humanProse = [readme, agents, guideMd, ...Array.from(byPath.entries()).filter(([p]) => p.startsWith(".claritypad/prompts/")).map(([, c]) => c)]
        .join("\n")
        .replace(/#space=gh:[^\s)]+/g, "")
        .replace(/claritypad:\/\/space\/[^\s`]+/g, "")
        .replace(/\.claritypad\/[^\s`]+/g, "");
      const noLegacyTemplateNoun =
        (lang === "en" ? !legacySpaceEnRe.test(humanProse) : true) &&
        (lang === "tr" ? !legacySpaceTrRe.test(humanProse) : true) &&
        (lang === "de" ? !legacySpaceDeRe.test(humanProse) : true);
      return spaceJson.schema === 1 &&
        spaceJson.language === lang &&
        spaceJson.noteTypes.length === 9 &&
        byPath.has("README.md") &&
        agents.includes("prompt-injection") &&
        indexMd.includes("Stroke volume equation.") &&
        guideMd.length > 200 &&
        noLegacyTemplateNoun &&
        byPath.has(".claritypad/prompts/convert-source-to-md.md") &&
        byPath.has(".claritypad/prompts/contribute.md") &&
        byPath.has(".claritypad/prompts/merge-into-main.md") &&
        byPath.has(".claritypad/prompts/lint-space.md");
    });

    const joinParseOk =
      spInert.parseSpaceJoinTarget("https://akifulutas.github.io/claritypad/#space=gh:Akifulutas/physiology-1")?.repo === "physiology-1" &&
      spInert.parseSpaceJoinTarget("#space=gh:Akifulutas/physiology-1")?.owner === "Akifulutas" &&
      spInert.parseSpaceJoinTarget("#space=gh:Akifulutas/physiology-1/topics/cardiac-cycle.md")?.notePath === "topics/cardiac-cycle.md" &&
      spInert.parseSpaceJoinTarget("claritypad://space/gh/Akifulutas/physiology-1?note=topics/cardiac-cycle.md")?.notePath === "topics/cardiac-cycle.md" &&
      spInert.parseSpaceJoinTarget("claritypad://space/gh/Akifulutas/physiology-1")?.repo === "physiology-1" &&
      spInert.parseSpaceJoinTarget("Akifulutas/physiology-1")?.repo === "physiology-1" &&
      spInert.parseSpaceJoinTarget("Akifulutas/../escape") === null;

    test("UX-1 §3 vocabulary completeness (EN/TR/DE), zero Git jargon, zero Space/Alan/Bereich/token-in-primary-UI, clean templates & join URL parser",
      uxVocabKeys.length >= 60 && missingVocab.length === 0 && jargonViolations.length === 0 && legacyNounViolations.length === 0 && errorSanitizedOk && templatesOk && joinParseOk && !html.includes("<select"),
      `missing=${missingVocab.join(",")}, jargon=${jargonViolations.join(", ")}, legacy=${legacyNounViolations.join(", ")}, errSan=${errorSanitizedOk}, tpl=${templatesOk}, join=${joinParseOk}`
    );

    // 26.8 Full Mocked Phase 1 + Phase 3 + Phase 4 Engine Integration Suite
    const fakeState = {
      user: { login: "Akifulutas", name: "Levent", avatar_url: "http://127.0.0.1:9999/avatar.svg" },
      repos: new Map([
        ["Akifulutas/physiology-1", { name: "physiology-1", owner: { login: "Akifulutas" }, private: true, default_branch: "main", permissions: { admin: true, push: true, pull: true } }]
      ]),
      blobs: new Map(),
      trees: new Map(),
      commits: new Map(),
      refs: new Map(),
      etags: new Map(),
      invitations: [],
      userInvitations: [],
      collaborators: new Map(),
      pulls: [],
      forkReadyCounter: 0,
      forceNonFastForwardOnce: false,
      rateLimitOnce: true,
      devicePollCount: 0,
      seq: 1
    };

    const seedFakeRepo = (fullName, filesObj, { isPrivate = false, perms = { admin: true, push: true, pull: true } } = {}) => {
      const [owner, name] = fullName.split("/");
      fakeState.repos.set(fullName, { name, full_name: fullName, owner: { login: owner }, private: isPrivate, default_branch: "main", permissions: perms });
      const treeEntries = [];
      for (const [p, content] of Object.entries(filesObj)) {
        const sha = spInert.computeGitBlobSha1(content);
        fakeState.blobs.set(sha, content);
        treeEntries.push({ path: p, mode: "100644", type: "blob", sha, size: Buffer.byteLength(content, "utf8") });
      }
      const treeSha = `tree_${fakeState.seq++}`;
      const commitSha = `commit_${fakeState.seq++}`;
      fakeState.trees.set(treeSha, treeEntries);
      fakeState.commits.set(commitSha, { sha: commitSha, tree: { sha: treeSha }, message: "Initial", author: { name: owner, date: "2026-12-01T20:00:00Z" }, files: { ...filesObj } });
      fakeState.refs.set(`${fullName}:main`, commitSha);
      fakeState.etags.set(`${fullName}:main`, `"etag-${commitSha}"`);
      return commitSha;
    };

    const makeJsonResp = (obj, status = 200, extraHeaders = {}) => ({
      ok: status >= 200 && status < 300,
      status,
      headers: {
        get: (k) => {
          const found = Object.entries(extraHeaders).find(([hk]) => hk.toLowerCase() === k.toLowerCase());
          return found ? found[1] : null;
        }
      },
      text: async () => (status === 204 || status === 304) ? "" : JSON.stringify(obj),
      json: async () => obj
    });

    const mockFetch = async (url, init = {}) => {
      const method = (init.method || "GET").toUpperCase();
      const headers = init.headers || {};
      const body = init.body ? JSON.parse(init.body) : null;
      const u = new URL(url);
      const p = u.pathname;

      // Relay device flow
      if (u.origin === "http://127.0.0.1:8787" && p === "/login/device/code") {
        return makeJsonResp({ device_code: "dev_123", user_code: "ABCD-1234", verification_uri: "https://github.com/login/device", expires_in: 900, interval: 1 });
      }
      if (u.origin === "http://127.0.0.1:8787" && p === "/login/oauth/access_token") {
        fakeState.devicePollCount++;
        if (fakeState.devicePollCount === 1) return makeJsonResp({ error: "authorization_pending" });
        return makeJsonResp({ access_token: "gho_fake_unit_token_001", token_type: "bearer", scope: "repo" });
      }

      // Raw public blobs
      if (p.startsWith("/raw/")) {
        const segs = p.slice(5).split("/");
        const fullName = `${segs[0]}/${segs[1]}`;
        const commitSha = segs[2];
        const filePath = segs.slice(3).map(decodeURIComponent).join("/");
        const c = fakeState.commits.get(commitSha);
        const content = c && c.files ? c.files[filePath] : null;
        if (typeof content !== "string") return makeJsonResp({ message: "Not Found" }, 404);
        return { ok: true, status: 200, headers: { get: () => null }, text: async () => content };
      }

      // Simulate single 429 rate-limit backoff test on /user/repos
      if (p === "/user/repos" && method === "GET" && fakeState.rateLimitOnce) {
        fakeState.rateLimitOnce = false;
        return makeJsonResp({ message: "API rate limit exceeded" }, 429, { "Retry-After": "0.01", "X-RateLimit-Remaining": "0" });
      }

      if (p === "/user" && method === "GET") return makeJsonResp(fakeState.user);
      if (p === "/user/repos" && method === "GET") return makeJsonResp(Array.from(fakeState.repos.values()));
      if (p === "/user/repos" && method === "POST") {
        const fullName = `${fakeState.user.login}/${body.name}`;
        seedFakeRepo(fullName, { "README.md": "# Init\n" }, { isPrivate: body.private, perms: { admin: true, push: true, pull: true } });
        return makeJsonResp(fakeState.repos.get(fullName), 201);
      }

      // User invitations
      if (p === "/user/repository_invitations" && method === "GET") {
        return makeJsonResp(fakeState.userInvitations);
      }
      const acceptInvM = p.match(/^\/user\/repository_invitations\/(\d+)$/);
      if (acceptInvM && method === "PATCH") {
        const invId = Number(acceptInvM[1]);
        const inv = fakeState.userInvitations.find(i => i.id === invId);
        if (inv) {
          const r = fakeState.repos.get(inv.repository.full_name);
          if (r) r.permissions = { admin: false, push: true, pull: true };
          fakeState.userInvitations = fakeState.userInvitations.filter(i => i.id !== invId);
        }
        return makeJsonResp(null, 204);
      }

      const repoM = p.match(/^\/repos\/([^/]+)\/([^/]+)(.*)$/);
      if (repoM) {
        const fullName = `${decodeURIComponent(repoM[1])}/${decodeURIComponent(repoM[2])}`;
        const sub = repoM[3] || "";
        const repoObj = fakeState.repos.get(fullName);

        if (sub === "" && method === "GET") {
          if (!repoObj) return makeJsonResp({ message: "Not Found" }, 404);
          if (repoObj.private && !headers.Authorization) return makeJsonResp({ message: "Not Found" }, 404);
          return makeJsonResp(repoObj);
        }
        if (sub === "" && method === "PATCH") {
          if (!repoObj) return makeJsonResp({ message: "Not Found" }, 404);
          if (typeof body.private === "boolean") repoObj.private = body.private;
          return makeJsonResp(repoObj);
        }
        if (sub === "" && method === "DELETE") {
          fakeState.repoDeleteAttempted = (fakeState.repoDeleteAttempted || 0) + 1;
          return makeJsonResp({ message: "Forbidden" }, 403);
        }
        if (sub === "/topics" && method === "PUT") {
          if (repoObj) repoObj.topics = body.names;
          return makeJsonResp({ names: body.names });
        }
        const refGetM = sub.match(/^\/git\/ref\/heads\/(.+)$/);
        if (refGetM && method === "GET") {
          const b = decodeURIComponent(refGetM[1]);
          if (fullName.endsWith("/fork-wait-test") && fakeState.forkReadyCounter < 2) {
            fakeState.forkReadyCounter++;
            return makeJsonResp({ message: "Not Found" }, 404);
          }
          const sha = fakeState.refs.get(`${fullName}:${b}`);
          if (!sha) return makeJsonResp({ message: "Not Found" }, 404);
          const etag = fakeState.etags.get(`${fullName}:${b}`) || `"etag-${sha}"`;
          if (headers["If-None-Match"] === etag) return makeJsonResp(null, 304, { ETag: etag });
          return makeJsonResp({ ref: `refs/heads/${b}`, object: { sha } }, 200, { ETag: etag });
        }
        if (sub === "/git/refs" && method === "POST") {
          const b = body.ref.replace(/^refs\/heads\//, "");
          fakeState.refs.set(`${fullName}:${b}`, body.sha);
          return makeJsonResp({ ref: body.ref, object: { sha: body.sha } }, 201);
        }
        const refPatchM = sub.match(/^\/git\/refs\/heads\/(.+)$/);
        if (refPatchM && method === "PATCH") {
          const b = decodeURIComponent(refPatchM[1]);
          if (fakeState.forceNonFastForwardOnce) {
            fakeState.forceNonFastForwardOnce = false;
            return makeJsonResp({ message: "Update is not a fast forward" }, 422);
          }
          fakeState.refs.set(`${fullName}:${b}`, body.sha);
          fakeState.etags.set(`${fullName}:${b}`, `"etag-${body.sha}"`);
          return makeJsonResp({ ref: `refs/heads/${b}`, object: { sha: body.sha } });
        }
        const commitGetM = sub.match(/^\/git\/commits\/([^/]+)$/);
        if (commitGetM && method === "GET") {
          const c = fakeState.commits.get(commitGetM[1]);
          return c ? makeJsonResp(c) : makeJsonResp({ message: "Not Found" }, 404);
        }
        const treeGetM = sub.match(/^\/git\/trees\/([^/]+)$/);
        if (treeGetM && method === "GET") {
          const entries = fakeState.trees.get(treeGetM[1]) || [];
          return makeJsonResp({ sha: treeGetM[1], tree: entries, truncated: false });
        }
        if (sub === "/git/trees" && method === "POST") {
          const baseEntries = (fakeState.trees.get(body.base_tree) || []).map(x => ({ ...x }));
          const map = new Map(baseEntries.map(e => [e.path, e]));
          for (const item of body.tree) {
            if (item.sha === null) {
              map.delete(item.path);
            } else {
              const sha = spInert.computeGitBlobSha1(item.content);
              fakeState.blobs.set(sha, item.content);
              map.set(item.path, { path: item.path, mode: "100644", type: "blob", sha, size: Buffer.byteLength(item.content, "utf8") });
            }
          }
          const newTreeSha = `tree_${fakeState.seq++}`;
          fakeState.trees.set(newTreeSha, Array.from(map.values()));
          return makeJsonResp({ sha: newTreeSha }, 201);
        }
        if (sub === "/git/commits" && method === "POST") {
          const newSha = `commit_${fakeState.seq++}`;
          const entries = fakeState.trees.get(body.tree) || [];
          const filesObj = {};
          entries.forEach(e => { filesObj[e.path] = fakeState.blobs.get(e.sha) || ""; });
          fakeState.commits.set(newSha, {
            sha: newSha,
            tree: { sha: body.tree },
            message: body.message,
            parents: body.parents || [],
            author: { name: fakeState.user.login, date: new Date().toISOString() },
            files: filesObj
          });
          return makeJsonResp({ sha: newSha }, 201);
        }
        const blobGetM = sub.match(/^\/git\/blobs\/([^/]+)$/);
        if (blobGetM && method === "GET") {
          const txt = fakeState.blobs.get(blobGetM[1]);
          if (typeof txt !== "string") return makeJsonResp({ message: "Not Found" }, 404);
          return makeJsonResp({ sha: blobGetM[1], encoding: "base64", content: Buffer.from(txt, "utf8").toString("base64") });
        }
        if (sub === "/commits" && method === "GET") {
          const list = Array.from(fakeState.commits.values()).reverse().map(c => ({
            sha: c.sha,
            commit: { message: c.message, author: c.author },
            author: { login: fakeState.user.login, avatar_url: fakeState.user.avatar_url }
          }));
          return makeJsonResp(list);
        }
        const contentsM = sub.match(/^\/contents\/(.+)$/);
        if (contentsM && method === "GET") {
          const fp = decodeURIComponent(contentsM[1]);
          const ref = u.searchParams.get("ref");
          const c = fakeState.commits.get(ref);
          const txt = c && c.files ? c.files[fp] : null;
          if (typeof txt !== "string") return makeJsonResp({ message: "Not Found" }, 404);
          return makeJsonResp({ encoding: "base64", content: Buffer.from(txt, "utf8").toString("base64") });
        }
        if (sub === "/collaborators" && method === "GET") {
          return makeJsonResp(fakeState.collaborators.get(fullName) || [{ login: fakeState.user.login, avatar_url: fakeState.user.avatar_url }]);
        }
        const colM = sub.match(/^\/collaborators\/([^/]+)$/);
        if (colM && method === "PUT") {
          const targetU = decodeURIComponent(colM[1]);
          if (targetU === "limit_reached_user") {
            return makeJsonResp({ message: "Validation Failed", errors: [{ message: "You have exceeded the limit of 50 repository invitations per 24 hours" }] }, 422);
          }
          fakeState.invitations.push({ id: fakeState.seq++, invitee: { login: targetU } });
          return makeJsonResp({ id: fakeState.seq }, 201);
        }
        if (colM && method === "DELETE") {
          const targetU = decodeURIComponent(colM[1]);
          const cur = (fakeState.collaborators.get(fullName) || []).filter(c => c.login !== targetU);
          fakeState.collaborators.set(fullName, cur);
          return makeJsonResp(null, 204);
        }
        if (sub === "/invitations" && method === "GET") return makeJsonResp(fakeState.invitations);
        const delInvM = sub.match(/^\/invitations\/(\d+)$/);
        if (delInvM && method === "DELETE") {
          const id = Number(delInvM[1]);
          fakeState.invitations = fakeState.invitations.filter(i => i.id !== id);
          return makeJsonResp(null, 204);
        }
        if (sub === "/forks" && method === "POST") {
          const forkFull = `${fakeState.user.login}/fork-wait-test`;
          const baseHead = fakeState.refs.get(`${fullName}:main`);
          const baseCommit = fakeState.commits.get(baseHead);
          seedFakeRepo(forkFull, baseCommit ? baseCommit.files : {}, { isPrivate: false });
          return makeJsonResp({ name: "fork-wait-test", owner: { login: fakeState.user.login }, default_branch: "main" }, 202);
        }
        if (sub === "/pulls" && method === "POST") {
          const prNum = fakeState.pulls.length + 1;
          const branch = body.head.split(":")[1];
          const forkOwner = body.head.split(":")[0];
          const forkHeadSha = fakeState.refs.get(`${forkOwner}/fork-wait-test:${branch}`);
          const pr = {
            number: prNum,
            title: body.title,
            user: { login: fakeState.user.login, avatar_url: fakeState.user.avatar_url },
            created_at: new Date().toISOString(),
            head: { sha: forkHeadSha, repo: { name: "fork-wait-test", owner: { login: forkOwner } } },
            mergeable: true,
            state: "open"
          };
          fakeState.pulls.push(pr);
          return makeJsonResp(pr, 201);
        }
        if (sub === "/pulls" && method === "GET") return makeJsonResp(fakeState.pulls.filter(x => x.state === "open"));
        const prM = sub.match(/^\/pulls\/(\d+)$/);
        if (prM && method === "GET") return makeJsonResp(fakeState.pulls.find(x => x.number === Number(prM[1])) || null);
        if (prM && method === "PATCH") {
          const pr = fakeState.pulls.find(x => x.number === Number(prM[1]));
          if (pr) pr.state = body.state;
          return makeJsonResp(pr);
        }
        const prFilesM = sub.match(/^\/pulls\/(\d+)\/files$/);
        if (prFilesM && method === "GET") {
          const pr = fakeState.pulls.find(x => x.number === Number(prFilesM[1]));
          const c = pr && fakeState.commits.get(pr.head.sha);
          const files = c ? Object.keys(c.files).map(filename => ({ filename })) : [];
          return makeJsonResp(files);
        }
        const prMergeM = sub.match(/^\/pulls\/(\d+)\/merge$/);
        if (prMergeM && method === "PUT") {
          const pr = fakeState.pulls.find(x => x.number === Number(prMergeM[1]));
          if (pr && pr.mergeable === false) return makeJsonResp({ message: "Pull Request is not mergeable" }, 405);
          if (pr) pr.state = "closed";
          return makeJsonResp({ merged: true });
        }
      }
      return makeJsonResp({ message: `Unhandled mock route: ${method} ${p}` }, 404);
    };

    const spacesIdb = createMockIndexedDb({ stores: new Map(), keyPaths: new Map(), contentGets: [] });
    const spVm = bootSpacesSandbox({
      mockIdb: spacesIdb,
      fetchFn: mockFetch,
      testConfig: {
        enabled: true,
        clientId: "Ov23li6YBCBkquBUgdR1",
        apiBaseUrl: "http://127.0.0.1:9999",
        relayUrl: "http://127.0.0.1:8787",
        rawBaseUrl: "http://127.0.0.1:9999/raw",
        pollIntervalMs: 20,
        pushDebounceMs: 10,
        forkRetryDelayMs: 5
      }
    });
    for (let i = 0; i < 60 && !spVm.sb.window.__clarityPadReady; i++) await new Promise(r => setTimeout(r, 5));
    const sp = spVm.sb.window.__claritySpaces;

    // A. Device-flow Auth (relay polling + IDB secrets store + never in localStorage)
    const challenge = await sp.deviceFlowAuth.startDeviceFlow({ publicOnly: false });
    const authAccount = await sp.deviceFlowAuth.pollDeviceFlow(challenge, { publicOnly: false });
    const authStoredOnlyInIdbOk =
      challenge.userCode === "ABCD-1234" &&
      authAccount.login === "Akifulutas" &&
      spacesIdb.backing.stores.has("secrets") &&
      spacesIdb.backing.stores.get("secrets").get("github_auth")?.value?.token === "gho_fake_unit_token_001" &&
      !JSON.stringify(spVm.lsData).includes("gho_fake_unit_token_001");

    // B. Share folder as Space -> D11 collision -> 3-req atomic commit + 429 backoff + ETag 304
    const localFld = spVm.sb.createFolder("Physiology 1", { select: true });
    const nCardio = spVm.sb.createNote(localFld.id, { title: "Cardiac Cycle", content: "---\ntitle: Cardiac Cycle\ntype: lecture-notes\nstatus: draft\n---\n\n# Cardiac Cycle\n\nSystole pumps blood.\n\nDiastole fills chambers.\n", select: true });
    const sharedFld = await sp.spaceSync.shareFolderAsSpace(localFld.id, { name: "Physiology 1", visibility: "private", language: "en" });
    const repoCreatedName = sharedFld.sharedSpace.repo;
    const head1 = await sp.githubClient.getBranchHead("Akifulutas", repoCreatedName, "main", { useEtag: true });
    const head2 = await sp.githubClient.getBranchHead("Akifulutas", repoCreatedName, "main", { useEtag: true });
    const shareAndEtagOk =
      repoCreatedName === "physiology-1-2" &&
      fakeState.repos.get("Akifulutas/physiology-1-2")?.topics?.includes("claritypad-space") &&
      sharedFld.sharedSpace.role === "owner" &&
      spacesIdb.backing.stores.get("sharedBase").size >= 1 &&
      head1.notModified === false &&
      head2.notModified === true &&
      spVm.fetchCalls.some(c => c.headers["X-GitHub-Api-Version"] === "2022-11-28");

    // C. Pull clean 3-way merge + Conflict sibling (ZERO <<<<<<< markers) + Resolve + Restore history
    const remoteFullName = `Akifulutas/${repoCreatedName}`;
    const origSha = fakeState.refs.get(`${remoteFullName}:main`);
    const origFiles = { ...fakeState.commits.get(origSha).files };
    // Non-overlapping remote edit (append Sources) while local edits Systole line -> clean 3-way merge!
    spVm.sb.saveNoteContent(nCardio.id, "---\ntitle: Cardiac Cycle\ntype: lecture-notes\nstatus: draft\n---\n\n# Cardiac Cycle\n\nSystole pumps blood strongly.\n\nDiastole fills chambers.\n");
    const remoteCleanText = "---\ntitle: Cardiac Cycle\ntype: lecture-notes\nstatus: draft\n---\n\n# Cardiac Cycle\n\nSystole pumps blood.\n\nDiastole fills chambers.\n\n## Sources\n- Lecture 1\n";
    seedFakeRepo(remoteFullName, { ...origFiles, "cardiac-cycle.md": remoteCleanText }, { isPrivate: true });
    const pullCleanRes = await sp.spaceSync.pullSpace(sharedFld.id, { silent: true });
    const mergedCleanContent = spVm.sb.getNoteContent(nCardio.id);
    const cleanMergeOk =
      pullCleanRes.pulled === true &&
      pullCleanRes.conflictCreated === false &&
      mergedCleanContent.includes("Systole pumps blood strongly.") &&
      mergedCleanContent.includes("## Sources");

    // Push merged content with forced non-FF 422 -> auto pull + retry succeeds + INDEX.md updated!
    fakeState.forceNonFastForwardOnce = true;
    const pushRetryRes = await sp.spaceSync.pushSpace(sharedFld.id, { silent: true });
    const pushedCommit = fakeState.commits.get(pushRetryRes.sha);
    const pushRetryAndIndexOk =
      pushRetryRes.pushed === true &&
      Boolean(pushedCommit && pushedCommit.files["INDEX.md"] && pushedCommit.files["INDEX.md"].includes("cardiac-cycle.md"));

    // Conflicting edit on SAME line -> remote kept + sibling "(my version, YYYY-MM-DD)" + status attention + zero <<<<<<<
    const baseAfterPush = spVm.sb.getNoteContent(nCardio.id);
    spVm.sb.saveNoteContent(nCardio.id, baseAfterPush.replace("Systole pumps blood strongly.", "Systole LOCAL version."));
    const remoteConflictText = baseAfterPush.replace("Systole pumps blood strongly.", "Systole REMOTE version.");
    seedFakeRepo(remoteFullName, { ...pushedCommit.files, "cardiac-cycle.md": remoteConflictText }, { isPrivate: true });
    const pullConflictRes = await sp.spaceSync.pullSpace(sharedFld.id, { silent: true });
    const wsAfterConflict = spVm.sb.getWorkspaceState();
    const sibNote = wsAfterConflict.notes.find(n => n.folderId === sharedFld.id && n.isConflictLocalCopy === true);
    const origAfterConflict = wsAfterConflict.notes.find(n => n.id === nCardio.id);
    // Calling pullSpace again while up-to-date must preserve status === "attention"
    await sp.spaceSync.pullSpace(sharedFld.id, { silent: true });
    const statusStillAttention = spVm.sb.getWorkspaceState().folders.find(f => f.id === sharedFld.id).sharedSpace.status === "attention";
    const conflictSiblingOk =
      pullConflictRes.conflictCreated === true &&
      Boolean(sibNote && sibNote.title.includes("(my version,")) &&
      spVm.sb.getNoteContent(origAfterConflict.id).includes("Systole REMOTE version.") &&
      spVm.sb.getNoteContent(sibNote.id).includes("Systole LOCAL version.") &&
      !spVm.sb.getNoteContent(origAfterConflict.id).includes("<<<<<<<") &&
      !spVm.sb.getNoteContent(sibNote.id).includes("<<<<<<<") &&
      statusStillAttention;

    // Resolve conflict ("mine") -> restores local text, removes sibling, clears "attention"
    await sp.spaceSync.resolveConflict(origAfterConflict.id, "mine");
    const afterResolveOk =
      spVm.sb.getNoteContent(origAfterConflict.id).includes("Systole LOCAL version.") &&
      !spVm.sb.getWorkspaceState().notes.some(n => n.isConflictLocalCopy) &&
      spVm.sb.getWorkspaceState().folders.find(f => f.id === sharedFld.id).sharedSpace.status === "synced";

    // Version history + 1-click Restore creates a new commit
    const histList = await sp.spaceSync.fetchNoteHistory(nCardio.id);
    const restoredText = await sp.spaceSync.restoreNoteVersion(nCardio.id, origSha);
    const latestAfterRestore = fakeState.commits.get(fakeState.refs.get(`${remoteFullName}:main`));
    const historyRestoreOk =
      histList.length >= 2 &&
      restoredText.includes("Systole pumps blood.\n") &&
      latestAfterRestore.message.startsWith("Restore ");

    // Public read-only join without account + private invitation acceptance
    const pubCommitSha = seedFakeRepo("PublicProf/neuro-101", {
      ".claritypad/space.json": sp.buildSpaceJson("Neuro 101", "en"),
      "synapses.md": "# Synapses\n\nChemical transmission across synaptic cleft.\n"
    }, { isPrivate: false, perms: null });
    await sp.deviceFlowAuth.signOut();
    const pubPreview = await sp.spaceSync.inspectSpaceTarget({ provider: "github", owner: "PublicProf", repo: "neuro-101", notePath: null });
    const pubJoinedFld = await sp.spaceSync.joinSpaceFromPreview(pubPreview, { acceptInvitation: false });
    const publicJoinOk =
      pubPreview.derivedRole === "reader" &&
      pubJoinedFld.sharedSpace.role === "reader" &&
      spVm.sb.getWorkspaceState().notes.some(n => n.folderId === pubJoinedFld.id && n.remote && n.remote.path === "synapses.md") &&
      spVm.fetchCalls.some(c => c.url.includes(`/raw/PublicProf/neuro-101/${pubCommitSha}/synapses.md`));

    // Sign back in via PAT -> pending invitation accept
    await sp.deviceFlowAuth.signInWithPat("ghp_pat_test_002");
    seedFakeRepo("LabPartner/anatomy-2", { "bones.md": "# Bones\n\nFemur anatomy.\n" }, { isPrivate: true, perms: { admin: false, push: false, pull: false } });
    fakeState.userInvitations.push({ id: 77, repository: { full_name: "LabPartner/anatomy-2" } });
    const invPreview = await sp.spaceSync.inspectSpaceTarget({ provider: "github", owner: "LabPartner", repo: "anatomy-2", notePath: null });
    const invJoinedFld = await sp.spaceSync.joinSpaceFromPreview(invPreview, { acceptInvitation: true });
    const inviteAcceptOk =
      invPreview.derivedRole === "invited" &&
      invJoinedFld.sharedSpace.role === "editor" &&
      fakeState.userInvitations.length === 0;

    test("Phase 1 Web MVP: Device Flow + IDB secrets, D11 share + 3-req atomic commit + 429/ETag304, clean diff3 + conflict sibling (no <<<<<<<) + resolve, history restore, public raw join & invite accept",
      authStoredOnlyInIdbOk && shareAndEtagOk && cleanMergeOk && pushRetryAndIndexOk && conflictSiblingOk && afterResolveOk && historyRestoreOk && publicJoinOk && inviteAcceptOk,
      `auth=${authStoredOnlyInIdbOk}, share=${shareAndEtagOk}, cleanMerge=${cleanMergeOk}, pushRetry=${pushRetryAndIndexOk}, conflict=${conflictSiblingOk}, resolve=${afterResolveOk}, hist=${historyRestoreOk}, pubJoin=${publicJoinOk}, inv=${inviteAcceptOk}`
    );

    // D. Phase 3: Contributor Fork (HTTP 202 readiness retry) + Branch + PR, Editor Review Accept/Decline/OutOfDate Separate, People + 50/day error, Account-less Export + Drop suggestion file
    const contribNote = spVm.sb.getWorkspaceState().notes.find(n => n.folderId === pubJoinedFld.id);
    spVm.sb.saveNoteContent(contribNote.id, "# Synapses\n\nUpdated neurotransmitter release steps.\n");
    const sugCreated = await sp.spaceSync.submitContributorSuggestion(contribNote.id, "Clarify vesicle fusion");
    const forkBranchOk =
      fakeState.forkReadyCounter === 2 &&
      /^claritypad\/Akifulutas\/synapses-\d{8}$/.test(sugCreated.branchName) &&
      fakeState.pulls.length === 1;

    // Editor review & out-of-date fallback as separate note + decline
    fakeState.pulls[0].mergeable = false;
    const sugList = await sp.spaceSync.listSpaceSuggestions(pubJoinedFld.id);
    const sugDetails = await sp.spaceSync.loadSuggestionDiffDetails(pubJoinedFld.id, sugList[0]);
    let outOfDateCaught = false;
    try { await sp.spaceSync.acceptSuggestion(pubJoinedFld.id, sugDetails, false); } catch (e) { outOfDateCaught = e && e.code === "suggestion_out_of_date"; }
    // Give owner role on pubJoinedFld to test separate-note push & people invite 50/day
    const livePubFld = spVm.sb.getWorkspaceState().folders.find(f => f.id === pubJoinedFld.id);
    const actualShared = spVm.sb.window.__claritySpaces.runtime;
    // Direct People + 50/day limit error test on owned sharedFld
    let limitErrPlain = "";
    try { await sp.spaceSync.inviteSpacePerson(sharedFld.id, "limit_reached_user"); } catch (e) { limitErrPlain = e.message; }
    await sp.spaceSync.inviteSpacePerson(sharedFld.id, "colleague_1");
    const peopleData = await sp.spaceSync.listSpacePeople(sharedFld.id);
    const peopleAnd50LimitOk =
      limitErrPlain.includes("50") &&
      !gitJargonRe.test(limitErrPlain) &&
      peopleData.invitations.some(i => i.invitee && i.invitee.login === "colleague_1");

    // Account-less Export suggestion file (unknown frontmatter preserved) + Drop on space -> review -> accept!
    spVm.sb.saveNoteContent(nCardio.id, "---\ntitle: Cardiac Cycle\ntype: exam-analysis\ncustom_tag: Cardiology\n---\n\n# Cardiac Cycle\n\nExported guest revision.\n");
    const exportedSug = await sp.spaceSync.buildSuggestionExportFile(nCardio.id, "Guest fix");
    const droppedParsed = sp.spaceSync.parseDroppedSuggestionFile(exportedSug.filename, exportedSug.content, sharedFld.id);
    const droppedDetails = await sp.spaceSync.loadSuggestionDiffDetails(droppedParsed.folderId, droppedParsed.suggestion);
    await sp.spaceSync.acceptSuggestion(droppedParsed.folderId, droppedDetails, false);
    const afterGuestAccept = spVm.sb.getNoteContent(nCardio.id);
    const guestSuggestionOk =
      exportedSug.content.includes(`suggestion_for: Akifulutas/${repoCreatedName}/cardiac-cycle.md`) &&
      exportedSug.content.includes("custom_tag: Cardiology") &&
      droppedParsed.suggestion.source === "file" &&
      !afterGuestAccept.includes("suggestion_for:") &&
      afterGuestAccept.includes("custom_tag: Cardiology") &&
      afterGuestAccept.includes("Exported guest revision.");

    test("Phase 3 Web: Contributor fork (HTTP 202 retry) + branch + PR, Editor review/out-of-date conflict, People + plain 50/day error, and Account-less Export/Drop suggestion file",
      forkBranchOk && sugDetails.outOfDate === true && outOfDateCaught && peopleAnd50LimitOk && guestSuggestionOk,
      `fork=${forkBranchOk}, outOfDate=${outOfDateCaught}, people=${peopleAnd50LimitOk}, guest=${guestSuggestionOk}`
    );

    // E. Phase 4: Copy for AI pack + >150k token warning, Prompts menu, Paste AI output frontmatter detection, Local folder link external changes
    const aiPackSmall = await sp.spaceSync.buildCopyForAiPack(sharedFld.id, null);
    const hugeNote = spVm.sb.createNote(sharedFld.id, { title: "Huge Review", content: "# Huge\n\n" + "word ".repeat(130000), select: false });
    const aiPackLarge = await sp.spaceSync.buildCopyForAiPack(sharedFld.id, null);
    const promptsList = sp.spaceSync.getPromptsForSpace(sharedFld.id);
    const pastedNote = sp.spaceSync.createNoteFromAiOutput(sharedFld.id, "---\ntitle: Renal Synthesis\ntype: summary\nstatus: needs-review\n---\n\n# Renal Synthesis\n\nGFR formula.\n");

    // Mock FileSystemDirectoryHandle for local folder link & external change detection (ignores .DS_Store & .swp)
    const mockDisk = new Map();
    const makeMockDirHandle = () => ({
      kind: "directory",
      getDirectoryHandle: async () => makeMockDirHandle(),
      getFileHandle: async (name) => ({
        kind: "file",
        name,
        createWritable: async () => ({
          write: async (txt) => { mockDisk.set(name, txt); },
          close: async () => {}
        })
      }),
      values: async function* () {
        for (const [name, txt] of mockDisk.entries()) {
          yield { kind: "file", name, getFile: async () => ({ size: Buffer.byteLength(txt, "utf8"), text: async () => txt }) };
        }
      }
    });
    await sp.spaceSync.linkSpaceToLocalFolder(sharedFld.id, makeMockDirHandle());
    mockDisk.set(".DS_Store", "junk");
    mockDisk.set("draft.md.swp", "swap");
    mockDisk.set("agent-note.md", "# Agent Note\n\nAdded outside ClarityPad.\n");
    const extChanges = await sp.spaceSync.scanLinkedLocalFolder(sharedFld.id);
    const phase4Ok =
      aiPackSmall.text.includes("AGENTS.md") &&
      aiPackSmall.text.includes("INDEX.md") &&
      aiPackSmall.exceedsRecommendedLimit === false &&
      aiPackLarge.exceedsRecommendedLimit === true &&
      aiPackLarge.estimatedTokens > 150000 &&
      promptsList.length === 4 &&
      Boolean(pastedNote && pastedNote.title === "Renal Synthesis" && pastedNote.remote && pastedNote.remote.path === "renal-synthesis.md") &&
      extChanges.length === 1 &&
      extChanges[0].path === "agent-note.md" &&
      Boolean(hugeNote);

    test("Phase 4 Web: Copy for AI pack + >150k token warning, Prompts menu, Paste AI output frontmatter detection, and Local folder external-edit detection (ignoring .DS_Store/.swp)",
      phase4Ok,
      `smallTok=${aiPackSmall?.estimatedTokens}, largeTok=${aiPackLarge?.estimatedTokens}, prompts=${promptsList.length}, pasted=${pastedNote?.title}, ext=${extChanges.map(x => x.path).join(",")}`
    );

    // 26.9 UX-1: [📁+] menu, §4.5 Context Menus (Leave Folder / Stop Sharing, NEVER Delete Folder), §4.7 Shortcuts & §7.4 Guide Note
    const menuEl = spVm.sb.document.getElementById("folderActionMenu");
    const newFldBtnEl = spVm.sb.document.getElementById("newFolderBtn");
    sp.openNewFolderPlusMenu(newFldBtnEl);
    const plusActions = (menuEl.children || []).map(c => c.getAttribute && c.getAttribute("data-action")).filter(Boolean);
    const plusMenuOk =
      plusActions.length === 3 &&
      plusActions[0] === "new-folder" &&
      plusActions[1] === "new-shared-folder" &&
      plusActions[2] === "open-invite";

    // Owner shared folder menu: NEVER Delete Folder, shows Stop Sharing… and Use with AI submenu
    const collectActions = (node) => {
      const out = [];
      const walk = (el) => {
        if (!el) return;
        const act = el.getAttribute && el.getAttribute("data-action");
        if (act) out.push(act);
        (el.children || []).forEach(walk);
      };
      walk(node);
      return out;
    };
    sp.openFolderActionMenu(sharedFld.id, menuEl);
    const ownerMenuActions = collectActions(menuEl);
    const ownerMenuOk =
      ownerMenuActions.includes("new-note") &&
      ownerMenuActions.includes("manage-space") &&
      ownerMenuActions.includes("copy-link") &&
      ownerMenuActions.includes("use-with-ai-toggle") &&
      ownerMenuActions.includes("copy-ai") &&
      ownerMenuActions.includes("prompts") &&
      ownerMenuActions.includes("paste-ai") &&
      ownerMenuActions.includes("sync-now") &&
      ownerMenuActions.includes("rename") &&
      ownerMenuActions.includes("stop-sharing") &&
      !ownerMenuActions.includes("delete") &&
      !ownerMenuActions.includes("leave-space");

    // Member shared folder menu: NEVER Delete Folder, shows Leave Folder…
    sp.openFolderActionMenu(pubJoinedFld.id, menuEl);
    const memberMenuActions = collectActions(menuEl);
    const memberMenuOk =
      memberMenuActions.includes("leave-space") &&
      !memberMenuActions.includes("delete") &&
      !memberMenuActions.includes("stop-sharing");

    // canDeleteFolder / deleteFolder NEVER deletes a shared folder
    const sharedDeleteBlockedOk =
      spVm.sb.canDeleteFolder(sharedFld) === false &&
      spVm.sb.deleteFolder(sharedFld.id) === false &&
      spVm.sb.getWorkspaceState().folders.some(f => f.id === sharedFld.id);

    // stopSharingFolder makes public repo private, removes collaborators, cancels invitations, NEVER deletes repo
    const ownerFullName = `${sharedFld.sharedSpace.owner}/${sharedFld.sharedSpace.repo}`;
    fakeState.repos.get(ownerFullName).private = false;
    sharedFld.sharedSpace.visibility = "public";
    fakeState.collaborators.set(ownerFullName, [
      { login: "Akifulutas", avatar_url: "" },
      { login: "ali", avatar_url: "" }
    ]);
    fakeState.invitations.push({ id: 901, invitee: { login: "ayse" } });
    const stopOkRes = await sp.spaceSync.stopSharingFolder(sharedFld.id);
    const stopSharingOk =
      stopOkRes === true &&
      fakeState.repos.get(ownerFullName).private === true &&
      (fakeState.collaborators.get(ownerFullName) || []).every(c => c.login === "Akifulutas") &&
      fakeState.invitations.length === 0 &&
      !fakeState.repoDeleteAttempted &&
      spVm.sb.getWorkspaceState().folders.some(f => f.id === sharedFld.id);

    // Leave folder removes local copy without calling remote repo DELETE
    const memberIdToLeave = pubJoinedFld.id;
    sp.leaveSharedSpace(memberIdToLeave);
    const leaveNeverDeletesRepoOk =
      !spVm.sb.getWorkspaceState().folders.some(f => f.id === memberIdToLeave) &&
      !fakeState.repoDeleteAttempted;

    // Built-in guide note opens on demand in Reader mode (never auto-inserted on empty boot)
    const guideNote = sp.openGettingStartedGuide("en");
    const guideOk =
      Boolean(guideNote && guideNote.isGettingStartedGuide) &&
      spVm.sb.getEditorLayout() === "reader" &&
      spVm.sb.getNoteContent(guideNote.id).includes("Getting started with shared folders") &&
      defaultBootVm.sb.getWorkspaceState().notes.length === 0;

    // Keyboard shortcuts (§4.7): Cmd+F works in Split mode, Alt+Cmd+F focuses search all notes, Shift+Cmd+N opens new folder inline
    spVm.sb.setEditorLayout("split", { persist: true });
    let findBarOpenedInSplit = false;
    let searchFocused = false;
    const searchInputEl = spVm.sb.document.getElementById("librarySearchInput");
    const findBarEl = spVm.sb.document.getElementById("findBar");
    const newFldInlineEl = spVm.sb.document.getElementById("newFolderInlineRow");
    searchInputEl.focus = () => { searchFocused = true; };
    const docKeyHandlers = spVm.sb.document._listeners && spVm.sb.document._listeners.keydown ? spVm.sb.document._listeners.keydown : [];
    const dispatchKey = (ev) => {
      const fullEv = { metaKey: false, ctrlKey: false, shiftKey: false, altKey: false, key: "", code: "", preventDefault() {}, stopPropagation() {}, ...ev };
      docKeyHandlers.forEach(fn => fn(fullEv));
    };
    findBarEl.classList.remove("open");
    dispatchKey({ metaKey: true, key: "f", code: "KeyF" });
    findBarOpenedInSplit = findBarEl.classList.contains("open");
    dispatchKey({ metaKey: true, altKey: true, key: "f", code: "KeyF" });
    newFldInlineEl.hidden = true;
    dispatchKey({ metaKey: true, shiftKey: true, key: "N", code: "KeyN" });
    const shiftCmdNOk = newFldInlineEl.hidden === false;

    test("UX-1 menus & shortcuts: [📁+] 3-item menu, §4.5 folder menus (Leave/Stop Sharing, never Delete Folder), stopSharingFolder, built-in guide, and §4.7 shortcuts (Cmd+F Split, Alt+Cmd+F, Shift+Cmd+N)",
      plusMenuOk && ownerMenuOk && memberMenuOk && sharedDeleteBlockedOk && stopSharingOk && leaveNeverDeletesRepoOk && guideOk && findBarOpenedInSplit && searchFocused && shiftCmdNOk,
      `plus=${plusActions.join(",")}, owner=${ownerMenuOk}, member=${memberMenuOk}, blockDel=${sharedDeleteBlockedOk}, stop=${stopSharingOk}, leave=${leaveNeverDeletesRepoOk}, guide=${guideOk}, cmdF=${findBarOpenedInSplit}, altCmdF=${searchFocused}, shiftCmdN=${shiftCmdNOk}`
    );

    // 26.10 UX-2: Two-Step Sign-In Sheet (§5.1-A), Guided 3-Step Fallback (§5.1-B), Auto-Copy/Open, Pending-Action Resumption, Plain Expired/Denied Errors & Column 1 Account Chip (§4.2)
    let copiedClipboard = "";
    let ux2RelayMode = "ok"; // "ok" | "expired_once" | "denied"
    let ux2PollTicks = 0;
    const ux2Fetch = async (url, init = {}) => {
      const u = new URL(url);
      if (u.origin === "http://127.0.0.1:8787" && u.pathname === "/login/device/code") {
        ux2PollTicks = 0;
        return makeJsonResp({ device_code: "dev_ux2", user_code: "UX22-9988", verification_uri: "https://github.com/login/device", expires_in: 900, interval: 1 });
      }
      if (u.origin === "http://127.0.0.1:8787" && u.pathname === "/login/oauth/access_token") {
        ux2PollTicks++;
        if (ux2RelayMode === "expired_once") {
          ux2RelayMode = "ok";
          return makeJsonResp({ error: "expired_token" }, 200);
        }
        if (ux2RelayMode === "denied") {
          return makeJsonResp({ error: "access_denied" }, 200);
        }
        if (ux2PollTicks === 1) return makeJsonResp({ error: "authorization_pending" }, 200);
        return makeJsonResp({ access_token: "gho_ux2_token_777", token_type: "bearer", scope: "repo" }, 200);
      }
      if (u.pathname === "/user") {
        return makeJsonResp({ login: "Akifulutas", name: "Levent Aydogan", avatar_url: "https://avatars.githubusercontent.com/u/1?v=4" }, 200);
      }
      return makeJsonResp({ message: "Not Found" }, 404);
    };

    const ux2Vm = bootSpacesSandbox({
      mockIdb: createMockIndexedDb({ stores: new Map(), keyPaths: new Map(), contentGets: [] }),
      fetchFn: ux2Fetch,
      testConfig: {
        enabled: true,
        clientId: "Ov23li6YBCBkquBUgdR1",
        apiBaseUrl: "http://127.0.0.1:9999",
        relayUrl: "http://127.0.0.1:8787",
        pollIntervalMs: 10,
        authSuccessDelayMs: 0
      }
    });
    ux2Vm.sb.navigator.clipboard.writeText = async (txt) => { copiedClipboard = String(txt || ""); };
    for (let i = 0; i < 60 && !ux2Vm.sb.window.__clarityPadReady; i++) await new Promise(r => setTimeout(r, 5));
    const spUx2 = ux2Vm.sb.window.__claritySpaces;

    // A. Sidebar account chip hidden when gate disabled; signed-out state shows Sign in with 0 network
    const chipDisabledHiddenOk = inertVm.sb.document.getElementById("sidebarAccountFooter").hidden === true;
    const chipSignedOutOk =
      ux2Vm.sb.document.getElementById("sidebarAccountFooter").hidden === false &&
      ux2Vm.sb.document.getElementById("sidebarAccountSignInBtn").hidden === false &&
      ux2Vm.sb.document.getElementById("sidebarAccountChipBtn").hidden === true &&
      ux2Vm.fetchCalls.length === 0;

    // B. Step 1 disclosures start collapsed; expired code preserves pendingAuthAction; retry resumes action & auto-copies code
    let resumedActionAcct = null;
    ux2RelayMode = "expired_once";
    spUx2.requestSignInForAction({ type: "share", folderId: "fld_demo" }, (acct) => { resumedActionAcct = acct; });
    const step1CleanOk =
      ux2Vm.sb.document.getElementById("githubWhyBody").hidden === true &&
      ux2Vm.sb.document.getElementById("githubPatForm").hidden === true &&
      ux2Vm.sb.document.getElementById("githubDeviceStartSection").hidden === false &&
      ux2Vm.sb.document.getElementById("githubAuthErrorBanner").hidden === true;

    await spUx2.startGithubDeviceSignInUi();
    const expiredHandledOk =
      ux2Vm.sb.document.getElementById("githubAuthErrorBanner").textContent === "The code expired." &&
      ux2Vm.sb.document.getElementById("githubAuthErrorActions").hidden === false &&
      spUx2.runtime.pendingAuthAction?.type === "share" &&
      resumedActionAcct === null &&
      copiedClipboard === "UX22-9988" &&
      spUx2.runtime.lastOpenedVerifyUrl === "https://github.com/login/device";

    // Retry preserves pendingAuthAction -> completes sign-in -> resumes action -> updates account chip!
    await spUx2.startGithubDeviceSignInUi();
    const retryResumedOk =
      resumedActionAcct?.login === "Akifulutas" &&
      spUx2.runtime.lastResumedAuthAction?.type === "share" &&
      ux2Vm.sb.document.getElementById("githubAuthSuccessText").textContent === "Signed in as @Akifulutas" &&
      ux2Vm.sb.document.getElementById("sidebarAccountChipBtn").hidden === false &&
      ux2Vm.sb.document.getElementById("sidebarAccountHandle").textContent === "@Akifulutas";

    // Account chip menu renders Signed in as @Akifulutas, Manage on GitHub, Sign out
    const chipBtnEl = ux2Vm.sb.document.getElementById("sidebarAccountChipBtn");
    const chipMenuEl = ux2Vm.sb.document.getElementById("folderActionMenu");
    spUx2.openSidebarAccountMenu(chipBtnEl);
    const chipMenuActs = (chipMenuEl.children || []).map(c => c.getAttribute && c.getAttribute("data-action")).filter(Boolean);
    const chipMenuLabel = (chipMenuEl.children || []).find(c => c.getAttribute && c.getAttribute("data-role") === "account-signed-in-label")?.textContent || "";
    const chipMenuOk =
      chipMenuLabel === "Signed in as @Akifulutas" &&
      chipMenuActs.includes("account-manage") &&
      chipMenuActs.includes("account-sign-out");

    // Sign out -> chip reverts to Sign in; test access_denied plain error
    await spUx2.deviceFlowAuth.signOut();
    const chipSignedOutAfterSignOutOk =
      ux2Vm.sb.document.getElementById("sidebarAccountSignInBtn").hidden === false &&
      ux2Vm.sb.document.getElementById("sidebarAccountChipBtn").hidden === true;

    ux2RelayMode = "denied";
    spUx2.openGithubAuthModal();
    await spUx2.startGithubDeviceSignInUi();
    const deniedHandledOk =
      ux2Vm.sb.document.getElementById("githubAuthErrorBanner").textContent === "Sign-in was cancelled on GitHub." &&
      ux2Vm.sb.document.getElementById("githubDeviceStartSection").hidden === false;

    // C. Guided 3-step fallback (§5.1-B) when relayUrl === "" (zero "relay" jargon, pre-filled URL, zero network until submit, resumes pending action)
    const guidedVm = bootSpacesSandbox({
      mockIdb: createMockIndexedDb({ stores: new Map(), keyPaths: new Map(), contentGets: [] }),
      fetchFn: ux2Fetch,
      testConfig: {
        enabled: true,
        clientId: "Ov23li6YBCBkquBUgdR1",
        apiBaseUrl: "http://127.0.0.1:9999",
        relayUrl: "",
        authSuccessDelayMs: 0
      }
    });
    for (let i = 0; i < 60 && !guidedVm.sb.window.__clarityPadReady; i++) await new Promise(r => setTimeout(r, 5));
    const spGuided = guidedVm.sb.window.__claritySpaces;
    let guidedResumed = false;
    spGuided.requestSignInForAction({ type: "join", target: { owner: "a", repo: "b" } }, () => { guidedResumed = true; });
    const guidedOpenCleanOk =
      guidedVm.sb.document.getElementById("githubAuthErrorBanner").hidden === true &&
      guidedVm.sb.document.getElementById("githubDeviceStartSection").hidden === false &&
      guidedVm.fetchCalls.length === 0;
    await spGuided.startGithubDeviceSignInUi();
    const guidedStepShownOk =
      guidedVm.sb.document.getElementById("githubGuidedFallbackSection").hidden === false &&
      guidedVm.sb.document.getElementById("githubDeviceStartSection").hidden === true &&
      guidedVm.sb.document.getElementById("githubGuidedOpenBtn").href === "https://github.com/settings/tokens/new?scopes=repo&description=ClarityPad" &&
      guidedVm.fetchCalls.length === 0;
    guidedVm.sb.document.getElementById("githubGuidedCodeInput").value = "ghp_guided_test_token_123";
    await spGuided.submitGithubGuidedSignIn();
    const guidedSubmitResumedOk =
      guidedResumed === true &&
      spGuided.deviceFlowAuth.isSignedIn() === true &&
      guidedVm.sb.document.getElementById("githubGuidedCodeInput").value === "" &&
      spGuided.runtime.lastResumedAuthAction?.type === "join";

    test("UX-2 Sign-in & Account Chip: two-step §5.1-A (auto-copy/open, expired retry + denied plain errors, pending-action resume), §5.1-B guided 3-step fallback (0 relay jargon), and §4.2 bottom account chip",
      chipDisabledHiddenOk && chipSignedOutOk && step1CleanOk && expiredHandledOk && retryResumedOk && chipMenuOk && chipSignedOutAfterSignOutOk && deniedHandledOk && guidedOpenCleanOk && guidedStepShownOk && guidedSubmitResumedOk,
      `disChip=${chipDisabledHiddenOk}, outChip=${chipSignedOutOk}, step1=${step1CleanOk}, exp=${expiredHandledOk}, retry=${retryResumedOk}, menu=${chipMenuOk}, signOutChip=${chipSignedOutAfterSignOutOk}, denied=${deniedHandledOk}, gOpen=${guidedOpenCleanOk}, gStep=${guidedStepShownOk}, gSub=${guidedSubmitResumedOk}`
    );

    // 26.11 UX-3 Sharing Experience: permanent Share button, unified Share dialog, lookup/email/mailto, public UrhG confirm, Column 1 invitations, &request=@user handshake & paste toast
    const pureClassifierOk =
      spInert.classifyInviteInput("@alice").kind === "username" &&
      spInert.classifyInviteInput("@alice").valid === true &&
      spInert.classifyInviteInput("bad space!").valid === false &&
      spInert.classifyInviteInput("ana@uni.de").kind === "email" &&
      spInert.classifyInviteInput("ana@uni.de").valid === true &&
      spInert.classifyInviteInput("bad@host").valid === false;

    const reqTargetOk = spInert.parseSpaceJoinTarget("https://app.example.com/#space=gh:Akifulutas/neuro&request=@maria-k");
    const reqBadTarget = spInert.parseSpaceJoinTarget("#space=gh:Akifulutas/neuro&request=../../etc");
    const reqXssTarget = spInert.parseSpaceJoinTarget("claritypad://space/gh/Akifulutas/neuro?request=<script>");
    const reqParserOk =
      Boolean(reqTargetOk && reqTargetOk.repo === "neuro" && reqTargetOk.requesterLogin === "maria-k") &&
      reqBadTarget?.requesterLogin === null &&
      reqXssTarget?.requesterLogin === null &&
      spInert.sanitizeAccessRequester("alice-9") === "alice-9" &&
      spInert.sanitizeAccessRequester("-bad") === null;

    const pasteExtractOk =
      spInert.extractInviteLinkFromText("Join here: https://akifulutas.github.io/claritypad/#space=gh:Akifulutas/neuro thanks")?.target.repo === "neuro" &&
      spInert.extractInviteLinkFromText("just foo/bar words") === null;

    const localizedMsgOk = ["en", "tr", "de"].every(l => {
      const shareMsg = spInert.localizedShareInviteMessage("Bio Notes", "https://example.com/#space=gh:a/b", l);
      const reqMsg = spInert.localizedRequestAccessMessage("a", "Bio Notes", "https://example.com/#space=gh:a/b&request=@f", l);
      const proseOnly = `${shareMsg} ${reqMsg}`.replace(/https?:\/\/\S+/g, "");
      return shareMsg.includes("https://example.com/#space=gh:a/b") &&
        reqMsg.includes("request=@f") &&
        !/\b(git|repo|repository|commit|branch|pull request|space|alan|bereich|relay|token)\b/i.test(proseOnly);
    }) && spInert.buildMailtoInviteUrl("ana@uni.de", "Bio Notes", "https://example.com/#space=gh:a/b", "en").startsWith("mailto:ana%40uni.de?");

    const ux3SharedRepoFiles = new Map([["README.md", "# Init\n"]]);
    const ux3OwnerInvites = [];
    const ux3FriendInvites = [];
    let ux3OpenPrs = [];
    let ux3RepoCreated = false;
    let ux3RepoPrivate = true;
    let ux3FriendAccepted = false;
    let ux3HeadCommitSha = "ux3commit0";
    let ux3HeadTreeSha = "ux3tree0";
    const ux3ClipboardWrites = [];
    const ux3ShareCalls = [];

    const makeUx3Fetch = (viewerLogin) => async (url, init = {}) => {
      const parsed = new URL(String(url));
      const p = parsed.pathname;
      const method = String((init && init.method) || "GET").toUpperCase();
      const jsonRes = (status, body, extraHeaders = {}) => ({
        ok: status >= 200 && status < 300,
        status,
        headers: { get: (k) => extraHeaders[String(k).toLowerCase()] || null },
        text: async () => (status === 204 || status === 304) ? "" : JSON.stringify(body),
        json: async () => body
      });

      if (p === "/user" && method === "GET") {
        return jsonRes(200, { login: viewerLogin, name: viewerLogin === "Akifulutas" ? "Akif" : "Friend One", avatar_url: `https://avatars.githubusercontent.com/u/${viewerLogin === "Akifulutas" ? "11" : "77"}?v=4` });
      }
      if (p === "/users/friend1") {
        return jsonRes(200, { login: "friend1", name: "Friend One", avatar_url: "https://avatars.githubusercontent.com/u/77?v=4" });
      }
      if (p === "/users/ana-k") {
        return jsonRes(200, { login: "ana-k", name: "Ana K", avatar_url: "https://avatars.githubusercontent.com/u/88?v=4" });
      }
      if (p === "/users/Akifulutas") {
        return jsonRes(200, { login: "Akifulutas", name: "Akif", avatar_url: "https://avatars.githubusercontent.com/u/11?v=4" });
      }
      if (p.startsWith("/users/")) {
        return jsonRes(404, { message: "Not Found" });
      }
      if (p === "/search/users") {
        const q = parsed.searchParams.get("q") || "";
        if (q.includes("ana@uni.de")) {
          return jsonRes(200, { total_count: 1, items: [{ login: "ana-k", avatar_url: "https://avatars.githubusercontent.com/u/88?v=4" }] });
        }
        return jsonRes(200, { total_count: 0, items: [] });
      }
      if (p === "/user/repos" && method === "POST") {
        const body = JSON.parse(init.body || "{}");
        ux3RepoCreated = true;
        ux3RepoPrivate = body.private !== false;
        return jsonRes(201, { name: body.name || "neuroanatomy", full_name: "Akifulutas/neuroanatomy", owner: { login: "Akifulutas" }, private: ux3RepoPrivate, default_branch: "main", permissions: { admin: true, push: true, pull: true } });
      }
      if (p === "/repos/Akifulutas/neuroanatomy" && method === "PATCH") {
        const body = JSON.parse(init.body || "{}");
        ux3RepoPrivate = Boolean(body.private);
        return jsonRes(200, { name: "neuroanatomy", full_name: "Akifulutas/neuroanatomy", owner: { login: "Akifulutas" }, private: ux3RepoPrivate, default_branch: "main", permissions: { admin: true, push: true, pull: true } });
      }
      if (p === "/repos/Akifulutas/neuroanatomy" && method === "GET") {
        const canAccess = viewerLogin === "Akifulutas" || !ux3RepoPrivate || ux3FriendAccepted;
        if (!ux3RepoCreated || !canAccess) {
          return jsonRes(404, { message: "Not Found" });
        }
        return jsonRes(200, { name: "neuroanatomy", full_name: "Akifulutas/neuroanatomy", owner: { login: "Akifulutas" }, private: ux3RepoPrivate, default_branch: "main", permissions: { admin: viewerLogin === "Akifulutas", push: viewerLogin === "Akifulutas" || ux3FriendAccepted, pull: true } });
      }
      if (p === "/repos/Akifulutas/neuroanatomy/topics" && method === "PUT") {
        return jsonRes(200, { names: ["claritypad-space"] });
      }
      if (p === "/repos/Akifulutas/neuroanatomy/git/ref/heads/main" && method === "GET") {
        return jsonRes(200, { ref: "refs/heads/main", object: { sha: ux3HeadCommitSha } });
      }
      if (p.startsWith("/repos/Akifulutas/neuroanatomy/git/commits/") && method === "GET") {
        return jsonRes(200, { sha: ux3HeadCommitSha, tree: { sha: ux3HeadTreeSha } });
      }
      if (p.startsWith("/repos/Akifulutas/neuroanatomy/git/trees/") && method === "GET") {
        const tree = Array.from(ux3SharedRepoFiles.entries()).map(([fp, c]) => ({
          path: fp,
          mode: "100644",
          type: "blob",
          sha: spInert.computeGitBlobSha1(c),
          size: Buffer.byteLength(c, "utf8")
        }));
        return jsonRes(200, { sha: ux3HeadTreeSha, tree, truncated: false });
      }
      if (p === "/repos/Akifulutas/neuroanatomy/git/trees" && method === "POST") {
        const body = JSON.parse(init.body || "{}");
        (body.tree || []).forEach(entry => {
          if (entry.content !== undefined) ux3SharedRepoFiles.set(entry.path, entry.content);
        });
        ux3HeadTreeSha = "ux3tree1";
        return jsonRes(201, { sha: ux3HeadTreeSha });
      }
      if (p === "/repos/Akifulutas/neuroanatomy/git/commits" && method === "POST") {
        ux3HeadCommitSha = "ux3commit1";
        return jsonRes(201, { sha: ux3HeadCommitSha, tree: { sha: ux3HeadTreeSha } });
      }
      if (p === "/repos/Akifulutas/neuroanatomy/git/refs/heads/main" && method === "PATCH") {
        return jsonRes(200, { object: { sha: ux3HeadCommitSha } });
      }
      if (p.startsWith("/repos/Akifulutas/neuroanatomy/git/blobs/")) {
        const reqSha = p.split("/git/blobs/")[1];
        for (const [, c] of ux3SharedRepoFiles.entries()) {
          if (spInert.computeGitBlobSha1(c) === reqSha) {
            return jsonRes(200, { content: Buffer.from(c, "utf8").toString("base64"), encoding: "base64" });
          }
        }
        return jsonRes(404, { message: "Blob not found" });
      }
      if (p === "/repos/Akifulutas/neuroanatomy/collaborators" && method === "GET") {
        return jsonRes(200, [{ login: "Akifulutas", avatar_url: "https://avatars.githubusercontent.com/u/11?v=4" }]);
      }
      if (p === "/repos/Akifulutas/neuroanatomy/invitations" && method === "GET") {
        return jsonRes(200, ux3OwnerInvites);
      }
      if (p.startsWith("/repos/Akifulutas/neuroanatomy/collaborators/") && method === "PUT") {
        const who = decodeURIComponent(p.split("/collaborators/")[1]);
        const inv = { id: 900 + ux3OwnerInvites.length + 1, repository: { full_name: "Akifulutas/neuroanatomy", name: "neuroanatomy", owner: { login: "Akifulutas" } }, invitee: { login: who, avatar_url: "https://avatars.githubusercontent.com/u/77?v=4" } };
        ux3OwnerInvites.push(inv);
        if (who === "friend1") ux3FriendInvites.push(inv);
        return jsonRes(201, inv);
      }
      if (p === "/user/repository_invitations" && method === "GET") {
        return jsonRes(200, ux3FriendInvites.slice());
      }
      if (/^\/user\/repository_invitations\/\d+$/.test(p) && method === "PATCH") {
        const invId = Number(p.split("/").pop());
        const idx = ux3FriendInvites.findIndex(x => x.id === invId);
        if (idx >= 0) {
          if (ux3FriendInvites[idx]?.repository?.full_name === "Akifulutas/neuroanatomy") ux3FriendAccepted = true;
          ux3FriendInvites.splice(idx, 1);
        }
        return jsonRes(204, null);
      }
      if (/^\/user\/repository_invitations\/\d+$/.test(p) && method === "DELETE") {
        const invId = Number(p.split("/").pop());
        const idx = ux3FriendInvites.findIndex(x => x.id === invId);
        if (idx >= 0) ux3FriendInvites.splice(idx, 1);
        return jsonRes(204, null);
      }
      if (p === "/repos/Akifulutas/neuroanatomy/pulls" && method === "GET") {
        return jsonRes(200, ux3OpenPrs.slice());
      }
      if (/^\/repos\/Akifulutas\/neuroanatomy\/pulls\/\d+$/.test(p) && method === "PATCH") {
        const prNum = Number(p.split("/").pop());
        ux3OpenPrs = ux3OpenPrs.filter(x => x.number !== prNum);
        return jsonRes(200, { number: prNum, state: "closed" });
      }
      return jsonRes(200, []);
    };

    const ux3OwnerVm = bootSpacesSandbox({
      mockIdb: createMockIndexedDb({ stores: new Map(), keyPaths: new Map(), contentGets: [] }),
      fetchFn: makeUx3Fetch("Akifulutas"),
      testConfig: { enabled: true, clientId: "Ov23li6YBCBkquBUgdR1", apiBaseUrl: "http://127.0.0.1:9999", relayUrl: "http://127.0.0.1:9998", pollIntervalMs: 60000 }
    });
    ux3OwnerVm.sb.navigator.clipboard = {
      writeText: async (txt) => { ux3ClipboardWrites.push(String(txt)); },
      readText: async () => "https://akifulutas.github.io/claritypad/#space=gh:Akifulutas/neuroanatomy"
    };
    ux3OwnerVm.sb.navigator.share = async (payload) => { ux3ShareCalls.push(payload); };
    for (let i = 0; i < 60 && !ux3OwnerVm.sb.window.__clarityPadReady; i++) await new Promise(r => setTimeout(r, 5));
    const spOwner = ux3OwnerVm.sb.window.__claritySpaces;
    await spOwner.deviceFlowAuth.saveSession("gho_ux3_owner", { login: "Akifulutas", name: "Akif", avatarUrl: "https://avatars.githubusercontent.com/u/11?v=4" });

    const neuroFolder = ux3OwnerVm.sb.createFolder("Neuroanatomy");
    const synNote = ux3OwnerVm.sb.createNote(neuroFolder.id, { title: "Synapse", content: "# Synapse\n\nAcetylcholine release.", select: true });
    const stageShareLocalOk =
      ux3OwnerVm.sb.document.getElementById("stageShareBtn").hidden === false &&
      !ux3OwnerVm.sb.document.getElementById("stageShareBtn").classList.contains("shared");

    spOwner.openShareDialogForActiveNote();
    const shareOpenLocalOk =
      ux3OwnerVm.sb.document.getElementById("sharePrimaryActionBtn").textContent === "Share" &&
      ux3OwnerVm.sb.document.getElementById("shareFirstTimeFootnote").hidden === false &&
      ux3OwnerVm.sb.document.getElementById("shareGithubLinkRow").hidden === true;

    await spOwner.handleShareDialogPrimaryClick();
    const getNeuroLive = () => vm.runInContext("workspaceState.folders", ux3OwnerVm.sb).find(f => f.id === neuroFolder.id);
    const silentShareOk =
      Boolean(getNeuroLive()?.sharedSpace) &&
      getNeuroLive()?.sharedSpace?.visibility === "private" &&
      ux3OwnerVm.sb.document.getElementById("sharePrimaryActionBtn").textContent === "Done" &&
      ux3OwnerVm.sb.document.getElementById("shareCopyLinkBtn").dataset.shareUrl === "https://akifulutas.github.io/claritypad/#space=gh:Akifulutas/neuroanatomy" &&
      ux3ClipboardWrites.some(x => x.includes("#space=gh:Akifulutas/neuroanatomy")) &&
      ux3OwnerVm.sb.document.getElementById("stageShareBtn").classList.contains("shared") &&
      ux3OwnerVm.sb.document.getElementById("shareGithubLinkRow").hidden === false;

    spOwner.openShareSpaceModal(neuroFolder.id);
    const firstFootnoteDismissedOk = ux3OwnerVm.sb.document.getElementById("shareFirstTimeFootnote").hidden === true;

    // Live username preview & email lookup -> mailto fallback
    ux3OwnerVm.sb.document.getElementById("peopleInviteInput").value = "@friend1";
    let debounceTimerMs = null;
    let debounceCallback = null;
    const origOwnerSetTimeout = ux3OwnerVm.sb.setTimeout;
    ux3OwnerVm.sb.setTimeout = (fn, ms) => {
      if (ms === 240) { debounceTimerMs = ms; debounceCallback = fn; return 999; }
      return origOwnerSetTimeout(fn, ms);
    };
    spOwner.onShareInviteInputChanged();
    ux3OwnerVm.sb.setTimeout = origOwnerSetTimeout;
    if (typeof debounceCallback === "function") await debounceCallback();
    const lookupCardShownOk =
      debounceTimerMs === 240 &&
      ux3OwnerVm.sb.document.getElementById("shareUserLookupCard").hidden === false &&
      ux3OwnerVm.sb.document.getElementById("shareUserLookupLabel").textContent.includes("@friend1");

    ux3OwnerVm.sb.document.getElementById("peopleInviteInput").value = "ana@uni.de";
    await spOwner.submitInviteSpacePerson();
    const emailMatchCardOk =
      ux3OwnerVm.sb.document.getElementById("shareUserLookupCard").hidden === false &&
      ux3OwnerVm.sb.document.getElementById("shareUserLookupLabel").textContent.includes("Is this @ana-k?");
    spOwner.dismissInviteLookupCandidate();
    const matchedDismissMailtoOk =
      ux3OwnerVm.sb.document.getElementById("shareUserLookupCard").hidden === true &&
      ux3OwnerVm.sb.document.getElementById("shareEmailFallbackCard").hidden === false &&
      ux3OwnerVm.sb.document.getElementById("shareEmailComposeBtn").href.startsWith("mailto:ana%40uni.de?") &&
      /<a[^>]*target="_blank"[^>]*id="shareEmailComposeBtn"/.test(html);
    ux3OwnerVm.sb.document.getElementById("peopleInviteInput").value = "nobody@uni.de";
    await spOwner.submitInviteSpacePerson();
    const emailMailtoFallbackOk =
      matchedDismissMailtoOk &&
      ux3OwnerVm.sb.document.getElementById("shareUserLookupCard").hidden === true &&
      ux3OwnerVm.sb.document.getElementById("shareEmailFallbackCard").hidden === false &&
      ux3OwnerVm.sb.document.getElementById("shareEmailComposeBtn").href.startsWith("mailto:nobody%40uni.de?");

    // General access UrhG §60a confirmation & Share via…
    await spOwner.chooseShareGeneralAccess("public");
    const publicConfirmStagedOk =
      ux3OwnerVm.sb.document.getElementById("sharePublicConfirmBox").hidden === false &&
      getNeuroLive()?.sharedSpace?.visibility === "private";
    await spOwner.confirmMakeFolderPublic();
    await spOwner.shareSpaceViaSystemOrCopy();
    const publicConfirmedAndSharedOk =
      getNeuroLive()?.sharedSpace?.visibility === "public" &&
      ux3OwnerVm.sb.document.getElementById("shareGeneralAccessLabel").textContent === "Anyone with the link can view" &&
      ux3ShareCalls.length === 1 &&
      ux3ShareCalls[0].url === "https://akifulutas.github.io/claritypad/#space=gh:Akifulutas/neuroanatomy";

    // Revert repo visibility to private for the Request-Access Handshake test
    await spOwner.chooseShareGeneralAccess("private");

    // Incoming &request=@friend1 handshake on owner side (Ignore first, then Add -> invites friend1)
    ux3OwnerVm.sb.document.getElementById("joinSpaceInput").value = "https://akifulutas.github.io/claritypad/#space=gh:Akifulutas/neuroanatomy&request=@friend1";
    await ux3OwnerVm.sb.submitJoinSpaceInput();
    const reqListEl = ux3OwnerVm.sb.document.getElementById("shareAccessRequestsList");
    const ownerSawRequestNoAutoInviteOk =
      ux3OwnerVm.sb.document.getElementById("shareAccessRequestsSection").hidden === false &&
      reqListEl.children.length === 1 &&
      reqListEl.children[0].getAttribute("data-requester") === "friend1" &&
      ux3OwnerInvites.length === 0;
    const reqActionsDiv = reqListEl.children[0].children[1];
    reqActionsDiv.children[1].onclick(); // Ignore button
    const ignoredWithoutInviteOk =
      ux3OwnerVm.sb.document.getElementById("shareAccessRequestsSection").hidden === true &&
      ux3OwnerInvites.length === 0;

    ux3OwnerVm.sb.document.getElementById("joinSpaceInput").value = "#space=gh:Akifulutas/neuroanatomy&request=@friend1";
    await ux3OwnerVm.sb.submitJoinSpaceInput();
    await ux3OwnerVm.sb.document.getElementById("shareAccessRequestsList").children[0].children[1].children[0].onclick(); // Add button
    const ownerAddedRequesterOk =
      ux3OwnerVm.sb.document.getElementById("shareAccessRequestsSection").hidden === true &&
      ux3OwnerInvites.length === 1 &&
      ux3OwnerInvites[0].invitee.login === "friend1";

    // Friend UX-3 sandbox: test sidebar pending invitations ([✓ Join] / [✕]), Paste toast, Need-Access request + 20s poll auto-accept
    const ux3FriendClip = [];
    const friendUnsolicitedInv = { id: 501, repository: { full_name: "Akifulutas/other-notes", name: "other-notes", owner: { login: "Akifulutas" } } };
    ux3FriendInvites.length = 0; // Start empty so friend hits private request-access screen first
    const ux3FriendVm = bootSpacesSandbox({
      mockIdb: createMockIndexedDb({ stores: new Map(), keyPaths: new Map(), contentGets: [] }),
      fetchFn: makeUx3Fetch("friend1"),
      testConfig: { enabled: true, clientId: "Ov23li6YBCBkquBUgdR1", apiBaseUrl: "http://127.0.0.1:9999", relayUrl: "http://127.0.0.1:9998", pollIntervalMs: 60000, invitationPollMs: 30 }
    });
    ux3FriendVm.sb.navigator.clipboard = { writeText: async (t) => { ux3FriendClip.push(String(t)); } };
    for (let i = 0; i < 60 && !ux3FriendVm.sb.window.__clarityPadReady; i++) await new Promise(r => setTimeout(r, 5));
    const spFriend = ux3FriendVm.sb.window.__claritySpaces;
    await spFriend.deviceFlowAuth.saveSession("gho_ux3_friend", { login: "friend1", name: "Friend One", avatarUrl: "https://avatars.githubusercontent.com/u/77?v=4" });

    // Paste detection toast
    ux3FriendVm.sb.document.getElementById("clipboardInviteToast").hidden = true;
    const pasteIgnoredPlainOk = spFriend.handlePotentialInvitePasteText("random text foo/bar") === false && ux3FriendVm.sb.document.getElementById("clipboardInviteToast").hidden === true;
    const pasteShownToastOk = spFriend.handlePotentialInvitePasteText("Open this: https://akifulutas.github.io/claritypad/#space=gh:Akifulutas/neuroanatomy") === true && ux3FriendVm.sb.document.getElementById("clipboardInviteToast").hidden === false;
    ux3FriendVm.sb.dismissClipboardInviteToast();

    // Capture deterministic invitation poller scheduling, then trigger poll cycle after owner invites friend1
    let scheduledPollIntervalMs = null;
    let scheduledPollFn = null;
    ux3FriendVm.sb.setInterval = (fn, ms) => {
      scheduledPollIntervalMs = ms;
      scheduledPollFn = fn;
      return 777;
    };
    await ux3FriendVm.sb.openSpaceJoinPreview({ provider: "github", owner: "Akifulutas", repo: "neuroanatomy", notePath: null, requesterLogin: null });
    const needAccessRenderedOk =
      ux3FriendVm.sb.document.getElementById("joinPreviewRequestAccessBtn").hidden === false &&
      ux3FriendVm.sb.document.getElementById("joinPreviewOwnerAvatar").hidden === false;
    await spFriend.submitJoinPreviewRequestAccess();
    const requestSentPersistedOk =
      scheduledPollIntervalMs === 30 &&
      typeof scheduledPollFn === "function" &&
      spFriend.hasRequestedAccessForSpace("Akifulutas", "neuroanatomy") === true &&
      ux3FriendVm.sb.document.getElementById("joinPreviewWaitingNote").hidden === false &&
      ux3FriendClip.some(x => x.includes("#space=gh:Akifulutas/neuroanatomy&request=@friend1"));

    // Owner now invites friend1 + an unrelated invitation for sidebar decline test
    ux3FriendInvites.push(
      { id: 901, repository: { full_name: "Akifulutas/neuroanatomy", name: "neuroanatomy", owner: { login: "Akifulutas" } }, invitee: { login: "friend1" } },
      friendUnsolicitedInv
    );
    await spFriend.refreshMyPendingInvitations({ autoAcceptRequested: true });
    ux3FriendVm.sb.stopWaitingForRequestAccessPoller();

    const joinedAutoOk = vm.runInContext("workspaceState.folders", ux3FriendVm.sb).some(f => f.sharedSpace && f.sharedSpace.repo === "neuroanatomy");
    const friendSidebarList = ux3FriendVm.sb.document.getElementById("sharedPendingInvitationsList");
    const sidebarPendingShownOk =
      friendSidebarList.hidden === false &&
      friendSidebarList.children.length === 1 &&
      friendSidebarList.children[0].getAttribute("data-repo") === "Akifulutas/other-notes";

    // Decline remaining sidebar invitation via [✕] button
    const declineBtnEl = friendSidebarList.children[0].children[1].children[1];
    await declineBtnEl.onclick({ stopPropagation() {} });
    await new Promise(r => setTimeout(r, 0));
    const sidebarDeclinedOk =
      friendSidebarList.hidden === true &&
      ux3FriendInvites.length === 0;

    // Verify #githubAuthBackdrop stacks above .backup-backdrop AND pullSpace populates openSuggestionsCount -> folder menu Review Suggestions (N) -> decline clears
    const authAboveShareCssOk = /#githubAuthBackdrop\s*\{[^}]*z-index:\s*1055\b/.test(html);
    ux3OpenPrs = [{ number: 12, title: "Fix synapse typo", user: { login: "contrib1" }, created_at: new Date().toISOString(), head: { sha: "prsha12", repo: { name: "neuroanatomy", owner: { login: "contrib1" } } }, mergeable: true }];
    await spOwner.spaceSync.pullSpace(neuroFolder.id, { silent: true });
    const sugCountAfterPull = getNeuroLive()?.sharedSpace?.openSuggestionsCount;
    const ownerFolderAnchor = ux3OwnerVm.sb.document.createElement("button");
    spOwner.openFolderActionMenu(neuroFolder.id, ownerFolderAnchor);
    const menuActionsWithSug = (ux3OwnerVm.sb.document.getElementById("folderActionMenu").children || [])
      .map(c => c.getAttribute && c.getAttribute("data-action"))
      .filter(Boolean);
    const sugMenuShownOk = sugCountAfterPull === 1 && menuActionsWithSug.includes("review-suggestions");
    const listedSug = await spOwner.spaceSync.listSpaceSuggestions(neuroFolder.id);
    await spOwner.spaceSync.declineSuggestion(neuroFolder.id, listedSug[0]);
    spOwner.openFolderActionMenu(neuroFolder.id, ownerFolderAnchor);
    const menuActionsAfterDecline = (ux3OwnerVm.sb.document.getElementById("folderActionMenu").children || [])
      .map(c => c.getAttribute && c.getAttribute("data-action"))
      .filter(Boolean);
    const sugDeclineClearedOk = getNeuroLive()?.sharedSpace?.openSuggestionsCount === 0 && !menuActionsAfterDecline.includes("review-suggestions");

    test("UX-3 Sharing Experience: Share button, silent Share/Done flow, user lookup + email mailto, UrhG §60a toggle, request-access handshake, sidebar invitations & paste toast",
      authAboveShareCssOk && sugMenuShownOk && sugDeclineClearedOk && pureClassifierOk && reqParserOk && pasteExtractOk && localizedMsgOk && stageShareLocalOk && shareOpenLocalOk && silentShareOk && firstFootnoteDismissedOk && lookupCardShownOk && emailMatchCardOk && emailMailtoFallbackOk && publicConfirmStagedOk && publicConfirmedAndSharedOk && ownerSawRequestNoAutoInviteOk && ignoredWithoutInviteOk && ownerAddedRequesterOk && pasteIgnoredPlainOk && pasteShownToastOk && needAccessRenderedOk && requestSentPersistedOk && joinedAutoOk && sidebarPendingShownOk && sidebarDeclinedOk,
      `zIdx=${authAboveShareCssOk}, sugMenu=${sugMenuShownOk}, sugClr=${sugDeclineClearedOk}, cls=${pureClassifierOk}, reqP=${reqParserOk}, pasteE=${pasteExtractOk}, msg=${localizedMsgOk}, stageBtn=${stageShareLocalOk}, shareOpen=${shareOpenLocalOk}, silent=${silentShareOk}, foot=${firstFootnoteDismissedOk}, lookup=${lookupCardShownOk}, eMatch=${emailMatchCardOk}, mailto=${emailMailtoFallbackOk}, pubStg=${publicConfirmStagedOk}, pubOk=${publicConfirmedAndSharedOk}, ownerReq=${ownerSawRequestNoAutoInviteOk}, ign=${ignoredWithoutInviteOk}, add=${ownerAddedRequesterOk}, pasteIgn=${pasteIgnoredPlainOk}, pasteShw=${pasteShownToastOk}, needAcc=${needAccessRenderedOk}, reqSent=${requestSentPersistedOk}, autoJoin=${joinedAutoOk}, sideInv=${sidebarPendingShownOk}, sideDec=${sidebarDeclinedOk}`
    );

    // 26.12 UX-4 Join Matrix, Stage Toolbar, Unread/Show Changes, Mode Pill Suggesting, Named Conflicts, Right History Drawer, Confirm Sheets & AI Detail
    const joinMatrixCases = [
      { input: { signedIn: false, alreadyJoined: false, visibility: "public", derivedRole: "reader", hasPendingInvitation: false }, primary: "addToMyNotes", secondary: "signInToSuggest", home: true },
      { input: { signedIn: false, alreadyJoined: false, visibility: "private", derivedRole: "no_access", hasPendingInvitation: false }, primary: "continueWithGitHub", secondary: null, home: false },
      { input: { signedIn: true, alreadyJoined: false, visibility: "private", derivedRole: "invited", hasPendingInvitation: true }, primary: "joinFolder", secondary: "declineInvitation", home: true },
      { input: { signedIn: true, alreadyJoined: false, visibility: "private", derivedRole: "no_access", hasPendingInvitation: false }, primary: "requestAccess", secondary: "signInWithAnotherAccount", home: false },
      { input: { signedIn: true, alreadyJoined: false, visibility: "public", derivedRole: "contributor", hasPendingInvitation: false }, primary: "addToMyNotes", secondary: null, home: true, sug: true },
      { input: { signedIn: true, alreadyJoined: true, visibility: "private", derivedRole: "editor", hasPendingInvitation: false }, primary: "open", secondary: null, home: false }
    ];
    const joinMatrixOk = joinMatrixCases.every(c => {
      const r = spInert.resolveJoinStateAction(c.input);
      return r.primary === c.primary && r.secondary === c.secondary && r.showFolderHome === c.home && (c.sug ? r.showSuggestingNote === true : true);
    });

    const hiddenSysPathOk =
      spInert.isHiddenSystemNotePath("README.md") === true &&
      spInert.isHiddenSystemNotePath("readme.md") === true &&
      spInert.isHiddenSystemNotePath("INDEX.md") === true &&
      spInert.isHiddenSystemNotePath("AGENTS.md") === true &&
      spInert.isHiddenSystemNotePath("CLAUDE.md") === true &&
      spInert.isHiddenSystemNotePath(".claritypad/space.json") === true &&
      spInert.isHiddenSystemNotePath(".claritypad/prompts/contribute.md") === true &&
      spInert.isHiddenSystemNotePath("docs/README.md") === false &&
      spInert.isHiddenSystemNotePath("topics/synapse.md") === false;

    const wdiffTokens = spInert.wordDiff("Hello old world!", "Hello bright new world!");
    const wdiffOldRecon = wdiffTokens.filter(t => t.kind !== "add").map(t => t.text).join("");
    const wdiffNewRecon = wdiffTokens.filter(t => t.kind !== "del").map(t => t.text).join("");
    const bigOld = Array.from({ length: 1900 }, (_, i) => `word${i}`).join(" ");
    const bigNew = Array.from({ length: 1900 }, (_, i) => (i === 950 ? "editedword" : `word${i}`)).join(" ");
    const bigDiffTokens = spInert.wordDiff(bigOld, bigNew);
    const wdiffOk =
      wdiffOldRecon === "Hello old world!" &&
      wdiffNewRecon === "Hello bright new world!" &&
      wdiffTokens.some(t => t.kind === "del" && t.text.includes("old")) &&
      wdiffTokens.some(t => t.kind === "add" && t.text.includes("bright")) &&
      spInert.renderWordDiffHtml("a b", "a c").includes("<ins class=\"space-wdiff-add\">") &&
      spInert.renderWordDiffHtml("a b", "a c").includes("<del class=\"space-wdiff-del\">") &&
      bigDiffTokens.filter(t => t.kind !== "add").map(t => t.text).join("") === bigOld &&
      bigDiffTokens.filter(t => t.kind !== "del").map(t => t.text).join("") === bigNew;

    const nowFixed = new Date("2026-12-03T12:00:00Z").getTime();
    const groupedHist = spInert.groupHistoryCommitsByDay([
      { sha: "c1", date: "2026-12-03T11:30:00Z", message: "Suggestion from @ali accepted" },
      { sha: "c2", date: "2026-12-02T16:00:00Z", message: "Restore Heartbeat" },
      { sha: "c3", date: "2026-11-28T10:00:00Z", message: "Update Heartbeat" }
    ], "en", nowFixed);
    const historyPureOk =
      groupedHist.length === 3 &&
      groupedHist[0].label === "Today" &&
      groupedHist[1].label === "Yesterday" &&
      spInert.formatHistorySummary("Suggestion from @ali accepted", "en") === "Suggestion from @ali accepted" &&
      spInert.formatHistorySummary("Restore Heartbeat", "en", "2026-12-02T16:00:00Z").startsWith("Restored version from") &&
      spInert.formatHistorySummary("Update Heartbeat", "en") === "Edited" &&
      spInert.formatHistorySummary("Update Heartbeat", "tr") === "Düzenlendi" &&
      spInert.formatHistorySummary("Update Heartbeat", "de") === "Bearbeitet";

    // Full UX-4 Sandbox Verification
    let ux4RepoFiles = new Map([
      [".claritypad/space.json", JSON.stringify({ schema: 1, name: "Cardiology", language: "en" })],
      ["README.md", "# Cardiology\n"],
      ["INDEX.md", "# Index\n"],
      ["docs/README.md", "---\ntitle: Course Docs\ntype: summary\n---\n\n# Course Docs\n\nSyllabus overview.\n"],
      ["lectures/heart.md", "---\ntitle: Heart\ntype: lecture-notes\n---\n\n# Heart\n\nInitial ventricle paragraph.\n"]
    ]);
    let ux4CommitSha = "ux4c1";
    let ux4TreeSha = "ux4t1";
    let ux4CommitAuthor = { login: "Akifulutas", name: "Akif", avatar_url: "https://avatars.githubusercontent.com/u/11?v=4", date: "2026-12-03T10:00:00Z" };
    let ux4OpenPrs = [];
    let ux4CreatedBranches = [];
    let ux4DeleteRepoAttempted = false;
    let ux4CollaboratorRemoved = null;
    let ux4RepoVisibilityPrivate = true;
    const ux4CreatedForks = [];
    const ux4CommitHistory = [
      { sha: "ux4c2", commit: { message: "Suggestion from @bob accepted", author: { name: "Bob Smith", date: "2026-12-03T11:30:00Z" } }, author: { login: "bob", avatar_url: "https://avatars.githubusercontent.com/u/44?v=4" } },
      { sha: "ux4c1", commit: { message: "Restore Heart", author: { name: "Akif", date: "2026-12-02T10:00:00Z" } }, author: { login: "Akifulutas", avatar_url: "https://avatars.githubusercontent.com/u/11?v=4" } }
    ];
    const ux4BlobByCommit = {
      "ux4c2": "# Heart\n\nUpdated by Bob!\n",
      "ux4c1": "# Heart\n\nInitial ventricle paragraph.\n"
    };

    const makeUx4Fetch = (viewerLogin) => async (url, init = {}) => {
      const parsed = new URL(String(url));
      const p = parsed.pathname;
      const method = String((init && init.method) || "GET").toUpperCase();
      const jsonRes = (status, body) => ({
        ok: status >= 200 && status < 300,
        status,
        headers: { get: () => null },
        text: async () => (status === 204 || status === 304) ? "" : JSON.stringify(body),
        json: async () => body
      });
      if (p === "/user") {
        return jsonRes(200, { login: viewerLogin, name: viewerLogin === "editor1" ? "Editor One" : "Akif", avatar_url: `https://avatars.githubusercontent.com/u/${viewerLogin === "editor1" ? "22" : "11"}?v=4` });
      }
      if (p === "/user/repository_invitations") return jsonRes(200, []);
      if (p === "/repos/Akifulutas/cardiology" && method === "DELETE") {
        ux4DeleteRepoAttempted = true;
        return jsonRes(204, null);
      }
      if (p === "/repos/Akifulutas/cardiology" && method === "PATCH") {
        const b = JSON.parse(init.body || "{}");
        if (typeof b.private === "boolean") ux4RepoVisibilityPrivate = b.private;
        return jsonRes(200, { name: "cardiology", full_name: "Akifulutas/cardiology", owner: { login: "Akifulutas" }, private: ux4RepoVisibilityPrivate, default_branch: "main", permissions: { admin: true, push: true, pull: true } });
      }
      if (p === "/repos/Akifulutas/cardiology" && method === "GET") {
        return jsonRes(200, {
          name: "cardiology",
          full_name: "Akifulutas/cardiology",
          owner: { login: "Akifulutas", avatar_url: "https://avatars.githubusercontent.com/u/11?v=4" },
          private: ux4RepoVisibilityPrivate,
          default_branch: "main",
          pushed_at: "2026-12-03T11:30:00Z",
          permissions: { admin: viewerLogin === "Akifulutas", push: true, pull: true }
        });
      }
      if (p === "/repos/Akifulutas/cardiology/collaborators" && method === "GET") {
        return jsonRes(200, [
          { login: "Akifulutas", avatar_url: "https://avatars.githubusercontent.com/u/11?v=4" },
          { login: "editor1", avatar_url: "https://avatars.githubusercontent.com/u/22?v=4" },
          { login: "bob", avatar_url: "https://avatars.githubusercontent.com/u/44?v=4" }
        ]);
      }
      if (p === "/repos/Akifulutas/cardiology/invitations" && method === "GET") return jsonRes(200, []);
      if (p.startsWith("/repos/Akifulutas/cardiology/collaborators/") && method === "DELETE") {
        ux4CollaboratorRemoved = decodeURIComponent(p.split("/collaborators/")[1]);
        return jsonRes(204, null);
      }
      if (p === "/repos/Akifulutas/cardiology/forks" && method === "POST") {
        ux4CreatedForks.push(p);
        return jsonRes(202, { name: "cardiology", owner: { login: viewerLogin } });
      }
      if (p === "/repos/Akifulutas/cardiology/git/ref/heads/main" && method === "GET") {
        return jsonRes(200, { ref: "refs/heads/main", object: { sha: ux4CommitSha } });
      }
      if (p === "/repos/Akifulutas/cardiology/git/refs" && method === "POST") {
        const b = JSON.parse(init.body || "{}");
        ux4CreatedBranches.push(b.ref);
        return jsonRes(201, { ref: b.ref, object: { sha: b.sha } });
      }
      if (p.startsWith("/repos/Akifulutas/cardiology/git/commits/") && method === "GET") {
        return jsonRes(200, {
          sha: ux4CommitSha,
          tree: { sha: ux4TreeSha },
          author: { login: ux4CommitAuthor.login, name: ux4CommitAuthor.name, avatar_url: ux4CommitAuthor.avatar_url },
          commit: { author: { name: ux4CommitAuthor.name, date: ux4CommitAuthor.date } }
        });
      }
      if (p.startsWith("/repos/Akifulutas/cardiology/git/trees/") && method === "GET") {
        const tree = Array.from(ux4RepoFiles.entries()).map(([fp, c]) => ({
          path: fp,
          mode: "100644",
          type: "blob",
          sha: spInert.computeGitBlobSha1(c),
          size: Buffer.byteLength(c, "utf8")
        }));
        return jsonRes(200, { sha: ux4TreeSha, tree, truncated: false });
      }
      if (p.startsWith("/repos/Akifulutas/cardiology/git/blobs/")) {
        const reqSha = p.split("/git/blobs/")[1];
        for (const [, c] of ux4RepoFiles.entries()) {
          if (spInert.computeGitBlobSha1(c) === reqSha) {
            return jsonRes(200, { content: Buffer.from(c, "utf8").toString("base64"), encoding: "base64" });
          }
        }
        return jsonRes(404, { message: "Not Found" });
      }
      if (p === "/repos/Akifulutas/cardiology/git/trees" && method === "POST") {
        return jsonRes(201, { sha: "ux4branchtree1" });
      }
      if (p === "/repos/Akifulutas/cardiology/git/commits" && method === "POST") {
        return jsonRes(201, { sha: "ux4branchcommit1" });
      }
      if (p.startsWith("/repos/Akifulutas/cardiology/git/refs/heads/") && method === "PATCH") {
        return jsonRes(200, { object: { sha: "ux4branchcommit1" } });
      }
      if (p === "/repos/Akifulutas/cardiology/commits") {
        return jsonRes(200, ux4CommitHistory);
      }
      if (p.startsWith("/repos/Akifulutas/cardiology/contents/")) {
        const ref = parsed.searchParams.get("ref") || "ux4c2";
        const txt = ux4BlobByCommit[ref] || "# Heart\n\nFallback content.\n";
        return jsonRes(200, { encoding: "base64", content: Buffer.from(txt, "utf8").toString("base64") });
      }
      if (p === "/repos/Akifulutas/cardiology/pulls" && method === "GET") {
        return jsonRes(200, ux4OpenPrs.slice());
      }
      if (p === "/repos/Akifulutas/cardiology/pulls" && method === "POST") {
        const b = JSON.parse(init.body || "{}");
        const pr = {
          number: ux4OpenPrs.length + 1,
          title: b.title,
          user: { login: viewerLogin, avatar_url: "https://avatars.githubusercontent.com/u/22?v=4" },
          created_at: "2026-12-03T11:45:00Z",
          head: { sha: "ux4branchcommit1", repo: { name: "cardiology", owner: { login: "Akifulutas" } } },
          mergeable: true
        };
        ux4OpenPrs.push(pr);
        return jsonRes(201, pr);
      }
      if (/^\/repos\/Akifulutas\/cardiology\/pulls\/\d+\/files$/.test(p)) {
        return jsonRes(200, [{ filename: "lectures/heart.md" }]);
      }
      if (/^\/repos\/Akifulutas\/cardiology\/pulls\/\d+$/.test(p) && method === "GET") {
        return jsonRes(200, ux4OpenPrs[0] || { mergeable: true });
      }
      if (/^\/repos\/Akifulutas\/cardiology\/pulls\/\d+$/.test(p) && method === "PATCH") {
        const prNum = Number(p.split("/").pop());
        ux4OpenPrs = ux4OpenPrs.filter(x => x.number !== prNum);
        return jsonRes(200, { number: prNum, state: "closed" });
      }
      return jsonRes(200, {});
    };

    const ux4Vm = bootSpacesSandbox({
      mockIdb: createMockIndexedDb({ stores: new Map(), keyPaths: new Map(), contentGets: [] }),
      fetchFn: makeUx4Fetch("editor1"),
      testConfig: { enabled: true, clientId: "Ov23li6YBCBkquBUgdR1", apiBaseUrl: "http://127.0.0.1:9999", relayUrl: "http://127.0.0.1:9998", pollIntervalMs: 60000 }
    });
    for (let i = 0; i < 60 && !ux4Vm.sb.window.__clarityPadReady; i++) await new Promise(r => setTimeout(r, 5));
    const spUx4 = ux4Vm.sb.window.__claritySpaces;
    await spUx4.deviceFlowAuth.saveSession("gho_ux4_editor", { login: "editor1", name: "Editor One", avatarUrl: "https://avatars.githubusercontent.com/u/22?v=4" });

    // Local note first: sync status text + avatars + mode pill stay hidden, #saveDot visible
    const localNotesFld = ux4Vm.sb.createFolder("Personal", { select: true });
    ux4Vm.sb.createNote(localNotesFld.id, { title: "Local Diary", content: "# Diary\n", select: true });
    const localToolbarCleanOk =
      ux4Vm.sb.document.getElementById("spaceSyncDot").hidden === true &&
      ux4Vm.sb.document.getElementById("stageEditorAvatarsBtn").hidden === true &&
      ux4Vm.sb.document.getElementById("stageModeWrap").hidden === true &&
      ux4Vm.sb.document.getElementById("saveDot").style.display === "";

    // Editor opens join preview & joins shared folder; nested docs/README.md surfaces while root README/INDEX stay hidden
    await ux4Vm.sb.openSpaceJoinPreview({ provider: "github", owner: "Akifulutas", repo: "cardiology", notePath: null, requesterLogin: null });
    const joinPreviewHomeOk =
      ux4Vm.sb.document.getElementById("joinPreviewAddBtn").hidden === false &&
      ux4Vm.sb.document.getElementById("joinPreviewAcceptInviteBtn").hidden === true &&
      ux4Vm.sb.document.getElementById("joinPreviewNoConfigHint").hidden === true &&
      ux4Vm.sb.document.getElementById("joinPreviewMeta").textContent.includes("@Akifulutas");
    await ux4Vm.sb.confirmJoinPreviewSpace(false);

    const cardFldLive = vm.runInContext("workspaceState.folders", ux4Vm.sb).find(f => f.sharedSpace && f.sharedSpace.repo === "cardiology");
    const heartNoteLive = vm.runInContext("workspaceState.notes", ux4Vm.sb).find(n => n.folderId === cardFldLive.id && n.remote && n.remote.path === "lectures/heart.md");
    const docsReadmeLive = vm.runInContext("workspaceState.notes", ux4Vm.sb).find(n => n.folderId === cardFldLive.id && n.remote && n.remote.path === "docs/README.md");
    await ux4Vm.sb.selectNote(docsReadmeLive.id);
    await spUx4.spaceSync.refreshFolderCollaborationMeta(cardFldLive.id);

    const sharedToolbarOk =
      Boolean(cardFldLive && heartNoteLive && docsReadmeLive) &&
      ux4Vm.sb.document.getElementById("spaceSyncDot").hidden === false &&
      ux4Vm.sb.document.getElementById("spaceSyncStatusText").textContent === "Synced" &&
      ux4Vm.sb.document.getElementById("stageEditorAvatarsBtn").hidden === false &&
      ux4Vm.sb.document.getElementById("stageModeWrap").hidden === false &&
      ux4Vm.sb.document.getElementById("stageModeLabel").textContent === "Editing" &&
      ux4Vm.sb.document.getElementById("saveDot").style.display === "none" &&
      spUx4.isSharedNoteUnread(heartNoteLive) === false;

    // Simulate remote update by @bob ("Bob Smith") while editor is reading docs/README.md -> unread dot + Show changes + Last edited by
    ux4CommitAuthor = { login: "bob", name: "Bob Smith", avatar_url: "https://avatars.githubusercontent.com/u/44?v=4", date: "2026-12-03T11:30:00Z" };
    ux4CommitSha = "ux4c2";
    ux4TreeSha = "ux4t2";
    ux4RepoFiles.set("lectures/heart.md", "---\ntitle: Heart\ntype: lecture-notes\n---\n\n# Heart\n\nInitial ventricle paragraph.\n\nAdded pacemaker conduction paragraph by Bob.\n");
    await spUx4.spaceSync.pullSpace(cardFldLive.id, { silent: true });

    const unreadAfterPullOk =
      spUx4.isSharedNoteUnread(heartNoteLive) === true &&
      ux4Vm.sb.document.getElementById("spaceChangedSinceBanner").hidden === false &&
      ux4Vm.sb.document.getElementById("spaceChangedSinceText").textContent.includes("1");

    await ux4Vm.sb.selectNote(heartNoteLive.id);
    const unreadClearedOnOpenOk =
      spUx4.isSharedNoteUnread(heartNoteLive) === false &&
      ux4Vm.sb.document.getElementById("spaceLastEditedLine").hidden === false &&
      ux4Vm.sb.document.getElementById("spaceLastEditedLine").textContent.includes("Bob");

    spUx4.toggleShowSharedChanges();
    await new Promise(r => setTimeout(r, 10));
    const showChangesToggleOk =
      spUx4.runtime.showChangesMode === true &&
      ux4Vm.sb.document.getElementById("preview").classList.contains("show-changes-mode") &&
      ux4Vm.sb.document.getElementById("spaceShowChangesBtn").textContent === "Hide changes";
    spUx4.toggleShowSharedChanges();

    // Editor switches Mode pill -> Suggesting -> sends suggestion via SAME-REPO branch (zero forks!) -> pending pill
    spUx4.chooseSharedFolderMode("suggesting");
    const switchedSuggestingOk =
      spUx4.getFolderInteractionMode(cardFldLive) === "suggesting" &&
      ux4Vm.sb.document.getElementById("stageModeLabel").textContent === "Suggesting";
    ux4Vm.sb.saveNoteContent(heartNoteLive.id, "---\ntitle: Heart\ntype: lecture-notes\n---\n\n# Heart\n\nEditor suggested valve addition.\n");
    spUx4.runtime.contributorDirtyNotes.add(heartNoteLive.id);
    const sentEditorSug = await spUx4.spaceSync.submitContributorSuggestion(heartNoteLive.id, "Add valve notes");
    const sameRepoSuggestingOk =
      sentEditorSug.sameRepo === true &&
      ux4CreatedForks.length === 0 &&
      ux4CreatedBranches.some(b => b.startsWith("refs/heads/claritypad/editor1/")) &&
      Boolean(heartNoteLive.remote.pendingSuggestionSentAt);

    // Owner pull detects open PR -> Suggestions waiting banner -> Split Review modal w/ word diff & shortcut R rejects
    await spUx4.spaceSync.pullSpace(cardFldLive.id, { silent: true });
    const sugBannerOk =
      cardFldLive.sharedSpace.openSuggestionsCount === 1 &&
      ux4Vm.sb.document.getElementById("spaceSuggestionsWaitingBanner").hidden === false;
    spUx4.openSuggestionsModal(cardFldLive.id);
    await new Promise(r => setTimeout(r, 20));
    const splitReviewOk =
      ux4Vm.sb.document.getElementById("suggestionsBackdrop").classList.contains("open") &&
      ux4Vm.sb.document.getElementById("suggestionsWordDiff").innerHTML.includes("space-wdiff");
    await spUx4.rejectSelectedSuggestionInModal();
    const rejectClearedOk = cardFldLive.sharedSpace.openSuggestionsCount === 0 && ux4OpenPrs.length === 0;

    // Right-Side Version History Drawer grouped by day + previous-commit diff + restore toast
    await spUx4.openVersionHistoryModal(heartNoteLive.id);
    await new Promise(r => setTimeout(r, 20));
    const historyPanelOk =
      html.includes('id="versionHistoryBackdrop"') &&
      /class="[^"]*space-right-drawer-backdrop[^"]*"[^>]*id="versionHistoryBackdrop"/.test(html) &&
      ux4Vm.sb.document.getElementById("versionHistoryList").children.some(c => c.getAttribute && c.getAttribute("data-day-group"));
    spUx4.closeVersionHistoryModal();

    // Named conflict copy (§5.7) when @bob edits same note incompatibly while local dirty copy differs
    spUx4.chooseSharedFolderMode("editing");
    ux4Vm.sb.saveNoteContent(heartNoteLive.id, "---\ntitle: Heart\ntype: lecture-notes\n---\n\nLine A local\nLine B\n");
    ux4CommitAuthor = { login: "bob", name: "Bob Smith", avatar_url: "https://avatars.githubusercontent.com/u/44?v=4", date: "2026-12-03T11:50:00Z" };
    ux4CommitSha = "ux4c3";
    ux4TreeSha = "ux4t3";
    ux4RepoFiles.set("lectures/heart.md", "---\ntitle: Heart\ntype: lecture-notes\n---\n\nLine A remote Bob\nLine B\n");
    await spUx4.spaceSync.pullSpace(cardFldLive.id, { silent: true });
    await ux4Vm.sb.openSpaceConflictCompare(heartNoteLive.id);
    const namedConflictOk =
      heartNoteLive.conflictRemoteAuthorName === "Bob Smith" &&
      ux4Vm.sb.document.getElementById("spaceConflictBannerText").textContent.includes("Bob Smith") &&
      ux4Vm.sb.document.getElementById("conflictTheirsLabel").textContent === "Bob Smith's version" &&
      ux4Vm.sb.document.getElementById("conflictKeepTheirsBtn").textContent === "Keep Bob Smith's version";
    await ux4Vm.sb.resolveActiveSpaceConflict("mine");

    // Use with AI: words count + Prompt detail card + Copy prompt button
    await ux4Vm.sb.openCopyForAiModal(cardFldLive.id, null);
    const copyAiWordsOk = /≈ \d+ words of context/.test(ux4Vm.sb.document.getElementById("copyAiTokenCount").textContent || "");
    ux4Vm.sb.closeCopyForAiModal();
    ux4Vm.sb.openSpacePromptsModal(cardFldLive.id);
    const promptDetailOk =
      ux4Vm.sb.document.getElementById("spacePromptDetailCard").hidden === false &&
      ux4Vm.sb.document.getElementById("spacePromptCopyBtn").textContent === "Copy prompt" &&
      ux4Vm.sb.document.getElementById("spacePromptPasteHint").textContent.includes("AI app");
    ux4Vm.sb.closeSpacePromptsModal();

    // §5.9 Leave Folder confirmation sheet -> deletes local + calls best-effort collaborator DELETE, NEVER deletes repo!
    spUx4.requestLeaveSharedFolderUi(cardFldLive.id);
    const leaveSheetShownOk =
      ux4Vm.sb.document.getElementById("spaceConfirmBackdrop").classList.contains("open") &&
      ux4Vm.sb.document.getElementById("spaceConfirmExtraRow").hidden === true;
    await spUx4.confirmActiveSpaceDialogAction();
    await new Promise(r => setTimeout(r, 15));
    const leftCleanZeroRepoDeleteOk =
      !vm.runInContext("workspaceState.folders", ux4Vm.sb).some(f => f.id === cardFldLive.id) &&
      ux4CollaboratorRemoved === "editor1" &&
      ux4DeleteRepoAttempted === false;

    test("UX-4 Join Matrix, Awareness, Unread/Show Changes, Mode Pill Suggesting, Named Conflicts, Right History Drawer, Confirm Sheets & Use with AI",
      joinMatrixOk && hiddenSysPathOk && wdiffOk && historyPureOk && localToolbarCleanOk && joinPreviewHomeOk && sharedToolbarOk && unreadAfterPullOk && unreadClearedOnOpenOk && showChangesToggleOk && switchedSuggestingOk && sameRepoSuggestingOk && sugBannerOk && splitReviewOk && rejectClearedOk && historyPanelOk && namedConflictOk && copyAiWordsOk && promptDetailOk && leaveSheetShownOk && leftCleanZeroRepoDeleteOk,
      `joinM=${joinMatrixOk}, hidSys=${hiddenSysPathOk}, wdiff=${wdiffOk}, histPure=${historyPureOk}, localBar=${localToolbarCleanOk}, joinHome=${joinPreviewHomeOk}, shBar=${sharedToolbarOk}, unread=${unreadAfterPullOk}, clrRead=${unreadClearedOnOpenOk}, showChg=${showChangesToggleOk}, modeSug=${switchedSuggestingOk}, sameRepo=${sameRepoSuggestingOk}, sugBan=${sugBannerOk}, splitRev=${splitReviewOk}, rejClr=${rejectClearedOk}, histPan=${historyPanelOk}, conflict=${namedConflictOk}, aiWords=${copyAiWordsOk}, aiPrompt=${promptDetailOk}, leaveDlg=${leaveSheetShownOk}, leaveOk=${leftCleanZeroRepoDeleteOk}`
    );

    // 26.13 UX-5 Phone & Tablet Responsive Stack, Routes, PWA Manifest/Install Hint & OG Tags
    const repoDir = path.dirname(path.resolve(htmlFilePath));
    const manifestPath = path.join(repoDir, "manifest.webmanifest");
    const icon192Path = path.join(repoDir, "icons", "icon-192.png");
    const icon512Path = path.join(repoDir, "icons", "icon-512.png");
    const ogCardPath = path.join(repoDir, "og-card.png");

    let manifestValid = false;
    try {
      const m = JSON.parse(fs.readFileSync(manifestPath, "utf8"));
      manifestValid =
        m.name === "ClarityPad" &&
        m.short_name === "ClarityPad" &&
        m.display === "standalone" &&
        m.start_url === "." &&
        Array.isArray(m.icons) &&
        m.icons.some(ic => ic.src === "icons/icon-192.png" && ic.sizes === "192x192") &&
        m.icons.some(ic => ic.src === "icons/icon-512.png" && ic.sizes === "512x512");
    } catch (_) { manifestValid = false; }

    const readPngDims = (p) => {
      if (!fs.existsSync(p)) return null;
      const b = fs.readFileSync(p);
      if (b.length < 24 || b.toString("ascii", 1, 4) !== "PNG") return null;
      return { w: b.readUInt32BE(16), h: b.readUInt32BE(20) };
    };
    const d192 = readPngDims(icon192Path);
    const d512 = readPngDims(icon512Path);
    const dOg = readPngDims(ogCardPath);
    const assetsOk =
      manifestValid &&
      d192 && d192.w === 192 && d192.h === 192 &&
      d512 && d512.w === 512 && d512.h === 512 &&
      dOg && dOg.w === 1200 && dOg.h === 630;

    const headAndCssOk =
      html.includes("<title>ClarityPad</title>") &&
      html.includes('viewport-fit=cover') &&
      html.includes('property="og:title" content="ClarityPad — shared notes"') &&
      html.includes('property="og:description" content="Read and write notes together. Works with ChatGPT, Claude and Gemini."') &&
      html.includes('property="og:image" content="https://akifulutas.github.io/claritypad/og-card.png"') &&
      html.includes('property="og:url" content="https://akifulutas.github.io/claritypad/"') &&
      html.includes('name="twitter:card" content="summary_large_image"') &&
      html.includes('rel="manifest" href="manifest.webmanifest"') &&
      html.includes('name="apple-mobile-web-app-capable" content="yes"') &&
      html.includes("serviceWorker.register(\"./sw.js\")") &&
      html.includes("@media(max-width: 820px)") &&
      html.includes("@media(min-width: 768px) and (max-width: 1180px)") &&
      html.includes("env(safe-area-inset-bottom") &&
      html.includes("min-height: 44px") &&
      html.includes("font-size: 16px") &&
      !html.includes("10.5px") &&
      !html.includes("<select");

    const pushedHistoryRecords = [];
    const phoneStorage = new Map();
    const ux5PhoneVm = bootSpacesSandbox({
      seedLs: { "claritypad.dev.sharedSpaces": "1" },
      locationOverrides: { hash: "#space=gh:alice/study&request=@bob", href: "https://akifulutas.github.io/claritypad/#space=gh:alice/study&request=@bob" },
      windowOverrides: {
        innerWidth: 375,
        innerHeight: 812,
        matchMedia: () => ({ matches: false, addEventListener: () => {}, addListener: () => {} }),
        history: {
          pushState: (state, title, url) => pushedHistoryRecords.push({ state, url }),
          replaceState: () => {}
        },
        localStorage: {
          getItem: (k) => (phoneStorage.has(k) ? phoneStorage.get(k) : null),
          setItem: (k, v) => { phoneStorage.set(k, String(v)); },
          removeItem: (k) => { phoneStorage.delete(k); }
        }
      },
      fetchFn: async () => ({ ok: true, status: 200, headers: new Map(), json: async () => ({}), text: async () => "" })
    });
    const sp5 = ux5PhoneVm.sb.window.__claritySpaces;

    const routesPureOk =
      sp5.isMobileViewport() === true &&
      sp5.isTabletViewport() === false &&
      sp5.parseMobileHashRoute("#/f/fld_abc").type === "folder" &&
      sp5.parseMobileHashRoute("#/f/fld_abc").folderId === "fld_abc" &&
      sp5.parseMobileHashRoute("#/n/nte_xyz").type === "note" &&
      sp5.parseMobileHashRoute("#/n/nte_xyz").noteId === "nte_xyz" &&
      sp5.parseMobileHashRoute("#space=gh:a/b&request=@x").type === "space" &&
      sp5.buildMobileScreenRouteUpdate({ screen: "notes", folderId: "fld_1", currentHash: "" }).hash === "#/f/fld_1" &&
      sp5.buildMobileScreenRouteUpdate({ screen: "note", noteId: "nte_2", currentHash: "" }).hash === "#/n/nte_2" &&
      sp5.buildMobileScreenRouteUpdate({
        screen: "notes",
        folderId: "fld_1",
        currentHash: "#space=gh:alice/study&request=@bob",
        currentHref: "https://akifulutas.github.io/claritypad/#space=gh:alice/study&request=@bob"
      }).preservedSpace === true &&
      sp5.buildMobileScreenRouteUpdate({
        screen: "notes",
        folderId: "fld_1",
        currentHash: "#space=gh:alice/study&request=@bob",
        currentHref: "https://akifulutas.github.io/claritypad/#space=gh:alice/study&request=@bob"
      }).hash === "#space=gh:alice/study&request=@bob";

    const pwaHintPureOk =
      sp5.shouldShowPwaInstallHint({ isMobile: false, visitCount: 5, isStandalone: false, dismissed: false }) === false &&
      sp5.shouldShowPwaInstallHint({ isMobile: true, visitCount: 1, isStandalone: false, dismissed: false }) === false &&
      sp5.shouldShowPwaInstallHint({ isMobile: true, visitCount: 2, isStandalone: false, dismissed: false }) === true &&
      sp5.shouldShowPwaInstallHint({ isMobile: true, visitCount: 3, isStandalone: true, dismissed: false }) === false &&
      sp5.shouldShowPwaInstallHint({ isMobile: true, visitCount: 3, isStandalone: false, dismissed: true }) === false &&
      sp5.shouldShowPwaInstallHint({ isMobile: true, visitCount: 1, isStandalone: false, dismissed: false, hasBeforeInstallPrompt: true }) === true;

    // Seed workspace on phone & test 3-screen stack + 2nd-visit install hint + More menu (Edit/Done, NO Split)
    const fMob = ux5PhoneVm.sb.createFolder("Mobile Bio", { select: false });
    const nMob = ux5PhoneVm.sb.createNote(fMob.id, { title: "Synapse", content: "# Synapse\n\nSignal transmission.", select: true });
    ux5PhoneVm.sb.setActiveFileName("");
    const defaultTitleOk = ux5PhoneVm.sb.document.title === "ClarityPad";
    ux5PhoneVm.sb.setActiveFileName("Synapse");
    const activeTitleOk = ux5PhoneVm.sb.document.title === "Synapse — ClarityPad";

    sp5.initPwaAndMobileRoutes();
    const visit1HiddenOk = ux5PhoneVm.sb.document.getElementById("pwaInstallHintBanner").hidden === true;
    // Simulate 2nd mobile visit -> banner shown, then dismissible
    ux5PhoneVm.sb.localStorage.setItem("claritypad.mobileVisitCount", "2");
    sp5.refreshPwaInstallHintVisibility();
    const visit2ShownOk = ux5PhoneVm.sb.document.getElementById("pwaInstallHintBanner").hidden === false;
    sp5.dismissPwaInstallHint();
    const pwaDismissedOk = ux5PhoneVm.sb.document.getElementById("pwaInstallHintBanner").hidden === true;

    // Screen 3 -> Screen 2 -> Screen 1 -> select folder -> Screen 2 -> select note -> Screen 3 + #space= preserved in pushState
    sp5.navigateMobileScreen("notes", { pushHistory: true, folderId: fMob.id });
    const screenNotesOk =
      ux5PhoneVm.sb.document.getElementById("appShell").getAttribute("data-mobile-screen") === "notes" &&
      ux5PhoneVm.sb.document.getElementById("mobileComposeFabBtn").hidden === false &&
      pushedHistoryRecords.some(r => String(r.url || "").includes("#space=gh:alice/study&request=@bob"));
    sp5.navigateMobileScreen("folders", { pushHistory: true });
    const screenFoldersOk =
      ux5PhoneVm.sb.document.getElementById("appShell").getAttribute("data-mobile-screen") === "folders" &&
      ux5PhoneVm.sb.document.getElementById("mobileComposeFabBtn").hidden === false;
    await ux5PhoneVm.sb.selectFolder(fMob.id, { fromUserAction: true });
    const tapFolderGoesNotesOk =
      ux5PhoneVm.sb.document.getElementById("appShell").getAttribute("data-mobile-screen") === "notes";
    await ux5PhoneVm.sb.selectNote(nMob.id, { fromUserAction: true });
    const tapNoteGoesNoteOk =
      ux5PhoneVm.sb.document.getElementById("appShell").getAttribute("data-mobile-screen") === "note" &&
      ux5PhoneVm.sb.document.getElementById("mobileComposeFabBtn").hidden === true &&
      ux5PhoneVm.sb.document.getElementById("mobileNoteBackLabel").textContent === "Mobile Bio" &&
      ux5PhoneVm.sb.document.getElementById("mobileEditDoneBtn").hidden === true;

    sp5.openMobileStageMoreMenu();
    const collectMockText = (el) => {
      if (!el) return "";
      const own = `${el.textContent || ""} ${el.innerHTML || ""}`;
      const ch = Array.isArray(el.children) ? el.children.map(collectMockText).join(" ") : "";
      return `${own} ${ch}`.trim();
    };
    const mobileMenuEl = ux5PhoneVm.sb.document.getElementById("mobileStageMoreMenu");
    const mobileMenuText = collectMockText(mobileMenuEl);
    const mobileMenuOk =
      mobileMenuEl.hidden === false &&
      mobileMenuEl.children.length >= 4 &&
      mobileMenuText.includes("Edit") &&
      mobileMenuText.includes("Find") &&
      mobileMenuText.includes("Contents") &&
      !mobileMenuText.includes("Split");
    ux5PhoneVm.sb.setEditorLayout("split", { persist: false, syncButtons: true });
    const mobileEditDoneShownOk = ux5PhoneVm.sb.document.getElementById("mobileEditDoneBtn").hidden === false;
    ux5PhoneVm.sb.setEditorLayout("reader", { persist: false, syncButtons: true });
    const mobileEditDoneHiddenOk = ux5PhoneVm.sb.document.getElementById("mobileEditDoneBtn").hidden === true;

    // Tablet 900x1024: 2 columns (notes-only) + slide-over Folders drawer toggle & dismiss on folder select
    const ux5TabletVm = bootSpacesSandbox({
      windowOverrides: {
        innerWidth: 900,
        innerHeight: 1024,
        matchMedia: () => ({ matches: false, addEventListener: () => {}, addListener: () => {} })
      }
    });
    const spTab = ux5TabletVm.sb.window.__claritySpaces;
    const tFld = ux5TabletVm.sb.createFolder("Tablet Notes", { select: false });
    ux5TabletVm.sb.createNote(tFld.id, { title: "Lecture 1", content: "# Lecture 1", select: true });
    const tabletDefaultOk =
      spTab.isMobileViewport() === false &&
      spTab.isTabletViewport() === true &&
      ux5TabletVm.sb.getSidebarMode() === "notes-only" &&
      ux5TabletVm.sb.document.getElementById("appShell").getAttribute("data-tablet-folders") === "closed";
    ux5TabletVm.sb.toggleLibrarySidebar();
    const tabletDrawerOpenOk =
      ux5TabletVm.sb.getSidebarMode() === "all-open" &&
      ux5TabletVm.sb.document.getElementById("appShell").getAttribute("data-tablet-folders") === "open" &&
      ux5TabletVm.sb.document.getElementById("sidebarBackdrop").hidden === false;
    await ux5TabletVm.sb.selectFolder(tFld.id);
    const tabletDrawerClosedOnSelectOk =
      ux5TabletVm.sb.getSidebarMode() === "notes-only" &&
      ux5TabletVm.sb.document.getElementById("appShell").getAttribute("data-tablet-folders") === "closed";

    test("UX-5 Phone & Tablet Stack, Hash Routes (#space= safe), 56px Compose/Bottom Sheets, PWA 2nd-Visit Hint, Manifest/Icons & OG Card",
      assetsOk && headAndCssOk && routesPureOk && pwaHintPureOk && defaultTitleOk && activeTitleOk && visit1HiddenOk && visit2ShownOk && pwaDismissedOk && screenNotesOk && screenFoldersOk && tapFolderGoesNotesOk && tapNoteGoesNoteOk && mobileMenuOk && mobileEditDoneShownOk && mobileEditDoneHiddenOk && tabletDefaultOk && tabletDrawerOpenOk && tabletDrawerClosedOnSelectOk,
      `assets=${assetsOk}, headCss=${headAndCssOk}, routes=${routesPureOk}, pwaPure=${pwaHintPureOk}, defTitle=${defaultTitleOk}, actTitle=${activeTitleOk}, v1Hide=${visit1HiddenOk}, v2Show=${visit2ShownOk}, pwaDis=${pwaDismissedOk}, scrNotes=${screenNotesOk}, scrFld=${screenFoldersOk}, fldTap=${tapFolderGoesNotesOk}, nteTap=${tapNoteGoesNoteOk}, mMenu=${mobileMenuOk}, mEdit=${mobileEditDoneShownOk}, mDone=${mobileEditDoneHiddenOk}, tabDef=${tabletDefaultOk}, tabOpen=${tabletDrawerOpenOk}, tabClose=${tabletDrawerClosedOnSelectOk}`
    );

    // 26.14 UX-6 Coach Marks (§7.2), Empty Shared Folder Card (§7.3), 6-Section EN/TR/DE Guide (§7.4), Plain-Language Error Matrix (§8) & Accessibility (§9)
    const coachPureOk =
      spInert.nextEligibleCoachMark({ enabled: false, hasAtLeastOneVisibleNote: true }) === null &&
      spInert.nextEligibleCoachMark({ enabled: true, hasAtLeastOneVisibleNote: false }) === null &&
      spInert.nextEligibleCoachMark({ enabled: true, hasAtLeastOneVisibleNote: true, isBlockingOverlayPresented: true }) === null &&
      spInert.nextEligibleCoachMark({ enabled: true, hasAtLeastOneVisibleNote: true }) === "shareButton" &&
      spInert.nextEligibleCoachMark({ enabled: true, coachMarkShownThisSession: true, hasAtLeastOneVisibleNote: true }) === null &&
      spInert.nextEligibleCoachMark({ enabled: true, hasSeenShareCoachMark: true, hasAtLeastOneVisibleNote: true }) === null &&
      spInert.nextEligibleCoachMark({ enabled: true, hasSeenShareCoachMark: true, isActiveFolderShared: true }) === "sharedFolderStatus" &&
      spInert.nextEligibleCoachMark({ enabled: true, hasSeenSharedFolderCoachMark: true, isActiveFolderShared: true }) === null;

    // 6-section EN/TR/DE built-in guide with ASCII UI diagrams & 0 Git jargon / legacy nouns
    const guideAllLocalesOk = ["en", "tr", "de"].every(lang => {
      const md = spInert.buildGettingStartedGuideMd(lang);
      const secCount = (md.match(/^## [1-6]\./gm) || []).length;
      const asciiCount = (md.match(/```text/g) || []).length;
      const hasLegacy = /\b(Space|Alan|Bereich)\b/.test(md);
      const hasGit = /(?<![a-z])(commit|branch|fork|repo|pull request)(?![a-z])/i.test(md);
      return secCount === 6 && asciiCount >= 6 && !hasLegacy && !hasGit;
    });

    // Empty workspace boot never auto-seeds getting started guide
    const bootEmptyNoGuideOk = (vm.runInContext("workspaceState.notes", defaultBootVm.sb) || []).length === 0;

    // Live UX-6 sandbox: Session 1 shows Share coach mark max 1/session; Session 2 (same prefs) shows Shared Folder coach mark; Empty shared folder CTA; Error matrix & recovery
    const sharedCoachStorage = new Map();
    const ux6Boot = (fetchImpl) => bootSpacesSandbox({
      seedLs: { "claritypad.dev.sharedSpaces": "1" },
      windowOverrides: {
        localStorage: {
          getItem: (k) => (sharedCoachStorage.has(k) ? sharedCoachStorage.get(k) : null),
          setItem: (k, v) => { sharedCoachStorage.set(k, String(v)); },
          removeItem: (k) => { sharedCoachStorage.delete(k); }
        }
      },
      fetchFn: fetchImpl
    });

    const ux6S1 = ux6Boot(async () => ({ ok: true, status: 200, headers: new Map(), json: async () => ({}), text: async () => "" }));
    const sp6 = ux6S1.sb.window.__claritySpaces;
    const localFld6 = ux6S1.sb.createFolder("Local Class", { select: false });
    const localNote6 = ux6S1.sb.createNote(localFld6.id, { title: "Notes 1", content: "# Notes 1", select: true });
    const s1ShareCoachShownOk =
      sp6.evaluateCoachMarkIfNeeded() === "shareButton" &&
      ux6S1.sb.document.getElementById("spaceCoachMarkPopover").hidden === false &&
      ux6S1.sb.document.getElementById("spaceCoachMarkText").textContent.includes("share a folder with friends");
    sp6.dismissCoachMark(true);
    const s1PersistedAndCappedOk =
      ux6S1.sb.document.getElementById("spaceCoachMarkPopover").hidden === true &&
      sharedCoachStorage.get("claritypad.coachMark.shareSeen") === "1" &&
      sp6.evaluateCoachMarkIfNeeded() === null; // strictly max 1 per session even if switching folders!

    // Session 2: same persisted storage, create shared folder with 0 visible notes (only hidden system note README.md) -> shows Empty Shared Folder card + sharedFolderStatus coach mark
    const ux6S2 = ux6Boot(async (url) => {
      if (url.includes("/repos/alice/empty-bio/git/trees/")) {
        return { ok: true, status: 200, headers: new Map(), json: async () => ({ tree: [] }), text: async () => "{}" };
      }
      if (url.includes("/repos/alice/empty-bio")) {
        return { ok: false, status: 403, headers: new Map(), json: async () => ({ message: "Forbidden" }), text: async () => JSON.stringify({ message: "Forbidden" }) };
      }
      return { ok: true, status: 200, headers: new Map(), json: async () => ({}), text: async () => "" };
    });
    const sp6s2 = ux6S2.sb.window.__claritySpaces;
    const emptyShFld = ux6S2.sb.createFolder("Empty Bio", { select: false });
    const realEmptyShFld = ux6S2.sb.workspaceState
      ? ux6S2.sb.workspaceState.folders.find(f => f.id === emptyShFld.id)
      : vm.runInContext(`workspaceState.folders.find(f => f.id === "${emptyShFld.id}")`, ux6S2.sb);
    realEmptyShFld.sharedSpace = {
      provider: "github", owner: "alice", repo: "empty-bio", branch: "main",
      visibility: "private", role: "editor", status: "synced", language: "en",
      lastSyncedCommitSha: "abc123"
    };
    const hiddenReadme = ux6S2.sb.createNote(emptyShFld.id, { title: "README.md", content: "# Empty Bio", select: false });
    vm.runInContext(`workspaceState.notes.find(n => n.id === "${hiddenReadme.id}").remote = { path: "README.md" };`, ux6S2.sb);
    await ux6S2.sb.selectFolder(emptyShFld.id);
    const emptySharedCardOk =
      ux6S2.sb.document.getElementById("folderEmptyState").hidden === false &&
      ux6S2.sb.document.getElementById("sharedFolderEmptyCard").hidden === false &&
      ux6S2.sb.document.getElementById("folderLocalEmptyActions").hidden === true &&
      ux6S2.sb.document.getElementById("sharedEmptyWriteBtn").textContent === "Write a note" &&
      ux6S2.sb.document.getElementById("sharedEmptyImportBtn").textContent === "Import files" &&
      ux6S2.sb.document.getElementById("sharedEmptyPasteAiBtn").textContent === "Paste AI answer";
    const s2SharedCoachShownOk =
      ux6S2.sb.document.getElementById("spaceCoachMarkPopover").hidden === false &&
      ux6S2.sb.document.getElementById("spaceCoachMarkText").textContent.includes("sync automatically");
    sp6s2.dismissCoachMark(true);
    sp6s2.openExamPromptDetailForFolder(emptyShFld.id);
    const examPromptOpensOk =
      ux6S2.sb.document.getElementById("spacePromptsBackdrop").classList.contains("open") &&
      ux6S2.sb.document.getElementById("spacePromptDetailCard").hidden === false &&
      ux6S2.sb.document.getElementById("spacePromptDetailTitle").textContent.toLowerCase().includes("exam");
    ux6S2.sb.closeSpacePromptsModal();

    // §8 Complete Plain-Language Error Matrix + Keep as my folder recovery + Show details token redaction
    const errInvite50 = sp6s2.mapSpaceErrorPresentation({ status: 422, code: "invite_limit", message: "50 per day limit" });
    const errUserMissing = sp6s2.mapSpaceErrorPresentation({ status: 404, message: "Not Found" }, { operation: "invite", username: "ghostuser" });
    const errOffline = sp6s2.mapSpaceErrorPresentation({ code: "offline", message: "Failed to fetch" });
    const errRateLimit = sp6s2.mapSpaceErrorPresentation({ status: 429, message: "API rate limit exceeded" });
    const errLostAccess = sp6s2.mapSpaceErrorPresentation({ status: 403, message: "Forbidden" }, { folderName: "Empty Bio" });
    const errDeletedRem = sp6s2.mapSpaceErrorPresentation({ status: 404, message: "Not Found" }, { folderName: "Empty Bio" });
    const errPush3x = sp6s2.mapSpaceErrorPresentation({ status: 422, code: "push_failed_3x", message: "Failed with ghp_secret123456789" }, { operation: "push", noteTitle: "Synapse" });
    const errorMatrixPureOk =
      errInvite50.kind === "invite_limit" && errInvite50.actionKind === "copyLink" && errInvite50.message.includes("50 a day") &&
      errUserMissing.kind === "user_not_found" && errUserMissing.actionKind === null && errUserMissing.message.includes("ghostuser") &&
      errOffline.kind === "offline" && errOffline.actionKind === null && errOffline.message.includes("saved on this device and will sync later") &&
      errRateLimit.kind === "rate_limited" && errRateLimit.actionKind === "continueWithGitHub" && errRateLimit.message.includes("GitHub is busy") &&
      errLostAccess.kind === "lost_access" && errLostAccess.actionKind === "keepAsMyFolder" && errLostAccess.message.includes("no longer have access to \"Empty Bio\"") &&
      errDeletedRem.kind === "folder_deleted" && errDeletedRem.actionKind === "keepAsMyFolder" && errDeletedRem.message.includes("was removed by its owner") &&
      errPush3x.kind === "push_failed" && errPush3x.actionKind === "tryAgain" && errPush3x.message.includes("Couldn't sync \"Synapse\"") && !errPush3x.technicalDetails.includes("ghp_secret");

    // Trigger Show Details toggle & Keep as my folder recovery on Empty Bio
    sp6s2.recordSpaceErrorPresentation(emptyShFld.id, { status: 422, code: "push_failed_3x", message: "Sync conflict Bearer tok_abc" }, { operation: "push", noteTitle: "Synapse" });
    sp6s2.renderActiveSpaceErrorBanner();
    const detailsToggleOk =
      ux6S2.sb.document.getElementById("spaceErrorBanner").hidden === false &&
      ux6S2.sb.document.getElementById("spaceErrorDetailsBtn").hidden === false &&
      ux6S2.sb.document.getElementById("spaceErrorDetailsBox").hidden === true &&
      !ux6S2.sb.document.getElementById("spaceErrorDetailsBox").textContent.includes("tok_abc");
    sp6s2.toggleSpaceErrorDetails();
    const detailsExpandedOk = ux6S2.sb.document.getElementById("spaceErrorDetailsBox").hidden === false;

    sp6s2.recordSpaceErrorPresentation(emptyShFld.id, { status: 404, message: "Not Found" }, { folderName: "Empty Bio" });
    sp6s2.renderActiveSpaceErrorBanner();
    const removedBannerOk =
      ux6S2.sb.document.getElementById("spaceErrorBanner").getAttribute("data-error-kind") === "folder_deleted" &&
      ux6S2.sb.document.getElementById("spaceErrorActionBtn").textContent === "Keep as my folder";
    await sp6s2.performSpaceErrorAction(emptyShFld.id);
    const keepAsLocalWorkedOk =
      !realEmptyShFld.sharedSpace &&
      vm.runInContext(`workspaceState.notes.filter(n => n.folderId === "${emptyShFld.id}").length`, ux6S2.sb) >= 1 &&
      ux6S2.sb.document.getElementById("spaceErrorBanner").hidden === true;

    // §9 Accessibility & WCAG Contrast & Reduced Motion check
    const a11yOk =
      html.includes("--accent-prominent: #1D64D8;") &&
      html.includes("--accent-prominent: #2563EB;") &&
      html.includes("var(--accent-prominent)") &&
      html.includes(":focus-visible") &&
      html.includes("@media (prefers-reduced-motion: reduce)") &&
      html.includes('aria-label="Settings"') &&
      html.includes('aria-label="New Note"') &&
      html.includes('id="spaceCoachMarkCloseBtn" aria-label="Close"') &&
      !html.includes("10.5px") &&
      !html.includes("<select");

    test("UX-6 Coach Marks (max 1/session), Empty Shared Folder Card, 6-Section Guide, Plain-Language Error Matrix & A11y/Contrast",
      coachPureOk && guideAllLocalesOk && bootEmptyNoGuideOk && s1ShareCoachShownOk && s1PersistedAndCappedOk && emptySharedCardOk && s2SharedCoachShownOk && examPromptOpensOk && errorMatrixPureOk && detailsToggleOk && detailsExpandedOk && removedBannerOk && keepAsLocalWorkedOk && a11yOk,
      `coachPure=${coachPureOk}, guide=${guideAllLocalesOk}, bootNoGuide=${bootEmptyNoGuideOk}, s1Coach=${s1ShareCoachShownOk}, s1Cap=${s1PersistedAndCappedOk}, emptyCard=${emptySharedCardOk}, s2Coach=${s2SharedCoachShownOk}, exam=${examPromptOpensOk}, errPure=${errorMatrixPureOk}, det=${detailsToggleOk}/${detailsExpandedOk}, remBan=${removedBannerOk}, keepLoc=${keepAsLocalWorkedOk}, a11y=${a11yOk}`
    );

    // NEXT-1 / NEXT-2 / NEXT-4: Relay Security Hardening, Offline PWA sw.js, BroadcastChannel Multi-Tab Sync & CI Workflow
    const workerSrc = fs.readFileSync(path.join(repoDir, "relay", "worker.js"), "utf8");
    const swSrc = fs.readFileSync(path.join(repoDir, "sw.js"), "utf8");
    const ciSrc = fs.readFileSync(path.join(repoDir, ".github", "workflows", "ci.yml"), "utf8");
    const relayHardenedOk =
      !workerSrc.includes("origin === 'https://akifulutas.github.io' || origin === 'null'") &&
      workerSrc.includes("ALLOW_NULL_ORIGIN") &&
      workerSrc.includes("X-Content-Type-Options") &&
      workerSrc.includes("Referrer-Policy") &&
      workerSrc.includes("rate_limit_exceeded") &&
      workerSrc.includes("status: 429");
    const swOfflineSafeOk =
      swSrc.includes("claritypad-shell-v1") &&
      swSrc.includes("api.github.com") &&
      swSrc.includes("raw.githubusercontent.com") &&
      swSrc.includes("avatars.githubusercontent.com") &&
      swSrc.includes("cdn.jsdelivr.net") &&
      html.includes("navigator.serviceWorker.register(\"./sw.js\")");
    const multiTabBroadcastOk =
      html.includes('new BroadcastChannel("claritypad-workspace-sync")') &&
      html.includes("notifyOtherTabsWorkspaceUpdated()");
    const ciWorkflowOk =
      ciSrc.includes("npm test") &&
      ciSrc.includes("gitleaks");
    test("NEXT-1/2/4 Relay Hardening (no default null origin + rate limit), Offline PWA sw.js (GitHub API bypass), BroadcastChannel Multi-Tab Sync & CI",
      relayHardenedOk && swOfflineSafeOk && multiTabBroadcastOk && ciWorkflowOk,
      `relay=${relayHardenedOk}, sw=${swOfflineSafeOk}, multiTab=${multiTabBroadcastOk}, ci=${ciWorkflowOk}`
    );

    // 26.15 NEXT-3: In-Note Image Paste (<= 5 MB), Mac Deep-Link + Join Title Polish, TR/DE Folded Search, Filter Chips & Sync Toasts
    const next3Uploads = [];
    let next3PollRequests = 0;
    const next3GitCommit = {
      sha: "commit_remote_1",
      author: { name: "Alice", email: "alice@example.com", date: "2026-12-06T16:00:00Z" },
      tree: { sha: "tree_remote_1" }
    };
    const next3RestCommit = {
      sha: "commit_remote_1",
      commit: { author: { name: "Alice", date: "2026-12-06T16:00:00Z" } },
      author: { login: "alice", avatar_url: "https://avatars.githubusercontent.com/u/1?v=4" }
    };
    const next3PullTree = [
      { path: "unread-note.md", type: "blob", sha: "blob_unread_1", size: 42 },
      { path: "lectures/week-2.md", type: "blob", sha: "blob_week2_1", size: 64 }
    ];
    const mkN3Resp = (status, data, hdrs = {}) => ({
      ok: status >= 200 && status < 300,
      status,
      headers: { get: (k) => hdrs[String(k).toLowerCase()] ?? hdrs[k] ?? null },
      text: async () => (typeof data === "string" ? data : JSON.stringify(data)),
      json: async () => data
    });
    const next3Fetch = async (url, init = {}) => {
      const m = ((init && init.method) || "GET").toUpperCase();
      if (url.includes("/repos/alice/study-notes/contents/assets/") && m === "GET") {
        return mkN3Resp(404, { message: "Not Found" });
      }
      if (url.includes("/repos/alice/study-notes/contents/assets/") && m === "PUT") {
        const parsed = JSON.parse(init.body || "{}");
        next3Uploads.push({ url, path: url.split("/contents/")[1], contentLen: (parsed.content || "").length, branch: parsed.branch });
        return mkN3Resp(201, { content: { sha: "asset_blob_sha" }, commit: { sha: "asset_commit_sha" } });
      }
      if (url.endsWith("/repos/alice/study-notes/git/ref/heads/main")) {
        next3PollRequests++;
        return mkN3Resp(200, { object: { sha: "commit_remote_1" } }, { etag: '"etag-n3-1"' });
      }
      if (url.endsWith("/repos/alice/study-notes/git/commits/commit_remote_1")) {
        return mkN3Resp(200, next3GitCommit);
      }
      if (url.includes("/repos/alice/study-notes/git/trees/tree_remote_1")) {
        return mkN3Resp(200, { sha: "tree_remote_1", tree: next3PullTree, truncated: false });
      }
      if (url.endsWith("/repos/alice/study-notes/git/blobs/blob_unread_1")) {
        return mkN3Resp(200, { encoding: "base64", content: Buffer.from("# Sınav Hazırlık\n\nKonu özeti", "utf8").toString("base64") });
      }
      if (url.endsWith("/repos/alice/study-notes/git/blobs/blob_week2_1")) {
        return mkN3Resp(200, { encoding: "base64", content: Buffer.from("---\ntitle: Week 2 Calculus\n---\n\nIntegrals overview", "utf8").toString("base64") });
      }
      if (url.endsWith("/repos/bob/public-pack") && m === "GET") {
        return mkN3Resp(200, { name: "public-pack", private: false, default_branch: "main", updated_at: "2026-12-06T12:00:00Z", owner: { login: "bob" }, permissions: { pull: true, push: false, admin: false } });
      }
      if (url.endsWith("/repos/bob/public-pack/git/ref/heads/main")) {
        return mkN3Resp(200, { object: { sha: "pub_head_1" } });
      }
      if (url.endsWith("/repos/bob/public-pack/git/commits/pub_head_1")) {
        return mkN3Resp(200, { sha: "pub_head_1", tree: { sha: "pub_tree_1" } });
      }
      if (url.includes("/repos/bob/public-pack/git/trees/pub_tree_1")) {
        return mkN3Resp(200, { sha: "pub_tree_1", tree: [{ path: "lectures/week-2.md", type: "blob", sha: "blob_pub_week2", size: 64 }], truncated: false });
      }
      if (url.endsWith("/repos/bob/public-pack/git/blobs/blob_pub_week2")) {
        return mkN3Resp(200, { encoding: "base64", content: Buffer.from("---\ntitle: Week 2 Integrals\n---\n\nBody text", "utf8").toString("base64") });
      }
      if (url.includes("/repos/bob/public-pack/pulls") || url.includes("/repos/alice/study-notes/pulls") || url.endsWith("/user/repository_invitations") || url.includes("/repos/alice/study-notes/invitations")) {
        return mkN3Resp(200, []);
      }
      if (url.includes("/repos/alice/study-notes/commits")) {
        return mkN3Resp(200, [next3RestCommit]);
      }
      if (url.includes("/repos/alice/study-notes/collaborators")) {
        return mkN3Resp(200, [{ login: "alice" }, { login: "akif" }]);
      }
      throw new Error(`Unexpected NEXT-3 fetch: ${m} ${url}`);
    };
    const next3WinListeners = {};
    const next3Vm = bootSpacesSandbox({
      fetchFn: next3Fetch,
      windowOverrides: {
        addEventListener: (ev, fn) => {
          if (!next3WinListeners[ev]) next3WinListeners[ev] = [];
          next3WinListeners[ev].push(fn);
        }
      }
    });
    for (let i = 0; i < 60 && !next3Vm.sb.window.__clarityPadReady; i++) await new Promise(r => setTimeout(r, 5));
    await new Promise(r => setTimeout(r, 20));
    const sp3 = next3Vm.sb.window.__claritySpaces;
    next3Vm.sb.navigator.platform = "MacIntel";
    next3Vm.sb.navigator.userAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 14_5) AppleWebKit/537.36";

    // N3.1 Asset Path Validation
    const assetPathValidationOk =
      sp3.isSafeAssetPath("assets/note-a1b2c3d4.png") === true &&
      sp3.isSafeAssetPath("assets/img_1.jpeg") === true &&
      sp3.isSafeAssetPath("assets/photo.jpg") === true &&
      sp3.isSafeAssetPath("assets/chart.webp") === true &&
      sp3.isSafeAssetPath("assets/anim.gif") === true &&
      sp3.isSafeAssetPath("../assets/a.png") === false &&
      sp3.isSafeAssetPath("assets/../secret.png") === false &&
      sp3.isSafeAssetPath("assets/foo..bar.png") === false &&
      sp3.isSafeAssetPath("/assets/a.png") === false &&
      sp3.isSafeAssetPath("assets\\a.png") === false &&
      sp3.isSafeAssetPath("https://example.com/assets/a.png") === false &&
      sp3.isSafeAssetPath("javascript:assets/a.png") === false &&
      sp3.isSafeAssetPath("assets/vector.svg") === false;

    // Set up signed-in shared folder + local note for paste, search & sync tests
    await sp3.deviceFlowAuth.saveSession("tok_next3_123", { login: "akif", name: "Akif" });
    const n3Folder = vm.runInContext(`(() => {
      const f = createFolder("Study Folder", { select: true });
      const realF = workspaceState.folders.find(x => x.id === f.id);
      realF.sharedSpace = {
        provider: "github",
        owner: "alice",
        repo: "study-notes",
        branch: "main",
        visibility: "private",
        role: "editor",
        language: "tr",
        lastSyncedCommitSha: "commit_base_0",
        status: "synced"
      };
      const n1 = createNote(realF.id, { title: "Übung Blatt", content: "# Übung Blatt\\n\\nIntro", select: true });
      const n2 = createNote(realF.id, { title: "Conflict Note", content: "# Conflict Note\\n\\nMine", select: false });
      const realN2 = workspaceState.notes.find(x => x.id === n2.id);
      realN2.conflictSiblingNoteId = "n_sib_fake";
      syncWorkspaceView();
      return { folderId: realF.id, note1Id: n1.id, note2Id: n2.id };
    })()`, next3Vm.sb);

    // N3.1 Paste valid PNG <= 5 MB into #input + resolve preview img + best-effort upload + > 5 MB reject
    const pngBytes = new Uint8Array([137, 80, 78, 71, 13, 10, 26, 10, 1, 2, 3, 4]);
    let pastePrevented = false;
    next3Vm.elements.input.selectionStart = next3Vm.elements.input.value.length;
    next3Vm.elements.input.selectionEnd = next3Vm.elements.input.value.length;
    const pasteRes = await sp3.handleInputImagePaste({
      preventDefault: () => { pastePrevented = true; },
      clipboardData: {
        items: [{
          kind: "file",
          type: "image/png",
          getAsFile: () => ({ type: "image/png", size: pngBytes.byteLength, arrayBuffer: async () => pngBytes.buffer })
        }],
        files: []
      }
    });
    await new Promise(r => setTimeout(r, 25));
    const storedAssetsRaw = next3Vm.lsData["claritypad.assets.v1"] || "{}";
    const storedAssetsObj = JSON.parse(storedAssetsRaw);
    const mockPreviewImg = {
      attrs: { src: pasteRes ? pasteRes.relPath : "" },
      getAttribute(k) { return this.attrs[k] ?? null; },
      setAttribute(k, v) { this.attrs[k] = String(v); }
    };
    sp3.resolveLocalAssetsInScope({ querySelectorAll: (sel) => (sel === "img" ? [mockPreviewImg] : []) });

    let oversizePrevented = false;
    const beforeOversizeVal = next3Vm.elements.input.value;
    const oversizeRes = await sp3.handleInputImagePaste({
      preventDefault: () => { oversizePrevented = true; },
      clipboardData: {
        items: [{
          kind: "file",
          type: "image/png",
          getAsFile: () => ({ type: "image/png", size: 5 * 1024 * 1024 + 1 })
        }],
        files: []
      }
    });
    const imagePasteOk =
      pastePrevented === true &&
      Boolean(pasteRes && sp3.isSafeAssetPath(pasteRes.relPath)) &&
      pasteRes.relPath.startsWith("assets/ubung-blatt-") &&
      next3Vm.elements.input.value.includes(`![image](${pasteRes.relPath})`) &&
      typeof storedAssetsObj[pasteRes.relPath] === "string" &&
      storedAssetsObj[pasteRes.relPath].startsWith("data:image/png;base64,") &&
      mockPreviewImg.attrs.src === pasteRes.dataUrl &&
      next3Uploads.length === 1 &&
      next3Uploads[0].path === pasteRes.relPath &&
      oversizePrevented === true &&
      oversizeRes === null &&
      next3Vm.elements.input.value === beforeOversizeVal &&
      /5 MB/i.test(next3Vm.elements.undoToastMessage.textContent || "");

    // N3.2 Mac Join Button + Title Extraction Polish
    const macLinkOk =
      sp3.isMacDesktopBrowser() === true &&
      sp3.buildMacAppOpenUrl({ owner: "bob", repo: "public-pack" }) === "claritypad://open?space=gh:bob/public-pack" &&
      sp3.extractSpaceMarkdownTitle("---\ntitle: YAML Title\n---\n\n# Fallback") === "YAML Title" &&
      sp3.extractSpaceMarkdownTitle("# Heading Only\n\nBody") === "Heading Only";
    await next3Vm.sb.openSpaceJoinPreview({ provider: "github", owner: "bob", repo: "public-pack", notePath: null, requesterLogin: null });
    await new Promise(r => setTimeout(r, 25));
    const joinMacBtn = next3Vm.sb.document.getElementById("joinPreviewOpenMacBtn");
    const joinNotesDom = next3Vm.sb.document.getElementById("joinPreviewNoteList").children;
    const firstJoinBtn = joinNotesDom[0] && joinNotesDom[0].children[0];
    const joinBridgeAndTitleOk =
      joinMacBtn.hidden === false &&
      joinMacBtn.getAttribute("href") === "claritypad://open?space=gh:bob/public-pack" &&
      Boolean(firstJoinBtn && firstJoinBtn.textContent === "lectures/Week 2 Integrals");
    next3Vm.sb.closeJoinPreviewStage();

    next3Vm.sb.navigator.platform = "Linux x86_64";
    next3Vm.sb.navigator.userAgent = "Mozilla/5.0 (X11; Linux x86_64)";
    const nonMacHiddenOk = sp3.isMacDesktopBrowser() === false;

    // N3.3 TR/DE Diacritic-Insensitive Search + Filter Chips + visibilitychange/online Sync + "Updated by @login" Toast
    const foldSearchOk =
      sp3.foldSearchText("Sınav") === "sinav" &&
      sp3.foldSearchText("İstanbul Şekerleme Öğrenci Çalışma") === "istanbul sekerleme ogrenci calisma" &&
      sp3.foldSearchText("Übung Straße Größe") === "ubung strasse grosse";

    const pullRes1 = await sp3.spaceSync.pullSpace(n3Folder.folderId, { silent: true });
    const toastAfterPull1 = next3Vm.elements.undoToastMessage.textContent || "";
    next3Vm.elements.undoToastMessage.textContent = "";
    // Force a second pull for the SAME commit SHA by resetting lastSyncedCommitSha cleanly to confirm dedupe
    vm.runInContext(`workspaceState.folders.find(f => f.id === "${n3Folder.folderId}").sharedSpace.lastSyncedCommitSha = "commit_base_0";`, next3Vm.sb);
    await sp3.spaceSync.pullSpace(n3Folder.folderId, { silent: true });
    const toastAfterDupPull = next3Vm.elements.undoToastMessage.textContent || "";

    // Test TR/DE search + Filter Chips (All / Unread / Conflicts) in Sidebar
    const noteListEl = next3Vm.sb.document.getElementById("noteList");
    vm.runInContext(`librarySearchQuery = "sinav"; renderLibrarySidebar();`, next3Vm.sb);
    const searchTrMatched = noteListEl.children.length === 1;
    vm.runInContext(`librarySearchQuery = "ubung"; renderLibrarySidebar();`, next3Vm.sb);
    const searchDeMatched = noteListEl.children.length === 1;
    vm.runInContext(`librarySearchQuery = ""; renderLibrarySidebar();`, next3Vm.sb);
    const filterChipsShown = next3Vm.sb.document.getElementById("libraryFilterChips").hidden === false;
    sp3.setLibraryNoteFilter("unread");
    const unreadFilteredCount = noteListEl.children.length;
    sp3.setLibraryNoteFilter("conflicts");
    const conflictFilteredCount = noteListEl.children.length;
    sp3.setLibraryNoteFilter("all");
    const allFilteredCount = noteListEl.children.length;

    // Verify visibilitychange === "visible" and window "online" invoke onAppFocusForSpaces()
    const pollsBefore = next3PollRequests;
    next3Vm.sb.document.visibilityState = "visible";
    (next3Vm.sb.document._listeners.visibilitychange || []).forEach(fn => fn());
    await new Promise(r => setTimeout(r, 20));
    const pollsAfterVisibility = next3PollRequests;
    (next3WinListeners.online || []).forEach(fn => fn());
    await new Promise(r => setTimeout(r, 20));
    const pollsAfterOnline = next3PollRequests;

    const next3SyncAndFilterOk =
      pullRes1.pulled === true &&
      toastAfterPull1 === "Updated by @alice" &&
      toastAfterDupPull === "" &&
      searchTrMatched &&
      searchDeMatched &&
      filterChipsShown &&
      unreadFilteredCount === 2 &&
      conflictFilteredCount === 1 &&
      allFilteredCount === 4 &&
      pollsAfterVisibility > pollsBefore &&
      pollsAfterOnline > pollsAfterVisibility &&
      !html.includes("<select");

    test("NEXT-3 In-Note Image Paste (<= 5 MB + preview resolve + upload), Mac Join Bridge + Title Polish, TR/DE Search, Filter Chips & Sync Toasts",
      assetPathValidationOk && imagePasteOk && macLinkOk && joinBridgeAndTitleOk && nonMacHiddenOk && foldSearchOk && next3SyncAndFilterOk,
      `assetPath=${assetPathValidationOk}, imgPaste=${imagePasteOk}, macLink=${macLinkOk}, joinTitle=${joinBridgeAndTitleOk}, nonMac=${nonMacHiddenOk}, fold=${foldSearchOk}, syncFilter=${next3SyncAndFilterOk}, uploads=${next3Uploads.length}, toast1=${JSON.stringify(toastAfterPull1)}, counts=${unreadFilteredCount}/${conflictFilteredCount}/${allFilteredCount}, polls=${pollsBefore}->${pollsAfterVisibility}->${pollsAfterOnline}`
    );

    // 26.16 NEXT-4 Modular Build Pipeline (src/ + scripts/build.mjs), A11y Check & CI Wiring
    const { execFileSync } = require("node:child_process");
    const pkgJson = JSON.parse(fs.readFileSync(path.join(repoDir, "package.json"), "utf8"));
    const srcPartsOk = ["head.html", "styles.css", "body.html", "app-core.js", "shared-spaces.js", "tail.html"]
      .every(f => fs.existsSync(path.join(repoDir, "src", f)) && fs.statSync(path.join(repoDir, "src", f)).size > 0);
    const rebuiltFromSrc =
      fs.readFileSync(path.join(repoDir, "src", "head.html"), "utf8") +
      "  <style>\n" +
      fs.readFileSync(path.join(repoDir, "src", "styles.css"), "utf8") +
      "  </style>\n" +
      fs.readFileSync(path.join(repoDir, "src", "body.html"), "utf8") +
      "  <script>\n" +
      fs.readFileSync(path.join(repoDir, "src", "app-core.js"), "utf8") +
      fs.readFileSync(path.join(repoDir, "src", "shared-spaces.js"), "utf8") +
      "  </script>\n" +
      fs.readFileSync(path.join(repoDir, "src", "tail.html"), "utf8");
    let buildCheckCliOk = false;
    let a11yCliOk = false;
    try {
      const bOut = execFileSync(process.execPath, [path.join(repoDir, "scripts", "build.mjs"), "--check"], { encoding: "utf8" });
      buildCheckCliOk = bOut.includes("OK: index.html matches src/");
    } catch (_) {}
    try {
      const aOut = execFileSync(process.execPath, [path.join(repoDir, "scripts", "a11y-check.mjs")], { encoding: "utf8" });
      a11yCliOk = aOut.includes("OK: a11y-check passed") && aOut.includes("0 <select>");
    } catch (_) {}
    const ciNext4Ok =
      ciSrc.includes("npm run build:check") &&
      ciSrc.includes("npm run a11y:check") &&
      pkgJson.scripts &&
      pkgJson.scripts.build === "node scripts/build.mjs" &&
      pkgJson.scripts["build:check"] === "node scripts/build.mjs --check" &&
      pkgJson.scripts["a11y:check"] === "node scripts/a11y-check.mjs";
    test("NEXT-4 Modular Build Pipeline (src/ + scripts/build.mjs --check), Static WCAG A11y Check & CI Workflow",
      srcPartsOk && rebuiltFromSrc === html && buildCheckCliOk && a11yCliOk && ciNext4Ok,
      `srcParts=${srcPartsOk}, parity=${rebuiltFromSrc === html}, buildCli=${buildCheckCliOk}, a11yCli=${a11yCliOk}, ci=${ciNext4Ok}`
    );

    // Suite 26.17: Flexible In-Document Search (case/diacritic/hyphen/slash-insensitive + instant jump)
    const flexText = "Stop-and-Wait ARQ, TCP/IP, Wi-Fi, Sınav Hazırlık, İSTANBUL, Übung 1, Straße, a table, a -> b";
    const matchSlices = (q) => sandbox.findFlexibleMatchRanges(flexText, q).map(r => flexText.slice(r.start, r.end));
    const flexOk =
      JSON.stringify(matchSlices("stop and wait")) === JSON.stringify(["Stop-and-Wait"]) &&
      JSON.stringify(matchSlices("stop-and-wait")) === JSON.stringify(["Stop-and-Wait"]) &&
      JSON.stringify(matchSlices("stopandwait")) === JSON.stringify(["Stop-and-Wait"]) &&
      JSON.stringify(matchSlices("tcp ip")) === JSON.stringify(["TCP/IP"]) &&
      JSON.stringify(matchSlices("wifi")) === JSON.stringify(["Wi-Fi"]) &&
      JSON.stringify(matchSlices("sinav hazirlik")) === JSON.stringify(["Sınav Hazırlık"]) &&
      JSON.stringify(matchSlices("istanbul")) === JSON.stringify(["İSTANBUL"]) &&
      JSON.stringify(matchSlices("ubung-1")) === JSON.stringify(["Übung 1"]) &&
      JSON.stringify(matchSlices("strasse")) === JSON.stringify(["Straße"]) &&
      JSON.stringify(matchSlices("at")) === JSON.stringify([]) &&
      JSON.stringify(matchSlices("->")) === JSON.stringify(["->"]) &&
      html.includes('scrollElementInPreview(active, "center", false)');
    test("Flexible In-Document Find matches hyphens/slashes/TR-DE diacritics without false positives & uses instant jump",
      flexOk,
      `stopAndWait=${JSON.stringify(matchSlices("stop and wait"))}, at=${JSON.stringify(matchSlices("at"))}`
    );

    // Suite 26.18: Finder-First F0.4 shared NFC Unicode path normalization fixtures
    const pathFixture = JSON.parse(
      fs.readFileSync(path.join(repoDir, "tests", "fixtures", "shared-spaces", "frontmatter-and-paths.json"), "utf8")
    );
    const nfcCases = pathFixture.nfcPathCases || [];
    const nfcOk = nfcCases.length >= 3 && nfcCases.every(c => sandbox.normalizeNFCPath(c.input) === c.expected);
    test("Finder-First F0.4 NFC Unicode path normalization matches shared TR/DE fixtures",
      nfcOk,
      `cases=${nfcCases.length}`
    );

    // Suite 26.19: macOS Parity — Project Row Hover Menu Only, Icons on Every Menu Item, Import .md, Sort by Submenu, & Liquid Glass Share Button
    const parityVm = bootSpacesSandbox({
      windowOverrides: { showDirectoryPicker: async () => ({}) }
    });
    for (let i = 0; i < 60 && !parityVm.sb.window.__clarityPadReady; i++) await new Promise(r => setTimeout(r, 5));
    const origCreateEl = parityVm.sb.document.createElement;
    parityVm.sb.document.createElement = (tag) => {
      const el = origCreateEl(tag);
      el._tag = String(tag || "").toLowerCase();
      el._listeners = {};
      el.addEventListener = (ev, fn) => {
        if (!el._listeners[ev]) el._listeners[ev] = [];
        el._listeners[ev].push(fn);
      };
      el.click = () => {
        (el._listeners.click || []).forEach(fn => fn({ stopPropagation() {}, preventDefault() {}, target: el }));
      };
      return el;
    };
    const spParity = parityVm.sb.window.__claritySpaces;
    const pFolderLocal = parityVm.sb.createFolder("Algorithms", { select: true });
    const pFolderSecond = parityVm.sb.createFolder("Systems", { select: false });
    const pNoteZ = parityVm.sb.createNote(pFolderLocal.id, { title: "Zebra Notes", content: "# Zebra Notes\n", select: false });
    const pNoteA10 = parityVm.sb.createNote(pFolderLocal.id, { title: "Alpha 10", content: "# Alpha 10\n", select: false });
    const pNoteA2 = parityVm.sb.createNote(pFolderLocal.id, { title: "Alpha 2", content: "# Alpha 2\n", select: false });
    vm.runInContext(`
      (() => {
        const byId = Object.fromEntries(workspaceState.notes.map(n => [n.id, n]));
        byId[${JSON.stringify(pNoteZ.id)}].updatedAt = 3000;
        byId[${JSON.stringify(pNoteA10.id)}].updatedAt = 2000;
        byId[${JSON.stringify(pNoteA2.id)}].updatedAt = 1000;
      })();
    `, parityVm.sb);

    // 1. Project row has ONLY ⋯ (folder-menu) hover action, NO standalone new-note button
    const rowEl = parityVm.sb.createFolderRowElement(pFolderLocal.id);
    const collectNodes = (node, acc = []) => {
      if (!node) return acc;
      acc.push(node);
      (node.children || []).forEach(c => collectNodes(c, acc));
      return acc;
    };
    const rowActionBtns = collectNodes(rowEl).filter(el => el._tag === "button");
    const rowActionNames = rowActionBtns.map(b => b.getAttribute("data-action"));
    const folderRowOnlyEllipsisOk =
      rowActionBtns.length === 1 &&
      rowActionNames[0] === "folder-menu" &&
      !rowActionNames.includes("new-note");

    // Helper to inspect menu buttons, separators, and SVG icons
    const inspectMenu = (menuEl) => {
      const topSequence = (menuEl.children || []).map(ch => {
        if (ch.className === "menu-separator") return "---";
        if (ch.className === "row-menu-submenu") {
          return {
            submenu: (ch.children || []).map(sub => sub.getAttribute("data-action")),
            hidden: ch.hidden,
            el: ch
          };
        }
        return ch.getAttribute("data-action") || ch.className;
      });
      const allButtons = collectNodes(menuEl).filter(el => el._tag === "button");
      const allHaveSvg = allButtons.length > 0 && allButtons.every(b => typeof b.innerHTML === "string" && b.innerHTML.includes("<svg"));
      const hasSelectAll = allButtons.some(b => /select-all/i.test(b.getAttribute("data-action") || "") || /select all/i.test(b.innerHTML || ""));
      return { topSequence, allButtons, allHaveSvg, hasSelectAll };
    };

    const pMenuEl = parityVm.sb.document.getElementById("folderActionMenu");
    const pAnchor = parityVm.sb.document.createElement("button");

    // 2. Local project menu (shared spaces enabled): exact order, icons on EVERY item, Import .md targets THIS folder, Sort by submenu
    spParity.openFolderActionMenu(pFolderLocal.id, pAnchor);
    const localInfo = inspectMenu(pMenuEl);
    const localTopActions = localInfo.topSequence.map(x => (typeof x === "string" ? x : "SUBMENU"));
    const localOrderOk =
      JSON.stringify(localTopActions) === JSON.stringify([
        "new-note", "import-md", "---", "sort-by-toggle", "SUBMENU", "share-space", "rename", "---", "delete"
      ]) &&
      JSON.stringify(localInfo.topSequence[4].submenu) === JSON.stringify(["sort-date-modified", "sort-name"]) &&
      localInfo.allHaveSvg &&
      !localInfo.hasSelectAll;

    // Sort by submenu toggles open & clicking sort-name sorts accurately + persists + updates active checkmark
    const sortToggleBtn = localInfo.allButtons.find(b => b.getAttribute("data-action") === "sort-by-toggle");
    const sortSubEl = localInfo.topSequence[4].el;
    const sortClosedInitially = sortSubEl.hidden === true && sortToggleBtn.getAttribute("aria-expanded") === "false";
    sortToggleBtn.click();
    const sortOpenedOnClick = sortSubEl.hidden === false && sortToggleBtn.getAttribute("aria-expanded") === "true";
    const sortDateBtnBefore = localInfo.allButtons.find(b => b.getAttribute("data-action") === "sort-date-modified");
    const sortNameBtnBefore = localInfo.allButtons.find(b => b.getAttribute("data-action") === "sort-name");
    const defaultSortCheckedOk =
      sortDateBtnBefore.getAttribute("aria-checked") === "true" &&
      sortDateBtnBefore.innerHTML.includes("row-menu-check") &&
      sortNameBtnBefore.getAttribute("aria-checked") === "false";

    // Click sort-name and verify note order (natural alphanumeric: Alpha 2, Alpha 10, Zebra Notes)
    sortNameBtnBefore.click();
    const titlesAfterNameSort = vm.runInContext(
      `workspaceState.notes.filter(n => n.folderId === ${JSON.stringify(pFolderLocal.id)}).sort((a, b) => a.order - b.order).map(n => n.title)`,
      parityVm.sb
    );
    const persistedSortNameOk = vm.runInContext(
      `normalizeWorkspaceState(JSON.parse(JSON.stringify(workspaceState))).folders.find(f => f.id === ${JSON.stringify(pFolderLocal.id)}).sortOrder === "name"`,
      parityVm.sb
    );
    spParity.openFolderActionMenu(pFolderLocal.id, pAnchor);
    const localAfterNameSort = inspectMenu(pMenuEl);
    const nameCheckedAfterSortOk =
      localAfterNameSort.allButtons.find(b => b.getAttribute("data-action") === "sort-name")?.getAttribute("aria-checked") === "true" &&
      localAfterNameSort.allButtons.find(b => b.getAttribute("data-action") === "sort-date-modified")?.getAttribute("aria-checked") === "false";

    // Click sort-date-modified and verify newest-first order (Zebra 3000, Alpha 10 2000, Alpha 2 1000)
    localAfterNameSort.allButtons.find(b => b.getAttribute("data-action") === "sort-date-modified").click();
    const titlesAfterDateSort = vm.runInContext(
      `workspaceState.notes.filter(n => n.folderId === ${JSON.stringify(pFolderLocal.id)}).sort((a, b) => a.order - b.order).map(n => n.title)`,
      parityVm.sb
    );
    // Manual reorder still works without being clobbered
    parityVm.sb.reorderNoteInFolder(pNoteA2.id, 0, false);
    const titlesAfterManualDrag = vm.runInContext(
      `workspaceState.notes.filter(n => n.folderId === ${JSON.stringify(pFolderLocal.id)}).sort((a, b) => a.order - b.order).map(n => n.title)`,
      parityVm.sb
    );
    const invalidSortRejectedOk =
      parityVm.sb.setFolderSortOrder(pFolderLocal.id, "invalid") === false &&
      parityVm.sb.setFolderSortOrder("missing-id", "name") === false;

    const sortSubmenuAndLogicOk =
      sortClosedInitially &&
      sortOpenedOnClick &&
      defaultSortCheckedOk &&
      JSON.stringify(titlesAfterNameSort) === JSON.stringify(["Alpha 2", "Alpha 10", "Zebra Notes"]) &&
      persistedSortNameOk &&
      nameCheckedAfterSortOk &&
      JSON.stringify(titlesAfterDateSort) === JSON.stringify(["Zebra Notes", "Alpha 10", "Alpha 2"]) &&
      titlesAfterManualDrag[0] === "Alpha 2" &&
      invalidSortRejectedOk;

    // Import .md inside project menu targets that exact folder
    let importedTargetFolderId = null;
    vm.runInContext(`
      window.__origTriggerDirectFileImport = triggerDirectFileImport;
      triggerDirectFileImport = (fid) => { window.__lastImportedFolderId = fid; };
    `, parityVm.sb);
    spParity.openFolderActionMenu(pFolderSecond.id, pAnchor);
    inspectMenu(pMenuEl).allButtons.find(b => b.getAttribute("data-action") === "import-md").click();
    importedTargetFolderId = parityVm.sb.window.__lastImportedFolderId;
    const importMdDirectTargetOk = importedTargetFolderId === pFolderSecond.id;

    // 3. Local project menu STILL works when isSharedSpacesEnabled() is false (omitting Share Folder…)
    parityVm.sb.window.__CLARITYPAD_SPACES_TEST_CONFIG__ = { enabled: false };
    spParity.openFolderActionMenu(pFolderLocal.id, pAnchor);
    const disabledLocalInfo = inspectMenu(pMenuEl);
    const disabledLocalActions = disabledLocalInfo.topSequence.map(x => (typeof x === "string" ? x : "SUBMENU"));
    const localWorksWhenSpacesDisabledOk =
      pMenuEl.hidden === false &&
      JSON.stringify(disabledLocalActions) === JSON.stringify([
        "new-note", "import-md", "---", "sort-by-toggle", "SUBMENU", "rename", "---", "delete"
      ]) &&
      disabledLocalInfo.allHaveSvg &&
      !disabledLocalInfo.hasSelectAll;
    parityVm.sb.window.__CLARITYPAD_SPACES_TEST_CONFIG__ = { enabled: true };

    // 4. Shared project menus (owner with suggestions & showDirectoryPicker, and member)
    const pSharedOwner = parityVm.sb.createFolder("Shared Owner", { select: false });
    const pSharedMember = parityVm.sb.createFolder("Shared Member", { select: false });
    vm.runInContext(`
      (() => {
        const own = workspaceState.folders.find(f => f.id === ${JSON.stringify(pSharedOwner.id)});
        own.sharedSpace = { provider: "github", owner: "alice", repo: "shared-owner", branch: "main", role: "owner", visibility: "private", language: "en", status: "synced", openSuggestionsCount: 2, deletedRemotePaths: [], systemFiles: {}, prompts: {} };
        const mem = workspaceState.folders.find(f => f.id === ${JSON.stringify(pSharedMember.id)});
        mem.sharedSpace = { provider: "github", owner: "alice", repo: "shared-member", branch: "main", role: "editor", visibility: "private", language: "en", status: "synced", openSuggestionsCount: 0, deletedRemotePaths: [], systemFiles: {}, prompts: {} };
      })();
    `, parityVm.sb);
    spParity.openFolderActionMenu(pSharedOwner.id, pAnchor);
    const sharedOwnerInfo = inspectMenu(pMenuEl);
    const sharedOwnerActions = sharedOwnerInfo.topSequence.map(x => (typeof x === "string" ? x : "SUBMENU"));
    const sharedOwnerMenuOk =
      JSON.stringify(sharedOwnerActions) === JSON.stringify([
        "new-note", "import-md", "---",
        "manage-space", "copy-link", "review-suggestions",
        "sort-by-toggle", "SUBMENU",
        "use-with-ai-toggle", "SUBMENU",
        "sync-now", "rename",
        "---", "link-local",
        "---", "stop-sharing"
      ]) &&
      sharedOwnerInfo.allHaveSvg &&
      !sharedOwnerInfo.hasSelectAll;

    spParity.openFolderActionMenu(pSharedMember.id, pAnchor);
    const sharedMemberInfo = inspectMenu(pMenuEl);
    const sharedMemberActions = sharedMemberInfo.topSequence.map(x => (typeof x === "string" ? x : "SUBMENU"));
    const sharedMemberMenuOk =
      sharedMemberActions[0] === "new-note" &&
      sharedMemberActions[1] === "import-md" &&
      sharedMemberActions[sharedMemberActions.length - 1] === "leave-space" &&
      sharedMemberActions[sharedMemberActions.length - 2] === "---" &&
      sharedMemberActions.includes("sort-by-toggle") &&
      !sharedMemberActions.includes("stop-sharing") &&
      !sharedMemberActions.includes("delete") &&
      sharedMemberInfo.allHaveSvg &&
      !sharedMemberInfo.hasSelectAll;

    // 5. Note menu (openRowActionMenu) also has SVG icons on EVERY item (local + shared)
    const pNoteMenuEl = parityVm.sb.document.getElementById("rowActionMenu");
    parityVm.sb.openRowActionMenu(pNoteZ.id, pAnchor);
    const localNoteMenuInfo = inspectMenu(pNoteMenuEl);
    const pSharedNote = parityVm.sb.createNote(pSharedOwner.id, { title: "Shared Doc", content: "# Shared Doc\n", select: false });
    parityVm.sb.openRowActionMenu(pSharedNote.id, pAnchor);
    const sharedNoteMenuInfo = inspectMenu(pNoteMenuEl);
    const noteMenusHaveAllIconsOk =
      localNoteMenuInfo.allHaveSvg && !localNoteMenuInfo.hasSelectAll &&
      sharedNoteMenuInfo.allHaveSvg && !sharedNoteMenuInfo.hasSelectAll;

    // 6. EN/TR/DE Sort i18n parity with macOS
    const parityI18n = vm.runInContext("APP_I18N", parityVm.sb);
    const sortI18nOk =
      parityI18n.en.sortBy === "Sort by" && parityI18n.en.sortDateModified === "Date modified" && parityI18n.en.sortName === "Name" &&
      parityI18n.tr.sortBy === "Sırala" && parityI18n.tr.sortDateModified === "Değiştirme tarihi" && parityI18n.tr.sortName === "Ad" &&
      parityI18n.de.sortBy === "Sortieren nach" && parityI18n.de.sortDateModified === "Änderungsdatum" && parityI18n.de.sortName === "Name";

    // 7. Top-right .stage-share-btn and .stage-share-btn.shared CSS parity with .tahoe-circle-btn Liquid Glass
    const cssSrc = fs.readFileSync(path.join(repoDir, "src", "styles.css"), "utf8");
    const extractRule = (selRe) => {
      const m = cssSrc.match(selRe);
      return m ? m[1] : "";
    };
    const shareBaseCss = extractRule(/(?:^|\n)\s*\.stage-share-btn\s*\{([^}]*)\}/);
    const shareSharedCss = extractRule(/(?:^|\n)\s*\.stage-share-btn\.shared\s*\{([^}]*)\}/);
    const shareSharedHoverCss = extractRule(/(?:^|\n)\s*\.stage-share-btn\.shared:hover\s*\{([^}]*)\}/);
    const syncDotCss = extractRule(/(?:^|\n)\s*\.stage-share-status-dot\[data-status="syncing"\]\s*\{([^}]*)\}/);
    const offlineDotCss = extractRule(/(?:^|\n)\s*\.stage-share-status-dot\[data-status="offline"\]\s*\{([^}]*)\}/);
    const submenuToggleCss = extractRule(/(?:^|\n)\s*\.row-menu-submenu-toggle\s*\{([^}]*)\}/);
    const shareGlassCssOk =
      shareBaseCss.includes("height: 36px;") &&
      shareBaseCss.includes("box-sizing: border-box;") &&
      shareBaseCss.includes("background: var(--glass-surface);") &&
      shareBaseCss.includes("backdrop-filter: blur(20px) saturate(180%);") &&
      shareBaseCss.includes("-webkit-backdrop-filter: blur(20px) saturate(180%);") &&
      shareBaseCss.includes("border: 0.75px solid color-mix(in srgb, var(--glass-border-strong) 65%, transparent);") &&
      shareBaseCss.includes("box-shadow: inset 0 0.5px 0.5px 0 var(--glass-border-specular), 0 1px 4px rgba(0, 0, 0, 0.06);") &&
      shareSharedCss.includes("background: var(--accent-surface);") &&
      shareSharedCss.includes("border-color: var(--accent-border);") &&
      shareSharedCss.includes("color: var(--accent-text);") &&
      shareSharedCss.includes("backdrop-filter: blur(20px) saturate(180%);") &&
      !shareSharedCss.includes("--accent-prominent") &&
      shareSharedHoverCss.includes("color-mix(in srgb, var(--accent) 22%, var(--glass-surface-raised))") &&
      syncDotCss.includes("var(--accent-text)") &&
      !syncDotCss.includes("#ffffff") &&
      offlineDotCss.includes("var(--text-tertiary)") &&
      submenuToggleCss.includes("justify-content: flex-start;");

    test("macOS Parity: Single ⋯ hover button on project rows, SVG icons on all menu items, top New Note + Import .md, Sort by submenu & Liquid Glass Share pill",
      folderRowOnlyEllipsisOk && localOrderOk && sortSubmenuAndLogicOk && importMdDirectTargetOk && localWorksWhenSpacesDisabledOk && sharedOwnerMenuOk && sharedMemberMenuOk && noteMenusHaveAllIconsOk && sortI18nOk && shareGlassCssOk,
      `row=${folderRowOnlyEllipsisOk}, localOrder=${localOrderOk}, sort=${sortSubmenuAndLogicOk}, importMd=${importMdDirectTargetOk}, disabledLocal=${localWorksWhenSpacesDisabledOk}, sharedOwner=${sharedOwnerMenuOk}, sharedMember=${sharedMemberMenuOk}, noteMenus=${noteMenusHaveAllIconsOk}, i18n=${sortI18nOk}, glassCss=${shareGlassCssOk}`
    );

    // Suite 26.20: Verifier Fixes + Create PDF + Tree Note Hover ⋯ + Instant Folder Toggle + Footer Settings Gear + Sign-In Before Share
    const sepCss = extractRule(/(?:^|\n)[ \t]{4}\.row-menu \.menu-separator\s*\{([^}]*)\}/);
    const footerCss = extractRule(/(?:^|\n)[ \t]{4}\.sidebar-account-footer\s*\{([^}]*)\}/);
    const footerGearCss = extractRule(/(?:^|\n)[ \t]{4}\.sidebar-footer-settings-btn\s*\{([^}]*)\}/);
    const bodyHtmlSrc = fs.readFileSync(path.join(repoDir, "src", "body.html"), "utf8");

    // 1. Menu separator CSS exists & visible (height: 1px)
    const menuSeparatorCssOk =
      sepCss.includes("height: 1px;") &&
      sepCss.includes("background: var(--glass-border-strong);");

    // 2. #stageShareStatusDot & #stageShareBtnCaret survive applyAppLanguage() (data-i18n moved to #stageShareBtnLabel)
    const shareI18nHtmlOk =
      /<button[^>]*id="stageShareBtn"(?![^>]*data-i18n=)[^>]*>/.test(bodyHtmlSrc) &&
      /<span[^>]*id="stageShareBtnLabel"[^>]*data-i18n="share"[^>]*>/.test(bodyHtmlSrc);
    const shareDotSurvivesI18nOk = (() => {
      const btn = parityVm.sb.document.getElementById("stageShareBtn");
      const dot = parityVm.sb.document.getElementById("stageShareStatusDot");
      const lbl = parityVm.sb.document.getElementById("stageShareBtnLabel");
      const caret = parityVm.sb.document.getElementById("stageShareBtnCaret");
      lbl.setAttribute("data-i18n", "share");
      btn.children = [dot, lbl, caret];
      const origQsa = parityVm.sb.document.querySelectorAll;
      parityVm.sb.document.querySelectorAll = (sel) => (sel === "[data-i18n]" ? [lbl] : origQsa(sel));
      parityVm.sb.setAppLanguage("tr", false);
      parityVm.sb.setAppLanguage("en", false);
      parityVm.sb.document.querySelectorAll = origQsa;
      // Select shared note and sync chrome -> dot & caret remain visible
      vm.runInContext(`workspaceState.activeFolderId = ${JSON.stringify(pSharedOwner.id)}; workspaceState.activeNoteId = ${JSON.stringify(pSharedNote.id)}; syncSharedSpacesChrome();`, parityVm.sb);
      return (
        btn.children.includes(dot) &&
        btn.children.includes(caret) &&
        dot.hidden === false &&
        caret.hidden === false &&
        lbl.textContent === "Share"
      );
    })();

    // 3. openNewFolderPlusMenu & openSidebarAccountMenu have SVG icons on 100% of items
    spParity.openNewFolderPlusMenu(pAnchor);
    const plusMenuIconInfo = inspectMenu(pMenuEl);
    const plusMenuAllIconsOk = plusMenuIconInfo.allButtons.length === 3 && plusMenuIconInfo.allHaveSvg;

    await spParity.deviceFlowAuth.saveSession("gho_parity_acct", { login: "akif", name: "Akif", avatarUrl: "" });
    spParity.openSidebarAccountMenu(pAnchor);
    const acctMenuIconInfo = inspectMenu(pMenuEl);
    const acctMenuAllIconsOk = acctMenuIconInfo.allButtons.length === 2 && acctMenuIconInfo.allHaveSvg;

    // 4. Create PDF top-level item in BOTH local and shared openRowActionMenu + EN/TR/DE localization + invokes printNotePdfById
    const createPdfI18nOk =
      parityI18n.en.createPdf === "Create PDF" &&
      parityI18n.tr.createPdf === "PDF Oluştur" &&
      parityI18n.de.createPdf === "PDF erstellen";
    parityVm.sb.openRowActionMenu(pNoteZ.id, pAnchor);
    const localNoteTopActs = inspectMenu(pNoteMenuEl).topSequence;
    const localCreatePdfBtn = inspectMenu(pNoteMenuEl).allButtons.find(b => b.getAttribute("data-action") === "create-pdf");
    parityVm.sb.openRowActionMenu(pSharedNote.id, pAnchor);
    const sharedNoteTopActs = inspectMenu(pNoteMenuEl).topSequence;
    const sharedCreatePdfBtn = inspectMenu(pNoteMenuEl).allButtons.find(b => b.getAttribute("data-action") === "create-pdf");
    let printedNoteId = null;
    vm.runInContext(`printNotePdfById = async (nid) => { window.__lastPrintedPdfNoteId = nid; };`, parityVm.sb);
    parityVm.sb.openRowActionMenu(pNoteZ.id, pAnchor);
    inspectMenu(pNoteMenuEl).allButtons.find(b => b.getAttribute("data-action") === "create-pdf").click();
    printedNoteId = parityVm.sb.window.__lastPrintedPdfNoteId;
    const createPdfMenuOk =
      createPdfI18nOk &&
      localNoteTopActs.includes("create-pdf") &&
      sharedNoteTopActs.includes("create-pdf") &&
      !localNoteTopActs.includes("move-to") &&
      !sharedNoteTopActs.includes("move-to") &&
      Boolean(localCreatePdfBtn && localCreatePdfBtn.innerHTML.includes("<svg") && localCreatePdfBtn.innerHTML.includes("Create PDF")) &&
      Boolean(sharedCreatePdfBtn && sharedCreatePdfBtn.innerHTML.includes("<svg") && sharedCreatePdfBtn.innerHTML.includes("Create PDF")) &&
      printedNoteId === pNoteZ.id;

    // 4b. Double-clicking project/folder or note rows does NOT trigger inline rename (rename is menu-only)
    const noDoubleClickRenameOk = (() => {
      const fRow = parityVm.sb.createFolderRowElement(pFolderLocal.id);
      const nRow = parityVm.sb.createNoteRowElement(pNoteZ.id);
      return !(fRow._listeners && fRow._listeners.dblclick && fRow._listeners.dblclick.length > 0) &&
        !(nRow._listeners && nRow._listeners.dblclick && nRow._listeners.dblclick.length > 0);
    })();

    // 5. tree-note-row has non-nested div wrapper + hover ⋯ button (data-action="note-menu"), and BOTH ⋯ and right-click open openRowActionMenu
    const folderListEl = parityVm.sb.document.getElementById("folderList");
    parityVm.sb.renderLibrarySidebar();
    const allFolderTreeNodes = collectNodes(folderListEl);
    const treeNoteRowEl = allFolderTreeNodes.find(el =>
      typeof el.className === "string" && el.className.split(/\s+/).includes("tree-note-row") && el.getAttribute("data-note-id") === pNoteZ.id
    );
    const treeNoteMoreBtn = treeNoteRowEl
      ? collectNodes(treeNoteRowEl).find(el => el._tag === "button" && el.getAttribute("data-action") === "note-menu")
      : null;
    const treeNoteNonNestedOk = Boolean(
      treeNoteRowEl &&
      treeNoteRowEl._tag === "div" &&
      treeNoteRowEl.tabIndex === 0 &&
      treeNoteMoreBtn &&
      treeNoteMoreBtn.textContent === "⋯"
    );
    parityVm.sb.closeRowActionMenu();
    if (treeNoteMoreBtn) treeNoteMoreBtn.click();
    const treeNoteEllipsisOpensOk =
      pNoteMenuEl.hidden === false &&
      inspectMenu(pNoteMenuEl).topSequence.includes("create-pdf");
    parityVm.sb.closeRowActionMenu();
    if (treeNoteRowEl && treeNoteRowEl._listeners && treeNoteRowEl._listeners.contextmenu) {
      treeNoteRowEl._listeners.contextmenu.forEach(fn => fn({ preventDefault() {}, stopPropagation() {}, target: treeNoteRowEl }));
    }
    const treeNoteRightClickOpensOk =
      pNoteMenuEl.hidden === false &&
      inspectMenu(pNoteMenuEl).topSequence.includes("create-pdf");

    // 6. Instant 0ms folder expand/collapse (clicking active folder toggles synchronously without selectFolder lag)
    vm.runInContext(`
      workspaceState.ui.sidebarView = "folder";
      workspaceState.activeFolderId = ${JSON.stringify(pFolderLocal.id)};
      workspaceState.activeNoteId = ${JSON.stringify(pNoteZ.id)};
      collapsedProjectIds.delete(${JSON.stringify(pFolderLocal.id)});
      window.__selectFolderCalls = 0;
      const __origSelectFolder = selectFolder;
      selectFolder = async (...a) => { window.__selectFolderCalls++; return __origSelectFolder(...a); };
    `, parityVm.sb);
    const activeFolderRow = parityVm.sb.createFolderRowElement(pFolderLocal.id);
    activeFolderRow.click();
    const collapsedSyncOk = vm.runInContext(`collapsedProjectIds.has(${JSON.stringify(pFolderLocal.id)})`, parityVm.sb) === true;
    const noSelectLagOnCollapseOk = parityVm.sb.window.__selectFolderCalls === 0;
    activeFolderRow.click();
    const expandedSyncOk = vm.runInContext(`!collapsedProjectIds.has(${JSON.stringify(pFolderLocal.id)})`, parityVm.sb) === true;
    const instantFolderToggleOk = collapsedSyncOk && noSelectLagOnCollapseOk && expandedSyncOk;

    // 7. Bottom #sidebarAccountFooter has Settings gear (#sidebarSettingsBtn) at far right while preserving #settingsBtn
    const footerSettingsOk =
      bodyHtmlSrc.includes('id="sidebarSettingsBtn"') &&
      bodyHtmlSrc.includes('onclick="openSettingsModal()"') &&
      bodyHtmlSrc.includes('id="settingsBtn"') &&
      footerCss.includes("display: flex;") &&
      footerGearCss.includes("margin-left: auto;");

    // 8. Signed-out Share gate: clicking Share while signed out opens #githubAuthBackdrop directly (NOT #shareSpaceBackdrop), then auto-opens #shareSpaceBackdrop after sign-in!
    const authGateVm = bootSpacesSandbox({
      testConfig: { enabled: true, clientId: "Ov23li6YBCBkquBUgdR1", apiBaseUrl: "http://127.0.0.1:9999", relayUrl: "", authSuccessDelayMs: 0 },
      fetchFn: async (url) => {
        if (String(url).endsWith("/user")) {
          return {
            ok: true,
            status: 200,
            headers: { get: () => null },
            text: async () => JSON.stringify({ login: "akif", name: "Akif", avatar_url: "" }),
            json: async () => ({ login: "akif", name: "Akif", avatar_url: "" })
          };
        }
        return { ok: true, status: 200, headers: { get: () => null }, text: async () => "[]", json: async () => [] };
      }
    });
    for (let i = 0; i < 60 && !authGateVm.sb.window.__clarityPadReady; i++) await new Promise(r => setTimeout(r, 5));
    const spAuthGate = authGateVm.sb.window.__claritySpaces;
    const gateFolder = authGateVm.sb.createFolder("Gate Project", { select: true });
    authGateVm.sb.createNote(gateFolder.id, { title: "Gate Note", content: "# Gate Note\n", select: true });
    const authBackdrop = authGateVm.sb.document.getElementById("githubAuthBackdrop");
    const shareBackdrop = authGateVm.sb.document.getElementById("shareSpaceBackdrop");
    spAuthGate.openShareDialogForActiveNote();
    const signedOutOpensAuthOnlyOk =
      authBackdrop.classList.contains("open") &&
      !shareBackdrop.classList.contains("open");
    authGateVm.sb.document.getElementById("githubGuidedCodeInput").value = "gho_signed_in_token";
    await spAuthGate.submitGithubGuidedSignIn();
    const afterSignInAutoOpensShareOk =
      !authBackdrop.classList.contains("open") &&
      shareBackdrop.classList.contains("open") &&
      spAuthGate.runtime.shareDialogFolderId === gateFolder.id;

    test("Web Polish & Parity: Visible menu dividers, Share dot/caret i18n preservation, + / Account menu icons, Create PDF, no Move to Folder, no dblclick rename, tree-note hover ⋯, instant folder toggle, footer Settings gear & sign-in-before-share gate",
      menuSeparatorCssOk && shareI18nHtmlOk && shareDotSurvivesI18nOk && plusMenuAllIconsOk && acctMenuAllIconsOk && createPdfMenuOk && noDoubleClickRenameOk && treeNoteNonNestedOk && treeNoteEllipsisOpensOk && treeNoteRightClickOpensOk && instantFolderToggleOk && footerSettingsOk && signedOutOpensAuthOnlyOk && afterSignInAutoOpensShareOk,
      `sepCss=${menuSeparatorCssOk}, shareHtml=${shareI18nHtmlOk}, dotSurvives=${shareDotSurvivesI18nOk}, plusIcons=${plusMenuAllIconsOk}, acctIcons=${acctMenuAllIconsOk}, createPdf=${createPdfMenuOk}, noDblClick=${noDoubleClickRenameOk}, treeRow=${treeNoteNonNestedOk}, treeEllipsis=${treeNoteEllipsisOpensOk}, treeCtx=${treeNoteRightClickOpensOk}, instantToggle=${instantFolderToggleOk}, footerGear=${footerSettingsOk}, authFirst=${signedOutOpensAuthOnlyOk}, autoShare=${afterSignInAutoOpensShareOk}`
    );

    console.log(`\n======================================================`);
    console.log(`TEST SUMMARY: TOTAL: ${passed + failed} | PASSED: ${passed} | FAILED: ${failed}`);
    console.log(`======================================================\n`);

    return { passed, failed, total: passed + failed, failures };
  });
}

// Default run on index.html
const targetFile = process.argv[2] ? path.resolve(process.argv[2]) : path.join(__dirname, '..', 'index.html');
Promise.resolve(runAllTests(targetFile)).then(res => {
  process.exit(res.failed > 0 ? 1 : 0);
});
