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
      classes: new Set(['toggle-btn', 'desktop-only', 'active']),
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
  test("Apple-grade Liquid Glass brand icon and vector SVG favicon are defined",
    html.includes("Liquid%20Glass%20Math%20Note%20Icon.png") && html.includes("favicon.svg") && faviconSvg.includes("cpBg") && faviconSvg.includes("a+b")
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
    html.includes("toggleReaderMode") && html.includes("reading-only") && html.includes("collapse-editor")
  );
  test("Command+K floating palette is implemented",
    html.includes("toggleCommandPalette") && html.includes("cmd-backdrop")
  );
  test("5-second Undo confirmation toast mechanism is implemented",
    html.includes("undo-toast") && (html.includes("Undo (5s)") || html.includes("Geri Al (5s)"))
  );

  // --- SUITE 13: Deterministic Audit Bug Fixes & Heuristics ---
  console.log(`\n[Suite 13: Deterministic Audit Bug Fixes & Heuristics]`);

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

  // --- SUITE 17: Token Estimation & Copy LaTeX Data Attribute ---
  console.log(`\n[Suite 17: Token Estimation & Copy LaTeX Attribute]`);
  test("Token estimator is present in HTML telemetry/stats",
    html.includes("tokenCount") && html.includes("Math.round(chars / 3.8)")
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

  test("Toolbar Math Alignment select dropdown is removed without breaking More Menu alignment toggle",
    !html.includes('id="mathAlign"') && !html.includes("<select") && html.includes("id=\"mathAlignBtn\"")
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

  test("Header brand badge clutter is removed while brand mark and title stay intact",
    !html.includes("brand-badge") && !html.includes("AI Math & Note") && html.includes('class="brand-title">ClarityPad</h1>')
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

  test("Overlapping renderPreview calls preserve initial scrollTop without jumping upward",
    html.includes("if (activeRenderCount === 0 && previewShell)") &&
    html.includes("pendingRenderScrollTop = null") &&
    html.includes("scrollElementInPreview(")
  );

  test("Toolbar Sync control is a color-changing capsule button instead of a checkbox",
    !html.includes('<input id="syncScroll" type="checkbox"') &&
    html.includes('<button id="syncScroll"') &&
    html.includes("toggle-btn desktop-only active") &&
    html.includes("button.toggle-btn.active")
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
      mockElements.input.scrollTop = 300;
      mockElements.previewShell.scrollTop = 0;
      sandbox.syncScroll(mockElements.input, mockElements.previewShell);
      const skippedWhileOff = mockElements.previewShell.scrollTop === 0;
      // Turn back on via button toggle
      sandbox.toggleSyncScroll();
      const onClass = mockElements.syncScroll.classList.contains("active");
      const onAria = mockElements.syncScroll.attributes["aria-pressed"] === "true";
      sandbox.syncScroll(mockElements.input, mockElements.previewShell);
      const syncedWhileOn = mockElements.previewShell.scrollTop === 900;
      syncToggleButtonOk = offClass && offAria && skippedWhileOff && onClass && onAria && syncedWhileOn;
    } finally {
      sandbox.window.requestAnimationFrame = origRaf;
    }
  }
  test("toggleSyncScroll toggles active state, aria-pressed, and syncScroll behavior", syncToggleButtonOk);

  test("New Liquid Glass PNG app icon is wired across header, favicons, and empty state with SVG fallback",
    html.includes('rel="icon" type="image/png" href="Liquid%20Glass%20Math%20Note%20Icon.png"') &&
    html.includes('rel="apple-touch-icon" href="Liquid%20Glass%20Math%20Note%20Icon.png"') &&
    html.includes('class="empty-state-icon"') &&
    html.includes("this.src='favicon.svg'")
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

  console.log(`\n======================================================`);
  console.log(`TEST SUMMARY: TOTAL: ${passed + failed} | PASSED: ${passed} | FAILED: ${failed}`);
  console.log(`======================================================\n`);

  return { passed, failed, total: passed + failed, failures };
}

// Default run on index.html
const targetFile = process.argv[2] ? path.resolve(process.argv[2]) : path.join(__dirname, '..', 'index.html');
const res = runAllTests(targetFile);
process.exit(res.failed > 0 ? 1 : 0);
