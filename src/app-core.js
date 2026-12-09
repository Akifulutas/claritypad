    const input = document.getElementById("input");
    const preview = document.getElementById("preview");
    const previewShell = document.getElementById("previewShell");
    const mathStatusDot = document.getElementById("mathStatusDot");
    const saveDot = document.getElementById("saveDot");

    marked.setOptions({ gfm: true, breaks: false, mangle: false, headerIds: false });

    // Comprehensive Math / LaTeX vocabulary for AI outputs
    const CMDS = [
      "\\theta","\\alpha","\\beta","\\gamma","\\lambda","\\rho","\\phi","\\varphi","\\psi","\\Omega","\\omega","\\zeta","\\eta","\\xi","\\chi",
      "\\sum","\\frac","\\dfrac","\\binom","\\partial","\\nabla","\\operatorname","\\rightarrow","\\leftarrow","\\Rightarrow","\\Longrightarrow","\\leftrightarrow","\\xrightarrow","\\to",
      "\\max","\\min","\\sup","\\lim","\\limsup","\\arg","\\in","\\notin","\\subset","\\subseteq","\\cup","\\cap","\\bigcup","\\bigcap","\\cdot","\\times",
      "\\sigma","\\mu","\\delta","\\Theta","\\Delta","\\Gamma","\\Lambda","\\Sigma","\\Phi","\\Psi","\\odot","\\otimes","\\oplus","\\infty",
      "\\leq","\\geq","\\neq","\\ne","\\sim","\\approx","\\equiv","\\propto","\\pm","\\prod","\\sqrt","\\text","\\mathbf","\\mathbb","\\mathcal","\\mathrm","\\mathfrak","\\mathsf",
      "\\begin","\\end","\\pi","\\tau","\\epsilon","\\varepsilon","\\quad","\\qquad","\\dots","\\ldots","\\cdots","\\ddots","\\vdots","\\left","\\right",
      "\\boxed","\\sin","\\cos","\\tan","\\cot","\\log","\\ln","\\exp","\\arctan","\\sinh","\\cosh","\\tanh","\\int","\\iint","\\oint",
      "\\lVert","\\rVert","\\langle","\\rangle","\\hbar","\\dagger","\\hat","\\tilde","\\vec","\\bar"
    ];

    function escapeHtml(value) {
      return value.replace(/&/g,"&amp;").replace(/</g,"&lt;").replace(/>/g,"&gt;").replace(/"/g,"&quot;");
    }

    function normalizeTex(tex) {
      return tex
        .replace(/\u00a0/g, " ")
        .replace(/\\(mathcal|mathbb|mathbf|mathrm|mathfrak|mathsf|mathtt)\s+([A-Za-z0-9])/g, "\\$1{$2}")
        .replace(/\\(mathcal|mathbb|mathbf|mathrm|mathfrak|mathsf|mathtt)([A-Za-z0-9])/g, "\\$1{$2}")
        .replace(/\\operatorname\s+([A-Za-z]+)/g, "\\operatorname{$1}")
        .replace(/\\(left|right)\s+/g, "\\$1")
        .trim();
    }

    function replaceAllLiteral(str, search, replacement) {
      return str.replaceAll(search, () => replacement);
    }

    function parseFenceOpen(line) {
      const m = line.match(/^ {0,3}(`{3,}|~{3,})(.*)$/);
      if (!m) return null;
      const char = m[1][0];
      const length = m[1].length;
      const info = m[2] || "";
      if (char === "`" && info.includes("`")) return null;
      return { char, length, info: info.trim() };
    }

    function isFenceClose(line, fence) {
      if (!fence) return false;
      const m = line.match(/^ {0,3}(`{3,}|~{3,})[ \t]*$/);
      return Boolean(m && m[1][0] === fence.char && m[1].length >= fence.length);
    }

    function isolateCodeFencesAndFrontmatter(text, allowFrontmatter = true) {
      const lines = norm(text).split("\n");
      const fences = [];
      let frontmatter = "";
      let startIdx = 0;

      // Isolate optional YAML frontmatter at the very top of a .md file
      if (allowFrontmatter && lines.length >= 3 && lines[0].trim() === "---" && lines[1].trim() !== "") {
        for (let i = 1; i < Math.min(lines.length, 60); i++) {
          const cur = lines[i].trim();
          if (cur === "---" || cur === "...") {
            const yamlBody = lines.slice(1, i).join("\n");
            if (/^[A-Za-z0-9_-]+\s*:/m.test(yamlBody)) {
              frontmatter = yamlBody.trim();
              startIdx = i + 1;
            }
            break;
          }
        }
      }

      const out = [];
      if (frontmatter) {
        out.push("CLARITYYAMLTOKEN0END");
      }

      let activeFence = null;
      let fenceLines = [];
      for (let i = startIdx; i < lines.length; i++) {
        const line = lines[i];
        if (!activeFence) {
          const open = parseFenceOpen(line);
          if (open) {
            activeFence = open;
            fenceLines = [line];
            continue;
          }
          out.push(line);
        } else {
          fenceLines.push(line);
          if (isFenceClose(line, activeFence)) {
            const token = "CLARITYFENCETOKEN" + fences.length + "END";
            fences.push({ token, raw: fenceLines.join("\n") });
            out.push(token);
            activeFence = null;
            fenceLines = [];
          }
        }
      }
      if (activeFence && fenceLines.length) {
        const token = "CLARITYFENCETOKEN" + fences.length + "END";
        fences.push({ token, raw: fenceLines.join("\n") });
        out.push(token);
      }

      return { text: out.join("\n"), fences, frontmatter };
    }

    function formatFrontmatterHtml(yaml) {
      if (!yaml) return "";
      const entries = [];
      yaml.split("\n").forEach(line => {
        const m = line.match(/^([A-Za-z0-9_.-]+)\s*:\s*(.*)$/);
        if (m) entries.push({ key: m[1].trim(), val: m[2].trim().replace(/^["']|["']$/g, "") });
      });
      if (!entries.length) return "";
      const rows = entries.map(e => `<div class="yaml-row"><span class="yaml-key">${escapeHtml(e.key)}</span><span class="yaml-val">${escapeHtml(e.val || "—")}</span></div>`).join("");
      return `<details class="yaml-frontmatter"><summary><span>Document Properties</span><span class="yaml-badge">${entries.length} fields</span></summary><div class="yaml-grid">${rows}</div></details>`;
    }

    function stripQuotePrefixesIfQuoted(tex) {
      if (!tex.includes("\n")) return tex;
      const inner = tex.split("\n");
      const nonEmpty = inner.filter(l => l.trim().length > 0);
      if (nonEmpty.length > 0 && nonEmpty.every(l => /^\s*>/.test(l))) {
        return inner.map(l => l.replace(/^\s*> ?/, "")).join("\n");
      }
      return tex;
    }

    function protectMathChunk(chunk, tokens) {
      if (/CLARITY(?:FENCE|YAML)TOKEN\d+END/.test(chunk)) {
        return chunk
          .split(/(CLARITY(?:FENCE|YAML)TOKEN\d+END)/g)
          .map(part => (/^CLARITY(?:FENCE|YAML)TOKEN\d+END$/.test(part) ? part : protectMathChunk(part, tokens)))
          .join("");
      }

      const code = [];
      chunk = chunk.replace(/(`+)([\s\S]*?)\1/g, function(match) {
        const token = "CLARITYCODETOKEN" + code.length + "END";
        code.push({ token, value: match });
        return token;
      });

      function holdMath(tex, display) {
        const cleaned = normalizeTex(stripQuotePrefixesIfQuoted(tex));
        const token = "CLARITYMATHTOKEN" + tokens.length + "END";
        tokens.push({ token, tex: cleaned, display });
        return token;
      }

      chunk = chunk.replace(/\\\[([\s\S]*?)\\\]/g, (_, tex) => holdMath(tex, true));
      chunk = chunk.replace(/\$\$([\s\S]*?)\$\$/g, (_, tex) => holdMath(tex, true));
      chunk = chunk.replace(/\\\(([^\n]*?)\\\)/g, (_, tex) => holdMath(tex, false));

      // Inline math with strict currency protection ($15.50 vs $3.00, $100,000 or $200,000)
      chunk = chunk.replace(/(^|[^\\])\$(?!\s)((?:\\.|[^$\\\n])*?(?:\\.|[^\s$\\]))\$(?!\d)/g, function(match, prefix, tex) {
        const trimmed = tex.trim();
        if (/^\d+(?:[.,]\d{1,3})*(?:[kKmMbB])?$/.test(trimmed)) return match;
        if (!/[\\_=^<>{}]/.test(trimmed) && /^\d[\d,.\s]*(?:[kKmMbB]|USD|EUR|TL)?\s+[A-Za-zÇĞİÖŞÜçğıöşü]{2,}/.test(trimmed)) return match;
        if (!/[\\_=^<>{}+*\/[\]()|\-]/.test(trimmed) && (trimmed.match(/[a-zA-Z]{2,}/g) || []).length >= 2) return match;
        return prefix + holdMath(tex, false);
      });

      if (code.length > 0 && chunk.indexOf("CLARITYCODETOKEN") !== -1) {
        chunk = chunk.replace(/CLARITYCODETOKEN(\d+)END/g, function(m, idxStr) {
          const item = code[Number(idxStr)];
          return item && item.token === m ? item.value : m;
        });
      }
      return chunk;
    }

    function protectMathFragments(text, allowFrontmatter = true) {
      const isolated = isolateCodeFencesAndFrontmatter(text, allowFrontmatter);
      const tokens = [];
      const protectedText = protectMathChunk(isolated.text, tokens);
      return {
        text: protectedText,
        tokens,
        fences: isolated.fences,
        frontmatter: isolated.frontmatter
      };
    }

    function restoreMathMarkdown(markdown, tokens) {
      if (!tokens || tokens.length === 0) return markdown;
      const indexedAll = tokens.every((item, i) => item && item.token === "CLARITYMATHTOKEN" + i + "END");
      if (indexedAll) {
        if (markdown.indexOf("CLARITYMATHTOKEN") === -1) return markdown;
        return markdown.replace(/CLARITYMATHTOKEN(\d+)END/g, function(m, idxStr) {
          const item = tokens[Number(idxStr)];
          if (!item) return m;
          return item.display ? "\n\n$$\n" + item.tex + "\n$$\n\n" : "$" + item.tex + "$";
        });
      }
      tokens.forEach(function(item) {
        const value = item.display ? "\n\n$$\n" + item.tex + "\n$$\n\n" : "$" + item.tex + "$";
        markdown = replaceAllLiteral(markdown, item.token, value);
      });
      return markdown;
    }

    let mathAlignMode = "left";

    function getMathDisplayClass() {
      return mathAlignMode === "center" ? "math-display center" : "math-display";
    }

    function restoreMathHtml(html, tokens) {
      if (!tokens || tokens.length === 0) return html;
      const cls = getMathDisplayClass();
      const indexedAll = tokens.every((item, i) => item && item.token === "CLARITYMATHTOKEN" + i + "END");
      if (indexedAll) {
        if (html.indexOf("CLARITYMATHTOKEN") === -1) return html;
        return html.replace(/<p>(CLARITYMATHTOKEN(\d+)END)<\/p>|(CLARITYMATHTOKEN(\d+)END)/g, function(m, pTok, pIdxStr, bareTok, bareIdxStr) {
          const idx = pIdxStr !== undefined ? Number(pIdxStr) : Number(bareIdxStr);
          const item = tokens[idx];
          if (!item) return m;
          if (item.display) {
            return '<div class="' + cls + '" data-tex="' + escapeHtml(item.tex) + '">\\[' + escapeHtml(item.tex) + '\\]</div>';
          }
          const spanHtml = '<span class="math-inline" data-tex="' + escapeHtml(item.tex) + '">\\(' + escapeHtml(item.tex) + '\\)</span>';
          return pIdxStr !== undefined ? '<p>' + spanHtml + '</p>' : spanHtml;
        });
      }
      tokens.filter(item => item.display).forEach(function(item) {
        const value = '<div class="' + cls + '" data-tex="' + escapeHtml(item.tex) + '">\\[' + escapeHtml(item.tex) + '\\]</div>';
        html = replaceAllLiteral(html, "<p>" + item.token + "</p>", value);
        html = replaceAllLiteral(html, item.token, value);
      });
      tokens.filter(item => !item.display).forEach(function(item) {
        const value = '<span class="math-inline" data-tex="' + escapeHtml(item.tex) + '">\\(' + escapeHtml(item.tex) + '\\)</span>';
        html = replaceAllLiteral(html, item.token, value);
      });
      return html;
    }

    function norm(t) {
      return t.replace(/\u2028|\u2029/g, "\n").replace(/\r\n?/g, "\n").replace(/[ \t]+$/gm, "").replace(/“|”/g, '"');
    }

    function sep(l) {
      return /^[-⸻—–]{3,}$/.test(l.trim()) || l.trim() === "⸻";
    }

    function isGfmTableSeparator(l) {
      const t = l.trim();
      if (!t.includes("|")) return false;
      return /^\|?(?:\s*:?-{3,}:?\s*\|)+\s*(?::?-{3,}:?\s*)?\|?$/.test(t);
    }

    function existing(l) {
      let t = l.trim();
      let tNoQuote = t.replace(/^(?:>\s*)+/, "");
      if (/^#{1,6}\s/.test(t) || /^```/.test(t) || /^~~~/.test(t) || /^\$\$/.test(t) || /^\\\[/.test(t) || /^<div class=/.test(t)) return true;
      if (/^CLARITY(?:FENCE|YAML|MATH)TOKEN\d+END$/.test(tNoQuote)) return true;
      if (isGfmTableSeparator(t)) return true;
      // GFM Markdown table row detection: starts and ends with pipe, containing cells or escaped pipes
      if (/^\|.*\|$/.test(t) && !/^\|\|/.test(t)) {
        const unescapedPipes = (t.replace(/\\\|/g, "").match(/\|/g) || []).length;
        if (unescapedPipes >= 3) return true;
        if (/^\|\s*:?---+:?\s*\|$/.test(t)) return true;
      }
      return false;
    }

    function list(l) {
      let t = l.trim();
      if (/^[-*+]\s+/.test(t)) return true;
      if (/^\d+\.\s+/.test(t)) {
        if (!/^\s{2,}/.test(l) && heading(t)) return false;
        return true;
      }
      return false;
    }

    const LATEX_ENVS = [
      "cases", "matrix", "pmatrix", "bmatrix", "vmatrix", "Bmatrix", "Vmatrix",
      "array", "align", "align\\*", "aligned", "gather", "gather\\*", "gathered",
      "split", "multline", "equation", "equation\\*"
    ];
    const LATEX_ENV_REGEX = new RegExp("\\\\begin\\{(" + LATEX_ENVS.join("|") + ")\\}");

    function getLatexEnvBegin(t) {
      const m = t.match(LATEX_ENV_REGEX);
      return m ? m[1] : null;
    }

    function isEnvEnd(t, env) {
      if (!env) return false;
      const escaped = env.replace(/\*/g, "\\*");
      return new RegExp("\\\\end\\{" + escaped + "\\}").test(t);
    }

    function heading(l) {
      if (/^\s{2,}/.test(l)) return false;
      let t = l.trim();
      if (!t || existing(t) || getLatexEnvBegin(t)) return false;
      if (/[&\\=]/.test(t) && !/^INFO/i.test(t)) return false;
      if (t.length > 110) return false;
      if (/^INFO\s*\d*/i.test(t)) return "h1";
      if (/^\d+\.\d+(\.\d+)?\s+[A-Za-zÇĞİÖŞÜçğıöşü]/.test(t)) return "h3";
      if (/^\d+\.\s+[A-Za-zÇĞİÖŞÜçğıöşü]/.test(t)) {
        let body = t.replace(/^\d+\.\s+/, "").trim();
        if (body.length <= 85 && !/[.!?]$/.test(body)) return "h2";
      }
      return false;
    }

    function hasCmd(t) {
      if (t.indexOf("\\") === -1) return false;
      return CMDS.some(c => t.includes(c));
    }
    function words(t) { return (t.replace(/\\[a-zA-Z]+/g, "").match(/[A-Za-zÇĞİÖŞÜçğıöşü]{3,}/g) || []); }
    function hasNaturalText(t) {
      const s = t.trim();
      if (/^(Let|Set|Suppose|Assume|Given|Where|Then|If|Since|Hence|Notice|Note|Here|Therefore)\b/i.test(s)) return true;
      if (/[.!?]$/.test(s) && !/\\(?:dots|ldots|cdots|[.!?])$/.test(s)) return true;
      return words(t).length >= 2;
    }
    function startsMath(t) { return /^(\\[A-Za-z]+|[A-Za-z](_|\^|\(|\{|=)|[-+]?\d|[()[\]{}|])/.test(t.trim()); }
    function tiny(t) {
      return /^[A-Za-z][A-Za-z0-9_']*(\([^)]*\))?$/.test(t) ||
             /^[A-Za-z]_\{?[^}\s]+\}?(\^\{?[^}\s]+\}?)?$/.test(t) ||
             /^[-+]?\d+(\.\d+)?$/.test(t) ||
             /^[+\-=\[\]\(\)]$/.test(t) ||
             /^\\(leftarrow|rightarrow|Rightarrow|quad|cdot|odot)$/.test(t);
    }
    function labelOnly(t) {
      return /^(Here|Example|Examples|Because|If|Then|Result|Update|Gradient|Formula|Derivative|Wrong|Correct|Short|Exam|Translation|Advantage|Disadvantage|Logic|Target|Total|Average|Errors|Products|Prompt|Structure|Colors|Typography|Accents|Decorations|Note|Warning|Definition):?$/i.test(t);
    }

    function formula(l) {
      let t = l.trim();
      if (!t || /^CLARITY(?:MATH|CODE|FENCE|YAML)TOKEN\d+END$/.test(t) || sep(t) || existing(t) || list(t) || heading(t) || labelOnly(t)) return false;
      if (/^<\/?(?:div|details|summary|span|p|pre|code|table|thead|tbody|tr|td|th|section|aside|think|button|a|u|hr|br)\b[^>]*>$/i.test(t)) return false;
      if (/<think>|<\/think>|<details|<\/details>|<summary|<\/summary>/i.test(t)) return false;
      if (/^\d{4}-\d{1,2}-\d{1,2}$/.test(t) || /^--?[A-Za-z0-9-]+$/.test(t) || /^[A-Za-z](?:#|\+\+)$/.test(t)) return false;
      if (/[A-Za-zÇĞİÖŞÜçğıöşü]{2,}-[A-Za-zÇĞİÖŞÜçğıöşü]{2,}/.test(t) && !/[=<>\\^_{}]/.test(t)) return false;
      if (t.length > 250 && !hasCmd(t)) return false;
      if (hasNaturalText(t) && !startsMath(t)) return false;
      if (/[.!?]$/.test(t) && !/\\(?:dots|ldots|cdots|[.!?])$/.test(t) && !hasCmd(t)) return false;
      if (hasCmd(t)) {
        if (hasNaturalText(t) && /^[A-Za-zÇĞİÖŞÜçğıöşü]/.test(t) && !startsMath(t)) return false;
        return true;
      }
      if (tiny(t)) return true;
      let c = t.replace(/\s+/g, "");
      if (/[=+\-*/^_{}()[\]|<>&]/.test(c) && c.length <= 160 && /^[A-Za-z0-9_{}()[\]|.,;:'+\-*/^=<>€\\%&]+$/.test(c)) {
        if (hasNaturalText(t)) return false;
        return true;
      }
      return false;
    }

    function protect(s) {
      return normalizeTex(
        s.replace(/→/g, "\\rightarrow ")
         .replace(/←/g, "\\leftarrow ")
         .replace(/⇒/g, "\\Rightarrow ")
         .replace(/⇔/g, "\\Leftrightarrow ")
         .replace(/≥/g, "\\geq ")
         .replace(/≤/g, "\\leq ")
         .replace(/≠/g, "\\neq ")
         .replace(/≈/g, "\\approx ")
         .replace(/∞/g, "\\infty ")
         .replace(/…/g, "\\dots ")
         .replace(/×/g, "\\times ")
         .replace(/·/g, "\\cdot ")
         .replace(/±/g, "\\pm ")
      );
    }

    function cleanGroup(lines) {
      let j = lines.map(x => x.trim()).join(" ");
      j = protect(j).replace(/\s+/g, " ")
        .replace(/\s+([,.;:)\]])/g, "$1")
        .replace(/([(\[])\s+/g, "$1")
        .replace(/\s*<=\s*/g, " \\leq ")
        .replace(/\s*>=\s*/g, " \\geq ")
        .replace(/\s*!=\s*/g, " \\neq ")
        .replace(/\s*:=\s*/g, " := ")
        .replace(/\s*\\leftarrow\s*/g, " \\leftarrow ")
        .replace(/\s*\\rightarrow\s*/g, " \\rightarrow ")
        .replace(/\s*\\Rightarrow\s*/g, " \\Rightarrow ")
        .replace(/\s*\\odot\s*/g, " \\odot ")
        .replace(/\s*\\cdot\s*/g, " \\cdot ");

      j = j.replace(/\|\|([^|]+?)\|\|/g, "\\lVert $1 \\rVert");
      j = j.replace(/\|\|/g, "\\Vert ");
      return j.trim();
    }

    function mathBlock(f) {
      return `<div class="${getMathDisplayClass()}" data-tex="${escapeHtml(f)}">$$\n${f}\n$$</div>`;
    }

    function splitTableRow(line) {
      let t = line.trim();
      if (!t) return null;
      if (formula(t) || heading(t) || sep(t) || existing(t) || /^```/.test(t) || /^~~~/.test(t)) return null;

      if (t.includes("\t")) {
        let cells = t.split(/\t+/).map(c => c.trim()).filter(Boolean);
        return cells.length >= 2 ? cells : null;
      }

      let cells = t.split(/\s{2,}/).map(c => c.trim()).filter(Boolean);
      if (cells.length >= 2) return cells;
      return null;
    }

    function tabTable(block) {
      let rows = block.map(splitTableRow).filter(Boolean);
      if (rows.length < 2) return block.join("\n");
      let n = rows[0].length;
      if (n < 2) return block.join("\n");
      if (!rows.every(r => r.length === n)) return block.join("\n");
      return [
        "| " + rows[0].join(" | ") + " |",
        "| " + Array(n).fill("---").join(" | ") + " |",
        ...rows.slice(1).map(r => "| " + r.join(" | ") + " |")
      ].join("\n");
    }

    function computeGfmTableMask(lines) {
      const mask = new Array(lines.length).fill(false);
      for (let i = 1; i < lines.length; i++) {
        if (isGfmTableSeparator(lines[i]) && lines[i - 1].includes("|") && !/^CLARITY/.test(lines[i - 1].trim())) {
          mask[i - 1] = true;
          mask[i] = true;
          let j = i + 1;
          while (j < lines.length && lines[j].trim() && lines[j].includes("|") && !/^CLARITY/.test(lines[j].trim())) {
            mask[j] = true;
            j++;
          }
        }
      }
      return mask;
    }

    function tables(lines, gfmMask) {
      let out = [], i = 0;
      while (i < lines.length) {
        if (gfmMask && gfmMask[i]) {
          out.push(lines[i++]);
          continue;
        }
        let row = splitTableRow(lines[i]);
        if (row) {
          let b = [], j = i;
          while (j < lines.length && !(gfmMask && gfmMask[j]) && splitTableRow(lines[j])) {
            b.push(lines[j]);
            j++;
          }
          if (b.length >= 2) {
            out.push(tabTable(b));
            i = j;
            continue;
          }
        }
        out.push(lines[i++]);
      }
      return out;
    }

    function heads(lines, structuredMd) {
      return lines.map(l => {
        let t = l.trim();
        if (existing(t) || sep(t)) return l;
        if (structuredMd) return l;
        let h = heading(l);
        if (h === "h1") return "# " + t;
        if (h === "h2") return "## " + t;
        if (h === "h3") return "### " + t;
        return l;
      });
    }

    function inlineMath(line, tokens) {
      if (!line.trim() || existing(line) || sep(line) || formula(line)) return line;

      let prefix = "";
      let s = line;
      let m = s.match(/^(\s*(?:>+\s*)*(?:[-*+]\s+|\d+\.\s+)?)/);
      if (m && m[1]) {
        prefix = m[1];
        s = s.slice(prefix.length);
      }

      const holders = [];
      function hold(x) {
        const key = "@@MATH" + holders.length + "@@";
        if (Array.isArray(tokens)) {
          const cleaned = normalizeTex(x.trim());
          const token = "CLARITYMATHTOKEN" + tokens.length + "END";
          tokens.push({ token, tex: cleaned, display: false });
          holders.push(token);
        } else {
          holders.push("$" + x.trim() + "$");
        }
        return key;
      }
      function holdLiteral(x) {
        const key = "@@MATH" + holders.length + "@@";
        holders.push(x);
        return key;
      }

      // Protect existing code spans, links, URLs, HTML tags, and math/fence tokens from being mangled or re-wrapped
      s = s.replace(/(`+)([^\n]*?)\1/g, x => holdLiteral(x));
      s = s.replace(/!?\[[^\]\n]*\]\([^\s)]+(?:\s+"[^"]*")?\)/g, x => holdLiteral(x));
      s = s.replace(/https?:\/\/[^\s<]+/g, x => holdLiteral(x));
      s = s.replace(/<[a-z/][^>]*>/gi, x => holdLiteral(x));
      s = s.replace(/CLARITY(?:MATH|CODE|FENCE|YAML)TOKEN\d+END/g, x => holdLiteral(x));

      function isMathyChunk(x) {
        if (!x || !x.trim() || x.includes("@@MATH") || /CLARITY(?:MATH|CODE|FENCE|YAML)TOKEN/.test(x)) return false;
        const t = x.trim();
        if (!/[\\_^=<>+*\/]|\\frac|\\sqrt|\\sum|\\max|\\min|\\sigma|\\theta|\\lambda|\\gamma|\\delta|\\epsilon/.test(t)) return false;
        const w = (t.replace(/\\text\{[^}]*\}/g, "").replace(/\\[A-Za-z]+/g, "").match(/[A-Za-zÇĞİÖŞÜçğıöşü]{4,}/g) || []);
        return w.length <= 2;
      }

      // Match label with colon preserving markdown bold/italic asterisks (e.g. "**Label:** rest")
      s = s.replace(/^(\*{0,2}[^:\n*]{1,50}(?::\*{0,2}|\*{0,2}:)\s+)(.+)$/, function(match, label, rest) {
        if (!/[*[\]`]/.test(rest) && isMathyChunk(rest)) return label + hold(rest);
        return match;
      });

      s = s.replace(/^(\*{0,2})([^:\n*]+)(\*{0,2}):/, function(match, b1, a, b2) {
        if (/[A-Za-zÇĞİÖŞÜçğıöşü]{4,}\s+[A-Za-zÇĞİÖŞÜçğıöşü]{4,}/.test(a) && !/\\/.test(a)) return match;
        if (!/[\\_^]/.test(a) || !isMathyChunk(a)) return match;
        return b1 + hold(a) + b2 + ":";
      });

      const bigMath = /(?:\\[A-Za-z]+(?:\{[^{}]*(?:\{[^{}]*\}[^{}]*)*\})*|[A-Za-z][A-Za-z0-9]*)(?:\([^)]*\))?(?:_\{[^}]+\}|_[A-Za-z0-9]+|\^\{[^}]+\}|\^[A-Za-z0-9]+)*(?:\s*(?:=|:=|<|>|\\leq|\\geq|\\neq)\s*(?:\\[A-Za-z]+(?:\{[^{}]*(?:\{[^{}]*\}[^{}]*)*\})*|[A-Za-z0-9_{}()^'.+\-*\/\\%]+))+/g;
      s = s.replace(bigMath, function(x) {
        if (x.includes("@@MATH") || !isMathyChunk(x)) return x;
        return hold(x);
      });

      s = s.replace(/\\(?:frac|sqrt)\{[^{}]*(?:\{[^{}]*\}[^{}]*)*\}\{[^{}]*(?:\{[^{}]*\}[^{}]*)*\}/g, function(x) {
        if (x.includes("@@MATH")) return x;
        return hold(x);
      });

      const tokenPatterns = [
        /\\(?:theta|alpha|beta|gamma|lambda|sigma|mu|delta|Theta|Delta|pi|tau|epsilon|omega|phi|psi)(?:_\{[^}]+\}|_[A-Za-z0-9]+)?(?:\^\{[^}]+\}|\^[A-Za-z0-9]+)?/g,
        /\b[A-Za-z][A-Za-z0-9]*(?:_\{[^}]+\}|_[A-Za-z0-9]+)(?:\^\{[^}]+\}|\^[A-Za-z0-9]+)?/g,
        /\b[A-Za-z][A-Za-z0-9]*(?:\^\{[^}]+\}|\^[A-Za-z0-9]+)(?:_\{[^}]+\}|_[A-Za-z0-9]+)?/g
      ];

      tokenPatterns.forEach(function(re) {
        s = s.replace(re, function(x) {
          if (x.includes("@@MATH")) return x;
          // Preserve plain snake_case prose identifiers outside backticks (e.g. test_claritypad, use_case)
          if (/^[A-Za-z]{3,}_[a-z_]{3,}$/.test(x)) return x;
          return hold(x);
        });
      });

      if (holders.length > 0 && s.indexOf("@@MATH") !== -1) {
        s = s.replace(/@@MATH(\d+)@@/g, function(m, idxStr) {
          const idx = Number(idxStr);
          return idx >= 0 && idx < holders.length ? holders[idx] : m;
        });
      }
      return prefix + s;
    }

    function isCasesBegin(t) { return /\\begin\{cases\}/.test(t); }
    function isCasesEnd(t) { return /\\end\{cases\}/.test(t); }

    function cleanCasesGroup(lines) {
      let raw = lines.map(x => x.trim()).filter(Boolean);
      let prefix = "";
      let rows = [];
      let inside = false;

      for (let line of raw) {
        line = protect(line);
        if (line.includes("\\begin{cases}")) {
          inside = true;
          let before = line.split("\\begin{cases}")[0].trim();
          if (before) prefix = before;
          let after = line.split("\\begin{cases}").slice(1).join("\\begin{cases}").trim();
          if (after && !after.includes("\\end{cases}")) rows.push(after);
          continue;
        }
        if (line.includes("\\end{cases}")) {
          let before = line.split("\\end{cases}")[0].trim();
          if (before) rows.push(before);
          inside = false;
          continue;
        }
        if (inside) {
          rows.push(line);
        } else if (!prefix && line) {
          prefix = line;
        }
      }

      rows = rows
        .map(r => r.replace(/\\\\\s*$/, "").trim())
        .filter(Boolean)
        .map(r => r.replace(/\s*&\s*/g, " & "));

      if (rows.length === 0) {
        return raw.join(" ").replace(/\\begin\{cases\}/g, "\\begin{array}{ll}").replace(/\\end\{cases\}/g, "\\end{array}");
      }

      let body = rows.join(" \\\\ ");
      const maxCols = Math.max(2, ...rows.map(r => (r.match(/&/g) || []).length + 1));
      const colSpec = "l".repeat(maxCols);
      if (prefix && !/[=]$/.test(prefix.trim())) prefix = prefix + " ";
      return (prefix ? prefix + " " : "") + "\\left\\{\\begin{array}{" + colSpec + "} " + body + " \\end{array}\\right.";
    }

    function cleanEnvGroup(env, lines) {
      if (env === "cases") return cleanCasesGroup(lines);
      let raw = lines.map(x => x.trim()).filter(Boolean);
      let prefix = "";
      let rows = [];
      let inside = false;
      const beginRe = new RegExp("\\\\begin\\{" + env.replace(/\*/g, "\\*") + "\\}");
      const endRe = new RegExp("\\\\end\\{" + env.replace(/\*/g, "\\*") + "\\}");

      for (let line of raw) {
        line = protect(line);
        if (beginRe.test(line)) {
          inside = true;
          let before = line.split(beginRe)[0].trim();
          if (before) prefix = before;
          let after = line.split(beginRe).slice(1).join("").trim();
          if (after && !endRe.test(after)) rows.push(after);
          if (endRe.test(after)) {
            let rowPart = after.split(endRe)[0].trim();
            if (rowPart) rows.push(rowPart);
            inside = false;
          }
          continue;
        }
        if (endRe.test(line)) {
          let before = line.split(endRe)[0].trim();
          if (before) rows.push(before);
          inside = false;
          continue;
        }
        if (inside) {
          rows.push(line);
        } else if (!prefix && line) {
          prefix = line;
        }
      }

      let formattedRows = rows
        .map(r => r.replace(/\\\\\s*$/, "").trim())
        .filter(Boolean)
        .map(r => r.replace(/\s*&\s*/g, " & "));

      let body = formattedRows.join(" \\\\ ");
      let res = `\\begin{${env}} ${body} \\end{${env}}`;
      if (prefix) {
        prefix = prefix.trim();
        if (!/[=+\-*/]$/.test(prefix)) prefix += " ";
        res = prefix + " " + res;
      }
      return res;
    }

    function maths(lines, gfmMask, strictMd, tokens) {
      let out = [], i = 0, inManual = false;
      while (i < lines.length) {
        let l = lines[i], t = l.trim();
        if (/^CLARITY(?:FENCE|YAML)TOKEN\d+END$/.test(t)) { inManual = false; out.push(l); i++; continue; }
        if (/^\$\$/.test(t) || /^\\\[/.test(t)) { inManual = !inManual; out.push(l); i++; continue; }
        if (gfmMask && gfmMask[i]) { out.push(l); i++; continue; }
        if (!inManual && sep(t)) { out.push("\n---\n"); i++; continue; }

        if (strictMd) {
          out.push(l);
          i++;
          continue;
        }

        const envName = getLatexEnvBegin(t) || (formula(l) && i + 1 < lines.length ? getLatexEnvBegin(lines[i + 1].trim()) : null);
        if (!inManual && !list(t) && !heading(t) && envName) {
          let g = [], j = i, found = false;
          while (j < lines.length && j - i < 60) {
            g.push(lines[j]);
            if (isEnvEnd(lines[j].trim(), envName)) { found = true; j++; break; }
            j++;
          }
          if (found) {
            i = j;
            const isQuoted = g.every(x => /^\s*>/.test(x));
            const cleanLines = isQuoted ? g.map(x => x.replace(/^\s*>+\s*/, "")) : g;
            const cleaned = cleanEnvGroup(envName, cleanLines);
            if (isQuoted) {
              out.push("\n> " + mathBlock(cleaned).replace(/\n/g, "\n> ") + "\n");
            } else {
              out.push("\n" + mathBlock(cleaned) + "\n");
            }
            continue;
          }
        }

        if (!inManual && formula(l)) {
          let g = [];
          while (i < lines.length && formula(lines[i]) && !getLatexEnvBegin(lines[i].trim())) {
            g.push(lines[i++]);
          }
          const isQuoted = g.every(x => /^\s*>/.test(x));
          const cleanLines = isQuoted ? g.map(x => x.replace(/^\s*>+\s*/, "")) : g;
          const cleaned = cleanGroup(cleanLines);
          if (isQuoted) {
            out.push("\n> " + mathBlock(cleaned).replace(/\n/g, "\n> ") + "\n");
          } else {
            out.push("\n" + mathBlock(cleaned) + "\n");
          }
          continue;
        }

        out.push(!inManual ? inlineMath(l, tokens) : l);
        i++;
      }
      return out;
    }

    let strictMarkdownMode = true;
    let themePreference = "auto";
    let docFontScale = 1;
    let docFontFamily = "system";
    let appLanguage = "en";

    const APP_I18N = {
      en: {
        allNotes: "All Notes",
        folders: "Projects",
        newNote: "New Note",
        importMd: "Import .md",
        addContent: "Add content",
        searchNotes: "Search notes…",
        findInNote: "Find in note…",
        readerOnly: "Reader Only",
        splitView: "Split View",
        contents: "Contents",
        noNoteSelected: "No note selected",
        emptyNote: "Empty note",
        settingsTitle: "Settings",
        appearanceTypography: "Appearance & Typography",
        theme: "Theme",
        themeDesc: "Follow OS appearance automatically or choose Light / Dark.",
        auto: "Auto",
        light: "Light",
        dark: "Dark",
        zoom: "Typography Zoom",
        zoomDesc: "Smoothly scale reader & editor text (Cmd+= / Cmd+- / Cmd+0).",
        reset: "Reset",
        readerFont: "Reader Font",
        system: "System",
        serif: "Serif",
        mono: "Mono",
        language: "Language",
        readerMath: "Reader & Math",
        syncScroll: "Sync Scroll",
        syncScrollDesc: "Synchronize scrolling between Markdown editor and rendered preview.",
        on: "On",
        off: "Off",
        mathAlign: "Display Math Alignment",
        mathAlignDesc: "Choose Left or Centered alignment for block equations.",
        left: "Left",
        centered: "Centered",
        exportActions: "Export & Note Actions",
        clearNote: "Clear Note",
        libraryBackup: "Library & Backup",
        importFolder: "Import Folder (Subfolders)",
        storage: "Storage:",
        backupRestore: "Backup & Restore…",
        today: "Today",
        yesterday: "Yesterday",
        prev7Days: "Previous 7 Days",
        older: "Older",
        noteSingular: "note",
        notesPlural: "notes",
        noAdditionalText: "No additional text",
        notesLabel: "Notes",
        macAppOption: "Native macOS App (GitHub)",
        // Shared Folders UX Vocabulary (§3 — ZERO Space/Alan/Bereich, ZERO Git jargon, ZERO token outside accessTokenLabel)
        share: "Share",
        shareEllipsis: "Share…",
        shareFolder: "Share Folder…",
        sharedSection: "Shared",
        sharedFolder: "Shared folder",
        newFolder: "New Project",
        newSharedFolder: "New Shared Project…",
        openInvite: "Open Invite Link…",
        shareDialogTitle: 'Share "{folder}"',
        addPeople: "Add people (GitHub username or e-mail)",
        peopleWithAccess: "People with access",
        owner: "Owner",
        canEdit: "Can edit",
        invited: "Invited",
        generalAccess: "General access",
        onlyInvited: "Only people added",
        anyoneWithLink: "Anyone with the link can view",
        anyoneHint: "Signed-in visitors can suggest changes",
        copyLink: "Copy link",
        done: "Done",
        linkCopied: "Link copied",
        shareVia: "Share via…",
        requestAccess: "Request access",
        addToMyNotes: "Add to my notes",
        joinFolder: "Join folder",
        open: "Open",
        editing: "Editing",
        suggesting: "Suggesting",
        viewing: "Viewing",
        suggestions: "Suggestions",
        review: "Review",
        reviewSuggestions: "Review Suggestions",
        accept: "Accept",
        reject: "Reject",
        sendSuggestion: "Send suggestion",
        versionHistory: "Version History",
        restoreVersion: "Restore this version",
        saved: "Saved",
        synced: "Synced",
        syncing: "Syncing…",
        offline: "Offline — saved on this device",
        needsAttention: "Check needed",
        lastEdited: "Last edited by {name} · {time}",
        changedSince: "{n} notes changed since your last visit",
        showChanges: "Show changes",
        bothKept: "{name} edited this at the same time. Both versions were kept.",
        keepMine: "Keep mine",
        keepTheirs: "Keep {name}'s",
        keepTheirsSimple: "Keep theirs",
        keepBoth: "Keep both",
        conflictCopyTitle: "{title} ({name}'s copy, {date})",
        leaveFolder: "Leave Folder…",
        stopSharing: "Stop Sharing…",
        useWithAI: "Use with AI",
        copyForAI: "Copy content",
        promptTemplates: "Ready-made prompts",
        pasteAIAnswer: "Paste AI answer as new note",
        copyFolderPath: "Copy path",
        sendCopy: "Send a Copy",
        markdownFile: "Markdown file",
        pdfFile: "PDF",
        suggestionFileNoAccount: "Suggestion file for someone without an account",
        continueGitHub: "Continue with GitHub",
        noAccount: "No GitHub account? Create one free (1 min)",
        whyGitHub: "Why GitHub?",
        whyGitHubBody: "Your shared notes are stored free and private in your own GitHub account. ClarityPad has no servers and never sees your notes.",
        codeCopied: "Code copied — paste it on the GitHub page",
        waitingGitHub: "Waiting for GitHub…",
        signedInAs: "Signed in as @{handle}",
        otherSignIn: "Other sign-in options",
        // Supporting UI strings (clean vocabulary)
        searchAllNotes: "Search All Notes",
        gettingStartedGuide: "Getting started with shared folders",
        rename: "Rename",
        renameOnThisDevice: "Rename on this device",
        deleteFolder: "Delete Folder",
        delete: "Delete",
        moveUp: "Move Up",
        moveDown: "Move Down",
        moveToFolder: "Move to…",
        syncNow: "Sync Now",
        githubAccount: "GitHub Account",
        signInGithubTitle: "Sign in to share and edit together",
        publicFoldersOnlyOption: "Public folders only",
        copyCode: "Copy code",
        copyAgain: "Copy again",
        openBrowser: "Open browser",
        openGithubPageAgain: "Open GitHub page again",
        getNewCode: "Get a new code",
        codeExpiredError: "The code expired.",
        signInDeniedError: "Sign-in was cancelled on GitHub.",
        cancel: "Cancel",
        back: "Back",
        guidedStep1Title: "Open GitHub",
        guidedStep1Desc: "Opens a pre-filled page in your GitHub account.",
        guidedStep2Desc: "Scroll down, press Generate, and copy the code that starts with ghp_",
        guidedStep3Desc: "Paste the code here and press Sign in",
        guidedCodePlaceholder: "ghp_…",
        accessTokenLabel: "Personal access token",
        notSignedIn: "Not signed in",
        signIn: "Sign in",
        signOut: "Sign out",
        revokeAccess: "Manage on GitHub",
        close: "Close",
        refresh: "Reload",
        folderNameLabel: "Folder name",
        visibilityLabel: "General access",
        visibilityPrivate: "Only people added",
        visibilityPublic: "Anyone with the link can view",
        privateExplain: "Only people you add can open and edit this shared folder.",
        publicExplain: "Anyone with the link can read this shared folder; signed-in visitors can suggest changes.",
        publicCopyrightWarning: "Anyone can read this. Don't publish exams or workbooks you aren't allowed to share.",
        firstShareHistoryWarning: "Deleted notes stay in the version history and in copies others already synced. Don't put personal or sensitive data here.",
        privateInviteNotice: "Everyone you add can edit. To let people only read, choose \"Anyone with the link can view\".",
        publicRoleNotice: "Anyone with the link can read this folder without an account, and signed-in visitors can suggest changes.",
        tabLink: "Link",
        inviteLinkLabel: "Invite link",
        copyNoteLink: "Copy link to this note",
        openInMacApp: "Open in Mac app",
        inviteBtn: "Invite",
        removeBtn: "Remove access",
        cancelInviteBtn: "Cancel invitation",
        pendingLabel: "Invited",
        inviteLimitError: "You've invited many people today. GitHub allows 50 a day — try again tomorrow, or share the link and let people request access.",
        openInvitePrompt: "Paste an invite link or owner/name",
        askOwnerPrivate: "You need access to this shared folder. Ask the owner to add",
        signInToCheckPrivate: "This shared folder is private. Sign in with GitHub to open or accept an invitation.",
        twoVersionsCompare: "Two versions — compare",
        compareVersions: "Compare",
        theirVersionLabel: "Shared version",
        myVersionLabel: "My version",
        contributorChangeBar: "Your changes will be sent as a suggestion.",
        exportSuggestionFile: "Suggestion file for someone without an account",
        readerLocalOnlyHint: "Saved locally only — keep in your own folder or send a suggestion file.",
        saveAsOwnNote: "Save as own note",
        reviewSuggestion: "Review suggestion",
        suggestionOutOfDate: "This suggestion is out of date.",
        acceptSeparateNote: "Accept as a separate note",
        noSuggestionsYet: "No open suggestions right now.",
        downloadOneMd: "Download as one .md",
        copyAiLargeWarning: "This may be too long for some AI apps. Consider selecting fewer notes for best results.",
        pasteAiPrompt: "Paste Markdown answer from your AI",
        createNoteBtn: "Create note",
        linkLocalFolder: "Link to a folder on this computer…",
        externalChangesTitle: "External changes",
        reviewAndSend: "Review & send",
        // UX-3 keys (EN)
        youLabel: "you",
        moreOptions: "More options",
        openOnGithub: "Open on GitHub",
        makePublic: "Make public",
        noBtn: "No",
        isThisUser: "Is this @{handle}?",
        userNotFound: "No GitHub user called \"{x}\". Check the spelling or invite by e-mail.",
        sendLinkByEmail: "Send e-mail",
        emailInviteFallback: "We'll send {email} a link. When they open it, they can request access.",
        asksForAccess: "@{handle} asks for access",
        addPerson: "Add",
        ignorePerson: "Ignore",
        invitationRowText: "Invitation: {folder} from @{owner}",
        joinBtnShort: "Join",
        decline: "Decline",
        needAccessTitle: "You need access to \"{folder}\"",
        accessRequestedWaiting: "Waiting for {owner} to approve access… We'll open it automatically as soon as they add you.",
        youreInToast: "You're in! Opened \"{folder}\".",
        signInAnotherAccount: "Sign in with another account",
        linkCopiedWhatsAppToast: "Link copied — send it on WhatsApp or e-mail",
        shareViaMessage: "📚 Join my \"{folder}\" notes in ClarityPad: {link}\nReading needs no account. To edit, sign in with a free GitHub account.",
        requestAccessMessage: "Hi {owner}, please let me into \"{folder}\" on ClarityPad: {link}",
        pasteLink: "Paste link",
        openClipboardInvitePrompt: "Open invite link for '{folder}'?",
        // UX-4 keys (EN)
        sharedWithOne: "Only you",
        sharedWithN: "Shared with {n} people",
        sharedByMeta: "Shared by @{owner} · {n} {notes} · updated {time}",
        noClarityPadConfigHint: "This folder wasn't created with ClarityPad — you can still read it.",
        signInToSuggestLink: "Sign in to suggest changes",
        suggestingBadgeNote: "Your edits will be sent as suggestions.",
        suggestedWaiting: "Suggested · waiting",
        suggestionWaitingBanner: "1 suggestion waiting",
        suggestionsWaitingBanner: "{n} suggestions waiting",
        suggestionSentToOwner: "Suggestion sent to {owner}",
        restoredKeepHistory: "Restored. The previous version is still in history.",
        historyToday: "Today",
        historyYesterday: "Yesterday",
        historyActionEdited: "Edited",
        historyActionRestored: "Restored version",
        historyActionAcceptedSug: "Suggestion from @{user} accepted",
        closeBtn: "Close",
        keepMyChanges: "Keep my changes",
        keepNamedVersion: "Keep {name}'s version",
        theirNamedVersionLabel: "{name}'s version",
        leaveFolderConfirmTitle: "Leave \"{folder}\"?",
        leaveFolderConfirmBody: "Remove \"{folder}\" from this device? Others keep everything. You can rejoin with the link.",
        leaveBtn: "Leave",
        stopSharingConfirmTitle: "Stop sharing \"{folder}\"?",
        stopSharingConfirmBody: "Make private and remove everyone. Your notes stay in your GitHub account and on this device.",
        makePrivateRemoveBtn: "Make private and remove everyone",
        deleteOnGithubHint: "To delete it completely, use GitHub",
        copyPromptBtn: "Copy prompt",
        promptPasteHint: "Then paste it into your AI app together with your files.",
        approxWordsContext: "≈ {words} words of context",
        hideChanges: "Hide changes",
        editingModeHint: "Your edits save and sync to everyone.",
        suggestingModeHint: "Your edits are sent as suggestions for review.",
        noteType_lecture_notes: "Lecture notes",
        noteType_exam_analysis: "Exam analysis",
        noteType_solved_problems: "Solved problems",
        noteType_question_bank: "Question bank",
        noteType_summary: "Summary",
        noteType_flashcards: "Flashcards",
        noteType_source_transcript: "Source transcript",
        noteType_open_questions: "Open questions",
        noteType_other: "Other",
        noteStatus_draft: "Draft",
        noteStatus_needs_review: "Needs review",
        noteStatus_reviewed: "Reviewed",
        backBtn: "Back",
        editBtn: "Edit",
        doneBtn: "Done",
        findMenuLabel: "Find",
        contentsMenuLabel: "Contents",
        noteActionsLabel: "Note actions",
        pwaInstallTitle: "Add ClarityPad to your Home Screen",
        pwaInstallIosHint: "Tap Share ↗ then \"Add to Home Screen\".",
        installBtn: "Install",
        coachMarkShareButton: "New: share a folder with friends. They can read without an account.",
        coachMarkSharedFolderStatus: "Changes sync automatically. You'll see who edited what.",
        gotItBtn: "Got it",
        emptySharedFolderTitle: "This shared folder has no notes yet",
        writeANoteBtn: "Write a note",
        importFilesBtn: "Import files",
        pasteAiAnswerBtn: "Paste AI answer",
        invitePeopleLink: "Invite people",
        turnOldExamLink: "Turn an old exam into notes →",
        offlineActionError: "You're offline. Your changes are saved on this device and will sync later.",
        rateLimitedError: "GitHub is busy. Sign in to load faster, or try again in a few minutes.",
        errorLostAccess: "You no longer have access to \"{folder}\". Your copy stays on this device as a normal folder.",
        errorFolderDeletedRemotely: "\"{folder}\" was removed by its owner. Your copy stays on this device as a normal folder.",
        errorPushFailed3x: "Couldn't sync \"{note}\". Your text is safe on this device.",
        keepAsMyFolderBtn: "Keep as my folder",
        tryAgainBtn: "Try again",
        showDetailsBtn: "Show details",
        hideDetailsBtn: "Hide details",
        filterAll: "All",
        filterUnread: "Unread",
        filterConflicts: "Conflicts",
        openInClarityPadMacApp: "Open in ClarityPad Mac app",
        imageTooLarge5Mb: "Image is too large (max 5 MB).",
        updatedByAuthor: "Updated by @{login}",
        sortBy: "Sort by",
        sortDateModified: "Date modified",
        sortName: "Name",
        createPdf: "Create PDF"
      },
      tr: {
        allNotes: "Tüm Notlar",
        folders: "Projeler",
        newNote: "Yeni Not",
        importMd: ".md İçe Aktar",
        addContent: "Not oluştur",
        searchNotes: "Notlarda ara…",
        findInNote: "Notta bul…",
        readerOnly: "Yalnızca Okuyucu",
        splitView: "Bölünmüş Görünüm",
        contents: "İçindekiler",
        noNoteSelected: "Seçili not yok",
        emptyNote: "Boş not",
        settingsTitle: "Ayarlar",
        appearanceTypography: "Görünüm ve Tipografi",
        theme: "Tema",
        themeDesc: "Sistem görünümünü takip et veya Açık / Koyu seç.",
        auto: "Otomatik",
        light: "Açık",
        dark: "Koyu",
        zoom: "Metin Yakınlaştırma",
        zoomDesc: "Okuyucu ve düzenleyici metnini akıcı şekilde ölçekle (Cmd+= / Cmd+- / Cmd+0).",
        reset: "Sıfırla",
        readerFont: "Okuyucu Yazı Tipi",
        system: "Sistem",
        serif: "Serif",
        mono: "Mono",
        language: "Dil",
        readerMath: "Okuyucu ve Matematik",
        syncScroll: "Eşzamanlı Kaydırma",
        syncScrollDesc: "Markdown düzenleyici ve önizleme kaydırmasını senkronize et.",
        on: "Açık",
        off: "Kapalı",
        mathAlign: "Blok Denklem Hizalama",
        mathAlignDesc: "Blok denklemler için Sol veya Ortalı hizalama seç.",
        left: "Sol",
        centered: "Ortalı",
        exportActions: "Dışa Aktarma ve Not İşlemleri",
        clearNote: "Notu Temizle",
        libraryBackup: "Arşiv ve Yedekleme",
        importFolder: "Klasör İçe Aktar (Alt Klasörler)",
        storage: "Depolama:",
        backupRestore: "Yedekle ve Geri Yükle…",
        today: "Bugün",
        yesterday: "Dün",
        prev7Days: "Son 7 Gün",
        older: "Daha Eski",
        noteSingular: "not",
        notesPlural: "not",
        noAdditionalText: "Ek metin yok",
        notesLabel: "Notlar",
        macAppOption: "Yerel macOS Uygulaması (GitHub)",
        // Shared Folders UX Vocabulary (TR — §3)
        share: "Paylaş",
        shareEllipsis: "Paylaş…",
        shareFolder: "Klasörü Paylaş…",
        sharedSection: "Paylaşılanlar",
        sharedFolder: "Paylaşılan klasör",
        newFolder: "Yeni Proje",
        newSharedFolder: "Yeni Paylaşılan Proje…",
        openInvite: "Davet Bağlantısını Aç…",
        shareDialogTitle: '"{folder}" klasörünü paylaş',
        addPeople: "Kişi ekle (GitHub kullanıcı adı veya e-posta)",
        peopleWithAccess: "Erişimi olan kişiler",
        owner: "Sahibi",
        canEdit: "Düzenleyebilir",
        invited: "Davet edildi",
        generalAccess: "Genel erişim",
        onlyInvited: "Yalnızca eklenen kişiler",
        anyoneWithLink: "Bağlantıya sahip herkes görüntüleyebilir",
        anyoneHint: "Giriş yapanlar değişiklik önerebilir",
        copyLink: "Bağlantıyı kopyala",
        done: "Bitti",
        linkCopied: "Bağlantı kopyalandı",
        shareVia: "Şununla paylaş…",
        requestAccess: "Erişim iste",
        addToMyNotes: "Notlarıma ekle",
        joinFolder: "Klasöre katıl",
        open: "Aç",
        editing: "Düzenleme",
        suggesting: "Öneride bulunma",
        viewing: "Görüntüleme",
        suggestions: "Öneriler",
        review: "İncele",
        reviewSuggestions: "Önerileri İncele",
        accept: "Kabul et",
        reject: "Reddet",
        sendSuggestion: "Öneriyi gönder",
        versionHistory: "Sürüm Geçmişi",
        restoreVersion: "Bu sürümü geri yükle",
        saved: "Kaydedildi",
        synced: "Eşitlendi",
        syncing: "Eşitleniyor…",
        offline: "Çevrimdışı — bu cihaza kaydedildi",
        needsAttention: "Kontrol gerekiyor",
        lastEdited: "Son düzenleyen: {name} · {time}",
        changedSince: "Son ziyaretinden beri {n} not değişti",
        showChanges: "Değişiklikleri göster",
        bothKept: "{name} bu notu aynı anda düzenledi. İki sürüm de saklandı.",
        keepMine: "Benimkini tut",
        keepTheirs: "{name} sürümünü tut",
        keepTheirsSimple: "Diğerini tut",
        keepBoth: "İkisini de tut",
        conflictCopyTitle: "{title} ({name} kopyası, {date})",
        leaveFolder: "Klasörden Ayrıl…",
        stopSharing: "Paylaşımı Durdur…",
        useWithAI: "Yapay zekâ ile kullan",
        copyForAI: "İçeriği kopyala",
        promptTemplates: "Hazır komutlar",
        pasteAIAnswer: "Yapay zekâ cevabını yeni not olarak yapıştır",
        copyFolderPath: "Yolu kopyala",
        sendCopy: "Kopya Gönder",
        markdownFile: "Markdown dosyası",
        pdfFile: "PDF",
        suggestionFileNoAccount: "Hesabı olmayanlar için öneri dosyası",
        continueGitHub: "GitHub ile devam et",
        noAccount: "GitHub hesabın yok mu? Ücretsiz oluştur (1 dk)",
        whyGitHub: "Neden GitHub?",
        whyGitHubBody: "Paylaşılan notların kendi GitHub hesabında ücretsiz ve gizli saklanır. ClarityPad'in sunucusu yoktur, notlarını görmez.",
        codeCopied: "Kod kopyalandı — GitHub sayfasına yapıştır",
        waitingGitHub: "GitHub bekleniyor…",
        signedInAs: "@{handle} olarak giriş yapıldı",
        otherSignIn: "Diğer giriş seçenekleri",
        // Supporting UI strings (TR)
        searchAllNotes: "Tüm Notlarda Ara",
        gettingStartedGuide: "Paylaşılan klasörlere başlarken",
        rename: "Yeniden Adlandır",
        renameOnThisDevice: "Bu cihazda yeniden adlandır",
        deleteFolder: "Klasörü Sil",
        delete: "Sil",
        moveUp: "Yukarı Taşı",
        moveDown: "Aşağı Taşı",
        moveToFolder: "Şuraya taşı…",
        syncNow: "Şimdi Eşitle",
        githubAccount: "GitHub Hesabı",
        signInGithubTitle: "Birlikte paylaşmak ve düzenlemek için giriş yap",
        publicFoldersOnlyOption: "Yalnızca herkese açık klasörler",
        copyCode: "Kodu kopyala",
        copyAgain: "Tekrar kopyala",
        openBrowser: "Tarayıcıda aç",
        openGithubPageAgain: "GitHub sayfasını tekrar aç",
        getNewCode: "Yeni kod al",
        codeExpiredError: "Kodun süresi doldu.",
        signInDeniedError: "Giriş GitHub üzerinde iptal edildi.",
        cancel: "İptal",
        back: "Geri",
        guidedStep1Title: "GitHub'ı aç",
        guidedStep1Desc: "GitHub hesabında önceden doldurulmuş bir sayfa açar.",
        guidedStep2Desc: "Aşağı kaydır, Generate düğmesine bas ve ghp_ ile başlayan kodu kopyala",
        guidedStep3Desc: "Kodu buraya yapıştır ve Giriş yap düğmesine bas",
        guidedCodePlaceholder: "ghp_…",
        accessTokenLabel: "Kişisel erişim anahtarı",
        notSignedIn: "Giriş yapılmadı",
        signIn: "Giriş yap",
        signOut: "Çıkış yap",
        revokeAccess: "GitHub'da yönet",
        close: "Kapat",
        refresh: "Yenile",
        folderNameLabel: "Klasör adı",
        visibilityLabel: "Genel erişim",
        visibilityPrivate: "Yalnızca eklenen kişiler",
        visibilityPublic: "Bağlantıya sahip herkes görüntüleyebilir",
        privateExplain: "Yalnızca eklediğin kişiler bu paylaşılan klasörü açabilir ve düzenleyebilir.",
        publicExplain: "Bağlantıya sahip herkes okuyabilir; giriş yapanlar değişiklik önerebilir.",
        publicCopyrightWarning: "Herkes bunu okuyabilir. Paylaşma iznin olmayan sınavları veya kitapları yayımlama.",
        firstShareHistoryWarning: "Silinen notlar sürüm geçmişinde ve başkalarının eşitlediği kopyalarda kalır. Kişisel veya hassas veri ekleme.",
        privateInviteNotice: "Eklediğin herkes düzenleyebilir. Kişilerin yalnızca okumasını istersen \"Bağlantıya sahip herkes görüntüleyebilir\" seçeneğini seç.",
        publicRoleNotice: "Bağlantıya sahip herkes hesap açmadan okuyabilir; giriş yapanlar değişiklik önerebilir.",
        tabLink: "Bağlantı",
        inviteLinkLabel: "Davet bağlantısı",
        copyNoteLink: "Bu notun bağlantısını kopyala",
        openInMacApp: "Mac uygulamasında aç",
        inviteBtn: "Davet et",
        removeBtn: "Erişimi kaldır",
        cancelInviteBtn: "Daveti iptal et",
        pendingLabel: "Davet edildi",
        inviteLimitError: "Bugün çok sayıda kişi davet ettin. GitHub günde 50 davete izin verir — yarın tekrar dene veya bağlantıyı paylaşıp kişilerin erişim istemesini sağla.",
        openInvitePrompt: "Davet bağlantısını veya sahip/ad yapıştır",
        askOwnerPrivate: "Bu paylaşılan klasöre erişimin yok. Sahibinden şu hesabı eklemesini iste:",
        signInToCheckPrivate: "Bu paylaşılan klasör özel. Açmak veya daveti kabul etmek için GitHub ile giriş yap.",
        twoVersionsCompare: "İki sürüm var — karşılaştır",
        compareVersions: "Karşılaştır",
        theirVersionLabel: "Paylaşılan sürüm",
        myVersionLabel: "Benim sürümüm",
        contributorChangeBar: "Değişikliklerin öneri olarak gönderilecek.",
        exportSuggestionFile: "Hesabı olmayanlar için öneri dosyası",
        readerLocalOnlyHint: "Yalnızca yerel kaydedildi — kendi klasörüne kaydet veya öneri dosyası gönder.",
        saveAsOwnNote: "Kendi notum olarak kaydet",
        reviewSuggestion: "Öneriyi incele",
        suggestionOutOfDate: "Bu öneri güncel değil.",
        acceptSeparateNote: "Ayrı not olarak kabul et",
        noSuggestionsYet: "Şu anda açık öneri yok.",
        downloadOneMd: "Tek .md olarak indir",
        copyAiLargeWarning: "Bu paket bazı yapay zekâ uygulamaları için çok uzun olabilir. Daha iyi sonuç için daha az not seç.",
        pasteAiPrompt: "Yapay zekâdan gelen Markdown cevabını yapıştır",
        createNoteBtn: "Not oluştur",
        linkLocalFolder: "Bu bilgisayardaki bir klasöre bağla…",
        externalChangesTitle: "Harici değişiklikler",
        reviewAndSend: "İncele ve gönder",
        // UX-3 keys (TR)
        youLabel: "sen",
        moreOptions: "Diğer seçenekler",
        openOnGithub: "GitHub'da aç",
        makePublic: "Herkese açık yap",
        noBtn: "Hayır",
        isThisUser: "Bu @{handle} mi?",
        userNotFound: "\"{x}\" adlı GitHub kullanıcısı bulunamadı. Yazımı kontrol et veya e-posta ile davet et.",
        sendLinkByEmail: "E-posta gönder",
        emailInviteFallback: "{email} adresine bağlantı göndereceğiz. Açtıklarında erişim isteyebilirler.",
        asksForAccess: "@{handle} erişim istiyor",
        addPerson: "Ekle",
        ignorePerson: "Yoksay",
        invitationRowText: "Davet: {folder} (@{owner})",
        joinBtnShort: "Katıl",
        decline: "Reddet",
        needAccessTitle: "\"{folder}\" klasörü için erişim gerekiyor",
        accessRequestedWaiting: "{owner} erişimi onaylayana kadar bekleniyor… Eklediğinde otomatik açılacak.",
        youreInToast: "Katıldın! \"{folder}\" açıldı.",
        signInAnotherAccount: "Başka bir hesapla giriş yap",
        linkCopiedWhatsAppToast: "Bağlantı kopyalandı — WhatsApp veya e-posta ile gönderebilirsin",
        shareViaMessage: "📚 ClarityPad'deki \"{folder}\" notlarıma katıl: {link}\nOkumak için hesap gerekmez. Düzenlemek için ücretsiz bir GitHub hesabıyla giriş yap.",
        requestAccessMessage: "Merhaba {owner}, lütfen beni ClarityPad'deki \"{folder}\" klasörüne ekle: {link}",
        pasteLink: "Bağlantıyı yapıştır",
        openClipboardInvitePrompt: "'{folder}' için davet bağlantısı açılsın mı?",
        // UX-4 keys (TR)
        sharedWithOne: "Yalnızca siz",
        sharedWithN: "{n} kişiyle paylaşılıyor",
        sharedByMeta: "@{owner} paylaştı · {n} {notes} · {time} güncellendi",
        noClarityPadConfigHint: "Bu klasör ClarityPad ile oluşturulmadı — yine de okuyabilirsin.",
        signInToSuggestLink: "Değişiklik önermek için giriş yap",
        suggestingBadgeNote: "Düzenlemelerin öneri olarak gönderilecek.",
        suggestedWaiting: "Önerildi · bekleniyor",
        suggestionWaitingBanner: "1 öneri bekliyor",
        suggestionsWaitingBanner: "{n} öneri bekliyor",
        suggestionSentToOwner: "Öneri {owner} kişisine gönderildi",
        restoredKeepHistory: "Geri yüklendi. Önceki sürüm geçmişte duruyor.",
        historyToday: "Bugün",
        historyYesterday: "Dün",
        historyActionEdited: "Düzenlendi",
        historyActionRestored: "Sürüm geri yüklendi",
        historyActionAcceptedSug: "@{user} önerisi kabul edildi",
        closeBtn: "Kapat",
        keepMyChanges: "Benim değişikliklerimi tut",
        keepNamedVersion: "{name} sürümünü tut",
        theirNamedVersionLabel: "{name} sürümü",
        leaveFolderConfirmTitle: "\"{folder}\" klasöründen ayrıl?",
        leaveFolderConfirmBody: "\"{folder}\" bu cihazdan kaldırılsın mı? Diğer kişilerdeki kopyalar korunur. Bağlantıyla tekrar katılabilirsin.",
        leaveBtn: "Ayrıl",
        stopSharingConfirmTitle: "\"{folder}\" paylaşımı durdurulsun mu?",
        stopSharingConfirmBody: "Klasör gizli yapılır ve diğer herkes çıkarılır. Notların GitHub hesabında ve bu cihazda kalır.",
        makePrivateRemoveBtn: "Gizli yap ve herkesi çıkar",
        deleteOnGithubHint: "Tamamen silmek için GitHub'ı kullan",
        copyPromptBtn: "Komutu kopyala",
        promptPasteHint: "Ardından dosyalarınla birlikte yapay zekâ uygulamana yapıştır.",
        approxWordsContext: "≈ {words} kelime bağlam",
        hideChanges: "Değişiklikleri gizle",
        editingModeHint: "Düzenlemelerin kaydedilir ve herkese eşitlenir.",
        suggestingModeHint: "Düzenlemelerin inceleme için öneri olarak gönderilir.",
        noteType_lecture_notes: "Ders notları",
        noteType_exam_analysis: "Sınav analizi",
        noteType_solved_problems: "Çözümlü sorular",
        noteType_question_bank: "Soru bankası",
        noteType_summary: "Özet",
        noteType_flashcards: "Bilgi kartları",
        noteType_source_transcript: "Kaynak dökümü",
        noteType_open_questions: "Açık sorular",
        noteType_other: "Diğer",
        noteStatus_draft: "Taslak",
        noteStatus_needs_review: "İnceleme bekliyor",
        noteStatus_reviewed: "İncelendi",
        backBtn: "Geri",
        editBtn: "Düzenle",
        doneBtn: "Bitti",
        findMenuLabel: "Bul",
        contentsMenuLabel: "İçindekiler",
        noteActionsLabel: "Not işlemleri",
        pwaInstallTitle: "ClarityPad’i Ana Ekrana ekle",
        pwaInstallIosHint: "Paylaş ↗ düğmesine basıp \"Ana Ekrana Ekle\"yi seç.",
        installBtn: "Yükle",
        coachMarkShareButton: "Yeni: bir klasörü arkadaşlarınla paylaş. Hesap açmadan okuyabilirler.",
        coachMarkSharedFolderStatus: "Değişiklikler otomatik eşitlenir. Kimin neyi düzenlediğini görürsün.",
        gotItBtn: "Anladım",
        emptySharedFolderTitle: "Bu paylaşılan klasörde henüz not yok",
        writeANoteBtn: "Not yaz",
        importFilesBtn: "Dosya içe aktar",
        pasteAiAnswerBtn: "Yapay zekâ cevabını yapıştır",
        invitePeopleLink: "Kişi davet et",
        turnOldExamLink: "Eski bir sınavı notlara dönüştür →",
        offlineActionError: "Çevrimdışısın. Değişikliklerin bu cihazda kaydedildi, daha sonra eşitlenecek.",
        rateLimitedError: "GitHub şu an yoğun. Daha hızlı yüklemek için giriş yap veya birkaç dakika sonra tekrar dene.",
        errorLostAccess: "\"{folder}\" klasörüne artık erişimin yok. Kopyan bu cihazda normal bir klasör olarak kalır.",
        errorFolderDeletedRemotely: "\"{folder}\" sahibi tarafından kaldırıldı. Kopyan bu cihazda normal bir klasör olarak kalır.",
        errorPushFailed3x: "\"{note}\" eşitlenemedi. Metnin bu cihazda güvende.",
        keepAsMyFolderBtn: "Benim klasörüm olarak tut",
        tryAgainBtn: "Tekrar dene",
        showDetailsBtn: "Ayrıntıları göster",
        hideDetailsBtn: "Ayrıntıları gizle",
        filterAll: "Tümü",
        filterUnread: "Okunmamış",
        filterConflicts: "Çakışmalar",
        openInClarityPadMacApp: "ClarityPad Mac uygulamasında aç",
        imageTooLarge5Mb: "Görsel çok büyük (en fazla 5 MB).",
        updatedByAuthor: "@{login} tarafından güncellendi",
        sortBy: "Sırala",
        sortDateModified: "Değiştirme tarihi",
        sortName: "Ad",
        createPdf: "PDF Oluştur"
      },
      de: {
        allNotes: "Alle Notizen",
        folders: "Projekte",
        newNote: "Neue Notiz",
        importMd: ".md importieren",
        addContent: "Notiz erstellen",
        searchNotes: "Notizen durchsuchen…",
        findInNote: "In Notiz suchen…",
        readerOnly: "Nur Lesemodus",
        splitView: "Geteilte Ansicht",
        contents: "Inhalt",
        noNoteSelected: "Keine Notiz ausgewählt",
        emptyNote: "Leere Notiz",
        settingsTitle: "Einstellungen",
        appearanceTypography: "Darstellung & Typografie",
        theme: "Erscheinungsbild",
        themeDesc: "Systemdarstellung folgen oder Hell / Dunkel wählen.",
        auto: "Automatisch",
        light: "Hell",
        dark: "Dunkel",
        zoom: "Textgröße",
        zoomDesc: "Lese- und Editortext stufenlos skalieren (Cmd+= / Cmd+- / Cmd+0).",
        reset: "Zurücksetzen",
        readerFont: "Leseschriftart",
        system: "System",
        serif: "Serif",
        mono: "Mono",
        language: "Sprache",
        readerMath: "Reader & Mathematik",
        syncScroll: "Scroll-Synchronisation",
        syncScrollDesc: "Scrollen zwischen Markdown-Editor und Vorschau synchronisieren.",
        on: "Ein",
        off: "Aus",
        mathAlign: "Formel-Ausrichtung",
        mathAlignDesc: "Linksbündige oder zentrierte Ausrichtung für Blockformeln.",
        left: "Links",
        centered: "Zentriert",
        exportActions: "Export & Notiz-Aktionen",
        clearNote: "Notiz leeren",
        libraryBackup: "Bibliothek & Backup",
        importFolder: "Ordner importieren (Unterordner)",
        storage: "Speicher:",
        backupRestore: "Backup & Wiederherstellung…",
        today: "Heute",
        yesterday: "Gestern",
        prev7Days: "Letzte 7 Tage",
        older: "Älter",
        noteSingular: "Notiz",
        notesPlural: "Notizen",
        noAdditionalText: "Kein weiterer Text",
        notesLabel: "Notizen",
        macAppOption: "Native macOS-App (GitHub)",
        // Shared Folders UX Vocabulary (DE — §3)
        share: "Teilen",
        shareEllipsis: "Teilen…",
        shareFolder: "Ordner teilen…",
        sharedSection: "Geteilt",
        sharedFolder: "Geteilter Ordner",
        newFolder: "Neues Projekt",
        newSharedFolder: "Neues geteiltes Projekt…",
        openInvite: "Einladungslink öffnen…",
        shareDialogTitle: '„{folder}“ teilen',
        addPeople: "Personen hinzufügen (GitHub-Name oder E-Mail)",
        peopleWithAccess: "Personen mit Zugriff",
        owner: "Eigentümer",
        canEdit: "Kann bearbeiten",
        invited: "Eingeladen",
        generalAccess: "Allgemeiner Zugriff",
        onlyInvited: "Nur hinzugefügte Personen",
        anyoneWithLink: "Jeder mit dem Link kann ansehen",
        anyoneHint: "Angemeldete können Änderungen vorschlagen",
        copyLink: "Link kopieren",
        done: "Fertig",
        linkCopied: "Link kopiert",
        shareVia: "Teilen über…",
        requestAccess: "Zugriff anfordern",
        addToMyNotes: "Zu meinen Notizen",
        joinFolder: "Ordner beitreten",
        open: "Öffnen",
        editing: "Bearbeiten",
        suggesting: "Vorschlagen",
        viewing: "Ansehen",
        suggestions: "Vorschläge",
        review: "Prüfen",
        reviewSuggestions: "Vorschläge prüfen",
        accept: "Annehmen",
        reject: "Ablehnen",
        sendSuggestion: "Vorschlag senden",
        versionHistory: "Versionsverlauf",
        restoreVersion: "Diese Version wiederherstellen",
        saved: "Gespeichert",
        synced: "Synchronisiert",
        syncing: "Wird synchronisiert…",
        offline: "Offline — auf diesem Gerät gespeichert",
        needsAttention: "Bitte prüfen",
        lastEdited: "Zuletzt bearbeitet von {name} · {time}",
        changedSince: "{n} Notizen seit deinem letzten Besuch geändert",
        showChanges: "Änderungen anzeigen",
        bothKept: "{name} hat gleichzeitig bearbeitet. Beide Versionen wurden behalten.",
        keepMine: "Meine behalten",
        keepTheirs: "Version von {name} behalten",
        keepTheirsSimple: "Andere behalten",
        keepBoth: "Beide behalten",
        conflictCopyTitle: "{title} (Kopie von {name}, {date})",
        leaveFolder: "Ordner verlassen…",
        stopSharing: "Freigabe beenden…",
        useWithAI: "Mit KI verwenden",
        copyForAI: "Inhalt kopieren",
        promptTemplates: "Fertige Prompts",
        pasteAIAnswer: "KI-Antwort als neue Notiz einfügen",
        copyFolderPath: "Pfad kopieren",
        sendCopy: "Kopie senden",
        markdownFile: "Markdown-Datei",
        pdfFile: "PDF",
        suggestionFileNoAccount: "Vorschlagsdatei für Personen ohne Konto",
        continueGitHub: "Mit GitHub fortfahren",
        noAccount: "Kein GitHub-Konto? Kostenlos erstellen (1 Min.)",
        whyGitHub: "Warum GitHub?",
        whyGitHubBody: "Deine geteilten Notizen liegen kostenlos und privat in deinem eigenen GitHub-Konto. ClarityPad hat keine Server und sieht deine Notizen nie.",
        codeCopied: "Code kopiert — auf der GitHub-Seite einfügen",
        waitingGitHub: "Warte auf GitHub…",
        signedInAs: "Angemeldet als @{handle}",
        otherSignIn: "Weitere Anmeldeoptionen",
        // Supporting UI strings (DE)
        searchAllNotes: "Alle Notizen durchsuchen",
        gettingStartedGuide: "Erste Schritte mit geteilten Ordnern",
        rename: "Umbenennen",
        renameOnThisDevice: "Auf diesem Gerät umbenennen",
        deleteFolder: "Ordner löschen",
        delete: "Löschen",
        moveUp: "Nach oben",
        moveDown: "Nach unten",
        moveToFolder: "Verschieben nach…",
        syncNow: "Jetzt synchronisieren",
        githubAccount: "GitHub-Konto",
        signInGithubTitle: "Anmelden, um gemeinsam zu teilen und zu bearbeiten",
        publicFoldersOnlyOption: "Nur öffentliche Ordner",
        copyCode: "Code kopieren",
        copyAgain: "Erneut kopieren",
        openBrowser: "Im Browser öffnen",
        openGithubPageAgain: "GitHub-Seite erneut öffnen",
        getNewCode: "Neuen Code anfordern",
        codeExpiredError: "Der Code ist abgelaufen.",
        signInDeniedError: "Die Anmeldung wurde auf GitHub abgebrochen.",
        cancel: "Abbrechen",
        back: "Zurück",
        guidedStep1Title: "GitHub öffnen",
        guidedStep1Desc: "Öffnet eine vorausgefüllte Seite in deinem GitHub-Konto.",
        guidedStep2Desc: "Scrolle nach unten, klicke auf Generate und kopiere den Code, der mit ghp_ beginnt",
        guidedStep3Desc: "Code hier einfügen und auf Anmelden klicken",
        guidedCodePlaceholder: "ghp_…",
        accessTokenLabel: "Persönlicher Zugriffstoken",
        notSignedIn: "Nicht angemeldet",
        signIn: "Anmelden",
        signOut: "Abmelden",
        revokeAccess: "Auf GitHub verwalten",
        close: "Schließen",
        refresh: "Aktualisieren",
        folderNameLabel: "Ordnername",
        visibilityLabel: "Allgemeiner Zugriff",
        visibilityPrivate: "Nur hinzugefügte Personen",
        visibilityPublic: "Jeder mit dem Link kann ansehen",
        privateExplain: "Nur hinzugefügte Personen können diesen geteilten Ordner öffnen und bearbeiten.",
        publicExplain: "Jeder mit dem Link kann lesen; Angemeldete können Änderungen vorschlagen.",
        publicCopyrightWarning: "Jeder kann dies lesen. Veröffentliche keine Prüfungen oder Arbeitsbücher ohne Freigabe.",
        firstShareHistoryWarning: "Gelöschte Notizen bleiben im Versionsverlauf und in bereits synchronisierten Kopien anderer erhalten. Keine personenbezogenen oder sensiblen Daten teilen.",
        privateInviteNotice: "Alle hinzugefügten Personen können bearbeiten. Für reinen Lesezugriff wähle „Jeder mit dem Link kann ansehen“.",
        publicRoleNotice: "Jeder mit dem Link kann ohne Konto lesen; Angemeldete können Änderungen vorschlagen.",
        tabLink: "Link",
        inviteLinkLabel: "Einladungslink",
        copyNoteLink: "Link zu dieser Notiz kopieren",
        openInMacApp: "In Mac-App öffnen",
        inviteBtn: "Einladen",
        removeBtn: "Zugriff entfernen",
        cancelInviteBtn: "Einladung widerrufen",
        pendingLabel: "Eingeladen",
        inviteLimitError: "Du hast heute viele Personen eingeladen. GitHub erlaubt 50 pro Tag — versuche es morgen erneut oder teile den Link, damit Personen Zugriff anfordern können.",
        openInvitePrompt: "Einladungslink oder Eigentümer/Name einfügen",
        askOwnerPrivate: "Du benötigst Zugriff auf diesen geteilten Ordner. Bitte den Eigentümer, folgendes Konto hinzuzufügen:",
        signInToCheckPrivate: "Dieser geteilte Ordner ist privat. Melde dich mit GitHub an, um ihn zu öffnen oder eine Einladung anzunehmen.",
        twoVersionsCompare: "Zwei Versionen — vergleichen",
        compareVersions: "Vergleichen",
        theirVersionLabel: "Geteilte Version",
        myVersionLabel: "Meine Version",
        contributorChangeBar: "Deine Änderungen werden als Vorschlag gesendet.",
        exportSuggestionFile: "Vorschlagsdatei für Personen ohne Konto",
        readerLocalOnlyHint: "Nur lokal gespeichert — als eigene Notiz sichern oder Vorschlagsdatei senden.",
        saveAsOwnNote: "Als eigene Notiz sichern",
        reviewSuggestion: "Vorschlag prüfen",
        suggestionOutOfDate: "Dieser Vorschlag ist veraltet.",
        acceptSeparateNote: "Als eigene Notiz übernehmen",
        noSuggestionsYet: "Derzeit keine offenen Vorschläge.",
        downloadOneMd: "Als eine .md herunterladen",
        copyAiLargeWarning: "Das könnte für manche KI-Apps zu lang sein. Wähle für beste Ergebnisse ggf. weniger Notizen.",
        pasteAiPrompt: "Markdown-Antwort deiner KI einfügen",
        createNoteBtn: "Notiz erstellen",
        linkLocalFolder: "Mit einem Ordner auf diesem Computer verknüpfen…",
        externalChangesTitle: "Externe Änderungen",
        reviewAndSend: "Prüfen & senden",
        // UX-3 keys (DE)
        youLabel: "du",
        moreOptions: "Weitere Optionen",
        openOnGithub: "Auf GitHub öffnen",
        makePublic: "Öffentlich machen",
        noBtn: "Nein",
        isThisUser: "Ist das @{handle}?",
        userNotFound: "Kein GitHub-Konto namens „{x}“ gefunden. Prüfe die Schreibweise oder lade per E-Mail ein.",
        sendLinkByEmail: "E-Mail senden",
        emailInviteFallback: "Wir senden {email} einen Link. Beim Öffnen kann Zugriff angefordert werden.",
        asksForAccess: "@{handle} bittet um Zugriff",
        addPerson: "Hinzufügen",
        ignorePerson: "Ignorieren",
        invitationRowText: "Einladung: {folder} von @{owner}",
        joinBtnShort: "Beitreten",
        decline: "Ablehnen",
        needAccessTitle: "Du benötigst Zugriff auf „{folder}“",
        accessRequestedWaiting: "Warte auf Freigabe durch {owner}… Sobald du hinzugefügt wirst, öffnet sich der Ordner automatisch.",
        youreInToast: "Dabei! „{folder}“ geöffnet.",
        signInAnotherAccount: "Mit anderem Konto anmelden",
        linkCopiedWhatsAppToast: "Link kopiert — per WhatsApp oder E-Mail teilen",
        shareViaMessage: "📚 Tritt meinen Notizen „{folder}“ in ClarityPad bei: {link}\nZum Lesen ist kein Konto nötig. Zum Bearbeiten kostenlos mit GitHub anmelden.",
        requestAccessMessage: "Hallo {owner}, bitte gib mir Zugriff auf „{folder}“ in ClarityPad: {link}",
        pasteLink: "Link einfügen",
        openClipboardInvitePrompt: "Einladungslink für ‚{folder}‘ öffnen?",
        // UX-4 keys (DE)
        sharedWithOne: "Nur du",
        sharedWithN: "Mit {n} Personen geteilt",
        sharedByMeta: "Geteilt von @{owner} · {n} {notes} · aktualisiert {time}",
        noClarityPadConfigHint: "Dieser Ordner wurde nicht mit ClarityPad erstellt — du kannst ihn trotzdem lesen.",
        signInToSuggestLink: "Anmelden, um Änderungen vorzuschlagen",
        suggestingBadgeNote: "Deine Änderungen werden als Vorschläge gesendet.",
        suggestedWaiting: "Vorgeschlagen · wartend",
        suggestionWaitingBanner: "1 Vorschlag wartet",
        suggestionsWaitingBanner: "{n} Vorschläge warten",
        suggestionSentToOwner: "Vorschlag an {owner} gesendet",
        restoredKeepHistory: "Wiederhergestellt. Die vorherige Version bleibt im Verlauf.",
        historyToday: "Heute",
        historyYesterday: "Gestern",
        historyActionEdited: "Bearbeitet",
        historyActionRestored: "Version wiederhergestellt",
        historyActionAcceptedSug: "Vorschlag von @{user} angenommen",
        closeBtn: "Schließen",
        keepMyChanges: "Meine Änderungen behalten",
        keepNamedVersion: "Version von {name} behalten",
        theirNamedVersionLabel: "Version von {name}",
        leaveFolderConfirmTitle: "„{folder}“ verlassen?",
        leaveFolderConfirmBody: "„{folder}“ von diesem Gerät entfernen? Alle anderen behalten ihre Notizen. Du kannst über den Link erneut beitreten.",
        leaveBtn: "Verlassen",
        stopSharingConfirmTitle: "Freigabe für „{folder}“ beenden?",
        stopSharingConfirmBody: "Als privat festlegen und alle entfernen. Deine Notizen bleiben in deinem GitHub-Konto und auf diesem Gerät.",
        makePrivateRemoveBtn: "Privat machen und alle entfernen",
        deleteOnGithubHint: "Zum vollständigen Löschen GitHub verwenden",
        copyPromptBtn: "Prompt kopieren",
        promptPasteHint: "Füge ihn anschließend zusammen mit deinen Dateien in deine KI-App ein.",
        approxWordsContext: "≈ {words} Wörter Kontext",
        hideChanges: "Änderungen ausblenden",
        editingModeHint: "Deine Änderungen werden gespeichert und für alle synchronisiert.",
        suggestingModeHint: "Deine Änderungen werden zur Prüfung als Vorschläge gesendet.",
        noteType_lecture_notes: "Vorlesungsnotizen",
        noteType_exam_analysis: "Prüfungsanalyse",
        noteType_solved_problems: "Gelöste Aufgaben",
        noteType_question_bank: "Fragensammlung",
        noteType_summary: "Zusammenfassung",
        noteType_flashcards: "Lernkarten",
        noteType_source_transcript: "Quellentranskript",
        noteType_open_questions: "Offene Fragen",
        noteType_other: "Sonstiges",
        noteStatus_draft: "Entwurf",
        noteStatus_needs_review: "Prüfung nötig",
        noteStatus_reviewed: "Geprüft",
        backBtn: "Zurück",
        editBtn: "Bearbeiten",
        doneBtn: "Fertig",
        findMenuLabel: "Suchen",
        contentsMenuLabel: "Inhalt",
        noteActionsLabel: "Notiz-Aktionen",
        pwaInstallTitle: "ClarityPad zum Home-Bildschirm hinzufügen",
        pwaInstallIosHint: "Teilen ↗ antippen und „Zum Home-Bildschirm“ wählen.",
        installBtn: "Installieren",
        coachMarkShareButton: "Neu: Ordner mit Freunden teilen. Lesen klappt auch ohne Konto.",
        coachMarkSharedFolderStatus: "Änderungen synchronisieren automatisch. Du siehst, wer was bearbeitet hat.",
        gotItBtn: "Verstanden",
        emptySharedFolderTitle: "Dieser geteilte Ordner enthält noch keine Notizen",
        writeANoteBtn: "Notiz schreiben",
        importFilesBtn: "Dateien importieren",
        pasteAiAnswerBtn: "KI-Antwort einfügen",
        invitePeopleLink: "Personen einladen",
        turnOldExamLink: "Altklausur in Notizen umwandeln →",
        offlineActionError: "Du bist offline. Deine Änderungen sind auf diesem Gerät gespeichert und werden später synchronisiert.",
        rateLimitedError: "GitHub ist ausgelastet. Melde dich zum schnelleren Laden an oder versuche es in ein paar Minuten erneut.",
        errorLostAccess: "Du hast keinen Zugriff mehr auf „{folder}“. Deine Kopie bleibt als normaler Ordner auf diesem Gerät.",
        errorFolderDeletedRemotely: "„{folder}“ wurde vom Eigentümer entfernt. Deine Kopie bleibt als normaler Ordner auf diesem Gerät.",
        errorPushFailed3x: "„{note}“ konnte nicht synchronisiert werden. Dein Text ist auf diesem Gerät sicher.",
        keepAsMyFolderBtn: "Als meinen Ordner behalten",
        tryAgainBtn: "Erneut versuchen",
        showDetailsBtn: "Details anzeigen",
        hideDetailsBtn: "Details ausblenden",
        filterAll: "Alle",
        filterUnread: "Ungelesen",
        filterConflicts: "Konflikte",
        openInClarityPadMacApp: "In ClarityPad-Mac-App öffnen",
        imageTooLarge5Mb: "Bild ist zu groß (max. 5 MB).",
        updatedByAuthor: "Aktualisiert von @{login}",
        sortBy: "Sortieren nach",
        sortDateModified: "Änderungsdatum",
        sortName: "Name",
        createPdf: "PDF erstellen"
      }
    };

    function t(key) {
      const langTable = APP_I18N[appLanguage] || APP_I18N.en;
      return (langTable && langTable[key]) || APP_I18N.en[key] || key;
    }

    function tFmt(key, params = {}) {
      let str = t(key);
      if (params && typeof params === "object") {
        Object.keys(params).forEach(k => {
          str = str.split(`{${k}}`).join(String(params[k] == null ? "" : params[k]));
        });
      }
      return str;
    }

    function applyAppLanguage() {
      const lang = (appLanguage === "tr" || appLanguage === "de") ? appLanguage : "en";
      if (typeof document !== "undefined" && document.documentElement) {
        document.documentElement.lang = lang;
      }
      if (typeof document !== "undefined" && typeof document.querySelectorAll === "function") {
        document.querySelectorAll("[data-i18n]").forEach(el => {
          const key = el.getAttribute("data-i18n");
          if (key) el.textContent = t(key);
        });
        document.querySelectorAll("[data-i18n-placeholder]").forEach(el => {
          const key = el.getAttribute("data-i18n-placeholder");
          if (key && typeof el.placeholder === "string") el.placeholder = t(key);
        });
      }
      const emptyNoteTitle = document.querySelector("#preview .empty-state-title");
      if (emptyNoteTitle) emptyNoteTitle.textContent = t("emptyNote");
      const sidebarSettingsEl = document.getElementById("sidebarSettingsBtn");
      if (sidebarSettingsEl && typeof sidebarSettingsEl.setAttribute === "function") {
        sidebarSettingsEl.setAttribute("aria-label", t("settingsTitle"));
      }
    }

    function setAppLanguage(lang, persist = true) {
      const next = (lang === "tr" || lang === "de") ? lang : "en";
      appLanguage = next;
      if (persist) {
        safeSetStorage("clarityPadAppLanguage", next);
        safeSetStorage("ClarityPad.appLanguage", next);
      }
      applyAppLanguage();
      syncModeButtons();
      if (typeof syncWorkspaceView === "function" && workspaceState) {
        syncWorkspaceView();
      }
    }

    const DOC_FONT_MAP = {
      system: 'ui-sans-serif, -apple-system, BlinkMacSystemFont, "SF Pro Text", "Segoe UI", Roboto, sans-serif',
      serif: 'Georgia, "New York", "Times New Roman", serif',
      mono: 'ui-monospace, SFMono-Regular, Menlo, Monaco, Consolas, monospace'
    };

    const VIEW_MODE_ICONS = {
      reader: '<path d="M14 2H6a2 2 0 0 0-2 2v16a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2V8z"/><polyline points="14 2 14 8 20 8"/><line x1="8" y1="13" x2="16" y2="13"/><line x1="8" y1="17" x2="14" y2="17"/>',
      split: '<rect x="3" y="4" width="18" height="16" rx="2"/><line x1="12" y1="4" x2="12" y2="20"/>'
    };

    function getEditorLayout() {
      const wrapEl = document.getElementById("wrap");
      if (workspaceState && workspaceState.ui) {
        const stored = workspaceState.ui.editorLayout;
        if (stored === "split" || stored === "editor" || stored === "editorOnly") return "split";
        if (stored === "reader") return "reader";
        if (typeof workspaceState.ui.readingOnly === "boolean") {
          return workspaceState.ui.readingOnly ? "reader" : "split";
        }
      }
      if (wrapEl && wrapEl.classList) {
        if (wrapEl.classList.contains("reading-only")) return "reader";
        return "split";
      }
      return "reader";
    }

    function updateViewModeUi(layout) {
      const mode = (layout === "split" || layout === "editor" || layout === "editorOnly") ? "split" : "reader";
      const iconEl = document.getElementById("viewModeIcon");
      if (iconEl && typeof iconEl.innerHTML === "string") {
        iconEl.innerHTML = VIEW_MODE_ICONS[mode];
      }
      const btn = document.getElementById("viewModeBtn");
      if (btn) {
        const label = mode === "split" ? "Return to Reader Mode (Cmd+E)" : "Toggle Split View (Cmd+E)";
        if (typeof btn.removeAttribute === "function") btn.removeAttribute("title");
        if (typeof btn.setAttribute === "function") {
          btn.setAttribute("data-tooltip", label);
          btn.setAttribute("aria-pressed", String(mode === "split"));
        }
        if (btn.classList) btn.classList.toggle("active", mode === "split");
      }
      const outlineBtn = document.getElementById("outlineBtn");
      if (outlineBtn && outlineBtn.style && typeof outlineBtn.hidden === "boolean") {
        outlineBtn.hidden = false;
        outlineBtn.style.display = "";
      }
      const mobileEditDoneBtn = document.getElementById("mobileEditDoneBtn");
      if (mobileEditDoneBtn && typeof mobileEditDoneBtn.hidden === "boolean") {
        const isMobile = typeof isMobileViewport === "function" && isMobileViewport();
        const hasActiveNote = Boolean(typeof workspaceState === "object" && workspaceState && workspaceState.activeNoteId);
        mobileEditDoneBtn.hidden = !(isMobile && hasActiveNote && mode !== "reader");
      }
    }

    function setEditorLayout(layout, opts = {}) {
      const next = (layout === "split" || layout === "editor" || layout === "editorOnly") ? "split" : "reader";
      const wrapEl = document.getElementById("wrap");
      const hasWorkspaceNotes = Boolean(workspaceState && workspaceState.folders.length > 0 && workspaceState.activeNoteId);
      const effectiveLayout = hasWorkspaceNotes ? next : "reader";
      if (wrapEl && wrapEl.classList && typeof wrapEl.classList.toggle === "function") {
        wrapEl.classList.toggle("reading-only", effectiveLayout === "reader");
        wrapEl.classList.remove("editor-only");
      }
      if (workspaceState && workspaceState.ui) {
        const changed = workspaceState.ui.editorLayout !== next || workspaceState.ui.readingOnly !== (next === "reader");
        workspaceState.ui.editorLayout = next;
        workspaceState.ui.readingOnly = next === "reader";
        if (changed && opts.persist !== false && typeof saveWorkspaceIndex === "function") {
          saveWorkspaceIndex();
        }
      }
      if (opts.syncButtons !== false) syncModeButtons();
      else updateViewModeUi(effectiveLayout);
      if (opts.focusEditor && effectiveLayout !== "reader" && hasWorkspaceNotes && input && typeof input.focus === "function") {
        input.focus();
      }
    }

    const TOOLTIP_DELAY_MS = 3000;
    let delayedTooltipTimer = null;
    let delayedTooltipAnchor = null;

    function hideDelayedTooltip() {
      if (delayedTooltipTimer) {
        clearTimeout(delayedTooltipTimer);
        delayedTooltipTimer = null;
      }
      delayedTooltipAnchor = null;
      const tip = typeof document !== "undefined" ? document.getElementById("delayedTooltip") : null;
      if (!tip) return;
      if (tip.classList) tip.classList.remove("visible");
      if (typeof tip.hidden === "boolean") tip.hidden = true;
    }

    function positionAndShowDelayedTooltip(anchor) {
      if (!anchor || typeof document === "undefined") return;
      const text = typeof anchor.getAttribute === "function" ? anchor.getAttribute("data-tooltip") : "";
      if (!text || !text.trim()) return;
      if (anchor.hidden || (anchor.offsetParent === null && (!anchor.style || anchor.style.position !== "fixed"))) return;
      const tip = document.getElementById("delayedTooltip");
      if (!tip) return;
      tip.textContent = text;
      if (typeof tip.hidden === "boolean") tip.hidden = false;
      if (tip.style && typeof anchor.getBoundingClientRect === "function") {
        const rect = anchor.getBoundingClientRect();
        const vw = typeof window !== "undefined" && typeof window.innerWidth === "number" ? window.innerWidth : 1280;
        const vh = typeof window !== "undefined" && typeof window.innerHeight === "number" ? window.innerHeight : 800;
        const tipW = tip.offsetWidth || Math.min(240, text.length * 6.8 + 22);
        const tipH = tip.offsetHeight || 28;
        let left = rect.left + (rect.width - tipW) / 2;
        left = Math.max(8, Math.min(vw - tipW - 8, left));
        let top = rect.bottom + 8;
        if (top + tipH > vh - 8) {
          top = Math.max(8, rect.top - tipH - 8);
        }
        tip.style.left = `${Math.round(left)}px`;
        tip.style.top = `${Math.round(top)}px`;
      }
      if (tip.classList) tip.classList.add("visible");
    }

    function setupDelayedTooltips() {
      if (typeof document === "undefined" || typeof document.addEventListener !== "function") return;
      const resolveTooltipTarget = (node) => {
        if (!node || typeof node.closest !== "function") return null;
        return node.closest("[data-tooltip]");
      };
      document.addEventListener("mouseover", e => {
        const anchor = resolveTooltipTarget(e && e.target);
        if (!anchor) return;
        if (delayedTooltipAnchor === anchor && delayedTooltipTimer) return;
        hideDelayedTooltip();
        delayedTooltipAnchor = anchor;
        delayedTooltipTimer = setTimeout(() => {
          delayedTooltipTimer = null;
          if (delayedTooltipAnchor === anchor) {
            positionAndShowDelayedTooltip(anchor);
          }
        }, TOOLTIP_DELAY_MS);
      });
      document.addEventListener("mouseout", e => {
        if (!delayedTooltipAnchor) return;
        const fromTarget = resolveTooltipTarget(e && e.target);
        if (fromTarget !== delayedTooltipAnchor) return;
        const toTarget = resolveTooltipTarget(e && e.relatedTarget);
        if (toTarget === delayedTooltipAnchor) return;
        hideDelayedTooltip();
      });
      document.addEventListener("pointerdown", hideDelayedTooltip, true);
      document.addEventListener("keydown", hideDelayedTooltip, true);
      if (typeof window !== "undefined" && typeof window.addEventListener === "function") {
        window.addEventListener("blur", hideDelayedTooltip);
      }
    }

    function resolveThemePreference(pref) {
      if (pref === "dark" || pref === "light") return pref;
      const prefersDark = typeof window !== "undefined" && window.matchMedia && window.matchMedia("(prefers-color-scheme: dark)").matches;
      return prefersDark ? "dark" : "light";
    }

    function applyThemeFromPreference(rerenderDiagrams = false) {
      const resolved = resolveThemePreference(themePreference);
      if (typeof document !== "undefined" && document.body && document.body.classList) {
        document.body.classList.toggle("dark", resolved === "dark");
      }
      const brandIconEl = document.getElementById("emptyStateIcon");
      if (brandIconEl) {
        const nextSrc = resolved === "dark" ? "Dark%20Mode%20Fraction%20Document%20Icon.png" : "Minimal%20Fraction%20Document%20Icon.png";
        if (brandIconEl.getAttribute && brandIconEl.getAttribute("src") !== nextSrc && typeof brandIconEl.setAttribute === "function") {
          brandIconEl.setAttribute("src", nextSrc);
        } else if (typeof brandIconEl.src === "string" && !brandIconEl.src.endsWith(nextSrc)) {
          brandIconEl.src = nextSrc;
        }
      }
      syncModeButtons();
      if (rerenderDiagrams && typeof renderMermaidDiagrams === "function") {
        renderMermaidDiagrams(renderSequence, preview, true);
      }
    }

    function setThemePreference(pref) {
      const next = (pref === "light" || pref === "dark") ? pref : "auto";
      themePreference = next;
      if (next === "auto") {
        safeRemoveStorage("clarityPadTheme");
      } else {
        safeSetStorage("clarityPadTheme", next);
      }
      applyThemeFromPreference(true);
    }

    function applyDocZoom(scale, persist = true) {
      const clamped = Math.min(1.8, Math.max(0.7, Number(scale) || 1));
      docFontScale = Number(clamped.toFixed(2));
      const rootEl = typeof document !== "undefined" ? document.documentElement : null;
      if (rootEl && rootEl.style && typeof rootEl.style.setProperty === "function") {
        rootEl.style.setProperty("--doc-font-scale", String(docFontScale));
      }
      if (persist) safeSetStorage("clarityPadFontScale", String(docFontScale));
      syncModeButtons();
    }

    function adjustDocZoom(delta) {
      applyDocZoom(docFontScale + delta, true);
    }

    function resetDocZoom() {
      applyDocZoom(1, true);
    }

    function setDocFontFamily(family, persist = true) {
      const next = (family === "serif" || family === "mono") ? family : "system";
      docFontFamily = next;
      const rootEl = typeof document !== "undefined" ? document.documentElement : null;
      if (rootEl && rootEl.style && typeof rootEl.style.setProperty === "function") {
        rootEl.style.setProperty("--doc-font-family", DOC_FONT_MAP[next]);
      }
      if (persist) safeSetStorage("clarityPadFontFamily", next);
      syncModeButtons();
    }

    function setMathAlignMode(mode) {
      mathAlignMode = mode === "center" ? "center" : "left";
      syncModeButtons();
      if (typeof workspaceState === "object" && workspaceState && workspaceState.ui) {
        workspaceState.ui.mathAlignMode = mathAlignMode;
        if (typeof saveWorkspaceIndex === "function") saveWorkspaceIndex();
      }
      if (typeof renderPreview === "function") renderPreview();
    }

    function openSettingsModal() {
      closeMoreMenu();
      closeRowActionMenu();
      if (typeof closeFolderActionMenu === "function") closeFolderActionMenu();
      closeMoveNotePopover();
      hideDelayedTooltip();
      const backdrop = document.getElementById("settingsBackdrop");
      if (!backdrop || !backdrop.classList) return;
      syncModeButtons();
      if (typeof refreshStorageEstimate === "function") refreshStorageEstimate(false);
      if (typeof renderSettingsGithubRow === "function") renderSettingsGithubRow();
      backdrop.classList.add("open");
    }

    function closeSettingsModal() {
      const backdrop = document.getElementById("settingsBackdrop");
      if (backdrop && backdrop.classList) backdrop.classList.remove("open");
    }

    function toggleSettingsModal(force) {
      const backdrop = document.getElementById("settingsBackdrop");
      if (!backdrop || !backdrop.classList) return;
      const open = typeof force === "boolean" ? force : !backdrop.classList.contains("open");
      if (open) openSettingsModal();
      else closeSettingsModal();
    }

    function resetStageScrollToTop() {
      if (typeof suppressScrollSync === "function") suppressScrollSync("both", 300);
      if (typeof pendingRenderScrollTop !== "undefined") pendingRenderScrollTop = 0;
      if (previewShell) previewShell.scrollTop = 0;
      if (input) input.scrollTop = 0;
      const bar = document.getElementById("readingProgress");
      if (bar && bar.style) bar.style.width = "0%";
      if (typeof lastScrollProgressText !== "undefined") lastScrollProgressText = "0.0%";
      const topBtn = document.getElementById("backToTopBtn");
      if (topBtn && topBtn.classList) topBtn.classList.remove("visible");
      if (typeof lastTopBtnVisible !== "undefined") lastTopBtnVisible = false;
    }

    function syncModeButtons() {
      const themeEl = document.getElementById("themeModeValue");
      if (themeEl && typeof document !== "undefined" && document.body && document.body.classList) {
        themeEl.textContent = document.body.classList.contains("dark") ? "Dark" : "Light";
      }
      const themeBtns = [
        ["settingsThemeAutoBtn", themePreference === "auto"],
        ["settingsThemeLightBtn", themePreference === "light"],
        ["settingsThemeDarkBtn", themePreference === "dark"]
      ];
      themeBtns.forEach(([id, isActive]) => {
        const el = document.getElementById(id);
        if (el && el.classList) el.classList.toggle("active", isActive);
        if (el && typeof el.setAttribute === "function") el.setAttribute("aria-pressed", String(isActive));
      });
      const zoomEl = document.getElementById("settingsZoomLabel");
      if (zoomEl) zoomEl.textContent = `${Math.round(docFontScale * 100)}%`;
      [
        ["settingsFontSystemBtn", docFontFamily === "system"],
        ["settingsFontSerifBtn", docFontFamily === "serif"],
        ["settingsFontMonoBtn", docFontFamily === "mono"]
      ].forEach(([id, isActive]) => {
        const el = document.getElementById(id);
        if (el && el.classList) el.classList.toggle("active", isActive);
      });
      [
        ["settingsLangEnBtn", appLanguage === "en"],
        ["settingsLangTrBtn", appLanguage === "tr"],
        ["settingsLangDeBtn", appLanguage === "de"]
      ].forEach(([id, isActive]) => {
        const el = document.getElementById(id);
        if (el && el.classList) el.classList.toggle("active", isActive);
        if (el && typeof el.setAttribute === "function") el.setAttribute("aria-pressed", String(isActive));
      });
      const syncBtn = document.getElementById("syncScroll");
      const syncVal = document.getElementById("syncScrollValue");
      if (syncVal && syncBtn && syncBtn.classList) {
        syncVal.textContent = syncBtn.classList.contains("active") ? t("on") : t("off");
      }

      const leftBtn = document.getElementById("settingsMathAlignLeftBtn");
      const centerBtn = document.getElementById("settingsMathAlignCenterBtn");
      if (leftBtn && leftBtn.classList) leftBtn.classList.toggle("active", mathAlignMode !== "center");
      if (centerBtn && centerBtn.classList) centerBtn.classList.toggle("active", mathAlignMode === "center");

      const hasActiveNote = Boolean(typeof workspaceState === "object" && workspaceState && workspaceState.activeNoteId);
      const exportWrap = document.getElementById("settingsExportActions");
      if (exportWrap && typeof exportWrap.querySelectorAll === "function") {
        exportWrap.querySelectorAll("[data-note-action]").forEach(btn => {
          btn.disabled = !hasActiveNote;
        });
      }
      updateViewModeUi(getEditorLayout());
    }

    function setStrictMarkdownMode(enabled) {
      strictMarkdownMode = Boolean(enabled);
      if (typeof workspaceState === "object" && workspaceState && workspaceState.ui) {
        workspaceState.ui.strictMarkdownMode = strictMarkdownMode;
      }
    }

    function hasAtLeastTwoMarkdownHeadings(text) {
      const str = String(text || "");
      let count = 0;
      const re = /^ {0,3}#{1,6}\s+\S/gm;
      while (re.exec(str) !== null) {
        count++;
        if (count >= 2) return true;
      }
      return false;
    }

    function preprocessCore(text, fencedInfo, structuredMdOverride = undefined) {
      // Automatic conversion of <think>...</think> reasoning blocks into collapsible cards (safe outside fences)
      text = text.replace(/<think>([\s\S]*?)<\/think>/gi, function(_, content) {
        return `\n<details class="think-card liquid-glass" open>\n<summary class="think-summary"><span>AI Thinking Process</span><span class="think-badge">Chain of Thought</span></summary>\n<div class="think-body">\n\n${content.trim()}\n\n</div>\n</details>\n`;
      });

      const structuredMd = structuredMdOverride !== undefined
        ? Boolean(structuredMdOverride)
        : (strictMarkdownMode || hasAtLeastTwoMarkdownHeadings(text));
      let lines = norm(text).split("\n");
      const gfmMask = computeGfmTableMask(lines);
      if (!strictMarkdownMode) {
        lines = tables(lines, gfmMask);
      }
      const postTableMask = computeGfmTableMask(lines);
      lines = heads(lines, structuredMd);
      lines = maths(lines, postTableMask, strictMarkdownMode, fencedInfo && Array.isArray(fencedInfo.tokens) ? fencedInfo.tokens : null);

      let result = lines.join("\n").replace(/\n{4,}/g, "\n\n\n");
      if (fencedInfo && fencedInfo.fences && fencedInfo.fences.length > 0 && result.indexOf("CLARITYFENCETOKEN") !== -1) {
        const fences = fencedInfo.fences;
        const indexedAll = fences.every((item, i) => item && item.token === "CLARITYFENCETOKEN" + i + "END");
        if (indexedAll) {
          result = result.replace(/CLARITYFENCETOKEN(\d+)END/g, function(m, idxStr) {
            const item = fences[Number(idxStr)];
            return item ? item.raw : m;
          });
        } else {
          fences.forEach(item => {
            result = replaceAllLiteral(result, item.token, item.raw);
          });
        }
      }
      return result;
    }

    function prepareDocument(text, opts = null) {
      const allowFrontmatter = !(opts && opts.allowFrontmatter === false);
      const structuredMdOverride = opts && opts.structuredMd !== undefined ? opts.structuredMd : undefined;
      const protectedDoc = protectMathFragments(text, allowFrontmatter);
      let markdown = preprocessCore(protectedDoc.text, protectedDoc, structuredMdOverride);
      if (protectedDoc.frontmatter) {
        const fmHtml = formatFrontmatterHtml(protectedDoc.frontmatter);
        markdown = replaceAllLiteral(markdown, "CLARITYYAMLTOKEN0END", fmHtml ? fmHtml + "\n" : "");
      }
      return {
        markdown,
        tokens: protectedDoc.tokens,
        frontmatter: protectedDoc.frontmatter
      };
    }

    function extractDocumentRefDefs(text) {
      const str = String(text || "");
      if (!/^\s{0,3}\[[^\]]+\]:\s+\S/m.test(str)) return "";
      const defs = [];
      const lines = norm(str).split("\n");
      let activeFence = null;
      for (let i = 0; i < lines.length; i++) {
        const l = lines[i];
        if (!activeFence) {
          const open = parseFenceOpen(l);
          if (open) { activeFence = open; continue; }
          if (/^ {0,3}\[[^\]\n]+\]:\s+\S/.test(l)) defs.push(l);
        } else if (isFenceClose(l, activeFence)) {
          activeFence = null;
        }
      }
      return defs.join("\n");
    }

    function countUnescapedDollarPairs(line) {
      // Ignore inline backtick code spans on the line when counting $$ toggles
      const stripped = line.replace(/(`+)[^\n]*?\1/g, "");
      let count = 0;
      for (let i = 0; i < stripped.length - 1; i++) {
        if (stripped[i] === "\\" && stripped[i + 1] === "$") { i++; continue; }
        if (stripped[i] === "$" && stripped[i + 1] === "$") { count++; i++; }
      }
      return count;
    }

    function estimateBlockHeight(raw, lineCount, isFrontmatter) {
      if (isFrontmatter) return 56;
      const t = raw.trim();
      if (!t) return 32;
      if (/^#{1,6}\s+/.test(t)) return 54;
      if (/^(?:```|~~~)/.test(t)) return Math.min(480, 52 + lineCount * 21);
      if (/^\|/.test(t) || /\n\|?\s*:?-{3,}:?\s*\|/.test(t)) return Math.min(520, 48 + lineCount * 32);
      if (/^(?:\$\$|\\\[|\\begin\{)/.test(t)) return Math.min(280, 54 + lineCount * 24);
      if (/^<think>/i.test(t)) return Math.min(360, 64 + lineCount * 22);
      return Math.max(36, Math.min(620, Math.ceil(raw.length / 86) * 26 + 18));
    }

    function splitMarkdownBlocks(text) {
      const normalized = norm(String(text == null ? "" : text));
      if (!normalized.trim()) return [];
      const lines = normalized.split("\n");
      const blocks = [];
      let startIdx = 0;

      // Block 0: Optional YAML frontmatter (never split)
      if (lines.length >= 3 && lines[0].trim() === "---" && lines[1].trim() !== "") {
        for (let i = 1; i < Math.min(lines.length, 60); i++) {
          const cur = lines[i].trim();
          if (cur === "---" || cur === "...") {
            const yamlBody = lines.slice(1, i).join("\n");
            if (/^[A-Za-z0-9_-]+\s*:/m.test(yamlBody)) {
              const rawFm = lines.slice(0, i + 1).join("\n");
              blocks.push({
                raw: rawFm,
                startLine: 0,
                endLine: i,
                isFrontmatter: true,
                hasMacros: false,
                estHeight: 56
              });
              startIdx = i + 1;
            }
            break;
          }
        }
      }

      let curLines = [];
      let curStart = -1;
      let activeFence = null;
      let inDollarMath = false;
      let inBracketMath = false;
      let latexEnvDepth = 0;
      let inThink = false;
      let detailsDepth = 0;

      const isInsideAtomic = () => Boolean(
        activeFence || inDollarMath || inBracketMath || latexEnvDepth > 0 || inThink || detailsDepth > 0
      );

      const flushBlock = (endLine) => {
        if (curLines.length === 0) return;
        const raw = curLines.join("\n");
        if (raw.trim()) {
          const startsFence = Boolean(parseFenceOpen(curLines[0]));
          const hasMacros = !startsFence && /\\(?:re)?newcommand\b|\\def\b|\\DeclareMathOperator\b|\\let\b/.test(raw);
          blocks.push({
            raw,
            startLine: curStart,
            endLine,
            isFrontmatter: false,
            hasMacros,
            estHeight: estimateBlockHeight(raw, curLines.length, false)
          });
        }
        curLines = [];
        curStart = -1;
      };

      const updateAtomicStateForLine = (line) => {
        if (activeFence) {
          if (isFenceClose(line, activeFence)) activeFence = null;
          return;
        }
        const openFence = parseFenceOpen(line);
        if (openFence) {
          activeFence = openFence;
          return;
        }

        // Track <think>...</think>
        const thinkOpens = (line.match(/<think>/gi) || []).length;
        const thinkCloses = (line.match(/<\/think>/gi) || []).length;
        if (thinkOpens > thinkCloses) inThink = true;
        else if (thinkCloses > thinkOpens) inThink = false;

        // Track <details>...</details>
        const detOpens = (line.match(/<details\b[^>]*>/gi) || []).length;
        const detCloses = (line.match(/<\/details>/gi) || []).length;
        detailsDepth = Math.max(0, detailsDepth + detOpens - detCloses);

        // Track $$...$$
        const ddCount = countUnescapedDollarPairs(line);
        if (ddCount % 2 === 1) inDollarMath = !inDollarMath;

        // Track \[...\] outside code spans
        const noCode = line.replace(/(`+)[^\n]*?\1/g, "");
        const brOpens = (noCode.match(/\\\[/g) || []).length;
        const brCloses = (noCode.match(/\\\]/g) || []).length;
        if (brOpens > brCloses) inBracketMath = true;
        else if (brCloses > brOpens) inBracketMath = false;

        // Track \begin{...}...\end{...} (cases, matrix, align, array, etc.)
        const envOpens = (noCode.match(/\\begin\{[A-Za-z*]+\}/g) || []).length;
        const envCloses = (noCode.match(/\\end\{[A-Za-z*]+\}/g) || []).length;
        latexEnvDepth = Math.max(0, latexEnvDepth + envOpens - envCloses);
      };

      for (let i = startIdx; i < lines.length; i++) {
        const line = lines[i];
        const trimmed = line.trim();

        if (!isInsideAtomic()) {
          if (!trimmed) {
            flushBlock(i - 1);
            continue;
          }
          // Standalone ATX heading or HR starts & finishes its own block cleanly
          const isAtxHeading = /^ {0,3}#{1,6}\s+\S/.test(line);
          const isOpenFence = Boolean(parseFenceOpen(line));
          const isThinkStart = /^<think>/i.test(trimmed);
          const isStandaloneDollar = trimmed === "$$" || /^\$\$/.test(trimmed);
          const isStandaloneBracket = trimmed === "\\[" || /^\\\[/.test(trimmed);

          if (curLines.length > 0 && (isAtxHeading || isOpenFence || isThinkStart)) {
            flushBlock(i - 1);
          } else if (curLines.length > 0 && (isStandaloneDollar || isStandaloneBracket)) {
            // Do not split if previous line is a blockquote continuing into quoted math
            const prevQuoted = /^\s*>/.test(curLines[curLines.length - 1]);
            const curQuoted = /^\s*>/.test(line);
            if (!(prevQuoted && curQuoted)) {
              flushBlock(i - 1);
            }
          }

          if (curStart === -1) curStart = i;
          curLines.push(line);
          updateAtomicStateForLine(line);

          if (isAtxHeading && !isInsideAtomic()) {
            flushBlock(i);
          } else if (curLines.length === 1 && sep(trimmed) && !isInsideAtomic()) {
            flushBlock(i);
          }
        } else {
          if (curStart === -1) curStart = i;
          curLines.push(line);
          updateAtomicStateForLine(line);
          // Flush right after closing a fence or </think> if block started with it
          if (!isInsideAtomic() && (parseFenceOpen(curLines[0]) || /^<think>/i.test(curLines[0].trim()))) {
            flushBlock(i);
          }
        }
      }
      flushBlock(lines.length - 1);
      return blocks;
    }

    function coalesceLargeDocBlocks(blocks) {
      if (!Array.isArray(blocks) || blocks.length <= 160) return blocks;
      const FINE_HEAD = 20;
      const TARGET_CHUNK_CHARS = 8192;
      const out = [];
      let acc = null;

      const flushAcc = () => {
        if (!acc) return;
        out.push(acc);
        acc = null;
      };

      for (let i = 0; i < blocks.length; i++) {
        const b = blocks[i];
        if (i < FINE_HEAD || b.isFrontmatter || b.hasMacros) {
          flushAcc();
          out.push(b);
          continue;
        }
        if (!acc) {
          acc = {
            raw: b.raw,
            startLine: b.startLine,
            endLine: b.endLine,
            isFrontmatter: false,
            hasMacros: false,
            estHeight: b.estHeight
          };
        } else if (acc.raw.length + b.raw.length + 2 <= TARGET_CHUNK_CHARS) {
          acc.raw += "\n\n" + b.raw;
          acc.endLine = b.endLine;
          acc.estHeight += b.estHeight;
        } else {
          flushAcc();
          acc = {
            raw: b.raw,
            startLine: b.startLine,
            endLine: b.endLine,
            isFrontmatter: false,
            hasMacros: false,
            estHeight: b.estHeight
          };
        }
      }
      flushAcc();
      return out;
    }

    function decodeBasicHtmlEntitiesForHeading(str) {
      return String(str || "").replace(/&(?:amp|lt|gt|quot|apos|nbsp|#39|#(\d+)|#x([0-9a-fA-F]+));/gi, function(m, dec, hex) {
        const lower = m.toLowerCase();
        if (lower === "&amp;") return "&";
        if (lower === "&lt;") return "<";
        if (lower === "&gt;") return ">";
        if (lower === "&quot;") return '"';
        if (lower === "&apos;" || lower === "&#39;") return "'";
        if (lower === "&nbsp;") return " ";
        if (dec) {
          const code = Number(dec);
          return (code > 0 && code <= 0x10FFFF && (code < 0xD800 || code > 0xDFFF)) ? String.fromCodePoint(code) : m;
        }
        if (hex) {
          const code = parseInt(hex, 16);
          return (code > 0 && code <= 0x10FFFF && (code < 0xD800 || code > 0xDFFF)) ? String.fromCodePoint(code) : m;
        }
        return m;
      });
    }

    function cleanHeadingTextForOutline(raw, isHtml) {
      let s = String(raw || "");
      s = s.replace(/\x3C!--[\s\S]*?--\x3E/g, "");
      if (!isHtml) {
        s = stripInlineMarkdownForTitle(s);
        s = s.replace(/(^|[^\p{L}\p{N}_])_([^_\n]+?)_(?=[^\p{L}\p{N}_]|$)/gu, "$1$2");
      }
      s = s.replace(/<[^>]+>/g, "");
      s = decodeBasicHtmlEntitiesForHeading(s);
      s = s.replace(/\\\(|\\\)/g, "").replace(/\s+/g, " ").trim();
      return s;
    }

    function extractHeadingsFromBlocks(blocks, docStructuredMd, reservedAppIdsSet) {
      const headings = [];
      const slugCounts = Object.create(null);
      const usedSlugs = new Set();
      const reserved = reservedAppIdsSet || new Set();
      const reservedLower = new Set();
      if (reserved && typeof reserved.forEach === "function") {
        reserved.forEach(function(id) {
          if (id) reservedLower.add(String(id).toLowerCase());
        });
      }
      const isReservedSlug = function(s) {
        return reserved.has(s) || reservedLower.has(String(s).toLowerCase());
      };

      const pushExtractedHeading = function(level, rawText, isHtml, bi, sourceLine) {
        if (!level || !rawText) return;
        const cleanText = cleanHeadingTextForOutline(rawText, isHtml);
        if (!cleanText) return;
        let baseSlug = slugifyHeading(cleanText) || "section";
        if (isReservedSlug(baseSlug)) baseSlug = "section-" + baseSlug;
        let slug = baseSlug;
        if (Object.prototype.hasOwnProperty.call(slugCounts, baseSlug)) {
          slugCounts[baseSlug] += 1;
          slug = baseSlug + "-" + slugCounts[baseSlug];
        } else {
          slugCounts[baseSlug] = 0;
        }
        while (isReservedSlug(slug) || usedSlugs.has(slug)) {
          slugCounts[baseSlug] += 1;
          slug = baseSlug + "-" + slugCounts[baseSlug];
        }
        usedSlugs.add(slug);
        headings.push({
          level,
          id: slug,
          text: cleanText,
          blockIndex: bi,
          sourceLine
        });
      };

      for (let bi = 0; bi < blocks.length; bi++) {
        const blk = blocks[bi];
        if (!blk || blk.isFrontmatter || !blk.raw) continue;
        const lines = blk.raw.split("\n");
        let activeFence = null;
        let inThink = false;
        let inDollarMath = false;
        let inBracketMath = false;
        let inHtmlComment = false;
        let detailsDepth = 0;
        let pendingHtmlHeading = null;

        for (let li = 0; li < lines.length; li++) {
          const rawLine = lines[li];
          if (activeFence) {
            if (isFenceClose(rawLine, activeFence)) activeFence = null;
            continue;
          }
          const openF = parseFenceOpen(rawLine);
          if (openF) {
            activeFence = openF;
            pendingHtmlHeading = null;
            continue;
          }

          let workLine = rawLine;
          if (inThink) {
            const closeIdx = workLine.search(/<\/think>/i);
            if (closeIdx === -1) continue;
            workLine = workLine.slice(closeIdx + 8);
            inThink = false;
          }
          if (/<think>/i.test(workLine)) {
            workLine = workLine.replace(/<think>[\s\S]*?<\/think>/gi, "");
            const openIdx = workLine.search(/<think>/i);
            if (openIdx !== -1) {
              inThink = true;
              workLine = workLine.slice(0, openIdx);
            }
          }
          if (!workLine.trim()) continue;

          if (inHtmlComment) {
            const endCom = workLine.indexOf("--\x3E");
            if (endCom === -1) continue;
            workLine = workLine.slice(endCom + 3);
            inHtmlComment = false;
          }
          workLine = workLine.replace(/\x3C!--[\s\S]*?--\x3E/g, "");
          const startCom = workLine.indexOf("\x3C!--");
          if (startCom !== -1) {
            inHtmlComment = true;
            workLine = workLine.slice(0, startCom);
          }
          if (!workLine.trim()) continue;

          // Track <details> depth for HTML heading indentation inside <details>
          const detOpens = (workLine.match(/<details\b[^>]*>/gi) || []).length;
          const detCloses = (workLine.match(/<\/details>/gi) || []).length;
          detailsDepth = Math.max(0, detailsDepth + detOpens - detCloses);

          // Skip $$...$$ and \[...\] math blocks
          const ddCount = countUnescapedDollarPairs(workLine);
          if (inDollarMath) {
            if (ddCount % 2 === 1) inDollarMath = false;
            continue;
          }
          if (ddCount % 2 === 1) {
            inDollarMath = true;
            continue;
          }
          const noCode = workLine.replace(/(`+)[^\n]*?\1/g, "");
          const brOpens = (noCode.match(/\\\[/g) || []).length;
          const brCloses = (noCode.match(/\\\]/g) || []).length;
          if (inBracketMath) {
            if (brCloses > brOpens) inBracketMath = false;
            continue;
          }
          if (brOpens > brCloses) {
            inBracketMath = true;
            continue;
          }

          // Multi-line HTML <h1..h6> continuation
          if (pendingHtmlHeading) {
            const closeRe = new RegExp("<\\/h" + pendingHtmlHeading.level + "\\s*>", "i");
            const closeMatch = closeRe.exec(workLine);
            if (!closeMatch) {
              pendingHtmlHeading.buf += " " + workLine;
              continue;
            }
            pendingHtmlHeading.buf += " " + workLine.slice(0, closeMatch.index);
            pushExtractedHeading(
              pendingHtmlHeading.level,
              pendingHtmlHeading.buf,
              true,
              bi,
              pendingHtmlHeading.startLine
            );
            workLine = workLine.slice(closeMatch.index + closeMatch[0].length);
            pendingHtmlHeading = null;
            if (!workLine.trim()) continue;
          }

          // Scan for HTML <h1..h6> tags outside inline backtick spans & 4-space code blocks
          let matchedHtmlOnLine = false;
          if (!/^ {4,}|\t/.test(workLine) || detailsDepth > 0 || detOpens > 0) {
            const scanRe = /(`+)[^\n]*?\1|<h([1-6])(?:\s[^>]*)?>/gi;
            let pos = 0;
            while (pos < workLine.length) {
              scanRe.lastIndex = pos;
              const m = scanRe.exec(workLine);
              if (!m) break;
              if (m[0][0] === "`") {
                pos = m.index + m[0].length;
                continue;
              }
              const hLevel = Number(m[2]);
              const bodyStart = m.index + m[0].length;
              const closeRe = new RegExp("<\\/h" + hLevel + "\\s*>", "i");
              const rest = workLine.slice(bodyStart);
              const closeMatch = closeRe.exec(rest);
              if (closeMatch) {
                matchedHtmlOnLine = true;
                pushExtractedHeading(hLevel, rest.slice(0, closeMatch.index), true, bi, blk.startLine + li);
                pos = bodyStart + closeMatch.index + closeMatch[0].length;
              } else {
                matchedHtmlOnLine = true;
                pendingHtmlHeading = {
                  level: hLevel,
                  buf: rest,
                  startLine: blk.startLine + li
                };
                pos = workLine.length;
                break;
              }
            }
          }
          if (matchedHtmlOnLine || pendingHtmlHeading) continue;

          // ATX headings (top-level, blockquoted, list-nested)
          let level = 0;
          let rawText = "";
          const srcLine = blk.startLine + li;
          const atx = workLine.match(/^ {0,3}(#{1,6})\s+(.+?)(?:\s+#+\s*)?$/);
          const quotedAtx = !atx && workLine.match(/^(?: {0,3}>[ \t]*)+(?:(?:[-*+]|\d{1,9}[.)])\s+)?(#{1,6})\s+(.+?)(?:\s+#+\s*)?$/);
          const listAtx = !atx && !quotedAtx && workLine.match(/^ {0,3}(?:[-*+]|\d{1,9}[.)])\s+(#{1,6})\s+(.+?)(?:\s+#+\s*)?$/);
          if (atx) {
            level = atx[1].length;
            rawText = atx[2].trim();
          } else if (quotedAtx) {
            level = quotedAtx[1].length;
            rawText = quotedAtx[2].trim();
          } else if (listAtx) {
            level = listAtx[1].length;
            rawText = listAtx[2].trim();
          } else if (!docStructuredMd && heading(workLine)) {
            const hKind = heading(workLine);
            if (hKind === "h1") { level = 1; rawText = workLine.trim(); }
            else if (hKind === "h2") { level = 2; rawText = workLine.trim(); }
            else if (hKind === "h3") { level = 3; rawText = workLine.trim(); }
          } else if (
            li + 1 < lines.length &&
            !/^ {4,}|\t/.test(workLine) &&
            !/^\s*[<>]/.test(workLine) &&
            !existing(workLine) &&
            !sep(workLine) &&
            !list(workLine) &&
            !parseFenceOpen(lines[li + 1]) &&
            /^ {0,3}(=+|-+)\s*$/.test(lines[li + 1])
          ) {
            level = lines[li + 1].trim()[0] === "=" ? 1 : 2;
            rawText = workLine.trim();
            li++;
          }

          if (level > 0 && rawText) {
            pushExtractedHeading(level, rawText, false, bi, srcLine);
          }
        }
      }
      return headings;
    }

    function preprocess(text) {
      const doc = prepareDocument(text);
      let md = doc.markdown;
      if (doc.frontmatter) {
        md = md.replace(/<details class="yaml-frontmatter">[\s\S]*?<\/details>\s*/g, () => `---\n${doc.frontmatter}\n---\n\n`);
      }
      return restoreMathMarkdown(md, doc.tokens);
    }

    function slugifyHeading(text) {
      return String(text || "")
        .replace(/\\\(|\\\)/g, "")
        .trim()
        .toLowerCase()
        .replace(/[^\p{L}\p{N} _-]/gu, "")
        .replace(/ /g, "-");
    }

    function collectReservedAppIds() {
      const reserved = new Set([
        "preview",
        "diagramModalContent",
        "moveNoteNewFolderInput",
        "moveNoteNewFolderBtn"
      ]);
      if (typeof document !== "undefined" && typeof document.querySelectorAll === "function") {
        const diagContent = typeof document.getElementById === "function" ? document.getElementById("diagramModalContent") : null;
        document.querySelectorAll("[id]").forEach(function(el) {
          if (!el || !el.id) return;
          if (preview && el !== preview && typeof preview.contains === "function" && preview.contains(el)) {
            return;
          }
          if (diagContent && el !== diagContent && typeof diagContent.contains === "function" && diagContent.contains(el)) {
            return;
          }
          reserved.add(el.id);
        });
      }
      Array.from(reserved).forEach(function(id) {
        reserved.add(String(id).toLowerCase());
      });
      return reserved;
    }

    let safeSvgSeq = 0;
    let mermaidRenderCounter = 0;

    function isSafeSvgHref(rawVal, localFragmentOnly) {
      const stripped = String(rawVal || "").replace(/[\u0000-\u001F\u007F]+/g, "").trim();
      if (!stripped) return false;
      if (stripped.charAt(0) === "#") return true;
      if (localFragmentOnly) return false;
      return /^https?:\/\//i.test(stripped);
    }

    function isSafeImageSrc(rawSrc) {
      const stripped = String(rawSrc || "").replace(/[\u0000-\u001F\u007F]+/g, "").trim();
      if (!stripped) return false;
      if (/^https?:\/\//i.test(stripped)) return true;
      if (/^data:image\/(?:png|jpeg|jpg|gif|webp|avif);base64,[A-Za-z0-9+/=\s]+$/i.test(stripped)) return true;
      if (!stripped.startsWith("//") && !/^[a-zA-Z][a-zA-Z0-9+.-]*:/.test(stripped)) return true;
      return false;
    }

    function rewriteSvgIdReferences(containerEl, remappedIds) {
      if (!containerEl || !remappedIds || !remappedIds.length || typeof containerEl.querySelectorAll !== "function") return;
      const sorted = remappedIds.slice().sort(function(a, b) {
        return b[0].length - a[0].length;
      });
      const idMap = new Map();
      const oldKeys = [];
      sorted.forEach(function(pair) {
        if (pair && pair[0] && pair[1] && !idMap.has(pair[0])) {
          idMap.set(pair[0], pair[1]);
          oldKeys.push(pair[0]);
        }
      });
      if (!oldKeys.length) return;

      const refUrlAttrs = ["marker-start", "marker-mid", "marker-end", "fill", "stroke", "clip-path", "mask", "filter", "style"];
      const hrefAttrs = ["href", "xlink:href"];
      const idRefAttrs = ["aria-labelledby", "aria-describedby"];

      containerEl.querySelectorAll("*").forEach(function(el) {
        if (!el || typeof el.getAttribute !== "function" || typeof el.setAttribute !== "function") return;
        refUrlAttrs.forEach(function(attr) {
          const val = el.getAttribute(attr);
          if (!val || val.indexOf("url(") === -1) return;
          const nextVal = val.replace(/url\(\s*(["']?)#([^)"'\s]+)\1\s*\)/g, function(full, quote, refId) {
            return idMap.has(refId) ? ("url(" + quote + "#" + idMap.get(refId) + quote + ")") : full;
          });
          if (nextVal !== val) el.setAttribute(attr, nextVal);
        });
        hrefAttrs.forEach(function(attr) {
          const val = el.getAttribute(attr);
          if (!val || val.charAt(0) !== "#") return;
          const refId = val.slice(1);
          if (idMap.has(refId)) el.setAttribute(attr, "#" + idMap.get(refId));
        });
        idRefAttrs.forEach(function(attr) {
          const val = el.getAttribute(attr);
          if (!val) return;
          const nextVal = val.replace(/\S+/g, function(tok) {
            return idMap.has(tok) ? idMap.get(tok) : tok;
          });
          if (nextVal !== val) el.setAttribute(attr, nextVal);
        });
      });

      const escapedPattern = oldKeys.map(function(k) {
        return String(k).replace(/[.*+?^${}()|[\]\\]/g, "\\$&");
      }).join("|");
      if (escapedPattern) {
        const cssIdRe = new RegExp("#(" + escapedPattern + ")(?![A-Za-z0-9_-])", "g");
        containerEl.querySelectorAll("style").forEach(function(styleEl) {
          if (!styleEl || typeof styleEl.textContent !== "string") return;
          const orig = styleEl.textContent;
          const nextCss = orig.replace(cssIdRe, function(full, refId) {
            return idMap.has(refId) ? ("#" + idMap.get(refId)) : full;
          });
          if (nextCss !== orig) styleEl.textContent = nextCss;
        });
      }
    }

    function rescopeSvgContainerIds(containerEl, prefix) {
      if (!containerEl || !prefix || typeof containerEl.querySelectorAll !== "function") return;
      const remappedIds = [];
      let idx = 0;
      containerEl.querySelectorAll("[id]").forEach(function(el) {
        if (!el || !el.id || typeof el.setAttribute !== "function") return;
        const oldId = el.id;
        const nextId = prefix + "-" + (++idx);
        el.setAttribute("id", nextId);
        remappedIds.push([oldId, nextId]);
      });
      if (remappedIds.length > 0) {
        rewriteSvgIdReferences(containerEl, remappedIds);
      }
    }

    function sanitizeRenderedSvgContainer(containerEl, reservedAppIdsOverride) {
      if (!containerEl || typeof containerEl.querySelectorAll !== "function") return;
      const reservedAppIds = (reservedAppIdsOverride && typeof reservedAppIdsOverride.has === "function")
        ? reservedAppIdsOverride
        : collectReservedAppIds();
      const containerTag = (containerEl.tagName || "").toLowerCase();
      const containerIsMjx = containerTag === "mjx-container";

      if (containerIsMjx) {
        if (containerEl.attributes && typeof containerEl.removeAttribute === "function") {
          Array.from(containerEl.attributes).forEach(function(attr) {
            if (attr && /^on/i.test(attr.name)) containerEl.removeAttribute(attr.name);
          });
          containerEl.removeAttribute("name");
          if (containerEl.id && (reservedAppIds.has(containerEl.id) || reservedAppIds.has(containerEl.id.toLowerCase()) || !/^(?:MJX-|mjx-eqn:)/.test(containerEl.id))) {
            containerEl.removeAttribute("id");
          }
        }
      }

      // Strip potentially active/form controls and inline event handlers injected after DOMPurify (e.g. Mermaid HTML labels)
      containerEl.querySelectorAll("script, iframe, object, embed, form, input, textarea, select, button, animate, set, animateMotion, animateTransform").forEach(function(el) {
        if (el && typeof el.remove === "function") el.remove();
      });
      containerEl.querySelectorAll("foreignObject style").forEach(function(el) {
        if (el && typeof el.remove === "function") el.remove();
      });
      if (containerIsMjx) {
        containerEl.querySelectorAll("foreignObject").forEach(function(el) {
          if (el && typeof el.remove === "function") el.remove();
        });
      }

      containerEl.querySelectorAll("*").forEach(function(el) {
        if (!el) return;
        if (el.attributes && typeof el.removeAttribute === "function") {
          Array.from(el.attributes).forEach(function(attr) {
            if (attr && /^on/i.test(attr.name)) {
              el.removeAttribute(attr.name);
            }
          });
        }
        if (typeof el.getAttribute === "function") {
          const tag = (el.tagName || "").toLowerCase();
          const localOnly = tag === "use";
          ["href", "xlink:href"].forEach(function(hrefAttr) {
            const val = el.getAttribute(hrefAttr);
            if (val === null || val === undefined || val === "") return;
            if (!isSafeSvgHref(val, localOnly)) {
              if (typeof el.removeAttribute === "function") el.removeAttribute(hrefAttr);
            } else if (tag === "a" && /^https?:\/\//i.test(String(val).replace(/[\u0000-\u001F\u007F]+/g, "").trim())) {
              if (typeof el.setAttribute === "function") {
                el.setAttribute("target", "_blank");
                el.setAttribute("rel", "noopener noreferrer");
              }
            }
          });
        }
      });

      containerEl.querySelectorAll("style").forEach(function(styleEl) {
        if (!styleEl || typeof styleEl.textContent !== "string") return;
        if (styleEl.textContent.indexOf("<") !== -1) {
          styleEl.textContent = styleEl.textContent.replace(/</g, "");
        }
      });

      containerEl.querySelectorAll("foreignObject [id], foreignObject [name], foreignObject").forEach(function(el) {
        if (!el || typeof el.removeAttribute !== "function") return;
        if (el.tagName && el.tagName.toLowerCase() === "foreignobject") {
          el.removeAttribute("name");
          if (el.id) el.removeAttribute("id");
          return;
        }
        el.removeAttribute("id");
        el.removeAttribute("name");
      });
      containerEl.querySelectorAll("[name]").forEach(function(el) {
        if (typeof el.removeAttribute === "function") el.removeAttribute("name");
      });

      const remappedIds = [];
      containerEl.querySelectorAll("[id]").forEach(function(el) {
        if (!el || !el.id) return;
        const oldId = el.id;
        const foAncestor = typeof el.closest === "function" ? el.closest("foreignObject") : null;
        const inForeignObject = Boolean(foAncestor && typeof foAncestor === "object" && foAncestor.tagName && foAncestor.tagName.toLowerCase() === "foreignobject");
        if (inForeignObject) {
          if (typeof el.removeAttribute === "function") el.removeAttribute("id");
          return;
        }
        const mjxAncestor = typeof el.closest === "function" ? el.closest("mjx-container") : null;
        const inMathJax = containerIsMjx || (el.tagName && el.tagName.toLowerCase() === "mjx-container") || Boolean(mjxAncestor && typeof mjxAncestor === "object" && mjxAncestor.tagName && mjxAncestor.tagName.toLowerCase() === "mjx-container");
        if (inMathJax) {
          if (reservedAppIds.has(oldId) || reservedAppIds.has(oldId.toLowerCase()) || !/^(?:MJX-|mjx-eqn:)/.test(oldId)) {
            if (typeof el.removeAttribute === "function") el.removeAttribute("id");
          }
          return;
        }
        const isReserved = reservedAppIds.has(oldId) || reservedAppIds.has(oldId.toLowerCase());
        const isTrustedId = /^(?:cp-mmd-|cp-svg-safe-|MJX-|mjx-eqn:)/.test(oldId);
        if (!isReserved && isTrustedId) return;
        const safeId = "cp-svg-safe-" + (++safeSvgSeq);
        if (typeof el.setAttribute === "function") el.setAttribute("id", safeId);
        remappedIds.push([oldId, safeId]);
      });

      if (remappedIds.length > 0) {
        rewriteSvgIdReferences(containerEl, remappedIds);
      }
    }

    let cachedOutlineEntries = [];
    let cachedOutlineEntryById = new Map();
    let cachedOutlineActiveEntry = null;
    let lastOutlineSignature = "";
    let outlineBuildSeq = 0;
    let currentDocHeadings = [];
    let currentDocHeadingsByBlock = new Map();

    function getHeadingPlainText(h) {
      if (!h) return "";
      if (h.childNodes && h.childNodes.length > 0) {
        let out = "";
        for (let i = 0; i < h.childNodes.length; i++) {
          const ch = h.childNodes[i];
          if (ch && ch.classList && typeof ch.classList.contains === "function" && ch.classList.contains("heading-anchor")) {
            continue;
          }
          out += ch && typeof ch.textContent === "string" ? ch.textContent : "";
        }
        return out.replace(/\s+/g, " ").trim();
      }
      return String(h.textContent || "").replace(/#\s*$/, "").replace(/\s+/g, " ").trim();
    }

    function applyHeadingAnchor(h, slug) {
      if (!h) return;
      h.id = slug;
      if (typeof h.querySelector === "function") {
        const existingAnchor = h.querySelector(".heading-anchor");
        if (existingAnchor) {
          existingAnchor.href = "#" + slug;
        } else if (typeof document !== "undefined" && typeof document.createElement === "function") {
          const anchor = document.createElement("a");
          anchor.className = "heading-anchor";
          anchor.href = "#" + slug;
          anchor.textContent = "#";
          anchor.setAttribute("aria-label", "Link to section");
          h.appendChild(anchor);
        }
      }
    }

    function applyPrecomputedHeadingIdsToBlock(blockEl, blockIndex, opts = null) {
      if (!blockEl || typeof blockEl.querySelectorAll !== "function") return;
      const allHeadings = Array.from(blockEl.querySelectorAll("h1, h2, h3, h4, h5, h6"));
      if (allHeadings.length === 0) return;

      const updateOutlineRefs = !(opts && opts.updateOutlineRefs === false);
      const domHeadings = [];
      let thinkIdx = 0;
      for (let i = 0; i < allHeadings.length; i++) {
        const h = allHeadings[i];
        const inThinkBody = Boolean(h && typeof h.closest === "function" && h.closest(".think-body"));
        if (inThinkBody) {
          applyHeadingAnchor(h, "cp-think-h-" + blockIndex + "-" + (thinkIdx++));
        } else {
          domHeadings.push(h);
        }
      }
      if (domHeadings.length === 0) return;

      const pre = currentDocHeadingsByBlock.get(blockIndex) || [];
      const domMeta = domHeadings.map(h => {
        const lvl = Number((h.tagName || "").slice(1)) || 1;
        const plain = getHeadingPlainText(h).replace(/\\\(|\\\)/g, "");
        return { level: lvl, slug: slugifyHeading(plain) || "section" };
      });
      const preMeta = pre.map(rec => ({
        rec,
        slug: slugifyHeading(rec && rec.text ? rec.text : "") || "section"
      }));

      const M = domMeta.length;
      const N = preMeta.length;
      const matchedPreForDom = new Array(M).fill(null);

      if (M > 0 && N > 0) {
        const dp = Array.from({ length: M + 1 }, () => new Array(N + 1).fill(0));
        for (let i = M - 1; i >= 0; i--) {
          for (let j = N - 1; j >= 0; j--) {
            let best = Math.max(dp[i + 1][j], dp[i][j + 1]);
            if (domMeta[i].slug === preMeta[j].slug) {
              const score = domMeta[i].level === preMeta[j].rec.level ? 2 : 1;
              const diag = score + dp[i + 1][j + 1];
              if (diag > best) best = diag;
            }
            dp[i][j] = best;
          }
        }
        let i = 0;
        let j = 0;
        while (i < M && j < N) {
          if (domMeta[i].slug === preMeta[j].slug) {
            const score = domMeta[i].level === preMeta[j].rec.level ? 2 : 1;
            if (dp[i][j] === score + dp[i + 1][j + 1]) {
              matchedPreForDom[i] = preMeta[j].rec;
              i++;
              j++;
              continue;
            }
          }
          if (dp[i + 1][j] >= dp[i][j + 1]) i++;
          else j++;
        }
      }

      const hasUnmatched = matchedPreForDom.some(m => !m);
      let isReserved = () => false;
      let usedIds = null;
      if (hasUnmatched) {
        const reservedAppIds = (opts && opts.reservedAppIds && typeof opts.reservedAppIds.has === "function")
          ? opts.reservedAppIds
          : collectReservedAppIds();
        const reservedLower = new Set();
        reservedAppIds.forEach(id => {
          if (id) reservedLower.add(String(id).toLowerCase());
        });
        isReserved = s => reservedAppIds.has(s) || reservedLower.has(String(s).toLowerCase());

        usedIds = new Set();
        for (let k = 0; k < currentDocHeadings.length; k++) {
          if (currentDocHeadings[k] && currentDocHeadings[k].id) usedIds.add(currentDocHeadings[k].id);
        }
        for (let k = 0; k < pre.length; k++) {
          if (pre[k] && pre[k].id) usedIds.add(pre[k].id);
        }
        const scanRoot = (opts && opts.rootContainer) || preview;
        if (scanRoot && typeof scanRoot.querySelectorAll === "function") {
          scanRoot.querySelectorAll("h1[id], h2[id], h3[id], h4[id], h5[id], h6[id]").forEach(otherH => {
            if (!otherH || !otherH.id) return;
            if (typeof blockEl.contains === "function" && blockEl.contains(otherH)) return;
            usedIds.add(otherH.id);
          });
        }
      }

      let entryById = null;
      if (updateOutlineRefs) {
        if (opts && opts.outlineEntryById instanceof Map) {
          entryById = opts.outlineEntryById;
        } else if (cachedOutlineEntryById && cachedOutlineEntryById.size > 0) {
          entryById = cachedOutlineEntryById;
        } else if (cachedOutlineEntries.length > 0) {
          entryById = new Map(cachedOutlineEntries.map(e => [e.id, e]));
        }
      }
      for (let i = 0; i < domHeadings.length; i++) {
        const h = domHeadings[i];
        const rec = matchedPreForDom[i];
        if (rec) {
          applyHeadingAnchor(h, rec.id);
          if (usedIds) usedIds.add(rec.id);
          if (entryById) {
            const entry = entryById.get(rec.id);
            if (entry) entry.headingEl = h;
          }
        } else {
          let base = domMeta[i].slug || ("section-" + blockIndex + "-" + i);
          if (isReserved(base)) base = "section-" + base;
          let candidate = base;
          let suffix = 1;
          while (isReserved(candidate) || usedIds.has(candidate)) {
            candidate = base + "-" + (suffix++);
          }
          usedIds.add(candidate);
          applyHeadingAnchor(h, candidate);
        }
      }
    }

    function syncPrecomputedHeadingsMap(docHeadings) {
      if (!Array.isArray(docHeadings)) return;
      currentDocHeadings = docHeadings;
      currentDocHeadingsByBlock = new Map();
      for (let i = 0; i < docHeadings.length; i++) {
        const h = docHeadings[i];
        if (!h) continue;
        let arr = currentDocHeadingsByBlock.get(h.blockIndex);
        if (!arr) { arr = []; currentDocHeadingsByBlock.set(h.blockIndex, arr); }
        arr.push(h);
      }
    }

    function assignHeadingAnchorsAndOutline(docHeadings = null, headingsSignature = null) {
      const outlineList = document.getElementById("outlineList");
      const outlineCount = document.getElementById("outlineCount");

      // Incremental precomputed full-document headings mode
      if (Array.isArray(docHeadings)) {
        syncPrecomputedHeadingsMap(docHeadings);

        // Sync hydrated headings in DOM immediately
        if (preview && preview.children) {
          let sharedReservedForSync = null;
          for (let bi = 0; bi < preview.children.length; bi++) {
            const blkEl = preview.children[bi];
            if (blkEl && blkEl.getAttribute && blkEl.getAttribute("data-hydrated") === "1") {
              if (currentDocHeadingsByBlock.has(bi) || (blkEl.querySelector && blkEl.querySelector("h1, h2, h3, h4, h5, h6"))) {
                if (!sharedReservedForSync) sharedReservedForSync = collectReservedAppIds();
                applyPrecomputedHeadingIdsToBlock(blkEl, bi, {
                  reservedAppIds: sharedReservedForSync,
                  outlineEntryById: cachedOutlineEntryById
                });
              }
            }
          }
        }

        // If heading list signature is unchanged and outline DOM is already built, update blockEl/headingEl refs only (0 DOM rebuild!)
        if (headingsSignature && headingsSignature === lastOutlineSignature && cachedOutlineEntries.length > 0 && outlineList && outlineList.children && outlineList.children.length > 0) {
          for (let i = 0; i < cachedOutlineEntries.length; i++) {
            const entry = cachedOutlineEntries[i];
            if (entry.blockIndex !== undefined && preview && preview.children) {
              const blkEl = preview.children[entry.blockIndex] || null;
              entry.blockEl = blkEl;
              if (blkEl && blkEl.getAttribute && blkEl.getAttribute("data-hydrated") === "1") {
                const found = blkEl.querySelector ? blkEl.querySelector(`#${typeof CSS !== "undefined" && CSS.escape ? CSS.escape(entry.id) : entry.id}`) : null;
                entry.headingEl = found || blkEl;
              } else {
                entry.headingEl = blkEl;
              }
            }
          }
          return;
        }

        lastOutlineSignature = headingsSignature || "";
        const curOutlineSeq = ++outlineBuildSeq;
        cachedOutlineEntries = [];
        cachedOutlineEntryById = new Map();
        cachedOutlineActiveEntry = null;
        const outlineItems = docHeadings.filter(h => h.level <= 4);

        if (outlineList && typeof outlineList.appendChild === "function") {
          outlineList.innerHTML = "";
          if (outlineCount) outlineCount.textContent = String(outlineItems.length);
          if (outlineItems.length === 0) {
            const empty = document.createElement("div");
            empty.className = "outline-empty";
            empty.textContent = "No headings found.";
            outlineList.appendChild(empty);
          } else {
            const useFrag = typeof document.createDocumentFragment === "function";
            const buildSlice = (fromIdx, toIdx) => {
              const targetContainer = useFrag ? document.createDocumentFragment() : outlineList;
              for (let i = fromIdx; i < toIdx; i++) {
                const item = outlineItems[i];
                const link = document.createElement("a");
                link.className = "outline-item level-" + item.level;
                link.href = "#" + item.id;
                link.textContent = item.text;
                link.title = item.text;
                link.setAttribute("data-target", item.id);
                link.onclick = function(e) {
                  e.preventDefault();
                  scrollToPreviewAnchor(item.id);
                };
                targetContainer.appendChild(link);
                const blkEl = preview && preview.children ? (preview.children[item.blockIndex] || null) : null;
                let hEl = null;
                if (blkEl && blkEl.getAttribute && blkEl.getAttribute("data-hydrated") === "1" && blkEl.querySelectorAll) {
                  const hs = blkEl.querySelectorAll("h1, h2, h3, h4, h5, h6");
                  for (let hi = 0; hi < hs.length; hi++) {
                    if (hs[hi].id === item.id) { hEl = hs[hi]; break; }
                  }
                }
                const entry = {
                  id: item.id,
                  blockIndex: item.blockIndex,
                  headingEl: hEl || blkEl,
                  blockEl: blkEl,
                  linkEl: link
                };
                cachedOutlineEntries.push(entry);
                cachedOutlineEntryById.set(entry.id, entry);
              }
              if (useFrag) outlineList.appendChild(targetContainer);
            };
            const IMMEDIATE_OUTLINE_LIMIT = 500;
            const firstBatchEnd = Math.min(outlineItems.length, IMMEDIATE_OUTLINE_LIMIT);
            buildSlice(0, firstBatchEnd);
            if (firstBatchEnd < outlineItems.length) {
              const sched = typeof requestAnimationFrame === "function" ? requestAnimationFrame : (fn => setTimeout(fn, 16));
              let cursor = firstBatchEnd;
              const pump = () => {
                if (curOutlineSeq !== outlineBuildSeq) return;
                const nextEnd = Math.min(outlineItems.length, cursor + 400);
                buildSlice(cursor, nextEnd);
                cursor = nextEnd;
                if (cursor < outlineItems.length) sched(pump);
              };
              sched(pump);
            }
          }
        }
        return;
      }

      // Direct DOM fallback mode (empty state, unit tests, non-incremental path)
      lastOutlineSignature = "";
      currentDocHeadings = [];
      currentDocHeadingsByBlock = new Map();
      cachedOutlineEntries = [];
      cachedOutlineEntryById = new Map();
      cachedOutlineActiveEntry = null;
      const slugCounts = Object.create(null);
      const outlineItems = [];
      const reservedAppIds = collectReservedAppIds();

      preview.querySelectorAll("h1, h2, h3, h4, h5, h6").forEach(function(h) {
        const rawText = (h.textContent || "").trim();
        let baseSlug = slugifyHeading(rawText) || "section";
        if (reservedAppIds.has(baseSlug)) {
          baseSlug = "section-" + baseSlug;
        }
        let slug = baseSlug;
        if (Object.prototype.hasOwnProperty.call(slugCounts, baseSlug)) {
          slugCounts[baseSlug] += 1;
          slug = baseSlug + "-" + slugCounts[baseSlug];
        } else {
          slugCounts[baseSlug] = 0;
        }
        while (reservedAppIds.has(slug)) {
          slugCounts[baseSlug] += 1;
          slug = baseSlug + "-" + slugCounts[baseSlug];
        }
        applyHeadingAnchor(h, slug);

        const level = Number(h.tagName.slice(1)) || 1;
        if (level <= 4) {
          outlineItems.push({ level, id: slug, text: rawText.replace(/\\\(|\\\)/g, ""), el: h });
        }
      });

      if (outlineList && typeof outlineList.appendChild === "function") {
        outlineList.innerHTML = "";
        if (outlineCount) outlineCount.textContent = String(outlineItems.length);
        if (outlineItems.length === 0) {
          const empty = document.createElement("div");
          empty.className = "outline-empty";
          empty.textContent = "No headings found.";
          outlineList.appendChild(empty);
        } else {
          const useFrag = typeof document.createDocumentFragment === "function";
          const targetContainer = useFrag ? document.createDocumentFragment() : outlineList;
          outlineItems.forEach(item => {
            const link = document.createElement("a");
            link.className = "outline-item level-" + item.level;
            link.href = "#" + item.id;
            link.textContent = item.text;
            link.title = item.text;
            link.setAttribute("data-target", item.id);
            link.onclick = function(e) {
              e.preventDefault();
              scrollToPreviewAnchor(item.id);
            };
            targetContainer.appendChild(link);
            const entry = { id: item.id, headingEl: item.el, linkEl: link };
            cachedOutlineEntries.push(entry);
            cachedOutlineEntryById.set(entry.id, entry);
          });
          if (useFrag) outlineList.appendChild(targetContainer);
        }
      }
    }

    function scrollToPreviewAnchor(rawId) {
      if (!rawId || !preview || !preview.querySelectorAll) return;
      let decoded = rawId;
      try { decoded = decodeURIComponent(rawId); } catch (e) {}

      // If target heading lives in an unhydrated lazy block, materialize it and its immediate viewport window
      if (currentDocHeadings.length > 0 && typeof ensureBlockHydratedSync === "function") {
        const lower = decoded.toLowerCase();
        const prefixed = "section-" + decoded;
        const lowerPrefixed = prefixed.toLowerCase();
        const metaMatch = currentDocHeadings.find(h =>
          h.id === decoded ||
          h.id.toLowerCase() === lower ||
          h.id === prefixed ||
          h.id.toLowerCase() === lowerPrefixed
        );
        if (metaMatch) {
          const winStart = Math.max(0, metaMatch.blockIndex - 1);
          const winEnd = Math.min(currentDocBlocks.length - 1, metaMatch.blockIndex + 8);
          const newlyHydrated = [];
          for (let bi = winStart; bi <= winEnd; bi++) {
            const el = preview && preview.children ? preview.children[bi] : null;
            const wasUnhydrated = Boolean(el && el.getAttribute && el.getAttribute("data-hydrated") === "0");
            const blkEl = ensureBlockHydratedSync(bi, true);
            if (blkEl && wasUnhydrated) newlyHydrated.push(blkEl);
          }
          if (newlyHydrated.length > 0 && typeof scheduleBackgroundBlockEnhancement === "function") {
            scheduleBackgroundBlockEnhancement(newlyHydrated, renderSequence);
          }
        }
      }

      const headings = Array.from(preview.querySelectorAll("h1, h2, h3, h4, h5, h6"));
      let target = headings.find(h => h.id === decoded) || null;
      if (!target) {
        const lower = decoded.toLowerCase();
        target = headings.find(h => (h.id || "").toLowerCase() === lower) || null;
      }
      if (!target) {
        const prefixed = "section-" + decoded;
        const lowerPrefixed = prefixed.toLowerCase();
        target = headings.find(h => h.id === prefixed || (h.id || "").toLowerCase() === lowerPrefixed) || null;
      }
      if (!target) {
        const byId = document.getElementById(decoded);
        if (byId && byId !== preview && typeof preview.contains === "function" && preview.contains(byId)) {
          target = byId;
        }
      }
      if (target) {
        scrollElementInPreview(target, "start");
      }
    }

    function toggleOutline(force) {
      const container = document.getElementById("previewContainer");
      const btn = document.getElementById("outlineBtn");
      if (!container || !container.classList) return;
      const open = force !== undefined ? force : !container.classList.contains("show-outline");
      container.classList.toggle("show-outline", open);
      if (btn && btn.classList) btn.classList.toggle("active", open);
      if (btn && typeof btn.setAttribute === "function") btn.setAttribute("aria-pressed", String(open));
      closeMoreMenu();
    }

    function getMermaidDiagramLabel(src) {
      const firstLine = (src || "").trim().split("\n")[0].trim().toLowerCase();
      if (/^(?:flowchart|graph)\b/.test(firstLine)) return "Mermaid • Flowchart";
      if (/^classdiagram\b/.test(firstLine)) return "Mermaid • Class Diagram";
      if (/^statediagram(?:-v2)?\b/.test(firstLine)) return "Mermaid • State Diagram";
      if (/^sequencediagram\b/.test(firstLine)) return "Mermaid • Sequence Diagram";
      if (/^erdiagram\b/.test(firstLine)) return "Mermaid • ER Diagram";
      if (/^gantt\b/.test(firstLine)) return "Mermaid • Gantt Chart";
      return "Mermaid Diagram";
    }

    let modalScale = 1;
    let modalPanX = 0;
    let modalPanY = 0;

    function applyDiagramTransform() {
      const contentEl = document.getElementById("diagramModalContent");
      const zoomLabel = document.getElementById("diagramZoomLabel");
      if (contentEl && contentEl.style) {
        contentEl.style.transform = `translate(${modalPanX}px, ${modalPanY}px) scale(${modalScale})`;
      }
      if (zoomLabel) zoomLabel.textContent = `${Math.round(modalScale * 100)}%`;
    }

    function resetDiagramTransform() {
      modalScale = 1;
      modalPanX = 0;
      modalPanY = 0;
      applyDiagramTransform();
    }

    function zoomDiagram(delta) {
      modalScale = Math.min(4, Math.max(0.3, Number((modalScale + delta).toFixed(2))));
      applyDiagramTransform();
    }

    function openDiagramModal(title, nodeHtmlOrEl) {
      const modal = document.getElementById("diagramModal");
      const titleEl = document.getElementById("diagramModalTitle");
      const contentEl = document.getElementById("diagramModalContent");
      if (!modal || !contentEl) return;
      hideDelayedTooltip();
      if (typeof document !== "undefined" && document.body && document.body.classList) {
        document.body.classList.add("diagram-modal-open");
      }
      if (titleEl) titleEl.textContent = title || "Diagram Preview";
      contentEl.innerHTML = "";
      if (nodeHtmlOrEl && typeof nodeHtmlOrEl === "object" && typeof contentEl.appendChild === "function") {
        contentEl.appendChild(nodeHtmlOrEl);
      } else {
        contentEl.innerHTML = typeof nodeHtmlOrEl === "string" ? nodeHtmlOrEl : "";
      }
      sanitizeRenderedSvgContainer(contentEl);
      rescopeSvgContainerIds(contentEl, "cp-mmd-modal-" + (++mermaidRenderCounter));
      resetDiagramTransform();
      if (modal.classList) modal.classList.add("open");
    }

    function closeDiagramModal() {
      const modal = document.getElementById("diagramModal");
      const contentEl = document.getElementById("diagramModalContent");
      if (modal && modal.classList) modal.classList.remove("open");
      if (typeof document !== "undefined" && document.body && document.body.classList) {
        document.body.classList.remove("diagram-modal-open");
      }
      if (contentEl) contentEl.innerHTML = "";
    }

    function setupDiagramModalInteractions() {
      const stage = document.getElementById("diagramModalStage");
      if (!stage || !stage.addEventListener) return;
      let dragging = false;
      let startX = 0;
      let startY = 0;
      stage.addEventListener("mousedown", e => {
        dragging = true;
        startX = e.clientX - modalPanX;
        startY = e.clientY - modalPanY;
      });
      if (window && window.addEventListener) {
        window.addEventListener("mousemove", e => {
          if (!dragging) return;
          modalPanX = e.clientX - startX;
          modalPanY = e.clientY - startY;
          applyDiagramTransform();
        });
        window.addEventListener("mouseup", () => { dragging = false; });
      }
      stage.addEventListener("wheel", e => {
        e.preventDefault();
        zoomDiagram(e.deltaY < 0 ? 0.15 : -0.15);
      }, { passive: false });
    }
    setupDiagramModalInteractions();

    async function renderMermaidDiagrams(expectedSequence, rootEl = preview, force = false) {
      const scope = rootEl || preview;
      if (!scope || typeof scope.querySelectorAll !== "function") return;
      const cards = Array.from(scope.querySelectorAll(force ? ".mermaid-card" : '.mermaid-card:not([data-mermaid-done="1"])'));
      if (!cards.length) return;
      if (!window.mermaid || typeof window.mermaid.render !== "function") {
        cards.forEach(c => c.setAttribute("data-view", "source"));
        return;
      }

      const isDark = document.body && document.body.classList && document.body.classList.contains("dark");
      try {
        window.mermaid.initialize({
          startOnLoad: false,
          securityLevel: "strict",
          theme: isDark ? "dark" : "default",
          fontFamily: "ui-sans-serif, -apple-system, BlinkMacSystemFont, 'SF Pro Text', sans-serif"
        });
      } catch (e) {}

      for (let i = 0; i < cards.length; i++) {
        if (expectedSequence !== undefined && expectedSequence !== renderSequence) return;
        const card = cards[i];
        const codeEl = card.querySelector(".mermaid-source code");
        const viewport = card.querySelector(".mermaid-viewport");
        const oldErr = card.querySelector(".mermaid-error-banner");
        if (oldErr) oldErr.remove();
        if (!codeEl || !viewport) continue;

        const src = (codeEl.textContent || "").trim();
        const renderId = "cp-mmd-" + (expectedSequence || 0) + "-" + i + "-" + (++mermaidRenderCounter) + "-" + Date.now();
        try {
          const out = await window.mermaid.render(renderId, src);
          if (expectedSequence !== undefined && expectedSequence !== renderSequence) return;
          const purifier = (typeof DOMPurify !== "undefined" && DOMPurify) || (typeof window !== "undefined" && window.DOMPurify);
          const purified = (purifier && typeof purifier.sanitize === "function")
            ? purifier.sanitize(out.svg, {
                USE_PROFILES: { svg: true, svgFilters: true, html: true },
                ADD_TAGS: ["foreignObject"],
                FORBID_TAGS: ["script", "iframe", "object", "embed", "form", "animate", "set", "animateMotion", "animateTransform"],
                FORBID_ATTR: ["name"]
              })
            : out.svg;
          const host = (typeof document !== "undefined" && typeof document.createElement === "function")
            ? document.createElement("div")
            : null;
          if (host && typeof host.querySelector === "function" && typeof viewport.appendChild === "function") {
            host.innerHTML = purified;
            sanitizeRenderedSvgContainer(host);
            const cleanSvg = host.querySelector("svg");
            if (!cleanSvg) throw new Error("Sanitized Mermaid SVG empty");
            viewport.innerHTML = "";
            viewport.appendChild(cleanSvg);
          } else {
            viewport.innerHTML = purified;
            sanitizeRenderedSvgContainer(viewport);
          }
          card.setAttribute("data-view", "svg");
          card.setAttribute("data-mermaid-done", "1");
        } catch (err) {
          const orphan = document.getElementById("d" + renderId) || document.getElementById(renderId);
          if (orphan) orphan.remove();
          if (expectedSequence !== undefined && expectedSequence !== renderSequence) return;
          const banner = document.createElement("div");
          banner.className = "mermaid-error-banner";
          banner.textContent = "Mermaid syntax error: " + (err && err.message ? err.message.split("\n")[0] : "Unable to render diagram");
          card.insertBefore(banner, viewport);
          card.setAttribute("data-view", "source");
          card.setAttribute("data-mermaid-done", "1");
        }
      }
    }

    function buildMermaidCard(pre, codeEl) {
      const src = (codeEl ? codeEl.textContent : pre.textContent) || "";
      const card = document.createElement("div");
      card.className = "mermaid-card";
      card.setAttribute("data-view", "svg");

      const header = document.createElement("div");
      header.className = "mermaid-header";

      const title = document.createElement("span");
      const labelText = getMermaidDiagramLabel(src);
      title.textContent = labelText;

      const actions = document.createElement("div");
      actions.className = "mermaid-actions";

      const viewBtn = document.createElement("button");
      viewBtn.textContent = "Source";
      viewBtn.onclick = function(e) {
        e.stopPropagation();
        const isSvg = card.getAttribute("data-view") === "svg";
        card.setAttribute("data-view", isSvg ? "source" : "svg");
        viewBtn.textContent = isSvg ? "Diagram" : "Source";
      };

      const copyBtn = document.createElement("button");
      copyBtn.textContent = "Copy";
      copyBtn.onclick = function(e) {
        e.stopPropagation();
        copyToClipboard(src);
        copyBtn.textContent = "Copied!";
        setTimeout(() => { copyBtn.textContent = "Copy"; }, 1500);
      };

      const svgBtn = document.createElement("button");
      svgBtn.textContent = "SVG";
      svgBtn.title = "Download SVG";
      svgBtn.onclick = function(e) {
        e.stopPropagation();
        const svgEl = viewport.querySelector("svg");
        if (!svgEl) {
          showToast("Diagram SVG is not rendered yet.");
          return;
        }
        const blob = new Blob([svgEl.outerHTML], { type: "image/svg+xml;charset=utf-8" });
        const url = URL.createObjectURL(blob);
        const a = document.createElement("a");
        a.href = url;
        a.download = "claritypad-diagram.svg";
        a.click();
        setTimeout(() => URL.revokeObjectURL(url), 1000);
      };

      const zoomBtn = document.createElement("button");
      zoomBtn.textContent = "Expand";
      zoomBtn.onclick = function(e) {
        e.stopPropagation();
        const svgEl = viewport.querySelector("svg");
        if (!svgEl) {
          showToast("Diagram SVG is not rendered yet.");
          return;
        }
        openDiagramModal(labelText, svgEl.outerHTML);
      };

      actions.appendChild(viewBtn);
      actions.appendChild(copyBtn);
      actions.appendChild(svgBtn);
      actions.appendChild(zoomBtn);
      header.appendChild(title);
      header.appendChild(actions);

      const viewport = document.createElement("div");
      viewport.className = "mermaid-viewport";
      viewport.textContent = "Rendering diagram...";

      pre.classList.add("mermaid-source");
      pre.parentNode.insertBefore(card, pre);
      card.appendChild(header);
      card.appendChild(viewport);
      card.appendChild(pre);
    }

    function enhancePreview(expectedSequence = renderSequence, rootEl = preview, skipOutline = false) {
      const scope = rootEl || preview;
      if (!scope || typeof scope.querySelectorAll !== "function") return;
      scope.querySelectorAll("table").forEach(function(table) {
        if (table.parentElement && table.parentElement.classList.contains("table-scroll")) return;
        const wrapper = document.createElement("div");
        wrapper.className = "table-scroll";
        table.classList.add("preview-table");
        table.parentNode.insertBefore(wrapper, table);
        wrapper.appendChild(table);
      });

      scope.querySelectorAll("a[href]").forEach(function(link) {
        const href = link.getAttribute("href") || "";
        if (href.startsWith("#")) {
          try {
            const decoded = decodeURIComponent(href);
            if (decoded !== href) link.setAttribute("href", decoded);
          } catch (e) {}
        } else if (/^https?:/i.test(href)) {
          link.target = "_blank";
          link.rel = "noopener noreferrer";
        }
      });

      scope.querySelectorAll("img").forEach(function(img) {
        if (typeof resolveLocalAssetOnImg === "function") resolveLocalAssetOnImg(img);
        img.onclick = function() {
          if (typeof resolveLocalAssetOnImg === "function") resolveLocalAssetOnImg(img);
          const rawSrc = typeof img.getAttribute === "function" ? (img.getAttribute("src") || "") : (img.src || "");
          if (!isSafeImageSrc(rawSrc)) {
            showToast("⚠️ Blocked unsafe image URL.");
            return;
          }
          if (typeof document !== "undefined" && typeof document.createElement === "function") {
            const modalImg = document.createElement("img");
            if (typeof modalImg.setAttribute === "function") {
              modalImg.setAttribute("src", rawSrc);
              modalImg.setAttribute("alt", img.alt || "");
            } else {
              modalImg.src = rawSrc;
              modalImg.alt = img.alt || "";
            }
            openDiagramModal(img.alt || "Image Preview", modalImg);
          }
        };
      });

      // Display math blocks with 1-click Copy LaTeX button
      scope.querySelectorAll(".math-display").forEach(function(el) {
        if (el.querySelector(".math-copy-btn")) return;
        const copyBtn = document.createElement("button");
        copyBtn.className = "math-copy-btn";
        copyBtn.textContent = "Copy LaTeX";
        copyBtn.title = "Copy raw LaTeX formula to clipboard";
        copyBtn.onclick = function(e) {
          e.stopPropagation();
          const tex = el.getAttribute("data-tex") || el.innerText;
          copyToClipboard(tex);
          copyBtn.textContent = "Copied!";
          setTimeout(() => { copyBtn.textContent = "Copy LaTeX"; }, 1500);
        };
        el.appendChild(copyBtn);
      });

      // GitHub / AI-style callouts & admonitions
      const CALLOUT_ICONS = {
        NOTE: '<svg class="ui-icon" viewBox="0 0 24 24" aria-hidden="true"><circle cx="12" cy="12" r="10"/><line x1="12" y1="16" x2="12" y2="12"/><line x1="12" y1="8" x2="12.01" y2="8"/></svg>',
        TIP: '<svg class="ui-icon" viewBox="0 0 24 24" aria-hidden="true"><path d="M9 18h6"/><path d="M10 22h4"/><path d="M15.09 14c.18-.98.65-1.74 1.41-2.5A4.65 4.65 0 0 0 18 8 6 6 0 0 0 6 8c0 1 .23 2.23 1.5 3.5A4.61 4.61 0 0 1 8.91 14"/></svg>',
        IMPORTANT: '<svg class="ui-icon" viewBox="0 0 24 24" aria-hidden="true"><path d="M12 2l3.09 6.26L22 9.27l-5 4.87 1.18 6.88L12 17.77l-6.18 3.25L7 14.14 2 9.27l6.91-1.01L12 2z"/></svg>',
        WARNING: '<svg class="ui-icon" viewBox="0 0 24 24" aria-hidden="true"><path d="M10.29 3.86L1.82 18a2 2 0 0 0 1.71 3h16.94a2 2 0 0 0 1.71-3L13.71 3.86a2 2 0 0 0-3.42 0z"/><line x1="12" y1="9" x2="12" y2="13"/><line x1="12" y1="17" x2="12.01" y2="17"/></svg>',
        CAUTION: '<svg class="ui-icon" viewBox="0 0 24 24" aria-hidden="true"><polygon points="7.86 2 16.14 2 22 7.86 22 16.14 16.14 22 7.86 22 2 16.14 2 7.86 7.86 2"/><line x1="12" y1="8" x2="12" y2="12"/><line x1="12" y1="16" x2="12.01" y2="16"/></svg>'
      };

      scope.querySelectorAll("blockquote").forEach(function(bq) {
        if (bq.classList.contains("callout")) return;
        const firstP = bq.firstElementChild && bq.firstElementChild.tagName === "P" ? bq.firstElementChild : null;
        if (!firstP) return;
        const m = firstP.innerHTML.match(/^\s*\[!(NOTE|TIP|IMPORTANT|WARNING|CAUTION)\]\s*(?:<br\s*\/?>)?([\s\S]*)$/i);
        if (m) {
          const type = m[1].toUpperCase();
          const rest = m[2];
          bq.classList.add("callout", "callout-" + type.toLowerCase(), "liquid-glass");

          const header = document.createElement("div");
          header.className = "callout-header";
          header.innerHTML = '<span class="callout-icon">' + (CALLOUT_ICONS[type] || CALLOUT_ICONS.NOTE) + '</span><span class="callout-title">' + type + '</span>';

          if (rest.trim()) {
            firstP.innerHTML = rest;
          } else {
            firstP.remove();
          }
          bq.insertBefore(header, bq.firstChild);
        }
      });

      scope.querySelectorAll(".think-summary > span:first-child").forEach(function(span) {
        if (!span.querySelector(".ui-icon")) {
          span.innerHTML = '<svg class="ui-icon" viewBox="0 0 24 24" aria-hidden="true"><circle cx="12" cy="12" r="9"/><path d="M9.5 9a2.5 2.5 0 0 1 5 0c0 1.5-2.5 2-2.5 3.5"/><line x1="12" y1="16.5" x2="12.01" y2="16.5"/></svg><span>' + escapeHtml((span.textContent || "").trim()) + '</span>';
        }
      });

      // Code blocks & Mermaid diagrams
      const HLJS_IMMEDIATE_LIMIT = 12;
      const HLJS_BATCH_SIZE = 12;
      const deferredCodeBlocks = [];
      let hljsCount = 0;

      scope.querySelectorAll("pre").forEach(function(pre) {
        if (pre.parentElement && (pre.parentElement.classList.contains("code-block-wrapper") || pre.parentElement.classList.contains("mermaid-card"))) return;
        const codeEl = pre.querySelector("code");
        const classStr = codeEl ? (codeEl.className || "") : "";
        if (/\blanguage-mermaid\b/i.test(classStr)) {
          buildMermaidCard(pre, codeEl);
          return;
        }

        const langMatch = classStr.match(/language-([a-z0-9_-]+)/i);
        const langName = langMatch ? langMatch[1] : "code";

        if (codeEl && window.hljs && typeof window.hljs.highlightElement === "function") {
          if (hljsCount < HLJS_IMMEDIATE_LIMIT) {
            try { window.hljs.highlightElement(codeEl); } catch (e) {}
          } else {
            deferredCodeBlocks.push(codeEl);
          }
          hljsCount++;
        }

        const wrapper = document.createElement("div");
        wrapper.className = "code-block-wrapper";

        const header = document.createElement("div");
        header.className = "code-header";

        const title = document.createElement("span");
        title.textContent = langName;

        const copyBtn = document.createElement("button");
        copyBtn.className = "code-copy-btn";
        copyBtn.textContent = "Copy";
        copyBtn.onclick = function() {
          const codeText = codeEl ? codeEl.innerText : pre.innerText;
          copyToClipboard(codeText);
          copyBtn.textContent = "Copied!";
          setTimeout(() => { copyBtn.textContent = "Copy"; }, 1500);
        };

        header.appendChild(title);
        header.appendChild(copyBtn);

        pre.parentNode.insertBefore(wrapper, pre);
        wrapper.appendChild(header);
        wrapper.appendChild(pre);
      });

      if (!skipOutline) {
        assignHeadingAnchorsAndOutline();
      }

      if (deferredCodeBlocks.length > 0 && window.hljs && typeof window.hljs.highlightElement === "function") {
        const scheduleSlice = typeof window !== "undefined" && typeof window.requestAnimationFrame === "function"
          ? fn => window.requestAnimationFrame(fn)
          : fn => setTimeout(fn, 0);
        let hljsCursor = 0;
        let highlightedAnyDeferred = false;
        const processHighlightBatch = () => {
          if (expectedSequence !== renderSequence) return;
          const limit = Math.min(hljsCursor + HLJS_BATCH_SIZE, deferredCodeBlocks.length);
          for (; hljsCursor < limit; hljsCursor++) {
            const el = deferredCodeBlocks[hljsCursor];
            if (!el || el.isConnected === false) continue;
            try {
              window.hljs.highlightElement(el);
              highlightedAnyDeferred = true;
            } catch (e) {}
          }
          if (hljsCursor < deferredCodeBlocks.length && expectedSequence === renderSequence) {
            scheduleSlice(processHighlightBatch);
          } else if (expectedSequence === renderSequence && highlightedAnyDeferred) {
            const findBarEl = document.getElementById("findBar");
            const findInputEl = document.getElementById("findInput");
            if (findBarEl && findBarEl.classList && findBarEl.classList.contains("open") && findInputEl && (findInputEl.value || "").trim()) {
              runFindInPreview(findInputEl.value, false);
            }
          }
        };
        scheduleSlice(processHighlightBatch);
      }
    }

    let renderSequence = 0;
    let storageWarned = false;
    let lastStorageError = null;

    function safeGetStorage(key, fallback = null) {
      try {
        return localStorage.getItem(key);
      } catch (e) {
        return fallback;
      }
    }

    function safeSetStorage(key, value) {
      lastStorageError = null;
      try {
        localStorage.setItem(key, value);
        return true;
      } catch (e) {
        lastStorageError = e;
        return false;
      }
    }

    function safeRemoveStorage(key) {
      try {
        if (typeof localStorage !== "undefined" && typeof localStorage.removeItem === "function") {
          localStorage.removeItem(key);
          return true;
        }
        return false;
      } catch (e) {
        return false;
      }
    }

    function isQuotaExceededError(err) {
      return Boolean(
        err && (
          err.name === "QuotaExceededError" ||
          err.name === "NS_ERROR_DOM_QUOTA_REACHED" ||
          err.code === 22 ||
          err.code === 1014
        )
      );
    }

    function notifyStorageQuotaOnce() {
      if (!storageWarned) {
        storageWarned = true;
        showToast("⚠️ Document exceeds browser autosave quota; export changes before closing.", 4500);
      }
    }

    // =========================================================================
    // INDEXEDDB STORAGE ENGINE & METADATA HELPERS (ClarityPad Faz 1)
    // =========================================================================
    const CLARITY_DB_NAME = "claritypad_db";
    const CLARITY_DB_VERSION = 2;
    const CLARITY_STORES = {
      META: "meta",
      NOTES: "notes",
      CONTENTS: "contents",
      HANDLES: "handles",
      BACKUP_STATE: "backupState",
      SECRETS: "secrets",
      SHARED_BASE: "sharedBase"
    };

    let storageBackend = "localStorage";
    let storagePersisted = null;
    let storageEstimateCache = { usage: 0, quota: 0, available: false };
    const pendingIdbOps = new Set();
    const noteContentCache = new Map();
    let noteContentCacheBytes = 0;
    const MAX_CONTENT_CACHE_ENTRIES = 24;
    const MAX_CONTENT_CACHE_BYTES = 32 * 1024 * 1024;
    const utf8Encoder = (typeof TextEncoder !== "undefined") ? new TextEncoder() : null;

    function utf8ByteLength(str) {
      const s = String(str == null ? "" : str);
      if (!s) return 0;
      if (utf8Encoder) return utf8Encoder.encode(s).byteLength;
      let bytes = 0;
      for (let i = 0; i < s.length; i++) {
        const c = s.charCodeAt(i);
        if (c < 0x80) bytes += 1;
        else if (c < 0x800) bytes += 2;
        else if (c >= 0xd800 && c <= 0xdbff) { bytes += 4; i++; }
        else bytes += 3;
      }
      return bytes;
    }

    function computeFastHash(str) {
      const s = String(str == null ? "" : str);
      let h1 = 0x811c9dc5;
      let h2 = 0x9e3779b1;
      for (let i = 0; i < s.length; i++) {
        const ch = s.charCodeAt(i);
        h1 ^= ch;
        h1 = Math.imul(h1, 0x01000193);
        h2 ^= (ch ^ (i & 0xff));
        h2 = Math.imul(h2, 0x85ebca6b);
      }
      h1 ^= h1 >>> 16;
      h2 ^= h2 >>> 13;
      return (h1 >>> 0).toString(16).padStart(8, "0") + (h2 >>> 0).toString(16).padStart(8, "0");
    }

    function extractSearchExcerpt(content, maxChars = 4000) {
      const s = String(content == null ? "" : content);
      if (!s) return "";
      const slice = s.length > maxChars ? s.slice(0, maxChars) : s;
      return slice.replace(/\s+/g, " ").trim();
    }

    function enrichNoteMeta(note, content) {
      if (!note) return note;
      const text = String(content == null ? "" : content);
      note.size = utf8ByteLength(text);
      note.hash = computeFastHash(text);
      note.snippet = extractSnippetFromContent(text, note.title);
      note.searchText = (String(note.title || "") + "\n" + extractSearchExcerpt(text, 4000)).toLowerCase();
      return note;
    }

    function cacheNoteContent(noteId, text) {
      if (!noteId) return;
      const str = String(text == null ? "" : text);
      const byteSize = str.length * 2;
      if (noteContentCache.has(noteId)) {
        const prev = noteContentCache.get(noteId);
        noteContentCacheBytes = Math.max(0, noteContentCacheBytes - (prev ? prev.length * 2 : 0));
        noteContentCache.delete(noteId);
      }
      noteContentCache.set(noteId, str);
      noteContentCacheBytes += byteSize;

      const activeId = workspaceState ? workspaceState.activeNoteId : null;
      if (noteContentCache.size > MAX_CONTENT_CACHE_ENTRIES || noteContentCacheBytes > MAX_CONTENT_CACHE_BYTES) {
        for (const [k, v] of Array.from(noteContentCache.entries())) {
          if (noteContentCache.size <= MAX_CONTENT_CACHE_ENTRIES && noteContentCacheBytes <= MAX_CONTENT_CACHE_BYTES) break;
          if (k === activeId || k === noteId) continue;
          noteContentCache.delete(k);
          noteContentCacheBytes = Math.max(0, noteContentCacheBytes - (v ? v.length * 2 : 0));
        }
      }
    }

    function evictNoteContent(noteId) {
      if (!noteId || !noteContentCache.has(noteId)) return;
      const prev = noteContentCache.get(noteId);
      noteContentCache.delete(noteId);
      noteContentCacheBytes = Math.max(0, noteContentCacheBytes - (prev ? prev.length * 2 : 0));
    }

    function clearNoteContentCache() {
      noteContentCache.clear();
      noteContentCacheBytes = 0;
    }

    function trackIdbOp(promise) {
      if (!promise || typeof promise.then !== "function") return promise;
      pendingIdbOps.add(promise);
      const settled = promise.then(
        val => { pendingIdbOps.delete(promise); return val; },
        err => { pendingIdbOps.delete(promise); return null; }
      );
      return settled;
    }

    async function flushPendingIdbWrites() {
      while (pendingIdbOps.size > 0) {
        const snapshot = Array.from(pendingIdbOps);
        await Promise.allSettled(snapshot);
      }
    }

    function formatStorageBytes(bytes) {
      const n = Number(bytes) || 0;
      if (n < 1024) return `${n} B`;
      if (n < 1024 * 1024) return `${(n / 1024).toFixed(1)} KB`;
      if (n < 1024 * 1024 * 1024) return `${(n / (1024 * 1024)).toFixed(1)} MB`;
      return `${(n / (1024 * 1024 * 1024)).toFixed(2)} GB`;
    }

    function createClarityIndexedDb() {
      let db = null;
      let openPromise = null;

      function reqToPromise(req) {
        return new Promise((resolve, reject) => {
          req.onsuccess = () => resolve(req.result);
          req.onerror = () => reject(req.error || new Error("IndexedDB request failed"));
        });
      }

      function txToPromise(tx) {
        return new Promise((resolve, reject) => {
          tx.oncomplete = () => resolve(true);
          tx.onabort = () => reject(tx.error || new DOMException("IndexedDB transaction aborted", "AbortError"));
          tx.onerror = () => reject(tx.error || new Error("IndexedDB transaction failed"));
        });
      }

      function open() {
        if (db) return Promise.resolve(db);
        if (openPromise) return openPromise;
        const idbFactory = (typeof indexedDB !== "undefined" && indexedDB)
          ? indexedDB
          : (typeof window !== "undefined" && window.indexedDB ? window.indexedDB : null);
        if (!idbFactory || typeof idbFactory.open !== "function") {
          return Promise.reject(new Error("IndexedDB is not available"));
        }
        openPromise = new Promise((resolve, reject) => {
          let req;
          try {
            req = idbFactory.open(CLARITY_DB_NAME, CLARITY_DB_VERSION);
          } catch (err) {
            openPromise = null;
            reject(err);
            return;
          }
          req.onupgradeneeded = (ev) => {
            const d = ev.target.result;
            if (!d.objectStoreNames.contains(CLARITY_STORES.META)) {
              d.createObjectStore(CLARITY_STORES.META, { keyPath: "key" });
            }
            if (!d.objectStoreNames.contains(CLARITY_STORES.NOTES)) {
              const ns = d.createObjectStore(CLARITY_STORES.NOTES, { keyPath: "id" });
              if (typeof ns.createIndex === "function") {
                ns.createIndex("folderId", "folderId", { unique: false });
                ns.createIndex("updatedAt", "updatedAt", { unique: false });
              }
            }
            if (!d.objectStoreNames.contains(CLARITY_STORES.CONTENTS)) {
              d.createObjectStore(CLARITY_STORES.CONTENTS, { keyPath: "id" });
            }
            if (!d.objectStoreNames.contains(CLARITY_STORES.HANDLES)) {
              d.createObjectStore(CLARITY_STORES.HANDLES, { keyPath: "key" });
            }
            if (!d.objectStoreNames.contains(CLARITY_STORES.BACKUP_STATE)) {
              d.createObjectStore(CLARITY_STORES.BACKUP_STATE, { keyPath: "key" });
            }
            if (!d.objectStoreNames.contains(CLARITY_STORES.SECRETS)) {
              d.createObjectStore(CLARITY_STORES.SECRETS, { keyPath: "key" });
            }
            if (!d.objectStoreNames.contains(CLARITY_STORES.SHARED_BASE)) {
              d.createObjectStore(CLARITY_STORES.SHARED_BASE, { keyPath: "sha" });
            }
          };
          req.onsuccess = () => {
            db = req.result;
            db.onversionchange = () => {
              try { db.close(); } catch (e) {}
              db = null;
              openPromise = null;
            };
            resolve(db);
          };
          req.onerror = () => {
            openPromise = null;
            reject(req.error || new Error("Failed to open IndexedDB"));
          };
          req.onblocked = () => {
            openPromise = null;
            reject(new Error("IndexedDB open blocked by another tab"));
          };
        });
        return openPromise;
      }

      async function getMeta(key) {
        const d = await open();
        const tx = d.transaction([CLARITY_STORES.META], "readonly");
        return reqToPromise(tx.objectStore(CLARITY_STORES.META).get(key));
      }

      async function putMeta(record) {
        const d = await open();
        const tx = d.transaction([CLARITY_STORES.META], "readwrite");
        tx.objectStore(CLARITY_STORES.META).put(record);
        return txToPromise(tx);
      }

      async function getAllNotesMeta() {
        const d = await open();
        const tx = d.transaction([CLARITY_STORES.NOTES], "readonly");
        const res = await reqToPromise(tx.objectStore(CLARITY_STORES.NOTES).getAll());
        return Array.isArray(res) ? res : [];
      }

      async function putNotesMetaBatch(notesList) {
        if (!Array.isArray(notesList) || notesList.length === 0) return true;
        const d = await open();
        const tx = d.transaction([CLARITY_STORES.NOTES], "readwrite");
        const store = tx.objectStore(CLARITY_STORES.NOTES);
        for (const n of notesList) {
          if (n && n.id) store.put({ ...n });
        }
        return txToPromise(tx);
      }

      async function getContent(id) {
        const d = await open();
        const tx = d.transaction([CLARITY_STORES.CONTENTS], "readonly");
        const rec = await reqToPromise(tx.objectStore(CLARITY_STORES.CONTENTS).get(id));
        return rec && typeof rec.content === "string" ? rec.content : null;
      }

      async function getContentsBatch(ids) {
        const out = {};
        if (!Array.isArray(ids) || ids.length === 0) return out;
        const d = await open();
        const tx = d.transaction([CLARITY_STORES.CONTENTS], "readonly");
        const store = tx.objectStore(CLARITY_STORES.CONTENTS);
        await Promise.all(ids.map(id => reqToPromise(store.get(id)).then(rec => {
          out[id] = rec && typeof rec.content === "string" ? rec.content : "";
        })));
        return out;
      }

      async function putNoteAndContent(note, content, workspaceMetaRecord = null) {
        const d = await open();
        const stores = workspaceMetaRecord
          ? [CLARITY_STORES.META, CLARITY_STORES.NOTES, CLARITY_STORES.CONTENTS]
          : [CLARITY_STORES.NOTES, CLARITY_STORES.CONTENTS];
        const tx = d.transaction(stores, "readwrite");
        if (workspaceMetaRecord) tx.objectStore(CLARITY_STORES.META).put(workspaceMetaRecord);
        if (note && note.id) tx.objectStore(CLARITY_STORES.NOTES).put({ ...note });
        tx.objectStore(CLARITY_STORES.CONTENTS).put({ id: note.id, content: String(content == null ? "" : content) });
        return txToPromise(tx);
      }

      async function putNotesAndContentsBatch(entries, workspaceMetaRecord = null) {
        const d = await open();
        const stores = workspaceMetaRecord
          ? [CLARITY_STORES.META, CLARITY_STORES.NOTES, CLARITY_STORES.CONTENTS]
          : [CLARITY_STORES.NOTES, CLARITY_STORES.CONTENTS];
        const tx = d.transaction(stores, "readwrite");
        if (workspaceMetaRecord) tx.objectStore(CLARITY_STORES.META).put(workspaceMetaRecord);
        const notesStore = tx.objectStore(CLARITY_STORES.NOTES);
        const contentsStore = tx.objectStore(CLARITY_STORES.CONTENTS);
        for (const entry of entries) {
          if (!entry || !entry.note || !entry.note.id) continue;
          notesStore.put({ ...entry.note });
          contentsStore.put({ id: entry.note.id, content: String(entry.content == null ? "" : entry.content) });
        }
        return txToPromise(tx);
      }

      async function deleteNotesAndContentsBatch(ids, workspaceMetaRecord = null, updatedNotes = []) {
        const d = await open();
        const stores = workspaceMetaRecord
          ? [CLARITY_STORES.META, CLARITY_STORES.NOTES, CLARITY_STORES.CONTENTS]
          : [CLARITY_STORES.NOTES, CLARITY_STORES.CONTENTS];
        const tx = d.transaction(stores, "readwrite");
        if (workspaceMetaRecord) tx.objectStore(CLARITY_STORES.META).put(workspaceMetaRecord);
        const notesStore = tx.objectStore(CLARITY_STORES.NOTES);
        const contentsStore = tx.objectStore(CLARITY_STORES.CONTENTS);
        for (const id of ids) {
          notesStore.delete(id);
          contentsStore.delete(id);
        }
        for (const n of updatedNotes) {
          if (n && n.id) notesStore.put({ ...n });
        }
        return txToPromise(tx);
      }

      async function getHandle(key) {
        const d = await open();
        const tx = d.transaction([CLARITY_STORES.HANDLES], "readonly");
        return reqToPromise(tx.objectStore(CLARITY_STORES.HANDLES).get(key));
      }

      async function putHandle(key, handle, label = "") {
        const d = await open();
        const tx = d.transaction([CLARITY_STORES.HANDLES], "readwrite");
        tx.objectStore(CLARITY_STORES.HANDLES).put({ key, handle, label, updatedAt: Date.now() });
        return txToPromise(tx);
      }

      async function deleteHandle(key) {
        const d = await open();
        const tx = d.transaction([CLARITY_STORES.HANDLES], "readwrite");
        tx.objectStore(CLARITY_STORES.HANDLES).delete(key);
        return txToPromise(tx);
      }

      async function getBackupState(key) {
        const d = await open();
        const tx = d.transaction([CLARITY_STORES.BACKUP_STATE], "readonly");
        const rec = await reqToPromise(tx.objectStore(CLARITY_STORES.BACKUP_STATE).get(key));
        return rec ? rec.value : null;
      }

      async function putBackupState(key, value) {
        const d = await open();
        const tx = d.transaction([CLARITY_STORES.BACKUP_STATE], "readwrite");
        tx.objectStore(CLARITY_STORES.BACKUP_STATE).put({ key, value, updatedAt: Date.now() });
        return txToPromise(tx);
      }

      async function getSecret(key) {
        const d = await open();
        if (d.objectStoreNames && typeof d.objectStoreNames.contains === "function" && !d.objectStoreNames.contains(CLARITY_STORES.SECRETS)) {
          return null;
        }
        const tx = d.transaction([CLARITY_STORES.SECRETS], "readonly");
        const rec = await reqToPromise(tx.objectStore(CLARITY_STORES.SECRETS).get(key));
        return rec ? rec.value : null;
      }

      async function putSecret(key, value) {
        const d = await open();
        if (d.objectStoreNames && typeof d.objectStoreNames.contains === "function" && !d.objectStoreNames.contains(CLARITY_STORES.SECRETS)) {
          return false;
        }
        const tx = d.transaction([CLARITY_STORES.SECRETS], "readwrite");
        tx.objectStore(CLARITY_STORES.SECRETS).put({ key, value, updatedAt: Date.now() });
        return txToPromise(tx);
      }

      async function deleteSecret(key) {
        const d = await open();
        if (d.objectStoreNames && typeof d.objectStoreNames.contains === "function" && !d.objectStoreNames.contains(CLARITY_STORES.SECRETS)) {
          return true;
        }
        const tx = d.transaction([CLARITY_STORES.SECRETS], "readwrite");
        tx.objectStore(CLARITY_STORES.SECRETS).delete(key);
        return txToPromise(tx);
      }

      async function getSharedBase(sha) {
        const d = await open();
        if (d.objectStoreNames && typeof d.objectStoreNames.contains === "function" && !d.objectStoreNames.contains(CLARITY_STORES.SHARED_BASE)) {
          return null;
        }
        const tx = d.transaction([CLARITY_STORES.SHARED_BASE], "readonly");
        const rec = await reqToPromise(tx.objectStore(CLARITY_STORES.SHARED_BASE).get(sha));
        return rec && typeof rec.content === "string" ? rec.content : null;
      }

      async function putSharedBase(sha, content) {
        const d = await open();
        if (d.objectStoreNames && typeof d.objectStoreNames.contains === "function" && !d.objectStoreNames.contains(CLARITY_STORES.SHARED_BASE)) {
          return false;
        }
        const tx = d.transaction([CLARITY_STORES.SHARED_BASE], "readwrite");
        tx.objectStore(CLARITY_STORES.SHARED_BASE).put({ sha: String(sha), content: String(content == null ? "" : content), updatedAt: Date.now() });
        return txToPromise(tx);
      }

      async function putSharedBasesBatch(entries) {
        if (!Array.isArray(entries) || entries.length === 0) return true;
        const d = await open();
        if (d.objectStoreNames && typeof d.objectStoreNames.contains === "function" && !d.objectStoreNames.contains(CLARITY_STORES.SHARED_BASE)) {
          return false;
        }
        const tx = d.transaction([CLARITY_STORES.SHARED_BASE], "readwrite");
        const store = tx.objectStore(CLARITY_STORES.SHARED_BASE);
        const now = Date.now();
        for (const e of entries) {
          if (e && e.sha) store.put({ sha: String(e.sha), content: String(e.content == null ? "" : e.content), updatedAt: now });
        }
        return txToPromise(tx);
      }

      async function getAllSharedBases() {
        const d = await open();
        if (d.objectStoreNames && typeof d.objectStoreNames.contains === "function" && !d.objectStoreNames.contains(CLARITY_STORES.SHARED_BASE)) {
          return [];
        }
        const tx = d.transaction([CLARITY_STORES.SHARED_BASE], "readonly");
        const res = await reqToPromise(tx.objectStore(CLARITY_STORES.SHARED_BASE).getAll());
        return Array.isArray(res) ? res : [];
      }

      async function deleteSharedBases(shas) {
        if (!Array.isArray(shas) || shas.length === 0) return true;
        const d = await open();
        if (d.objectStoreNames && typeof d.objectStoreNames.contains === "function" && !d.objectStoreNames.contains(CLARITY_STORES.SHARED_BASE)) {
          return true;
        }
        const tx = d.transaction([CLARITY_STORES.SHARED_BASE], "readwrite");
        const store = tx.objectStore(CLARITY_STORES.SHARED_BASE);
        for (const sha of shas) {
          if (sha) store.delete(sha);
        }
        return txToPromise(tx);
      }

      async function clearWorkspaceStores() {
        const d = await open();
        const tx = d.transaction([CLARITY_STORES.META, CLARITY_STORES.NOTES, CLARITY_STORES.CONTENTS], "readwrite");
        tx.objectStore(CLARITY_STORES.NOTES).clear();
        tx.objectStore(CLARITY_STORES.CONTENTS).clear();
        return txToPromise(tx);
      }

      return {
        open,
        isOpen: () => Boolean(db),
        close: () => { if (db) { try { db.close(); } catch (e) {} db = null; openPromise = null; } },
        getMeta,
        putMeta,
        getAllNotesMeta,
        putNotesMetaBatch,
        getContent,
        getContentsBatch,
        putNoteAndContent,
        putNotesAndContentsBatch,
        deleteNotesAndContentsBatch,
        getHandle,
        putHandle,
        deleteHandle,
        getBackupState,
        putBackupState,
        getSecret,
        putSecret,
        deleteSecret,
        getSharedBase,
        putSharedBase,
        putSharedBasesBatch,
        getAllSharedBases,
        deleteSharedBases,
        clearWorkspaceStores
      };
    }

    const clarityDb = createClarityIndexedDb();

    function isIdbActive() {
      return storageBackend === "indexeddb" && clarityDb.isOpen();
    }

    function buildWorkspaceMetaRecord() {
      return {
        key: "workspace",
        version: 2,
        activeFolderId: workspaceState.activeFolderId,
        activeNoteId: workspaceState.activeNoteId,
        ui: workspaceState.ui ? { ...workspaceState.ui } : { sidebarOpen: true, sidebarView: "folder", mathAlignMode: "left", strictMarkdownMode: true, readingOnly: false },
        folders: Array.isArray(workspaceState.folders) ? workspaceState.folders.map(f => ({ ...f })) : [],
        updatedAt: Date.now()
      };
    }

    async function refreshStorageEstimate(showSummaryToast = false) {
      const valueEl = document.getElementById("storageEstimateValue");
      const btnEl = document.getElementById("storageInfoBtn");
      if (!isIdbActive()) {
        if (valueEl) valueEl.textContent = "localStorage";
        if (btnEl) btnEl.title = "localStorage fallback mode (~5–10 MB browser limit)";
        if (showSummaryToast) {
          showToast("Storage: localStorage fallback (~5–10 MB limit).", 3200);
          closeMoreMenu();
        }
        return { backend: "localStorage", usage: 0, quota: 0, persisted: false };
      }
      let usage = 0;
      let quota = 0;
      let hasEstimate = false;
      try {
        if (typeof navigator !== "undefined" && navigator.storage && typeof navigator.storage.estimate === "function") {
          const est = await navigator.storage.estimate();
          usage = Number(est && est.usage) || 0;
          quota = Number(est && est.quota) || 0;
          hasEstimate = true;
          storageEstimateCache = { usage, quota, available: true };
        }
      } catch (e) {}
      const remaining = Math.max(0, quota - usage);
      const persistLabel = storagePersisted === true ? "Persistent" : (storagePersisted === false ? "Best-effort" : "IndexedDB");
      if (valueEl) {
        valueEl.textContent = hasEstimate && quota > 0
          ? `${formatStorageBytes(usage)} / ${formatStorageBytes(quota)}`
          : "IndexedDB";
      }
      if (btnEl) {
        btnEl.title = hasEstimate && quota > 0
          ? `IndexedDB (${persistLabel}) · Used ${formatStorageBytes(usage)} · Free ${formatStorageBytes(remaining)}`
          : `IndexedDB (${persistLabel})`;
      }
      if (showSummaryToast) {
        const msg = hasEstimate && quota > 0
          ? `Storage (${persistLabel}): ${formatStorageBytes(usage)} used, ${formatStorageBytes(remaining)} available.`
          : `Storage: IndexedDB (${persistLabel}).`;
        showToast(msg, 3600);
        closeMoreMenu();
      }
      return { backend: "indexeddb", usage, quota, remaining, persisted: storagePersisted };
    }

    if (typeof window !== "undefined") {
      window.__clarityStorageBackend = storageBackend;
      window.__clarityPadReady = false;
      window.__waitStorageIdle = flushPendingIdbWrites;
      window.__clarityDb = clarityDb;
    }

    // =========================================================================
    // WORKSPACE STORAGE & STATE ENGINE (ClarityPad v6.0 — F2 & F3)
    // =========================================================================
    const WORKSPACE_STORAGE_KEY = "clarityPadWorkspace";
    const NOTE_CONTENT_PREFIX = "clarityPadNote_";
    const LEGACY_TEXT_KEY = "clarityPadText";

    let __idSeq = 0;
    let activeSelectionSequence = 0;
    let lastWorkspaceUndo = null;
    let lastClearedContent = "";
    let lastClearedNoteId = null;
    let lastClearedFileName = "";
    let lastClearedNoteTitle = "";
    let lastClearedNoteTitleManual = false;
    const volatileNoteContents = new Map();
    const DEFAULT_NOTE_TITLE = "New Note";
    let librarySearchQuery = "";
    let libraryNoteFilter = "all";

    function getLibraryNoteFilter() {
      return libraryNoteFilter;
    }

    function setLibraryNoteFilter(nextFilter) {
      libraryNoteFilter = (nextFilter === "unread" || nextFilter === "conflicts") ? nextFilter : "all";
      renderLibrarySidebar();
      return libraryNoteFilter;
    }

    function syncLibraryFilterChips(unreadCount, conflictCount, spacesActive) {
      const chipsEl = typeof document !== "undefined" && typeof document.getElementById === "function"
        ? document.getElementById("libraryFilterChips")
        : null;
      if (!chipsEl) return;
      const showChips = Boolean(spacesActive && (unreadCount > 0 || conflictCount > 0));
      chipsEl.hidden = !showChips;
      if (chipsEl.style) chipsEl.style.display = showChips ? "" : "none";
      const defs = [
        ["filterChipAll", "all", "filterAll"],
        ["filterChipUnread", "unread", "filterUnread"],
        ["filterChipConflicts", "conflicts", "filterConflicts"]
      ];
      for (let i = 0; i < defs.length; i++) {
        const [id, key, i18nKey] = defs[i];
        const btn = document.getElementById(id);
        if (!btn) continue;
        const active = libraryNoteFilter === key;
        if (btn.classList && typeof btn.classList.toggle === "function") {
          btn.classList.toggle("active", active);
        }
        if (typeof btn.setAttribute === "function") {
          btn.setAttribute("aria-pressed", String(active));
        }
        if (typeof t === "function") btn.textContent = t(i18nKey);
      }
    }
    const noteSummaryCache = new Map();
    let workspaceState = {
      version: 1,
      activeFolderId: null,
      activeNoteId: null,
      ui: { sidebarOpen: true, sidebarView: "folder", mathAlignMode: "left", strictMarkdownMode: true, readingOnly: false },
      folders: [],
      notes: []
    };

    function generateId(prefix = "id") {
      __idSeq = (__idSeq + 1) % 1000000;
      const cleanPrefix = String(prefix || "id").replace(/[^a-zA-Z0-9_-]/g, "") || "id";
      try {
        if (typeof window !== "undefined" && window.crypto && typeof window.crypto.randomUUID === "function") {
          return `${cleanPrefix}_${window.crypto.randomUUID().replace(/-/g, "").slice(0, 12)}`;
        }
      } catch (e) {}
      return `${cleanPrefix}_${Date.now().toString(36)}_${__idSeq.toString(36)}${Math.random().toString(36).slice(2, 8)}`;
    }

    function stripInlineMarkdownForTitle(line) {
      return String(line || "")
        .replace(/!\[([^\]]*)\]\([^)]*\)/g, "$1")
        .replace(/\[([^\]]+)\]\([^)]*\)/g, "$1")
        .replace(/`([^`]*)`/g, "$1")
        .replace(/\*\*([^*]+)\*\*/g, "$1")
        .replace(/__([^_]+)__/g, "$1")
        .replace(/(^|\s)\*([^*]+)\*(?=\s|$|[.,!?;:])/g, "$1$2")
        .replace(/~~([^~]+)~~/g, "$1")
        .replace(/<\/?think>/gi, "")
        .replace(/[*`~]/g, "")
        .trim();
    }

    function _collectContentSummaryLines(raw, maxLines = 4, allowFallback = true) {
      const lines = String(raw || "").split("\n");
      const result = [];
      let firstFallback = "";
      for (let i = 0; i < lines.length; i++) {
        let line = lines[i].trim();
        if (!line) continue;

        if (/^<\/?think>$/i.test(line) || /^-{3,}$/.test(line)) {
          continue;
        }
        const fenceOpener = line.match(/^(?:```+|~~~+)\s*([A-Za-z0-9_-]*)\s*$/);
        if (fenceOpener) {
          if (!firstFallback && fenceOpener[1]) {
            firstFallback = fenceOpener[1];
          }
          continue;
        }
        if (/^(?:```+|~~~+)\s*$/.test(line)) {
          continue;
        }

        line = line
          .replace(/^\s{0,3}#{1,6}\s+(.+?)(?:\s+#+\s*)?$/, "$1")
          .replace(/^\s{0,3}>\s*/, "")
          .replace(/^\s{0,3}[-*+]\s+\[[ xX]\]\s+/, "")
          .replace(/^\s{0,3}[-*+]\s+/, "");

        const clean = stripInlineMarkdownForTitle(line).replace(/\s+/g, " ").trim();
        if (clean) {
          result.push(clean);
          if (result.length >= maxLines) break;
        }
      }
      if (allowFallback && result.length === 0 && firstFallback) {
        const cleanFb = stripInlineMarkdownForTitle(firstFallback).replace(/\s+/g, " ").trim();
        if (cleanFb) result.push(cleanFb);
      }
      return result;
    }

    function _extractVisibleNoteLinesCore(rawText, maxLines, options = {}) {
      const allowFallback = !options || options.allowFallback !== false;
      let raw = String(rawText || "").replace(/\r\n?/g, "\n");
      if (!raw.trim()) return [];

      let yamlTitle = "";
      const fmMatch = raw.match(/^---\n([\s\S]*?)\n---(?:\n|$)/);
      if (fmMatch) {
        const fmTitleMatch = fmMatch[1].match(/^\s*title\s*:\s*['"]?(.+?)['"]?\s*$/m);
        if (fmTitleMatch && fmTitleMatch[1]) {
          yamlTitle = fmTitleMatch[1].trim();
        }
        raw = raw.slice(fmMatch[0].length);
      }

      const thinkBlocks = [];
      const withoutThink = raw.replace(/<think>([\s\S]*?)<\/think>/gi, (_, inner) => {
        if (inner && inner.trim()) thinkBlocks.push(inner);
        return "\n";
      });

      const primary = _collectContentSummaryLines(withoutThink, maxLines, allowFallback);
      if (primary.length > 0) return primary;

      if (!allowFallback) return [];

      for (const block of thinkBlocks) {
        const fromThink = _collectContentSummaryLines(block, maxLines, true);
        if (fromThink.length > 0) return fromThink;
      }

      if (yamlTitle) {
        const cleanYaml = stripInlineMarkdownForTitle(yamlTitle).replace(/\s+/g, " ").trim();
        if (cleanYaml) return [cleanYaml];
      }
      return [];
    }

    function _extractVisibleNoteLines(text, maxLines = 4) {
      const str = String(text || "");
      if (!str) return [];
      const PREFIX_CAP = 16384;
      if (str.length <= PREFIX_CAP) {
        return _extractVisibleNoteLinesCore(str, maxLines, { allowFallback: true });
      }

      const snapToLineAndTagBoundary = (pos) => {
        if (pos >= str.length) return str.length;
        let next = pos;
        const tailStart = Math.max(0, next - 8);
        const windowStr = str.slice(tailStart, Math.min(str.length, next + 8)).toLowerCase();
        const tagRel = windowStr.search(/<\/?think>/);
        if (tagRel !== -1) {
          const tagEnd = tailStart + tagRel + (windowStr[tagRel + 1] === "/" ? 8 : 7);
          if (tagEnd > next) next = tagEnd;
        }
        if (next < str.length && next > 0 && str[next - 1] !== "\n") {
          const nl = str.indexOf("\n", next);
          next = nl !== -1 ? nl + 1 : str.length;
        }
        return next;
      };

      let sliceEnd = PREFIX_CAP;
      if (str.startsWith("---\n") || str.startsWith("---\r\n")) {
        const fmEnd = str.indexOf("\n---", 4);
        if (fmEnd !== -1 && fmEnd + 4 + PREFIX_CAP > sliceEnd) {
          sliceEnd = Math.min(str.length, fmEnd + 4 + PREFIX_CAP);
        }
      }
      while (sliceEnd < str.length) {
        sliceEnd = snapToLineAndTagBoundary(sliceEnd);
        if (sliceEnd >= str.length) break;
        const sliceLower = str.slice(0, sliceEnd).toLowerCase();
        const lastOpen = sliceLower.lastIndexOf("<think>");
        const lastClose = sliceLower.lastIndexOf("</think>");
        if (lastOpen !== -1 && lastOpen > lastClose) {
          const closeRel = str.slice(lastOpen + 7).search(/<\/think>/i);
          if (closeRel !== -1) {
            const expanded = Math.min(str.length, lastOpen + 7 + closeRel + 8 + PREFIX_CAP);
            if (expanded <= sliceEnd) break;
            sliceEnd = expanded;
            continue;
          }
          sliceEnd = str.length;
        }
        break;
      }

      if (sliceEnd < str.length) {
        const partial = _extractVisibleNoteLinesCore(str.slice(0, sliceEnd), maxLines, { allowFallback: false });
        if (partial.length >= maxLines || partial.join("").length >= 240) {
          return partial;
        }
      }
      return _extractVisibleNoteLinesCore(str, maxLines, { allowFallback: true });
    }

    function extractTitleFromFirstLine(text) {
      const lines = _extractVisibleNoteLines(text, 1);
      return lines.length > 0 ? lines[0].slice(0, 80).trim() : "";
    }

    function extractSnippetFromContent(text, displayedTitle = "") {
      const lines = _extractVisibleNoteLines(text, 5);
      if (lines.length === 0) return "No additional text";
      const normalizedTitle = String(displayedTitle || "").trim();
      const firstLineClean = lines[0].slice(0, 80).trim();
      const skipFirst = normalizedTitle && (firstLineClean === normalizedTitle || lines[0] === normalizedTitle);
      const bodyLines = skipFirst ? lines.slice(1) : lines;
      const joined = bodyLines.join(" ").replace(/\s+/g, " ").trim();
      return joined ? joined.slice(0, 110).trim() : "No additional text";
    }

    function formatNoteTimestamp(ts) {
      const ms = Number.isFinite(ts) ? ts : Date.now();
      const d = new Date(ms);
      const now = new Date();
      const todayStart = new Date(now.getFullYear(), now.getMonth(), now.getDate()).getTime();
      const yesterdayStart = todayStart - 86400000;
      if (ms >= todayStart) {
        return String(d.getHours()).padStart(2, "0") + ":" + String(d.getMinutes()).padStart(2, "0");
      }
      if (ms >= yesterdayStart) {
        return "Yesterday";
      }
      const MONTHS = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"];
      const base = MONTHS[d.getMonth()] + " " + d.getDate();
      return d.getFullYear() === now.getFullYear() ? base : (base + ", " + d.getFullYear());
    }

    function getDateGroupLabel(ts) {
      const ms = Number.isFinite(ts) ? ts : 0;
      const now = new Date();
      const todayStart = new Date(now.getFullYear(), now.getMonth(), now.getDate()).getTime();
      const yesterdayStart = todayStart - 86400000;
      const weekStart = todayStart - 7 * 86400000;
      if (ms >= todayStart) return t("today");
      if (ms >= yesterdayStart) return t("yesterday");
      if (ms >= weekStart) return t("prev7Days");
      return t("older");
    }

    function getNoteSummaryInfo(note, contentOverride) {
      if (!note) return { snippet: "No additional text", searchText: "" };
      if (contentOverride === undefined && typeof note.snippet === "string" && typeof note.searchText === "string") {
        return {
          updatedAt: note.updatedAt,
          title: note.title,
          snippet: note.snippet || "No additional text",
          searchText: note.searchText
        };
      }
      const cached = noteSummaryCache.get(note.id);
      if (contentOverride === undefined && cached && cached.updatedAt === note.updatedAt && cached.title === note.title) {
        return cached;
      }
      const content = contentOverride !== undefined ? String(contentOverride) : getNoteContent(note.id);
      const snippet = extractSnippetFromContent(content, note.title);
      const searchText = (note.title + "\n" + extractSearchExcerpt(content, 4000)).toLowerCase();
      note.snippet = snippet;
      note.searchText = searchText;
      const entry = {
        updatedAt: note.updatedAt,
        title: note.title,
        snippet,
        searchText
      };
      noteSummaryCache.set(note.id, entry);
      return entry;
    }

    function extractTitleFromMarkdown(text) {
      return extractTitleFromFirstLine(text);
    }

    function isSafeWorkspaceId(rawId) {
      if (typeof rawId !== "string") return false;
      const s = rawId.trim();
      if (!s || s === "__proto__" || s === "constructor" || s === "prototype") return false;
      return /^[A-Za-z0-9_.:-]+$/.test(s);
    }

    function escapeCssAttrSelector(val) {
      const s = String(val == null ? "" : val);
      if (typeof CSS !== "undefined" && typeof CSS.escape === "function") {
        return CSS.escape(s);
      }
      return s.replace(/["\\]/g, "\\$&");
    }

    function updateNoteRowTitleInDom(noteId, title, contentOverride) {
      if (typeof document === "undefined" || typeof document.querySelector !== "function") return;
      const row = document.querySelector(`#noteList [data-note-id="${escapeCssAttrSelector(noteId)}"]`);
      if (!row || typeof row.querySelector !== "function") return;
      const isEditing = Boolean(activeInlineRename && activeInlineRename.type === "note" && activeInlineRename.id === noteId);
      const titleEl = row.querySelector('[data-role="note-title"]');
      if (titleEl && !isEditing) {
        if (titleEl.textContent !== title) titleEl.textContent = title;
        titleEl.title = title;
      }
      const note = workspaceState && Array.isArray(workspaceState.notes) ? workspaceState.notes.find(n => n.id === noteId) : null;
      if (note) {
        const info = getNoteSummaryInfo(note, contentOverride);
        const dateEl = row.querySelector('[data-role="note-date"]');
        const snippetEl = row.querySelector('[data-role="note-snippet"]');
        const nextDate = formatNoteTimestamp(note.updatedAt);
        if (dateEl && dateEl.textContent !== nextDate) dateEl.textContent = nextDate;
        if (snippetEl && snippetEl.textContent !== info.snippet) snippetEl.textContent = info.snippet;
      }
    }

    function syncNoteTitleFromContent(noteId, content, persistIndex = false) {
      if (!noteId || !workspaceState || !Array.isArray(workspaceState.notes)) return false;
      const note = workspaceState.notes.find(n => n.id === noteId);
      if (!note) return false;
      if (note.kind === "markdown-file" || note.titleManual) {
        noteSummaryCache.delete(noteId);
        updateNoteRowTitleInDom(note.id, note.title, content);
        return false;
      }
      const nextTitle = extractTitleFromFirstLine(content) || DEFAULT_NOTE_TITLE;
      if (note.title === nextTitle) {
        noteSummaryCache.delete(noteId);
        updateNoteRowTitleInDom(note.id, note.title, content);
        return false;
      }
      note.title = nextTitle;
      note.updatedAt = Date.now();
      noteSummaryCache.delete(noteId);
      if (note.id === workspaceState.activeNoteId) {
        setActiveFileName(note.title);
      }
      updateNoteRowTitleInDom(note.id, note.title, content);
      if (persistIndex) {
        saveWorkspaceIndex([note]);
      }
      return true;
    }

    function cloneWorkspaceData(state) {
      return JSON.parse(JSON.stringify(state));
    }

    function getWorkspaceState() {
      return cloneWorkspaceData(workspaceState);
    }

    function mirrorLegacyText(content) {
      if (isIdbActive()) return;
      const text = String(content == null ? "" : content);
      if (text.length > 32768 && workspaceState && workspaceState.activeNoteId && safeGetStorage(WORKSPACE_STORAGE_KEY) !== null) {
        safeRemoveStorage(LEGACY_TEXT_KEY);
        return;
      }
      const ok = safeSetStorage(LEGACY_TEXT_KEY, text);
      if (!ok && isQuotaExceededError(lastStorageError)) {
        safeRemoveStorage(LEGACY_TEXT_KEY);
      }
    }

    function reindexFolderNotes(folderId) {
      const inFolder = workspaceState.notes
        .map((n, idx) => ({ n, idx }))
        .filter(item => item.n.folderId === folderId)
        .sort((a, b) => (a.n.order - b.n.order) || (a.idx - b.idx));
      inFolder.forEach((item, orderIdx) => {
        item.n.order = orderIdx;
      });
    }

    function reindexFolders() {
      workspaceState.folders
        .map((f, idx) => ({ f, idx }))
        .sort((a, b) => (a.f.order - b.f.order) || (a.idx - b.idx))
        .forEach((item, orderIdx) => {
          item.f.order = orderIdx;
        });
    }

    function normalizeWorkspaceState(raw) {
      const now = Date.now();
      const src = (raw && typeof raw === "object" && !Array.isArray(raw)) ? raw : {};
      const rawUi = (src.ui && typeof src.ui === "object" && !Array.isArray(src.ui)) ? src.ui : {};
      let sidebarMode = rawUi.sidebarMode;
      if (sidebarMode !== "all-open" && sidebarMode !== "notes-only" && sidebarMode !== "collapsed") {
        sidebarMode = (rawUi.sidebarOpen === false) ? "collapsed" : "all-open";
      }
      let editorLayout = rawUi.editorLayout;
      if (editorLayout === "editor" || editorLayout === "editorOnly") {
        editorLayout = "split";
      } else if (editorLayout !== "reader" && editorLayout !== "split") {
        editorLayout = rawUi.readingOnly === false ? "split" : "reader";
      }
      const ui = {
        sidebarOpen: sidebarMode !== "collapsed",
        sidebarMode,
        sidebarView: rawUi.sidebarView === "all" ? "all" : "folder",
        mathAlignMode: rawUi.mathAlignMode === "center" ? "center" : "left",
        strictMarkdownMode: true,
        readingOnly: editorLayout === "reader",
        editorLayout
      };

      const seenFolderIds = new Set();
      const folderIdRemap = new Map();
      const rawFolders = Array.isArray(src.folders) ? src.folders : [];
      const folders = rawFolders
        .filter(f => f && typeof f === "object" && !Array.isArray(f))
        .map((f, idx) => {
          const rawId = typeof f.id === "string" ? f.id.trim() : "";
          let id = (isSafeWorkspaceId(rawId) && !seenFolderIds.has(rawId)) ? rawId : generateId("fld");
          while (seenFolderIds.has(id)) id = generateId("fld");
          seenFolderIds.add(id);
          if (rawId && !isSafeWorkspaceId(rawId) && rawId !== id && !folderIdRemap.has(rawId)) {
            folderIdRemap.set(rawId, id);
          }
          const rawParentId = (typeof f.parentId === "string" && f.parentId.trim()) ? f.parentId.trim() : null;
          const createdAt = Number.isFinite(f.createdAt) ? f.createdAt : now;
          const updatedAt = Number.isFinite(f.updatedAt) ? f.updatedAt : createdAt;
          let sharedSpace = undefined;
          if (f.sharedSpace && typeof f.sharedSpace === "object" && !Array.isArray(f.sharedSpace)) {
            const ss = f.sharedSpace;
            const rawRole = typeof ss.role === "string" ? ss.role : "reader";
            const persistedRole = (rawRole === "owner" || rawRole === "editor" || rawRole === "contributor" || rawRole === "reader")
              ? rawRole
              : "reader";
            const persistedStatus = (ss.status === "synced" || ss.status === "syncing" || ss.status === "offline" || ss.status === "attention")
              ? ss.status
              : "synced";
            if (typeof ss.owner === "string" && ss.owner.trim() && typeof ss.repo === "string" && ss.repo.trim()) {
              sharedSpace = {
                provider: typeof ss.provider === "string" && ss.provider.trim() ? ss.provider.trim() : "github",
                owner: ss.owner.trim(),
                repo: ss.repo.trim(),
                branch: typeof ss.branch === "string" && ss.branch.trim() ? ss.branch.trim() : "main",
                role: persistedRole,
                visibility: ss.visibility === "public" ? "public" : "private",
                language: (ss.language === "tr" || ss.language === "de") ? ss.language : "en",
                lastSyncedCommitSha: typeof ss.lastSyncedCommitSha === "string" ? ss.lastSyncedCommitSha : "",
                lastSyncedAt: Number.isFinite(ss.lastSyncedAt) ? ss.lastSyncedAt : 0,
                etag: typeof ss.etag === "string" ? ss.etag : "",
                status: persistedStatus,
                deletedRemotePaths: Array.isArray(ss.deletedRemotePaths) ? ss.deletedRemotePaths.filter(p => typeof p === "string") : [],
                systemFiles: (ss.systemFiles && typeof ss.systemFiles === "object" && !Array.isArray(ss.systemFiles)) ? { ...ss.systemFiles } : {},
                prompts: (ss.prompts && typeof ss.prompts === "object" && !Array.isArray(ss.prompts)) ? { ...ss.prompts } : {},
                localFolderLinked: Boolean(ss.localFolderLinked)
              };
            }
          }
          const sortOrder = (f.sortOrder === "name" || f.sortOrder === "dateModified") ? f.sortOrder : undefined;
          return {
            id,
            name: (typeof f.name === "string" && f.name.trim()) ? f.name.trim() : "Untitled Folder",
            order: Number.isFinite(f.order) ? f.order : idx,
            parentId: rawParentId,
            createdAt,
            updatedAt,
            sortOrder,
            sharedSpace,
            _idx: idx
          };
        })
        .sort((a, b) => (a.order - b.order) || (a._idx - b._idx))
        .map((f, orderIdx) => {
          const out = {
            id: f.id,
            name: f.name,
            order: orderIdx,
            parentId: f.parentId ? (folderIdRemap.get(f.parentId) || f.parentId) : null,
            createdAt: f.createdAt,
            updatedAt: f.updatedAt
          };
          if (f.sortOrder) out.sortOrder = f.sortOrder;
          if (f.sharedSpace) out.sharedSpace = f.sharedSpace;
          return out;
        });

      const folderMap = new Map(folders.map(f => [f.id, f]));
      folders.forEach(f => {
        if (!f.parentId || f.parentId === f.id || !folderMap.has(f.parentId)) {
          f.parentId = null;
          return;
        }
        const visited = new Set([f.id]);
        let cur = f.parentId;
        let hasCycle = false;
        while (cur) {
          if (visited.has(cur)) {
            hasCycle = true;
            break;
          }
          visited.add(cur);
          const parent = folderMap.get(cur);
          if (!parent || !parent.parentId || !folderMap.has(parent.parentId)) {
            break;
          }
          cur = parent.parentId;
        }
        if (hasCycle) {
          f.parentId = null;
        }
      });

      const seenNoteIds = new Set();
      const noteIdRemap = new Map();
      const rawNotes = Array.isArray(src.notes) ? src.notes : [];
      const parsedNotes = rawNotes
        .filter(n => n && typeof n === "object" && !Array.isArray(n))
        .map((n, idx) => {
          const rawId = typeof n.id === "string" ? n.id.trim() : "";
          let id = (isSafeWorkspaceId(rawId) && !seenNoteIds.has(rawId)) ? rawId : generateId("nte");
          while (seenNoteIds.has(id)) id = generateId("nte");
          seenNoteIds.add(id);
          if (rawId && !isSafeWorkspaceId(rawId) && rawId !== id && !noteIdRemap.has(rawId)) {
            noteIdRemap.set(rawId, id);
          }
          let folderId = typeof n.folderId === "string" ? n.folderId.trim() : "";
          if (folderIdRemap.has(folderId)) folderId = folderIdRemap.get(folderId);
          if (!folderMap.has(folderId)) {
            if (folders.length === 0) {
              const recovered = { id: generateId("fld"), name: "General", order: 0, parentId: null, createdAt: now, updatedAt: now };
              folders.push(recovered);
              folderMap.set(recovered.id, recovered);
            }
            folderId = folders[0].id;
          }
          const sourceFileName = typeof n.sourceFileName === "string" ? n.sourceFileName : "";
          const sourcePath = typeof n.sourcePath === "string" ? n.sourcePath : "";
          const kind = n.kind === "markdown-file" ? "markdown-file" : "text-note";
          const title = (typeof n.title === "string" && n.title.trim())
            ? n.title.trim()
            : (sourceFileName.trim() || DEFAULT_NOTE_TITLE);
          const isPlaceholderTitle = title === DEFAULT_NOTE_TITLE || title === "Untitled Note";
          const titleManual = typeof n.titleManual === "boolean"
            ? n.titleManual
            : (kind === "markdown-file" || Boolean(title && !isPlaceholderTitle));
          const createdAt = Number.isFinite(n.createdAt) ? n.createdAt : now;
          const updatedAt = Number.isFinite(n.updatedAt) ? n.updatedAt : createdAt;
          let remote = undefined;
          if (n.remote && typeof n.remote === "object" && !Array.isArray(n.remote) && typeof n.remote.path === "string" && n.remote.path.trim()) {
            remote = {
              path: n.remote.path.trim(),
              baseBlobSha: typeof n.remote.baseBlobSha === "string" ? n.remote.baseBlobSha : null,
              lastSyncedAt: Number.isFinite(n.remote.lastSyncedAt) ? n.remote.lastSyncedAt : 0
            };
          }
          return {
            id,
            folderId,
            title,
            titleManual,
            kind,
            sourceFileName,
            sourcePath,
            order: Number.isFinite(n.order) ? n.order : idx,
            createdAt,
            updatedAt,
            needsSaveLocation: n.needsSaveLocation === true,
            size: Number.isFinite(n.size) ? n.size : undefined,
            hash: typeof n.hash === "string" ? n.hash : undefined,
            snippet: typeof n.snippet === "string" ? n.snippet : undefined,
            searchText: typeof n.searchText === "string" ? n.searchText : undefined,
            remote,
            isConflictLocalCopy: n.isConflictLocalCopy === true,
            conflictOfNoteId: typeof n.conflictOfNoteId === "string" ? n.conflictOfNoteId : undefined,
            conflictSiblingNoteId: typeof n.conflictSiblingNoteId === "string" ? n.conflictSiblingNoteId : undefined,
            _idx: idx
          };
        });

      const notes = [];
      folders.forEach(folder => {
        const group = parsedNotes
          .filter(n => n.folderId === folder.id)
          .sort((a, b) => (a.order - b.order) || (a._idx - b._idx));
        group.forEach((n, orderIdx) => {
          const rec = {
            id: n.id,
            folderId: n.folderId,
            title: n.title,
            titleManual: n.titleManual,
            kind: n.kind,
            sourceFileName: n.sourceFileName,
            order: orderIdx,
            createdAt: n.createdAt,
            updatedAt: n.updatedAt
          };
          if (n.sourcePath) rec.sourcePath = n.sourcePath;
          if (n.needsSaveLocation) rec.needsSaveLocation = true;
          if (n.size !== undefined) rec.size = n.size;
          if (n.hash !== undefined) rec.hash = n.hash;
          if (n.snippet !== undefined) rec.snippet = n.snippet;
          if (n.searchText !== undefined) rec.searchText = n.searchText;
          if (n.remote) rec.remote = n.remote;
          if (n.isConflictLocalCopy) rec.isConflictLocalCopy = true;
          if (n.conflictOfNoteId) rec.conflictOfNoteId = noteIdRemap.get(n.conflictOfNoteId) || n.conflictOfNoteId;
          if (n.conflictSiblingNoteId) rec.conflictSiblingNoteId = noteIdRemap.get(n.conflictSiblingNoteId) || n.conflictSiblingNoteId;
          notes.push(rec);
        });
      });

      const noteMap = new Map(notes.map(n => [n.id, n]));
      const rawActiveFolder = typeof src.activeFolderId === "string" ? (folderIdRemap.get(src.activeFolderId) || src.activeFolderId) : null;
      const rawActiveNote = typeof src.activeNoteId === "string" ? (noteIdRemap.get(src.activeNoteId) || src.activeNoteId) : null;
      let activeFolderId = (rawActiveFolder && folderMap.has(rawActiveFolder)) ? rawActiveFolder : null;
      let activeNoteId = (rawActiveNote && noteMap.has(rawActiveNote)) ? rawActiveNote : null;

      if (folders.length === 0) {
        activeFolderId = null;
        activeNoteId = null;
      } else {
        if (!activeFolderId) {
          activeFolderId = activeNoteId ? noteMap.get(activeNoteId).folderId : folders[0].id;
        }
        if (!activeNoteId || noteMap.get(activeNoteId).folderId !== activeFolderId) {
          const firstInFolder = notes.find(n => n.folderId === activeFolderId) || null;
          activeNoteId = firstInFolder ? firstInFolder.id : null;
        }
      }

      return { version: 1, activeFolderId, activeNoteId, ui, folders, notes };
    }

    function applyWorkspaceUiState() {
      mathAlignMode = workspaceState.ui.mathAlignMode === "center" ? "center" : "left";
      strictMarkdownMode = workspaceState.ui.strictMarkdownMode !== false;
      const rawLayout = workspaceState.ui.editorLayout;
      const layout = (rawLayout === "split" || rawLayout === "editor" || rawLayout === "editorOnly")
        ? "split"
        : (rawLayout === "reader" ? "reader" : (workspaceState.ui.readingOnly === false ? "split" : "reader"));
      setEditorLayout(layout, { persist: false, syncButtons: true });
    }

    const CLARITY_TAB_ID = `tab_${Math.random().toString(36).slice(2, 10)}`;
    let claritySyncChannel = null;
    try {
      if (typeof BroadcastChannel === "function") {
        claritySyncChannel = new BroadcastChannel("claritypad-workspace-sync");
        claritySyncChannel.onmessage = (ev) => {
          const data = ev && ev.data;
          if (!data || data.tabId === CLARITY_TAB_ID || data.type !== "workspace-updated") return;
          if (typeof document !== "undefined" && document.activeElement && document.activeElement.id === "input") return;
          if (typeof isIdbActive === "function" && isIdbActive()) {
            void initStorageAndWorkspace();
          } else if (typeof loadWorkspace === "function") {
            loadWorkspace();
            if (typeof syncWorkspaceView === "function") syncWorkspaceView();
          }
        };
      }
    } catch (_) {}

    function notifyOtherTabsWorkspaceUpdated() {
      try {
        if (claritySyncChannel) {
          claritySyncChannel.postMessage({ type: "workspace-updated", tabId: CLARITY_TAB_ID, ts: Date.now() });
        }
      } catch (_) {}
    }

    function saveWorkspaceIndex(changedNotes = null) {
      notifyOtherTabsWorkspaceUpdated();
      if (isIdbActive()) {
        const metaRec = buildWorkspaceMetaRecord();
        const op = (async () => {
          try {
            await clarityDb.putMeta(metaRec);
            if (Array.isArray(changedNotes) && changedNotes.length > 0) {
              await clarityDb.putNotesMetaBatch(changedNotes);
            }
            return true;
          } catch (err) {
            lastStorageError = err;
            if (isQuotaExceededError(err)) notifyStorageQuotaOnce();
            return false;
          }
        })();
        trackIdbOp(op);
        return true;
      }
      const ok = safeSetStorage(WORKSPACE_STORAGE_KEY, JSON.stringify(workspaceState));
      if (!ok) {
        if (isQuotaExceededError(lastStorageError)) notifyStorageQuotaOnce();
        return false;
      }
      return true;
    }

    const activeNoteFileHandles = new Map();
    const hydratedNoteHandleLookups = new Set();
    const pendingHandleWriteTexts = new Map();
    const handleWriteChains = new Map();
    const resolvingDraftNoteIds = new Set();

    function canPromptSaveLocation() {
      return typeof window !== "undefined" &&
        typeof window.showSaveFilePicker === "function" &&
        !(typeof navigator !== "undefined" && navigator.webdriver);
    }

    async function resolveDraftSaveLocationIfNeeded(noteId, opts = {}) {
      if (!noteId || resolvingDraftNoteIds.has(noteId)) return false;
      const note = workspaceState && Array.isArray(workspaceState.notes)
        ? workspaceState.notes.find(n => n.id === noteId)
        : null;
      if (!note || !note.needsSaveLocation) return false;
      const content = (noteId === workspaceState.activeNoteId && input) ? input.value : getNoteContent(noteId);
      if (!String(content || "").trim()) {
        note.needsSaveLocation = false;
        saveWorkspaceIndex([note]);
        return false;
      }
      if (!canPromptSaveLocation() && !opts.forcePicker) {
        note.needsSaveLocation = false;
        saveWorkspaceIndex([note]);
        return false;
      }
      if (typeof window === "undefined" || typeof window.showSaveFilePicker !== "function") {
        note.needsSaveLocation = false;
        saveWorkspaceIndex([note]);
        return false;
      }
      resolvingDraftNoteIds.add(noteId);
      try {
        const rawBase = String(note.title || "Note").replace(/[\\/:*?"<>|]/g, "_").trim() || "Note";
        const suggestedName = /\.(md|markdown|mkd|txt)$/i.test(rawBase) ? rawBase : `${rawBase}.md`;
        const fileHandle = await window.showSaveFilePicker({
          suggestedName,
          types: [
            {
              description: "Markdown Files",
              accept: { "text/markdown": [".md", ".markdown"] }
            }
          ]
        });
        if (fileHandle && typeof fileHandle.createWritable === "function") {
          const writable = await fileHandle.createWritable();
          await writable.write(content);
          await writable.close();
          const chosenName = fileHandle.name || suggestedName;
          note.title = chosenName;
          note.titleManual = true;
          note.kind = "markdown-file";
          note.sourceFileName = chosenName;
          note.needsSaveLocation = false;
          bindNoteFileHandle(note.id, fileHandle, chosenName);
          saveNoteContent(note.id, content);
          if (workspaceState.activeNoteId === note.id) {
            setActiveFileName(note.title);
          }
          saveWorkspaceIndex([note]);
          syncWorkspaceView();
          return true;
        }
      } catch (err) {
        note.needsSaveLocation = false;
        saveWorkspaceIndex([note]);
      } finally {
        resolvingDraftNoteIds.delete(noteId);
      }
      return false;
    }

    function bindNoteFileHandle(noteId, handle, label = "") {
      if (!noteId || !handle) return;
      activeNoteFileHandles.set(noteId, handle);
      hydratedNoteHandleLookups.add(noteId);
      if (isIdbActive() && typeof clarityDb !== "undefined" && clarityDb && typeof clarityDb.putHandle === "function") {
        clarityDb.putHandle("note:" + noteId, handle, label || handle.name || "").catch(() => {});
      }
    }

    function clearNoteFileHandle(noteId) {
      if (!noteId) return;
      activeNoteFileHandles.delete(noteId);
      hydratedNoteHandleLookups.delete(noteId);
      pendingHandleWriteTexts.delete(noteId);
      if (isIdbActive() && typeof clarityDb !== "undefined" && clarityDb && typeof clarityDb.deleteHandle === "function") {
        clarityDb.deleteHandle("note:" + noteId).catch(() => {});
      }
    }

    async function getBoundNoteFileHandle(noteId) {
      if (!noteId) return null;
      if (activeNoteFileHandles.has(noteId)) {
        return activeNoteFileHandles.get(noteId) || null;
      }
      if (hydratedNoteHandleLookups.has(noteId)) return null;
      hydratedNoteHandleLookups.add(noteId);
      if (!isIdbActive() || typeof clarityDb === "undefined" || !clarityDb || typeof clarityDb.getHandle !== "function") {
        return null;
      }
      try {
        const rec = await clarityDb.getHandle("note:" + noteId);
        if (rec && rec.handle) {
          activeNoteFileHandles.set(noteId, rec.handle);
          return rec.handle;
        }
      } catch (e) {}
      return null;
    }

    async function scheduleFileHandleWriteBack(noteId, text) {
      if (!noteId || typeof text !== "string") return false;
      const note = workspaceState && Array.isArray(workspaceState.notes)
        ? workspaceState.notes.find(n => n.id === noteId)
        : null;
      if (!note || note.kind !== "markdown-file") return false;
      const handle = await getBoundNoteFileHandle(noteId);
      if (!handle || typeof handle.createWritable !== "function") return false;
      pendingHandleWriteTexts.set(noteId, text);
      if (handleWriteChains.has(noteId)) {
        return handleWriteChains.get(noteId);
      }
      const chain = (async () => {
        let written = false;
        try {
          while (pendingHandleWriteTexts.has(noteId)) {
            const nextText = pendingHandleWriteTexts.get(noteId);
            pendingHandleWriteTexts.delete(noteId);
            let perm = "granted";
            if (typeof handle.queryPermission === "function") {
              perm = await handle.queryPermission({ mode: "readwrite" }).catch(() => "denied");
            }
            if (perm !== "granted" && typeof handle.requestPermission === "function") {
              perm = await handle.requestPermission({ mode: "readwrite" }).catch(() => "denied");
            }
            if (perm !== "granted") break;
            const writable = await handle.createWritable();
            await writable.write(nextText);
            await writable.close();
            written = true;
          }
        } catch (err) {
          lastStorageError = err;
        } finally {
          handleWriteChains.delete(noteId);
        }
        return written;
      })();
      handleWriteChains.set(noteId, chain);
      return chain;
    }

    function getNoteContent(noteId) {
      if (!noteId || typeof noteId !== "string") return "";
      if (volatileNoteContents.has(noteId)) {
        return volatileNoteContents.get(noteId);
      }
      if (noteContentCache.has(noteId)) {
        return noteContentCache.get(noteId);
      }
      if (isIdbActive()) {
        return "";
      }
      const raw = safeGetStorage(NOTE_CONTENT_PREFIX + noteId);
      if (raw !== null) {
        savedNoteSignatures.set(noteId, { hash: computeFastHash(raw), size: utf8ByteLength(raw) });
        return raw;
      }
      return "";
    }

    async function getNoteContentAsync(noteId) {
      if (!noteId || typeof noteId !== "string") return "";
      if (volatileNoteContents.has(noteId)) {
        return volatileNoteContents.get(noteId);
      }
      if (noteContentCache.has(noteId)) {
        const hit = noteContentCache.get(noteId);
        cacheNoteContent(noteId, hit);
        return hit;
      }
      if (isIdbActive()) {
        try {
          const fromDb = await clarityDb.getContent(noteId);
          if (typeof fromDb === "string") {
            cacheNoteContent(noteId, fromDb);
            const metaNote = workspaceState && Array.isArray(workspaceState.notes)
              ? workspaceState.notes.find(n => n.id === noteId)
              : null;
            if (metaNote && metaNote.hash !== undefined && metaNote.size !== undefined) {
              savedNoteSignatures.set(noteId, { hash: metaNote.hash, size: metaNote.size });
            } else {
              savedNoteSignatures.set(noteId, { hash: computeFastHash(fromDb), size: utf8ByteLength(fromDb) });
            }
            return fromDb;
          }
        } catch (err) {
          lastStorageError = err;
        }
        return "";
      }
      const raw = safeGetStorage(NOTE_CONTENT_PREFIX + noteId);
      if (raw !== null) {
        savedNoteSignatures.set(noteId, { hash: computeFastHash(raw), size: utf8ByteLength(raw) });
        return raw;
      }
      return "";
    }

    const savedNoteSignatures = new Map();
    let activeEditVersion = 0;
    let activeSavedVersion = 0;
    let pendingMetaSaveVersion = 0;

    function clearSaveTimers(clearRenderTimer = false) {
      if (typeof window !== "undefined") {
        if (window.__saveTimer) {
          clearTimeout(window.__saveTimer);
          window.__saveTimer = null;
        }
        if (window.__titleSyncTimer) {
          clearTimeout(window.__titleSyncTimer);
          window.__titleSyncTimer = null;
        }
        if (clearRenderTimer && window.__inputTimer) {
          clearTimeout(window.__inputTimer);
          window.__inputTimer = null;
        }
      }
    }

    function persistActiveEditorContent(allowAsyncWorkerMeta = false) {
      if (typeof window !== "undefined" && window.__saveTimer) {
        clearTimeout(window.__saveTimer);
        window.__saveTimer = null;
      }
      if (!input) {
        hasPendingInputSave = false;
        activeSavedVersion = activeEditVersion;
        pendingMetaSaveVersion = 0;
        if (saveDot && saveDot.classList) saveDot.classList.remove("saving");
        return true;
      }
      const content = input.value;
      const activeId = workspaceState && workspaceState.activeNoteId ? workspaceState.activeNoteId : null;
      if (allowAsyncWorkerMeta && activeId && isIdbActive() && content.length > 262144 && typeof getRenderWorkerClient === "function") {
        const worker = getRenderWorkerClient();
        if (worker) {
          const saveVersion = activeEditVersion;
          pendingMetaSaveVersion = saveVersion;
          const note = workspaceState.notes.find(n => n.id === activeId) || null;
          cacheNoteContent(activeId, content);
          const asyncOp = (async () => {
            try {
              const meta = await worker.computeNoteMeta(content, note ? note.title : "");
              if (saveVersion !== activeEditVersion || workspaceState.activeNoteId !== activeId) {
                return true;
              }
              const ok = saveNoteContent(activeId, content, meta);
              if (saveVersion === activeEditVersion && activeSavedVersion < saveVersion) {
                activeSavedVersion = saveVersion;
              }
              return ok;
            } catch (e) {
              if (saveVersion !== activeEditVersion || workspaceState.activeNoteId !== activeId) {
                return true;
              }
              const ok = saveNoteContent(activeId, content);
              if (saveVersion === activeEditVersion && activeSavedVersion < saveVersion) {
                activeSavedVersion = saveVersion;
              }
              return ok;
            } finally {
              if (pendingMetaSaveVersion === saveVersion) {
                pendingMetaSaveVersion = 0;
              }
              if (saveDot && saveDot.classList && !hasPendingInputSave && !pendingMetaSaveVersion && !(typeof window !== "undefined" && window.__saveTimer)) {
                saveDot.classList.remove("saving");
              }
            }
          })();
          trackIdbOp(asyncOp);
          return true;
        }
      }

      hasPendingInputSave = false;
      activeSavedVersion = activeEditVersion;
      pendingMetaSaveVersion = 0;
      let savedOk = true;
      if (activeId) {
        savedOk = saveNoteContent(activeId, content);
      } else {
        savedOk = safeSetStorage(LEGACY_TEXT_KEY, content);
        if (savedOk && volatileNoteContents.size === 0) {
          storageWarned = false;
        }
      }
      if (!savedOk && !storageWarned && content.length > 0) {
        storageWarned = true;
        showToast("⚠️ Document exceeds browser autosave quota; export changes before closing.", 4500);
      }
      if (saveDot && saveDot.classList && !hasPendingInputSave && !pendingMetaSaveVersion && !(typeof window !== "undefined" && window.__saveTimer)) {
        saveDot.classList.remove("saving");
      }
      return savedOk;
    }

    function scheduleActiveNoteSave(delayMs = 300) {
      if (typeof spaceRuntime === "object" && spaceRuntime && spaceRuntime.activeCoachMark && typeof dismissCoachMark === "function") {
        dismissCoachMark(true);
      }
      activeEditVersion++;
      hasPendingInputSave = true;
      if (saveDot && saveDot.classList) {
        saveDot.classList.add("saving");
      }
      if (typeof window !== "undefined") {
        if (window.__saveTimer) {
          clearTimeout(window.__saveTimer);
          window.__saveTimer = null;
        }
        window.__saveTimer = setTimeout(() => {
          window.__saveTimer = null;
          persistActiveEditorContent(true);
        }, delayMs);
      }
    }

    function saveNoteContent(noteId, content, precomputedMeta = null) {
      if (!noteId || typeof noteId !== "string") return false;
      hasPendingInputSave = false;
      const text = String(content == null ? "" : content);
      if (typeof window !== "undefined" && workspaceState && noteId === workspaceState.activeNoteId) {
        if (window.__titleSyncTimer) {
          clearTimeout(window.__titleSyncTimer);
          window.__titleSyncTimer = null;
        }
        if (window.__saveTimer && (!input || text === input.value)) {
          clearTimeout(window.__saveTimer);
          window.__saveTimer = null;
          if (saveDot && saveDot.classList) {
            saveDot.classList.remove("saving");
          }
        }
      }
      const titleChanged = syncNoteTitleFromContent(noteId, text, false);
      const note = workspaceState.notes.find(n => n.id === noteId) || null;
      const memSig = savedNoteSignatures.get(noteId) ||
        (note && note.hash !== undefined && note.size !== undefined ? { hash: note.hash, size: note.size } : null);
      const nextSize = precomputedMeta && typeof precomputedMeta.size === "number" ? precomputedMeta.size : utf8ByteLength(text);
      const nextHash = precomputedMeta && typeof precomputedMeta.hash === "string" ? precomputedMeta.hash : computeFastHash(text);

      if (note) {
        note.size = nextSize;
        note.hash = nextHash;
        note.snippet = precomputedMeta && typeof precomputedMeta.snippet === "string"
          ? precomputedMeta.snippet
          : extractSnippetFromContent(text, note.title);
        note.searchText = precomputedMeta && typeof precomputedMeta.searchText === "string"
          ? precomputedMeta.searchText
          : (String(note.title || "") + "\n" + extractSearchExcerpt(text, 4000)).toLowerCase();
      }
      cacheNoteContent(noteId, text);

      if (isIdbActive()) {
        const unchanged = Boolean(memSig && memSig.hash === nextHash && memSig.size === nextSize && !volatileNoteContents.has(noteId));
        if (unchanged && !titleChanged) {
          if (volatileNoteContents.size === 0) storageWarned = false;
          return true;
        }
        if (note && !unchanged) {
          note.updatedAt = Date.now();
        }
        const noteSnapshot = note ? { ...note } : { id: noteId };
        // Incremental index update: write ONLY the changed note record (and content if changed), never full workspace index
        const op = (async () => {
          try {
            if (unchanged && titleChanged && note) {
              await clarityDb.putNotesMetaBatch([noteSnapshot]);
            } else {
              await clarityDb.putNoteAndContent(noteSnapshot, text, null);
            }
            savedNoteSignatures.set(noteId, { hash: nextHash, size: nextSize });
            volatileNoteContents.delete(noteId);
            if (volatileNoteContents.size === 0) storageWarned = false;
            return true;
          } catch (err) {
            lastStorageError = err;
            volatileNoteContents.set(noteId, text);
            if (isQuotaExceededError(err)) notifyStorageQuotaOnce();
            return false;
          }
        })();
        trackIdbOp(op);
        if (!unchanged) {
          void scheduleFileHandleWriteBack(noteId, text);
          if (typeof onSharedNoteContentSaved === "function") onSharedNoteContentSaved(noteId);
        }
        return true;
      }

      // localStorage fallback: compare against in-memory hash/size first to avoid reading saved content back
      let contentMatchesStored = false;
      if (!volatileNoteContents.has(noteId) && memSig && memSig.hash === nextHash && memSig.size === nextSize) {
        contentMatchesStored = safeGetStorage(WORKSPACE_STORAGE_KEY) !== null;
      } else if (!volatileNoteContents.has(noteId) && !memSig) {
        const prevStored = safeGetStorage(NOTE_CONTENT_PREFIX + noteId);
        if (prevStored !== null) {
          const prevSig = { hash: computeFastHash(prevStored), size: utf8ByteLength(prevStored) };
          savedNoteSignatures.set(noteId, prevSig);
          contentMatchesStored = prevSig.hash === nextHash && prevSig.size === nextSize && safeGetStorage(WORKSPACE_STORAGE_KEY) !== null;
        }
      }
      if (contentMatchesStored) {
        let indexOk = true;
        if (titleChanged) {
          indexOk = saveWorkspaceIndex();
        }
        if (indexOk && volatileNoteContents.size === 0) storageWarned = false;
        if (noteId === workspaceState.activeNoteId) {
          mirrorLegacyText(text);
        }
        return indexOk;
      }
      const ok = safeSetStorage(NOTE_CONTENT_PREFIX + noteId, text);
      if (!ok) {
        volatileNoteContents.set(noteId, text);
        if (isQuotaExceededError(lastStorageError)) notifyStorageQuotaOnce();
        return false;
      }
      savedNoteSignatures.set(noteId, { hash: nextHash, size: nextSize });
      volatileNoteContents.delete(noteId);
      void scheduleFileHandleWriteBack(noteId, text);
      if (typeof onSharedNoteContentSaved === "function") onSharedNoteContentSaved(noteId);
      let indexOk = true;
      if (note) {
        note.updatedAt = Date.now();
        indexOk = saveWorkspaceIndex();
      }
      if (indexOk && volatileNoteContents.size === 0) {
        storageWarned = false;
      }
      if (noteId === workspaceState.activeNoteId) {
        mirrorLegacyText(text);
      }
      return indexOk;
    }

    let hasPendingInputSave = false;

    function loadWorkspace() {
      activeSelectionSequence++;
      hasPendingInputSave = false;
      activeEditVersion = 0;
      activeSavedVersion = 0;
      pendingMetaSaveVersion = 0;
      volatileNoteContents.clear();
      savedNoteSignatures.clear();
      clearNoteContentCache();
      noteSummaryCache.clear();
      librarySearchQuery = "";
      if (typeof document !== "undefined" && typeof document.getElementById === "function") {
        const searchEl = document.getElementById("librarySearchInput");
        if (searchEl && "value" in searchEl) searchEl.value = "";
      }
      if (typeof mobileSidebarOpen !== "undefined") mobileSidebarOpen = false;
      clearSaveTimers(true);
      if (saveDot && saveDot.classList) {
        saveDot.classList.remove("saving");
      }
      lastWorkspaceUndo = null;
      lastClearedContent = "";
      lastClearedNoteId = null;
      lastClearedFileName = "";
      lastClearedNoteTitle = "";
      lastClearedNoteTitleManual = false;
      const rawIndex = safeGetStorage(WORKSPACE_STORAGE_KEY);
      let parsed = null;
      if (typeof rawIndex === "string" && rawIndex.trim()) {
        try {
          const candidate = JSON.parse(rawIndex);
          if (candidate && typeof candidate === "object" && !Array.isArray(candidate) && (Array.isArray(candidate.folders) || Array.isArray(candidate.notes))) {
            parsed = candidate;
          }
        } catch (e) {
          parsed = null;
        }
      }

      if (parsed) {
        workspaceState = normalizeWorkspaceState(parsed);
        if (workspaceState.notes.length > 0 && !workspaceState.activeNoteId) {
          const isAllView = Boolean(workspaceState.ui && workspaceState.ui.sidebarView === "all");
          const topNote = isAllView
            ? workspaceState.notes.slice().sort((a, b) => (b.updatedAt - a.updatedAt) || (a.order - b.order))[0]
            : (workspaceState.notes.find(n => n.folderId === workspaceState.activeFolderId) ||
               workspaceState.notes.slice().sort((a, b) => (b.updatedAt - a.updatedAt) || (a.order - b.order))[0]);
          if (topNote) {
            workspaceState.activeFolderId = topNote.folderId;
            workspaceState.activeNoteId = topNote.id;
            saveWorkspaceIndex();
          }
        }
      } else {
        const legacyText = safeGetStorage(LEGACY_TEXT_KEY);
        if (typeof legacyText === "string" && legacyText.trim().length > 0) {
          const now = Date.now();
          const folderId = generateId("fld");
          const noteId = generateId("nte");
          const folder = { id: folderId, name: "General", order: 0, parentId: null, createdAt: now, updatedAt: now };
          const note = {
            id: noteId,
            folderId,
            title: extractTitleFromFirstLine(legacyText) || "Recovered Note",
            titleManual: false,
            kind: "text-note",
            sourceFileName: "",
            order: 0,
            createdAt: now,
            updatedAt: now
          };
          workspaceState = {
            version: 1,
            activeFolderId: folderId,
            activeNoteId: noteId,
            ui: { sidebarOpen: true, sidebarMode: "all-open", sidebarView: "folder", mathAlignMode: "left", strictMarkdownMode: true, readingOnly: true, editorLayout: "reader" },
            folders: [folder],
            notes: [note]
          };
          const noteOk = safeSetStorage(NOTE_CONTENT_PREFIX + noteId, legacyText);
          if (!noteOk) {
            volatileNoteContents.set(noteId, legacyText);
            if (isQuotaExceededError(lastStorageError)) notifyStorageQuotaOnce();
          }
          saveWorkspaceIndex();
        } else {
          workspaceState = {
            version: 1,
            activeFolderId: null,
            activeNoteId: null,
            ui: { sidebarOpen: true, sidebarMode: "all-open", sidebarView: "folder", mathAlignMode: "left", strictMarkdownMode: true, readingOnly: true, editorLayout: "reader" },
            folders: [],
            notes: []
          };
          saveWorkspaceIndex();
        }
      }

      applyWorkspaceUiState();
      if (workspaceState.activeNoteId) {
        const activeNote = workspaceState.notes.find(n => n.id === workspaceState.activeNoteId) || null;
        if (input) input.value = getNoteContent(workspaceState.activeNoteId);
        setActiveFileName(activeNote ? activeNote.title : "");
      } else {
        if (input) input.value = "";
        setActiveFileName("");
      }
      return getWorkspaceState();
    }

    function collectLegacyLocalStorageKeys() {
      const noteKeys = [];
      try {
        if (typeof localStorage !== "undefined" && typeof localStorage.length === "number") {
          for (let i = 0; i < localStorage.length; i++) {
            const k = localStorage.key(i);
            if (typeof k === "string" && k.startsWith(NOTE_CONTENT_PREFIX)) {
              noteKeys.push(k);
            }
          }
        }
      } catch (e) {}
      const rawWs = safeGetStorage(WORKSPACE_STORAGE_KEY);
      const rawLegacy = safeGetStorage(LEGACY_TEXT_KEY);
      return {
        rawWs,
        rawLegacy,
        noteKeys,
        hasAny: Boolean(
          (typeof rawWs === "string" && rawWs.trim().length > 0) ||
          noteKeys.length > 0 ||
          (typeof rawLegacy === "string" && rawLegacy.trim().length > 0)
        )
      };
    }

    async function migrateLocalStorageToIdbIfNeeded() {
      if (!isIdbActive()) return { migrated: false, count: 0 };
      const legacy = collectLegacyLocalStorageKeys();
      if (!legacy.hasAny) return { migrated: false, count: 0 };

      const existingMeta = await clarityDb.getMeta("workspace").catch(() => null);
      const existingMigration = await clarityDb.getMeta("migration").catch(() => null);
      const existingNotes = await clarityDb.getAllNotesMeta().catch(() => []);

      // Do not overwrite an already-populated IDB workspace unless a prior migration was interrupted
      if (existingNotes.length > 0 && (!existingMigration || existingMigration.status === "done")) {
        return { migrated: false, count: 0, skippedExistingIdb: true };
      }
      if (existingMeta && Array.isArray(existingMeta.folders) && existingMeta.folders.length > 0 && existingMigration && existingMigration.status === "done") {
        return { migrated: false, count: 0, skippedExistingIdb: true };
      }

      await clarityDb.putMeta({
        key: "migration",
        status: "in_progress",
        startedAt: Date.now()
      });

      let parsedWs = null;
      if (typeof legacy.rawWs === "string" && legacy.rawWs.trim()) {
        try {
          const cand = JSON.parse(legacy.rawWs);
          if (cand && typeof cand === "object" && !Array.isArray(cand) && (Array.isArray(cand.folders) || Array.isArray(cand.notes))) {
            parsedWs = cand;
          }
        } catch (e) {
          parsedWs = null;
        }
      }

      const contentById = new Map();
      let normalized;
      if (parsedWs) {
        normalized = normalizeWorkspaceState(parsedWs);
        for (const n of normalized.notes) {
          const raw = safeGetStorage(NOTE_CONTENT_PREFIX + n.id);
          contentById.set(n.id, raw === null ? "" : raw);
        }
        // Adopt any orphaned clarityPadNote_<id> keys present in localStorage
        const knownIds = new Set(normalized.notes.map(n => n.id));
        for (const k of legacy.noteKeys) {
          const nid = k.slice(NOTE_CONTENT_PREFIX.length);
          if (!nid || knownIds.has(nid)) continue;
          const raw = safeGetStorage(k);
          if (typeof raw !== "string") continue;
          const now = Date.now();
          if (normalized.folders.length === 0) {
            const fldId = generateId("fld");
            normalized.folders.push({ id: fldId, name: "General", order: 0, parentId: null, createdAt: now, updatedAt: now });
          }
          const targetFldId = normalized.folders[0].id;
          const orphanNote = {
            id: nid,
            folderId: targetFldId,
            title: extractTitleFromFirstLine(raw) || "Recovered Note",
            titleManual: false,
            kind: "text-note",
            sourceFileName: "",
            order: normalized.notes.filter(x => x.folderId === targetFldId).length,
            createdAt: now,
            updatedAt: now
          };
          normalized.notes.push(orphanNote);
          contentById.set(nid, raw);
        }
      } else if (typeof legacy.rawLegacy === "string" && legacy.rawLegacy.trim().length > 0) {
        const now = Date.now();
        const folderId = generateId("fld");
        const noteId = generateId("nte");
        normalized = {
          version: 1,
          activeFolderId: folderId,
          activeNoteId: noteId,
          ui: { sidebarOpen: true, sidebarView: "folder", mathAlignMode: "left", strictMarkdownMode: true, readingOnly: false },
          folders: [{ id: folderId, name: "General", order: 0, parentId: null, createdAt: now, updatedAt: now }],
          notes: [{
            id: noteId,
            folderId,
            title: extractTitleFromFirstLine(legacy.rawLegacy) || "Recovered Note",
            titleManual: false,
            kind: "text-note",
            sourceFileName: "",
            order: 0,
            createdAt: now,
            updatedAt: now
          }]
        };
        contentById.set(noteId, legacy.rawLegacy);
      } else {
        normalized = {
          version: 1,
          activeFolderId: null,
          activeNoteId: null,
          ui: { sidebarOpen: true, sidebarView: "folder", mathAlignMode: "left", strictMarkdownMode: true, readingOnly: false },
          folders: [],
          notes: []
        };
      }

      const entries = normalized.notes.map(n => {
        const text = contentById.has(n.id) ? contentById.get(n.id) : "";
        enrichNoteMeta(n, text);
        return { note: { ...n }, content: text };
      });

      const metaRecord = {
        key: "workspace",
        version: 2,
        activeFolderId: normalized.activeFolderId,
        activeNoteId: normalized.activeNoteId,
        ui: { ...normalized.ui },
        folders: normalized.folders.map(f => ({ ...f })),
        updatedAt: Date.now()
      };

      const BATCH_SIZE = 50;
      for (let i = 0; i < entries.length; i += BATCH_SIZE) {
        await clarityDb.putNotesAndContentsBatch(entries.slice(i, i + BATCH_SIZE));
      }
      await clarityDb.putMeta(metaRecord);

      // Verification gate BEFORE removing any data from localStorage
      const verifiedMeta = await clarityDb.getMeta("workspace");
      const verifiedNotes = await clarityDb.getAllNotesMeta();
      if (!verifiedMeta || !Array.isArray(verifiedMeta.folders) || verifiedMeta.folders.length !== normalized.folders.length) {
        throw new Error("IndexedDB migration verification failed: workspace meta mismatch");
      }
      const verifiedIds = new Set(verifiedNotes.map(n => n.id));
      for (const entry of entries) {
        if (!verifiedIds.has(entry.note.id)) {
          throw new Error(`IndexedDB migration verification failed: missing note ${entry.note.id}`);
        }
        const storedText = await clarityDb.getContent(entry.note.id);
        if (typeof storedText !== "string" || storedText.length !== entry.content.length || computeFastHash(storedText) !== entry.note.hash) {
          throw new Error(`IndexedDB migration verification failed: content mismatch for ${entry.note.id}`);
        }
      }

      await clarityDb.putMeta({
        key: "migration",
        status: "done",
        completedAt: Date.now(),
        migratedCount: entries.length
      });

      // Safe cleanup AFTER full verification succeeded
      safeRemoveStorage(WORKSPACE_STORAGE_KEY);
      safeRemoveStorage(LEGACY_TEXT_KEY);
      for (const k of legacy.noteKeys) {
        safeRemoveStorage(k);
      }
      for (const entry of entries) {
        safeRemoveStorage(NOTE_CONTENT_PREFIX + entry.note.id);
      }
      return { migrated: true, count: entries.length };
    }

    async function loadWorkspaceFromIdb() {
      activeSelectionSequence++;
      hasPendingInputSave = false;
      activeEditVersion = 0;
      activeSavedVersion = 0;
      pendingMetaSaveVersion = 0;
      volatileNoteContents.clear();
      savedNoteSignatures.clear();
      clearNoteContentCache();
      noteSummaryCache.clear();
      librarySearchQuery = "";
      if (typeof document !== "undefined" && typeof document.getElementById === "function") {
        const searchEl = document.getElementById("librarySearchInput");
        if (searchEl && "value" in searchEl) searchEl.value = "";
      }
      if (typeof mobileSidebarOpen !== "undefined") mobileSidebarOpen = false;
      clearSaveTimers(true);
      if (saveDot && saveDot.classList) saveDot.classList.remove("saving");
      lastWorkspaceUndo = null;
      lastClearedContent = "";
      lastClearedNoteId = null;
      lastClearedFileName = "";
      lastClearedNoteTitle = "";
      lastClearedNoteTitleManual = false;

      const [metaRec, notesMeta] = await Promise.all([
        clarityDb.getMeta("workspace").catch(() => null),
        clarityDb.getAllNotesMeta().catch(() => [])
      ]);

      if (metaRec && typeof metaRec === "object") {
        workspaceState = normalizeWorkspaceState({
          version: metaRec.version || 2,
          activeFolderId: metaRec.activeFolderId,
          activeNoteId: metaRec.activeNoteId,
          ui: metaRec.ui,
          folders: metaRec.folders || [],
          notes: notesMeta || []
        });
        if (workspaceState.notes.length > 0 && !workspaceState.activeNoteId) {
          const isAllView = Boolean(workspaceState.ui && workspaceState.ui.sidebarView === "all");
          const topNote = isAllView
            ? workspaceState.notes.slice().sort((a, b) => (b.updatedAt - a.updatedAt) || (a.order - b.order))[0]
            : (workspaceState.notes.find(n => n.folderId === workspaceState.activeFolderId) ||
               workspaceState.notes.slice().sort((a, b) => (b.updatedAt - a.updatedAt) || (a.order - b.order))[0]);
          if (topNote) {
            workspaceState.activeFolderId = topNote.folderId;
            workspaceState.activeNoteId = topNote.id;
            saveWorkspaceIndex();
          }
        }
      } else {
        workspaceState = {
          version: 2,
          activeFolderId: null,
          activeNoteId: null,
          ui: { sidebarOpen: true, sidebarMode: "all-open", sidebarView: "folder", mathAlignMode: "left", strictMarkdownMode: true, readingOnly: true, editorLayout: "reader" },
          folders: [],
          notes: []
        };
        await clarityDb.putMeta(buildWorkspaceMetaRecord()).catch(() => {});
      }

      applyWorkspaceUiState();
      if (workspaceState.activeNoteId) {
        const activeNote = workspaceState.notes.find(n => n.id === workspaceState.activeNoteId) || null;
        const activeContent = await getNoteContentAsync(workspaceState.activeNoteId);
        if (activeNote && (activeNote.snippet === undefined || activeNote.hash === undefined)) {
          enrichNoteMeta(activeNote, activeContent);
        }
        if (input) input.value = activeContent;
        setActiveFileName(activeNote ? activeNote.title : "");
      } else {
        if (input) input.value = "";
        setActiveFileName("");
      }
      return getWorkspaceState();
    }

    async function initStorageAndWorkspace() {
      if (typeof window !== "undefined") window.__clarityPadReady = false;
      let idbOpened = false;
      try {
        await clarityDb.open();
        idbOpened = true;
      } catch (err) {
        idbOpened = false;
      }

      if (!idbOpened) {
        storageBackend = "localStorage";
        if (typeof window !== "undefined") window.__clarityStorageBackend = "localStorage";
        loadWorkspace();
        syncWorkspaceView();
        renderPreview();
        refreshStorageEstimate(false);
        if (typeof window !== "undefined") window.__clarityPadReady = true;
        if (typeof initPwaAndMobileRoutes === "function") initPwaAndMobileRoutes();
        if (typeof initSharedSpaces === "function") void initSharedSpaces();
        if (typeof location !== "undefined" && location && location.protocol) {
          showToast("⚠️ IndexedDB unavailable — using localStorage fallback (~5–10 MB limit).", 5000);
        }
        return { backend: "localStorage" };
      }

      storageBackend = "indexeddb";
      if (typeof window !== "undefined") window.__clarityStorageBackend = "indexeddb";

      try {
        await migrateLocalStorageToIdbIfNeeded();
      } catch (err) {
        console.error("localStorage to IndexedDB migration error:", err);
        showToast("⚠️ Migration interrupted — your original localStorage notes remain safe and will retry next reload.", 5000);
      }

      await loadWorkspaceFromIdb();
      syncWorkspaceView();
      renderPreview();
      if (typeof window !== "undefined") window.__clarityPadReady = true;
      if (typeof initPwaAndMobileRoutes === "function") initPwaAndMobileRoutes();
      if (typeof initSharedSpaces === "function") void initSharedSpaces();

      // Request persistent storage & update storage estimate without blocking startup
      (async () => {
        try {
          if (typeof navigator !== "undefined" && navigator.storage && typeof navigator.storage.persist === "function") {
            storagePersisted = await navigator.storage.persist();
          }
        } catch (e) {}
        await refreshStorageEstimate(false);
        if (typeof loadBackupSettingsAndHandles === "function") {
          await loadBackupSettingsAndHandles().catch(() => {});
        }
      })();

      return { backend: "indexeddb" };
    }

    function flushActiveNoteSave(onlyIfDirty = false) {
      if (onlyIfDirty && !hasPendingInputSave && !pendingMetaSaveVersion && activeEditVersion === activeSavedVersion && !(typeof window !== "undefined" && (window.__saveTimer || window.__inputTimer || window.__titleSyncTimer))) {
        return;
      }
      hasPendingInputSave = false;
      activeEditVersion++;
      activeSavedVersion = activeEditVersion;
      pendingMetaSaveVersion = 0;
      clearSaveTimers(true);
      if (saveDot && saveDot.classList) {
        saveDot.classList.remove("saving");
      }
      if (!input) return;
      if (workspaceState && workspaceState.activeNoteId) {
        saveNoteContent(workspaceState.activeNoteId, input.value);
      } else {
        const ok = safeSetStorage(LEGACY_TEXT_KEY, input.value);
        if (!ok && isQuotaExceededError(lastStorageError)) notifyStorageQuotaOnce();
      }
    }

    let mobileSidebarOpen = false;
    let mobileNavScreen = "note"; // "folders" | "notes" | "note" | "all"
    let tabletFoldersDrawerOpen = false;
    let tabletSidebarCollapsed = false;
    let deferredInstallPrompt = null;
    let mobileVisitCounted = false;
    let draggingNoteId = null;
    let activeInlineRename = null;
    let openRowMenuNoteId = null;
    let openMovePopoverNoteId = null;

    function isMobileViewport() {
      if (typeof window === "undefined" || typeof window.innerWidth !== "number") return false;
      const w = window.innerWidth;
      const h = typeof window.innerHeight === "number" ? window.innerHeight : 900;
      return w <= 767 || (w <= 820 && h < 520);
    }

    function isTabletViewport() {
      if (typeof window === "undefined" || typeof window.innerWidth !== "number") return false;
      const w = window.innerWidth;
      return !isMobileViewport() && w >= 768 && w <= 1180;
    }

    function parseMobileHashRoute(rawHash) {
      const h = String(rawHash || "").trim();
      if (h.startsWith("#space=")) {
        return { type: "space", raw: h };
      }
      if (h.startsWith("#/f/")) {
        const rawId = h.slice(4);
        let folderId = rawId;
        try { folderId = decodeURIComponent(rawId); } catch (_) {}
        return { type: "folder", folderId };
      }
      if (h.startsWith("#/n/")) {
        const rawId = h.slice(4);
        let noteId = rawId;
        try { noteId = decodeURIComponent(rawId); } catch (_) {}
        return { type: "note", noteId };
      }
      if (h === "#/" || h === "#") {
        return { type: "folders" };
      }
      return { type: "root" };
    }

    function buildMobileScreenRouteUpdate({ screen, folderId = null, noteId = null, currentHash = "", currentHref = "" } = {}) {
      const h = String(currentHash || "");
      const preserveSpace = h.startsWith("#space=");
      const state = {
        clarityMobileScreen: screen || "note",
        folderId: folderId || null,
        noteId: noteId || null
      };
      if (preserveSpace) {
        return {
          state,
          hash: h,
          url: currentHref || undefined,
          preservedSpace: true
        };
      }
      let nextHash = "";
      if (screen === "notes") {
        nextHash = `#/f/${encodeURIComponent(folderId || "all")}`;
      } else if (screen === "note" && noteId) {
        nextHash = `#/n/${encodeURIComponent(noteId)}`;
      }
      let base = "";
      if (currentHref) {
        base = String(currentHref).split("#")[0];
      } else if (typeof location !== "undefined" && location && location.pathname) {
        base = `${location.pathname}${location.search || ""}`;
      }
      return {
        state,
        hash: nextHash,
        url: nextHash ? `${base}${nextHash}` : (base || undefined),
        preservedSpace: false
      };
    }

    function shouldShowPwaInstallHint({ isMobile, visitCount, isStandalone, dismissed, hasBeforeInstallPrompt } = {}) {
      if (!isMobile || isStandalone || dismissed) return false;
      return Boolean(hasBeforeInstallPrompt || Number(visitCount) >= 2);
    }

    function pushMobileRouteState(screen, folderId, noteId) {
      const hist = (typeof window !== "undefined" && window && window.history)
        ? window.history
        : (typeof history !== "undefined" ? history : null);
      if (!hist || typeof hist.pushState !== "function") return;
      try {
        const curHash = (typeof location !== "undefined" && location && location.hash) ? location.hash : "";
        const curHref = (typeof location !== "undefined" && location && location.href) ? location.href : "";
        const upd = buildMobileScreenRouteUpdate({
          screen,
          folderId,
          noteId,
          currentHash: curHash,
          currentHref: curHref
        });
        hist.pushState(upd.state, "", upd.url);
      } catch (_) {}
    }

    function navigateMobileScreen(screen, opts = {}) {
      const next = (screen === "folders" || screen === "notes" || screen === "all" || screen === "note")
        ? screen
        : "note";
      closeMobileStageMoreMenu();
      mobileNavScreen = next;
      mobileSidebarOpen = next !== "note";
      if (opts && opts.pushHistory && isMobileViewport()) {
        const fId = opts.folderId || (workspaceState && workspaceState.ui && workspaceState.ui.sidebarView === "all" ? "all" : (workspaceState && workspaceState.activeFolderId)) || "all";
        const nId = opts.noteId || (workspaceState && workspaceState.activeNoteId) || null;
        pushMobileRouteState(next, fId, nId);
      }
      if (typeof syncWorkspaceView === "function" && !(opts && opts.skipSync)) {
        syncWorkspaceView();
      }
    }

    function getSidebarMode() {
      if (isMobileViewport()) return mobileSidebarOpen ? "all-open" : "collapsed";
      if (isTabletViewport()) {
        if (tabletSidebarCollapsed) return "collapsed";
        return tabletFoldersDrawerOpen ? "all-open" : "notes-only";
      }
      if (!workspaceState || !workspaceState.ui) return "all-open";
      const mode = workspaceState.ui.sidebarMode;
      if (mode === "all-open" || mode === "notes-only" || mode === "collapsed") {
        return mode;
      }
      return workspaceState.ui.sidebarOpen === false ? "collapsed" : "all-open";
    }

    function isSidebarCurrentlyOpen() {
      return getSidebarMode() !== "collapsed";
    }

    function updateSidebarToggleUi(isWorkspaceEmpty, sidebarOpen) {
      const mode = getSidebarMode();
      const isMobile = isMobileViewport();
      const isTablet = isTabletViewport();
      const hasActiveNote = Boolean(workspaceState && workspaceState.activeNoteId);

      const appShellEl = document.getElementById("appShell");
      if (appShellEl && typeof appShellEl.setAttribute === "function" && typeof appShellEl.removeAttribute === "function") {
        if (isMobile) {
          appShellEl.setAttribute("data-mobile-screen", mobileNavScreen);
          appShellEl.removeAttribute("data-tablet-folders");
        } else if (isTablet) {
          appShellEl.removeAttribute("data-mobile-screen");
          appShellEl.setAttribute("data-tablet-folders", tabletFoldersDrawerOpen ? "open" : "closed");
        } else {
          appShellEl.removeAttribute("data-mobile-screen");
          appShellEl.removeAttribute("data-tablet-folders");
        }
      }

      const sidebarEl = document.getElementById("librarySidebar");
      if (sidebarEl && sidebarEl.classList && typeof sidebarEl.classList.toggle === "function") {
        sidebarEl.classList.toggle("notes-only", mode === "notes-only");
      }

      const newFldBtn = document.getElementById("newFolderBtn");
      if (newFldBtn && newFldBtn.style && typeof newFldBtn.hidden === "boolean") {
        const hideNewFld = Boolean(mode !== "all-open");
        newFldBtn.hidden = hideNewFld;
        newFldBtn.style.display = hideNewFld ? "none" : "";
      }

      const btn = document.getElementById("libraryToggleBtn");
      if (btn && btn.style && typeof btn.hidden === "boolean") {
        const hideBtn = Boolean(mode !== "all-open");
        btn.hidden = hideBtn;
        btn.style.display = hideBtn ? "none" : "";
        const active = mode === "all-open";
        if (btn.classList && typeof btn.classList.toggle === "function") {
          btn.classList.toggle("active", active);
        }
        if (typeof btn.setAttribute === "function") {
          btn.setAttribute("aria-pressed", String(active));
        }
      }

      const notesToggleBtn = document.getElementById("notesSidebarToggleBtn");
      if (notesToggleBtn && notesToggleBtn.style && typeof notesToggleBtn.hidden === "boolean") {
        const showNotesToggle = Boolean(mode === "notes-only" || (isTablet && !tabletSidebarCollapsed));
        notesToggleBtn.hidden = !showNotesToggle;
        notesToggleBtn.style.display = showNotesToggle ? "" : "none";
      }

      const stageLeft = document.getElementById("stageTopLeftControls");
      if (stageLeft && stageLeft.style && typeof stageLeft.hidden === "boolean") {
        stageLeft.hidden = false;
        stageLeft.style.display = "";
      }
      const stageSidebarBtn = document.getElementById("stageSidebarToggleBtn");
      if (stageSidebarBtn && stageSidebarBtn.style && typeof stageSidebarBtn.hidden === "boolean") {
        const showStageToggle = Boolean(mode === "collapsed" && !isMobile);
        stageSidebarBtn.hidden = !showStageToggle;
        stageSidebarBtn.style.display = showStageToggle ? "" : "none";
      }

      const mobileBackLabel = document.getElementById("mobileNoteBackLabel");
      if (mobileBackLabel && workspaceState) {
        const isAllView = Boolean(workspaceState.ui && workspaceState.ui.sidebarView === "all");
        const activeFolder = Array.isArray(workspaceState.folders)
          ? workspaceState.folders.find(f => f.id === workspaceState.activeFolderId)
          : null;
        mobileBackLabel.textContent = isAllView ? t("allNotes") : (activeFolder ? activeFolder.name : t("notesLabel"));
      }

      const stageRight = document.getElementById("stageTopRightControls");
      if (stageRight && stageRight.style && typeof stageRight.hidden === "boolean") {
        const showStageRight = Boolean(!isWorkspaceEmpty && hasActiveNote);
        stageRight.hidden = !showStageRight;
        stageRight.style.display = showStageRight ? "" : "none";
      }

      const mobileEditDoneBtn = document.getElementById("mobileEditDoneBtn");
      if (mobileEditDoneBtn && typeof mobileEditDoneBtn.hidden === "boolean") {
        const isEditingMobile = Boolean(isMobile && !isWorkspaceEmpty && hasActiveNote && typeof getEditorLayout === "function" && getEditorLayout() !== "reader");
        mobileEditDoneBtn.hidden = !isEditingMobile;
      }

      const mobileMoreBtn = document.getElementById("mobileStageMoreBtn");
      if (mobileMoreBtn && typeof mobileMoreBtn.hidden === "boolean") {
        mobileMoreBtn.hidden = !(isMobile && !isWorkspaceEmpty && hasActiveNote);
      }

      const composeFab = document.getElementById("mobileComposeFabBtn");
      if (composeFab && typeof composeFab.hidden === "boolean") {
        const joinActive = Boolean(typeof isSpaceJoinPreviewActive === "function" && isSpaceJoinPreviewActive());
        const showFab = Boolean(isMobile && !isWorkspaceEmpty && !joinActive && (mobileNavScreen === "folders" || mobileNavScreen === "notes"));
        composeFab.hidden = !showFab;
      }

      const emptySettingsBtn = document.getElementById("emptySettingsBtn");
      if (emptySettingsBtn && emptySettingsBtn.style && typeof emptySettingsBtn.hidden === "boolean") {
        const hideEmptySettings = Boolean(sidebarOpen);
        emptySettingsBtn.hidden = hideEmptySettings;
        emptySettingsBtn.style.display = hideEmptySettings ? "none" : "";
      }
    }

    function toggleLibrarySidebar(force) {
      if (!workspaceState) {
        return;
      }
      closeRowActionMenu();
      closeMoveNotePopover();
      closeMobileStageMoreMenu();
      if (isMobileViewport()) {
        const nextOpen = typeof force === "boolean" ? force : !mobileSidebarOpen;
        mobileSidebarOpen = nextOpen;
        mobileNavScreen = nextOpen ? "all" : "note";
      } else if (isTabletViewport()) {
        if (force === true) {
          tabletSidebarCollapsed = false;
          tabletFoldersDrawerOpen = true;
        } else if (force === false) {
          if (tabletFoldersDrawerOpen) tabletFoldersDrawerOpen = false;
          else tabletSidebarCollapsed = true;
        } else {
          if (tabletSidebarCollapsed) {
            tabletSidebarCollapsed = false;
            tabletFoldersDrawerOpen = false;
          } else {
            tabletFoldersDrawerOpen = !tabletFoldersDrawerOpen;
          }
        }
      } else {
        let nextMode;
        if (typeof force === "boolean") {
          nextMode = force ? "all-open" : "collapsed";
        } else {
          const cur = getSidebarMode();
          nextMode = cur === "collapsed" ? "all-open" : "collapsed";
        }
        if (!workspaceState.ui) {
          workspaceState.ui = {
            sidebarOpen: nextMode !== "collapsed",
            sidebarMode: nextMode,
            sidebarView: "folder",
            mathAlignMode: "left",
            strictMarkdownMode: true,
            readingOnly: true,
            editorLayout: "reader"
          };
        } else {
          workspaceState.ui.sidebarMode = nextMode;
          workspaceState.ui.sidebarOpen = nextMode !== "collapsed";
        }
        saveWorkspaceIndex();
      }
      syncWorkspaceView();
    }

    function syncWorkspaceView() {
      syncModeButtons();
      const wsEmpty = document.getElementById("workspaceEmptyState");
      const fldEmpty = document.getElementById("folderEmptyState");
      const wrapEl = document.getElementById("wrap");
      const appShellEl = document.getElementById("appShell");
      const sidebarEl = document.getElementById("librarySidebar");
      const backdropEl = document.getElementById("sidebarBackdrop");
      const hasEmptyStateDom = Boolean(
        wsEmpty && wsEmpty.style && typeof wsEmpty.hidden === "boolean" &&
        fldEmpty && fldEmpty.style && typeof fldEmpty.hidden === "boolean"
      );
      if (hasEmptyStateDom) {
        const isWorkspaceEmpty = workspaceState.folders.length === 0 && workspaceState.notes.length === 0;
        const isAllView = Boolean(workspaceState.ui && workspaceState.ui.sidebarView === "all");
        const activeNotes = isAllView
          ? workspaceState.notes
          : (workspaceState.activeFolderId
              ? workspaceState.notes.filter(n => n.folderId === workspaceState.activeFolderId)
              : []);
        const spacesOn = Boolean(typeof isSharedSpacesEnabled === "function" && isSharedSpacesEnabled());
        const activeFolderObj = (!isAllView && workspaceState.activeFolderId)
          ? workspaceState.folders.find(f => f.id === workspaceState.activeFolderId) || null
          : null;
        const isActiveSharedFolder = Boolean(activeFolderObj && activeFolderObj.sharedSpace);
        const visibleActiveNotes = (spacesOn && typeof isSystemHiddenNote === "function")
          ? activeNotes.filter(n => !isSystemHiddenNote(n))
          : activeNotes;
        const isFolderEmpty = !isWorkspaceEmpty && visibleActiveNotes.length === 0;
        const sidebarOpen = isSidebarCurrentlyOpen();

        const joinPreviewActive = Boolean(typeof isSpaceJoinPreviewActive === "function" && isSpaceJoinPreviewActive());
        const joinPreviewEl = document.getElementById("spaceJoinPreviewStage");
        if (joinPreviewEl && joinPreviewEl.style && typeof joinPreviewEl.hidden === "boolean") {
          joinPreviewEl.hidden = !joinPreviewActive;
          joinPreviewEl.style.display = joinPreviewActive ? "" : "none";
        }

        wsEmpty.hidden = joinPreviewActive || !isWorkspaceEmpty;
        wsEmpty.style.display = (!joinPreviewActive && isWorkspaceEmpty) ? "" : "none";
        if (appShellEl && appShellEl.style && typeof appShellEl.hidden === "boolean") {
          appShellEl.hidden = false;
          appShellEl.style.display = "";
        }
        fldEmpty.hidden = joinPreviewActive || !isFolderEmpty;
        fldEmpty.style.display = (!joinPreviewActive && isFolderEmpty) ? "" : "none";
        if (isFolderEmpty && !joinPreviewActive) {
          const showSharedEmpty = Boolean(spacesOn && isActiveSharedFolder);
          const fldTitle = document.getElementById("folderEmptyStateTitle");
          const localEmptyActions = document.getElementById("folderLocalEmptyActions");
          const sharedEmptyCard = document.getElementById("sharedFolderEmptyCard");
          if (sharedEmptyCard && typeof sharedEmptyCard.hidden === "boolean") {
            sharedEmptyCard.hidden = !showSharedEmpty;
            if (showSharedEmpty) {
              const scTitle = document.getElementById("sharedEmptyCardTitle");
              const scWrite = document.getElementById("sharedEmptyWriteBtn");
              const scImp = document.getElementById("sharedEmptyImportBtn");
              const scPaste = document.getElementById("sharedEmptyPasteAiBtn");
              const scInv = document.getElementById("sharedEmptyInviteLink");
              const scExam = document.getElementById("sharedEmptyExamPromptLink");
              if (scTitle) scTitle.textContent = t("emptySharedFolderTitle");
              if (scWrite) scWrite.textContent = t("writeANoteBtn");
              if (scImp) scImp.textContent = t("importFilesBtn");
              if (scPaste) scPaste.textContent = t("pasteAiAnswerBtn");
              if (scInv) scInv.textContent = t("invitePeopleLink");
              if (scExam) scExam.textContent = t("turnOldExamLink");
            }
          }
          if (localEmptyActions && typeof localEmptyActions.hidden === "boolean") localEmptyActions.hidden = showSharedEmpty;
          if (fldTitle) {
            fldTitle.hidden = showSharedEmpty;
            if (!showSharedEmpty) fldTitle.textContent = t("noNoteSelected");
          }
        }
        if (wrapEl && wrapEl.style) {
          wrapEl.style.display = (joinPreviewActive || isWorkspaceEmpty || isFolderEmpty) ? "none" : "";
        }
        if (sidebarEl && sidebarEl.style && typeof sidebarEl.hidden === "boolean") {
          sidebarEl.hidden = !sidebarOpen;
          sidebarEl.style.display = sidebarOpen ? "" : "none";
          sidebarEl.style.top = "";
        }
        if (backdropEl && backdropEl.style && typeof backdropEl.hidden === "boolean") {
          const showBackdrop = Boolean(
            (isMobileViewport() && sidebarOpen && mobileNavScreen === "all") ||
            (isTabletViewport() && tabletFoldersDrawerOpen)
          );
          backdropEl.hidden = !showBackdrop;
          backdropEl.style.display = showBackdrop ? "" : "none";
        }
        updateSidebarToggleUi(isWorkspaceEmpty, sidebarOpen);
      }
      if (typeof renderLibrarySidebar === "function") {
        renderLibrarySidebar();
      }
      if (typeof syncSharedSpacesChrome === "function") {
        syncSharedSpacesChrome();
      }
    }

    function syncResponsiveViewportMode() {
      if (!workspaceState) return;
      if (isMobileViewport()) {
        if (!mobileSidebarOpen) mobileNavScreen = "note";
      } else {
        mobileSidebarOpen = false;
        mobileNavScreen = "note";
      }
      syncWorkspaceView();
    }

    function closeMobileStageMoreMenu() {
      const menu = document.getElementById("mobileStageMoreMenu");
      const btn = document.getElementById("mobileStageMoreBtn");
      if (menu) menu.hidden = true;
      if (btn && typeof btn.setAttribute === "function") btn.setAttribute("aria-expanded", "false");
    }

    function toggleMobileStageMoreMenu(force) {
      const menu = document.getElementById("mobileStageMoreMenu");
      const btn = document.getElementById("mobileStageMoreBtn");
      if (!menu) return;
      const open = typeof force === "boolean" ? force : Boolean(menu.hidden);
      if (!open) {
        closeMobileStageMoreMenu();
        return;
      }
      buildMobileStageMoreMenu(menu);
      menu.hidden = false;
      if (btn && typeof btn.setAttribute === "function") btn.setAttribute("aria-expanded", "true");
    }

    function buildMobileStageMoreMenu(menu) {
      if (!menu || typeof document.createElement !== "function") return;
      menu.innerHTML = "";
      const activeNote = workspaceState && workspaceState.activeNoteId
        ? workspaceState.notes.find(n => n.id === workspaceState.activeNoteId)
        : null;
      const activeFolder = activeNote && Array.isArray(workspaceState.folders)
        ? workspaceState.folders.find(f => f.id === activeNote.folderId)
        : null;
      const isEditing = typeof getEditorLayout === "function" && getEditorLayout() !== "reader";

      const addBtn = (label, onClick, actionName) => {
        const b = document.createElement("button");
        b.type = "button";
        b.setAttribute("role", "menuitem");
        if (actionName) b.setAttribute("data-action", actionName);
        b.textContent = label;
        b.addEventListener("click", e => {
          e.stopPropagation();
          closeMobileStageMoreMenu();
          onClick();
        });
        menu.appendChild(b);
      };

      addBtn(isEditing ? t("doneBtn") : t("editBtn"), () => {
        setEditorLayout(isEditing ? "reader" : "split", { persist: true, syncButtons: true, focusEditor: !isEditing });
      }, isEditing ? "mobile-done" : "mobile-edit");
      addBtn(t("findMenuLabel"), () => { if (typeof toggleFindBar === "function") toggleFindBar(); }, "mobile-find");
      addBtn(t("contentsMenuLabel"), () => { if (typeof toggleOutline === "function") toggleOutline(); }, "mobile-contents");

      if (activeFolder && activeFolder.sharedSpace && activeNote && typeof openVersionHistoryModal === "function") {
        addBtn(t("versionHistory"), () => openVersionHistoryModal(activeNote.id), "mobile-history");
      }

      const spacesActive = Boolean(typeof isSharedSpacesEnabled === "function" && isSharedSpacesEnabled());
      if (spacesActive && activeFolder && typeof appendExpandableMenuSubmenu === "function") {
        const mkSubItem = (label, action, fn) => {
          const item = document.createElement("button");
          item.type = "button";
          item.setAttribute("role", "menuitem");
          item.setAttribute("data-action", action);
          item.textContent = label;
          item.addEventListener("click", e => {
            e.stopPropagation();
            closeMobileStageMoreMenu();
            fn();
          });
          return item;
        };
        appendExpandableMenuSubmenu(menu, {
          toggleAction: "mobile-use-with-ai",
          label: t("useWithAI"),
          items: [
            mkSubItem(t("copyForAI"), "copy-for-ai", () => { if (typeof openCopyForAiModal === "function") openCopyForAiModal(activeFolder.id); }),
            mkSubItem(t("promptTemplates"), "prompts", () => { if (typeof openSpacePromptsModal === "function") openSpacePromptsModal(activeFolder.id); }),
            mkSubItem(t("pasteAIAnswer"), "paste-ai", () => { if (typeof openPasteAiModal === "function") openPasteAiModal(activeFolder.id); })
          ]
        });
        const sendItems = [
          mkSubItem(t("markdownFile"), "send-copy-md", () => { if (activeNote) downloadNoteMarkdownById(activeNote.id); }),
          mkSubItem(t("pdfFile"), "send-copy-pdf", () => { if (activeNote) void printNotePdfById(activeNote.id); })
        ];
        if (activeFolder.sharedSpace && activeNote) {
          sendItems.push(mkSubItem(t("suggestionFileNoAccount"), "send-copy-suggestion", () => {
            if (typeof exportNoteSuggestionFileById === "function") exportNoteSuggestionFileById(activeNote.id);
          }));
        }
        appendExpandableMenuSubmenu(menu, {
          toggleAction: "mobile-send-copy",
          label: t("sendCopy"),
          items: sendItems
        });
      } else if (activeNote) {
        addBtn(t("sendCopy") + " (.md)", () => downloadNoteMarkdownById(activeNote.id), "mobile-send-md");
      }
    }

    function openJoinPreviewMobileNote(noteTitle) {
      const stage = document.getElementById("spaceJoinPreviewStage");
      const bar = document.getElementById("joinPreviewMobileNoteBar");
      const lbl = document.getElementById("joinPreviewBackLabel");
      if (!stage || !isMobileViewport()) return;
      if (lbl && typeof spaceRuntime === "object" && spaceRuntime && spaceRuntime.joinPreview) {
        lbl.textContent = spaceRuntime.joinPreview.spaceDisplayName || t("notesLabel");
      }
      if (stage.classList) stage.classList.add("mobile-join-note-open");
      if (bar) bar.hidden = false;
      const hist = (typeof window !== "undefined" && window && window.history)
        ? window.history
        : (typeof history !== "undefined" ? history : null);
      if (hist && typeof hist.pushState === "function") {
        try {
          const href = (typeof location !== "undefined" && location && location.href) ? location.href : undefined;
          hist.pushState({ clarityJoinNotePath: noteTitle || "note" }, "", href);
        } catch (_) {}
      }
    }

    function closeJoinPreviewMobileNote() {
      const stage = document.getElementById("spaceJoinPreviewStage");
      const bar = document.getElementById("joinPreviewMobileNoteBar");
      if (stage && stage.classList) stage.classList.remove("mobile-join-note-open");
      if (bar) bar.hidden = true;
    }

    function dismissPwaInstallHint() {
      safeSetStorage("claritypad.pwaHintDismissed", "1");
      const banner = document.getElementById("pwaInstallHintBanner");
      if (banner) banner.hidden = true;
    }

    async function triggerPwaInstallPrompt() {
      if (!deferredInstallPrompt) return;
      try {
        await deferredInstallPrompt.prompt();
      } catch (_) {}
      deferredInstallPrompt = null;
      dismissPwaInstallHint();
    }

    function refreshPwaInstallHintVisibility() {
      const banner = document.getElementById("pwaInstallHintBanner");
      if (!banner) return;
      const isMobile = isMobileViewport();
      const count = Number(safeGetStorage("claritypad.mobileVisitCount") || "0") || 0;
      const dismissed = safeGetStorage("claritypad.pwaHintDismissed") === "1";
      let isStandalone = false;
      try {
        isStandalone = Boolean(
          (typeof window !== "undefined" && window.matchMedia && window.matchMedia("(display-mode: standalone)").matches) ||
          (typeof navigator !== "undefined" && navigator.standalone === true)
        );
      } catch (_) {}
      const show = shouldShowPwaInstallHint({
        isMobile,
        visitCount: count,
        isStandalone,
        dismissed,
        hasBeforeInstallPrompt: Boolean(deferredInstallPrompt)
      });
      banner.hidden = !show;
      const subEl = document.getElementById("pwaInstallSubtext");
      const actBtn = document.getElementById("pwaInstallActionBtn");
      if (subEl) subEl.hidden = Boolean(deferredInstallPrompt);
      if (actBtn) actBtn.hidden = !deferredInstallPrompt;
    }

    let mobileAndPwaListenersAttached = false;

    function handleMobileRouteChangeFromBrowser(poppedState) {
      if (typeof closeMobileStageMoreMenu === "function") closeMobileStageMoreMenu();
      const jpStage = document.getElementById("spaceJoinPreviewStage");
      if (jpStage && jpStage.classList && jpStage.classList.contains("mobile-join-note-open") && !(poppedState && poppedState.clarityJoinNotePath)) {
        closeJoinPreviewMobileNote();
        return;
      }
      const h = (typeof location !== "undefined" && location && location.hash) ? location.hash : "";
      const route = parseMobileHashRoute(h);
      if (route.type === "space") {
        if (isMobileViewport() && poppedState && poppedState.clarityMobileScreen) {
          navigateMobileScreen(poppedState.clarityMobileScreen, { pushHistory: false });
        }
        return;
      }
      if (!isMobileViewport()) return;
      if (route.type === "folder") {
        if (route.folderId === "all") void selectAllNotesView({ openNotesScreen: true, skipHistory: true });
        else void selectFolder(route.folderId, { openNotesScreen: true, skipHistory: true });
      } else if (route.type === "note") {
        void selectNote(route.noteId, { skipHistory: true });
      } else if (poppedState && poppedState.clarityMobileScreen) {
        navigateMobileScreen(poppedState.clarityMobileScreen, { pushHistory: false });
      } else if (mobileNavScreen !== "note") {
        navigateMobileScreen("folders", { pushHistory: false });
      }
    }

    function setupMobileAndPwaListeners() {
      if (mobileAndPwaListenersAttached || typeof window === "undefined") return;
      mobileAndPwaListenersAttached = true;

      if (typeof window.addEventListener === "function") {
        window.addEventListener("popstate", (e) => handleMobileRouteChangeFromBrowser(e && e.state));
        window.addEventListener("hashchange", () => {
          const h = (typeof location !== "undefined" && location && location.hash) ? location.hash : "";
          if (!String(h).startsWith("#space=")) {
            handleMobileRouteChangeFromBrowser(null);
          }
        });
        window.addEventListener("resize", () => syncResponsiveViewportMode());
        window.addEventListener("beforeinstallprompt", (e) => {
          try { if (e && typeof e.preventDefault === "function") e.preventDefault(); } catch (_) {}
          deferredInstallPrompt = e || null;
          refreshPwaInstallHintVisibility();
        });
        window.addEventListener("keydown", (e) => {
          if (e && e.key === "Escape") {
            const mMenu = document.getElementById("mobileStageMoreMenu");
            if (mMenu && !mMenu.hidden) {
              closeMobileStageMoreMenu();
            }
          }
        });
      }

      if (typeof document !== "undefined" && typeof document.addEventListener === "function") {
        let edgeSwipeStart = null;
        document.addEventListener("touchstart", (e) => {
          if (!isMobileViewport() || !e || !e.touches || e.touches.length !== 1) return;
          const t0 = e.touches[0];
          if (!t0 || t0.clientX > 28) { edgeSwipeStart = null; return; }
          if (document.querySelector(".backup-backdrop.open, .modal-backdrop.open, .cmd-backdrop.open")) {
            edgeSwipeStart = null;
            return;
          }
          edgeSwipeStart = { x: t0.clientX, y: t0.clientY, time: Date.now() };
        }, { passive: true });
        document.addEventListener("touchend", (e) => {
          if (!edgeSwipeStart || !e || !e.changedTouches || e.changedTouches.length !== 1) {
            edgeSwipeStart = null;
            return;
          }
          const t1 = e.changedTouches[0];
          const dx = t1.clientX - edgeSwipeStart.x;
          const dy = t1.clientY - edgeSwipeStart.y;
          const dt = Date.now() - edgeSwipeStart.time;
          edgeSwipeStart = null;
          if (dx > 64 && Math.abs(dy) < 48 && dt < 650 && isMobileViewport()) {
            const jpStage = document.getElementById("spaceJoinPreviewStage");
            if (jpStage && jpStage.classList && jpStage.classList.contains("mobile-join-note-open")) {
              closeJoinPreviewMobileNote();
            } else if (mobileNavScreen === "note" && !(typeof isSpaceJoinPreviewActive === "function" && isSpaceJoinPreviewActive())) {
              navigateMobileScreen("notes", { pushHistory: true });
            } else if (mobileNavScreen === "notes" && !(typeof isSpaceJoinPreviewActive === "function" && isSpaceJoinPreviewActive())) {
              navigateMobileScreen("folders", { pushHistory: true });
            }
          }
        }, { passive: true });
      }
    }

    function initPwaAndMobileRoutes() {
      if (typeof window === "undefined") return;
      setupMobileAndPwaListeners();
      if (isMobileViewport() && !mobileVisitCounted) {
        mobileVisitCounted = true;
        const prev = Number(safeGetStorage("claritypad.mobileVisitCount") || "0") || 0;
        safeSetStorage("claritypad.mobileVisitCount", String(prev + 1));
      }
      refreshPwaInstallHintVisibility();

      // Apply initial #/f/{id} or #/n/{id} mobile route if present without #space=
      const curHash = (typeof location !== "undefined" && location && location.hash) ? location.hash : "";
      const route = parseMobileHashRoute(curHash);
      if (isMobileViewport()) {
        if (route.type === "folder") {
          if (route.folderId === "all") void selectAllNotesView({ openNotesScreen: true, skipHistory: true });
          else void selectFolder(route.folderId, { openNotesScreen: true, skipHistory: true });
        } else if (route.type === "note") {
          void selectNote(route.noteId, { skipHistory: true });
        }
      }
    }

    function createFolder(name, opts = {}) {
      const cleanName = (typeof name === "string" && name.trim()) ? name.trim() : "Untitled Folder";
      const now = Date.now();
      const shouldSelect = opts && opts.select === true;
      const autoSelectEmpty = workspaceState.activeFolderId === null && !(opts && opts.select === false);

      if (shouldSelect) {
        flushActiveNoteSave();
      }

      const folder = {
        id: generateId("fld"),
        name: cleanName,
        order: workspaceState.folders.length,
        parentId: null,
        createdAt: now,
        updatedAt: now
      };
      workspaceState.folders.push(folder);
      reindexFolders();

      if (shouldSelect) {
        activeSelectionSequence++;
        if (workspaceState.ui) workspaceState.ui.sidebarView = "folder";
        workspaceState.activeFolderId = folder.id;
        workspaceState.activeNoteId = null;
        clearFindMarks();
        suppressScrollSync("both", 300);
        if (input) {
          input.value = "";
          input.scrollTop = 0;
        }
        if (previewShell) previewShell.scrollTop = 0;
        pendingRenderScrollTop = 0;
        setActiveFileName("");
        mirrorLegacyText("");
        saveWorkspaceIndex();
        syncWorkspaceView();
        renderPreview();
      } else {
        if (autoSelectEmpty) {
          workspaceState.activeFolderId = folder.id;
        }
        saveWorkspaceIndex();
        syncWorkspaceView();
      }

      return { ...folder };
    }

    function renameFolder(folderId, newName) {
      if (typeof newName !== "string" || !newName.trim()) return false;
      const folder = workspaceState.folders.find(f => f.id === folderId);
      if (!folder) return false;
      folder.name = newName.trim();
      folder.updatedAt = Date.now();
      saveWorkspaceIndex();
      syncWorkspaceView();
      return true;
    }

    async function selectAllNotesView(opts = {}) {
      flushActiveNoteSave();
      closeAllNoteSwipes();
      if (isTabletViewport()) tabletFoldersDrawerOpen = false;
      if (!workspaceState.ui) {
        workspaceState.ui = { sidebarOpen: true, sidebarMode: "all-open", sidebarView: "all", mathAlignMode: "left", strictMarkdownMode: true, readingOnly: true, editorLayout: "reader" };
      } else {
        workspaceState.ui.sidebarView = "all";
      }
      if (isMobileViewport() && (opts.openNotesScreen || (opts.fromUserAction && mobileNavScreen === "folders"))) {
        navigateMobileScreen("notes", { pushHistory: !opts.skipHistory, folderId: "all", skipSync: true });
        saveWorkspaceIndex();
        syncWorkspaceView();
        return;
      }
      if (!workspaceState.activeNoteId && workspaceState.notes.length > 0) {
        const newest = workspaceState.notes.slice().sort((a, b) => (b.updatedAt - a.updatedAt))[0];
        if (newest) {
          await selectNote(newest.id, { preserveAllView: true, skipMobileScreen: Boolean(opts.skipMobileScreen) });
          return;
        }
      }
      setEditorLayout("reader", { persist: false, syncButtons: false });
      resetStageScrollToTop();
      saveWorkspaceIndex();
      syncWorkspaceView();
    }

    async function selectFolder(folderId, opts = {}) {
      const folder = workspaceState.folders.find(f => f.id === folderId);
      if (!folder) return;
      flushActiveNoteSave();
      const leavingNote = workspaceState.activeNoteId
        ? workspaceState.notes.find(n => n.id === workspaceState.activeNoteId)
        : null;
      if (leavingNote && leavingNote.folderId !== folderId && leavingNote.needsSaveLocation) {
        const draftText = input ? input.value : getNoteContent(leavingNote.id);
        if (String(draftText || "").trim() && canPromptSaveLocation()) {
          await resolveDraftSaveLocationIfNeeded(leavingNote.id);
        } else {
          leavingNote.needsSaveLocation = false;
        }
      }
      const leavingFolderId = workspaceState.activeFolderId;
      if (leavingNote && leavingNote.folderId !== folderId) {
        if (typeof onLeavingSharedNote === "function") onLeavingSharedNote(leavingNote.id);
      }
      closeAllNoteSwipes();
      if (isTabletViewport()) tabletFoldersDrawerOpen = false;
      const stayInMobileNotes = isMobileViewport() && (opts.openNotesScreen || (opts.fromUserAction && mobileNavScreen === "folders"));
      if (stayInMobileNotes) {
        navigateMobileScreen("notes", { pushHistory: !opts.skipHistory, folderId: folder.id, skipSync: true });
      } else if (isMobileViewport()) {
        mobileSidebarOpen = false;
        mobileNavScreen = "note";
      }
      if (workspaceState.ui) workspaceState.ui.sidebarView = "folder";
      workspaceState.activeFolderId = folder.id;
      if (typeof onSharedFolderSelected === "function") onSharedFolderSelected(folder.id, leavingFolderId);
      const currentActive = workspaceState.notes.find(n => n.id === workspaceState.activeNoteId && n.folderId === folder.id);
      if (currentActive) {
        await selectNote(currentActive.id, { skipMobileScreen: stayInMobileNotes, skipHistory: stayInMobileNotes || Boolean(opts.skipHistory) });
        return;
      }
      const folderNotesList = workspaceState.notes
        .filter(n => n.folderId === folder.id)
        .sort((a, b) => a.order - b.order);
      const visibleFolderNotes = (typeof isSharedSpacesEnabled === "function" && isSharedSpacesEnabled() && typeof isSystemHiddenNote === "function")
        ? folderNotesList.filter(n => !isSystemHiddenNote(n))
        : folderNotesList;
      const firstNote = visibleFolderNotes[0] || folderNotesList[0] || null;
      if (firstNote) {
        await selectNote(firstNote.id, { skipMobileScreen: stayInMobileNotes, skipHistory: stayInMobileNotes || Boolean(opts.skipHistory) });
        return;
      }
      activeSelectionSequence++;
      workspaceState.activeNoteId = null;
      clearFindMarks();
      setEditorLayout("reader", { persist: false, syncButtons: false });
      resetStageScrollToTop();
      if (input) input.value = "";
      setActiveFileName("");
      mirrorLegacyText("");
      saveWorkspaceIndex();
      syncWorkspaceView();
      await renderPreview();
    }

    function canDeleteFolder(folder) {
      if (!folder || !workspaceState || !Array.isArray(workspaceState.folders)) return false;
      if (folder.sharedSpace) return false;
      if (workspaceState.folders.length <= 1) return false;
      if (folder.name === "Notes") return false;
      return true;
    }

    function deleteFolder(folderId) {
      const folderIdx = workspaceState.folders.findIndex(f => f.id === folderId);
      if (folderIdx === -1) return false;
      const folder = workspaceState.folders[folderIdx];
      if (!canDeleteFolder(folder)) {
        const reason = folder && folder.sharedSpace
          ? "Shared folders cannot be deleted — use Leave Folder or Stop Sharing."
          : (folder && folder.name === "Notes"
              ? "Default Notes folder cannot be deleted."
              : "At least one folder must remain.");
        showToast(reason, 2500, Boolean(lastWorkspaceUndo || lastClearedContent));
        return false;
      }
      flushActiveNoteSave();
      const deletedNotes = workspaceState.notes.filter(n => n.folderId === folderId);
      const deletedNoteContents = {};
      const missingContentIds = [];
      deletedNotes.forEach(n => {
        if (volatileNoteContents.has(n.id) || noteContentCache.has(n.id) || !isIdbActive()) {
          deletedNoteContents[n.id] = getNoteContent(n.id);
        } else {
          missingContentIds.push(n.id);
        }
      });

      lastClearedContent = "";
      lastClearedNoteId = null;
      lastClearedFileName = "";
      lastClearedNoteTitle = "";
      lastClearedNoteTitleManual = false;
      const undoRecord = {
        type: "folder",
        label: folder.name,
        workspaceSnapshot: cloneWorkspaceData(workspaceState),
        deletedNoteContents
      };
      lastWorkspaceUndo = undoRecord;

      const deletedIds = deletedNotes.map(n => n.id);
      deletedNotes.forEach(n => {
        clearNoteFileHandle(n.id);
        volatileNoteContents.delete(n.id);
        evictNoteContent(n.id);
        if (!isIdbActive()) safeRemoveStorage(NOTE_CONTENT_PREFIX + n.id);
      });
      workspaceState.notes = workspaceState.notes.filter(n => n.folderId !== folderId);
      workspaceState.folders.splice(folderIdx, 1);
      workspaceState.folders.forEach(f => {
        if (f.parentId === folderId) f.parentId = null;
      });
      reindexFolders();

      const activeChanged = workspaceState.activeFolderId === folderId;
      let nextNoteToHydrate = null;
      let selectionSeqForHydrate = activeSelectionSequence;
      if (activeChanged) {
        selectionSeqForHydrate = ++activeSelectionSequence;
        const nextFolder = workspaceState.folders.length > 0
          ? workspaceState.folders[Math.min(folderIdx, workspaceState.folders.length - 1)]
          : null;
        workspaceState.activeFolderId = nextFolder ? nextFolder.id : null;
        const nextNote = nextFolder
          ? (workspaceState.notes.filter(n => n.folderId === nextFolder.id).sort((a, b) => a.order - b.order)[0] || null)
          : null;
        workspaceState.activeNoteId = nextNote ? nextNote.id : null;
        const hasCachedNext = !nextNote || !isIdbActive() || volatileNoteContents.has(nextNote.id) || noteContentCache.has(nextNote.id);
        const nextContent = (nextNote && hasCachedNext) ? getNoteContent(nextNote.id) : "";
        if (nextNote && !hasCachedNext) nextNoteToHydrate = nextNote;
        clearFindMarks();
        suppressScrollSync("both", 300);
        if (input) {
          input.value = nextContent;
          input.scrollTop = 0;
        }
        if (previewShell) previewShell.scrollTop = 0;
        pendingRenderScrollTop = 0;
        setActiveFileName(nextNote ? nextNote.title : "");
        mirrorLegacyText(nextContent);
      }

      if (isIdbActive()) {
        const metaRec = buildWorkspaceMetaRecord();
        const deleteOp = (async () => {
          try {
            if (missingContentIds.length > 0) {
              const fetched = await clarityDb.getContentsBatch(missingContentIds);
              Object.assign(undoRecord.deletedNoteContents, fetched);
            }
            await clarityDb.deleteNotesAndContentsBatch(deletedIds, metaRec);
          } catch (err) {
            lastStorageError = err;
            if (isQuotaExceededError(err)) notifyStorageQuotaOnce();
          }
        })();
        undoRecord.__snapshotReady = deleteOp;
        trackIdbOp(deleteOp);
      } else {
        saveWorkspaceIndex();
      }
      syncWorkspaceView();
      if (activeChanged) {
        if (nextNoteToHydrate) {
          getNoteContentAsync(nextNoteToHydrate.id).then(loadedText => {
            if (selectionSeqForHydrate !== activeSelectionSequence || workspaceState.activeNoteId !== nextNoteToHydrate.id) return;
            if (input) input.value = loadedText;
            renderPreview();
          });
        } else {
          renderPreview();
        }
      }
      showToast(`Folder "${folder.name}" deleted.`, 5000, true);
      return true;
    }

    function createNote(folderId, opts = {}) {
      const shouldSelect = !(opts && opts.select === false);
      if (shouldSelect) {
        flushActiveNoteSave();
      }

      let targetFolderId = (typeof folderId === "string" && workspaceState.folders.some(f => f.id === folderId))
        ? folderId
        : null;
      let autoCreatedGeneral = false;
      if (!targetFolderId && workspaceState.activeFolderId && workspaceState.folders.some(f => f.id === workspaceState.activeFolderId)) {
        targetFolderId = workspaceState.activeFolderId;
      }
      if (!targetFolderId && workspaceState.folders.length > 0) {
        targetFolderId = workspaceState.folders[0].id;
      }
      if (!targetFolderId) {
        const nowFld = Date.now();
        const generalFolder = {
          id: generateId("fld"),
          name: "General",
          order: 0,
          parentId: null,
          createdAt: nowFld,
          updatedAt: nowFld
        };
        workspaceState.folders.push(generalFolder);
        targetFolderId = generalFolder.id;
        autoCreatedGeneral = true;
      }

      const now = Date.now();
      const kind = (opts && opts.kind === "markdown-file") ? "markdown-file" : "text-note";
      const sourceFileName = (opts && typeof opts.sourceFileName === "string") ? opts.sourceFileName : "";
      const sourcePath = (opts && typeof opts.sourcePath === "string") ? opts.sourcePath : "";
      const rawTitle = (opts && typeof opts.title === "string") ? opts.title.trim() : "";
      const content = (opts && typeof opts.content === "string") ? opts.content : "";
      const autoTitle = kind !== "markdown-file" ? extractTitleFromFirstLine(content) : "";
      const titleManual = (opts && typeof opts.titleManual === "boolean")
        ? opts.titleManual
        : (kind === "markdown-file" || Boolean(rawTitle));
      const title = rawTitle || autoTitle || sourceFileName.trim() || DEFAULT_NOTE_TITLE;
      const order = workspaceState.notes.filter(n => n.folderId === targetFolderId).length;
      const rollbackOnFailure = Boolean(opts && opts.rollbackOnStorageFailure);

      const note = {
        id: generateId("nte"),
        folderId: targetFolderId,
        title,
        titleManual,
        kind,
        sourceFileName,
        order,
        createdAt: now,
        updatedAt: now
      };
      if (sourcePath) note.sourcePath = sourcePath;
      if (opts && opts.needsSaveLocation) note.needsSaveLocation = true;
      enrichNoteMeta(note, content);
      cacheNoteContent(note.id, content);

      const useIdb = isIdbActive();
      const contentSaved = useIdb ? true : safeSetStorage(NOTE_CONTENT_PREFIX + note.id, content);
      if (!contentSaved) {
        if (isQuotaExceededError(lastStorageError)) {
          notifyStorageQuotaOnce();
        }
        if (rollbackOnFailure) {
          safeRemoveStorage(NOTE_CONTENT_PREFIX + note.id);
          volatileNoteContents.delete(note.id);
          evictNoteContent(note.id);
          if (autoCreatedGeneral) {
            workspaceState.folders = workspaceState.folders.filter(f => f.id !== targetFolderId);
          }
          return null;
        }
        volatileNoteContents.set(note.id, content);
      } else {
        volatileNoteContents.delete(note.id);
      }

      const prevActiveFolderId = workspaceState.activeFolderId;
      const prevActiveNoteId = workspaceState.activeNoteId;
      workspaceState.notes.push(note);
      reindexFolderNotes(targetFolderId);

      if (shouldSelect) {
        activeSelectionSequence++;
        if (isMobileViewport()) {
          mobileSidebarOpen = false;
          mobileNavScreen = "note";
        }
        if (!lastClearedNoteId) {
          lastClearedContent = "";
          lastClearedFileName = "";
          lastClearedNoteTitle = "";
          lastClearedNoteTitleManual = false;
        }
        workspaceState.activeFolderId = targetFolderId;
        workspaceState.activeNoteId = note.id;
        let indexSaved = true;
        if (useIdb) {
          if (!(opts && opts.deferPersist)) {
            const metaRec = buildWorkspaceMetaRecord();
            const noteCopy = { ...note };
            const op = clarityDb.putNoteAndContent(noteCopy, content, metaRec).then(
              () => {
                volatileNoteContents.delete(noteCopy.id);
                if (volatileNoteContents.size === 0) storageWarned = false;
                return true;
              },
              err => {
                lastStorageError = err;
                volatileNoteContents.set(noteCopy.id, content);
                if (isQuotaExceededError(err)) notifyStorageQuotaOnce();
                return false;
              }
            );
            trackIdbOp(op);
          }
        } else {
          indexSaved = saveWorkspaceIndex();
        }
        if (rollbackOnFailure && !indexSaved) {
          workspaceState.notes = workspaceState.notes.filter(n => n.id !== note.id);
          reindexFolderNotes(targetFolderId);
          safeRemoveStorage(NOTE_CONTENT_PREFIX + note.id);
          volatileNoteContents.delete(note.id);
          evictNoteContent(note.id);
          if (autoCreatedGeneral) {
            workspaceState.folders = workspaceState.folders.filter(f => f.id !== targetFolderId);
          }
          workspaceState.activeFolderId = prevActiveFolderId;
          workspaceState.activeNoteId = prevActiveNoteId;
          saveWorkspaceIndex();
          syncWorkspaceView();
          return null;
        }
        clearFindMarks();
        suppressScrollSync("both", 300);
        if (input) {
          input.value = content;
          input.scrollTop = 0;
        }
        if (previewShell) previewShell.scrollTop = 0;
        pendingRenderScrollTop = 0;
        setActiveFileName(note.title);
        mirrorLegacyText(content);
        if (contentSaved && indexSaved && volatileNoteContents.size === 0) {
          storageWarned = false;
        }
        syncWorkspaceView();
        renderPreview();
      } else {
        if (workspaceState.activeFolderId === null) {
          workspaceState.activeFolderId = targetFolderId;
        }
        let indexSaved = true;
        if (useIdb) {
          if (!(opts && opts.deferPersist)) {
            const metaRec = buildWorkspaceMetaRecord();
            const noteCopy = { ...note };
            const op = clarityDb.putNoteAndContent(noteCopy, content, metaRec).then(
              () => {
                volatileNoteContents.delete(noteCopy.id);
                if (volatileNoteContents.size === 0) storageWarned = false;
                return true;
              },
              err => {
                lastStorageError = err;
                volatileNoteContents.set(noteCopy.id, content);
                if (isQuotaExceededError(err)) notifyStorageQuotaOnce();
                return false;
              }
            );
            trackIdbOp(op);
          }
        } else {
          indexSaved = saveWorkspaceIndex();
        }
        if (rollbackOnFailure && !indexSaved) {
          workspaceState.notes = workspaceState.notes.filter(n => n.id !== note.id);
          reindexFolderNotes(targetFolderId);
          safeRemoveStorage(NOTE_CONTENT_PREFIX + note.id);
          volatileNoteContents.delete(note.id);
          evictNoteContent(note.id);
          if (autoCreatedGeneral) {
            workspaceState.folders = workspaceState.folders.filter(f => f.id !== targetFolderId);
          }
          workspaceState.activeFolderId = prevActiveFolderId;
          saveWorkspaceIndex();
          syncWorkspaceView();
          return null;
        }
        if (contentSaved && indexSaved && volatileNoteContents.size === 0) {
          storageWarned = false;
        }
        if (!(opts && opts.deferPersist)) {
          syncWorkspaceView();
        }
      }

      return { ...note };
    }

    function renameNote(noteId, newTitle) {
      if (typeof newTitle !== "string" || !newTitle.trim()) return false;
      const note = workspaceState.notes.find(n => n.id === noteId);
      if (!note) return false;
      note.title = newTitle.trim();
      note.titleManual = true;
      note.updatedAt = Date.now();
      if (typeof note.searchText === "string") {
        const bodyPart = note.searchText.indexOf("\n") !== -1 ? note.searchText.slice(note.searchText.indexOf("\n") + 1) : "";
        note.searchText = (note.title + "\n" + bodyPart).toLowerCase();
      }
      noteSummaryCache.delete(noteId);
      if (note.id === workspaceState.activeNoteId) {
        setActiveFileName(note.title);
      }
      if (typeof onSharedNoteRenamed === "function") onSharedNoteRenamed(note.id, note.title);
      saveWorkspaceIndex([note]);
      syncWorkspaceView();
      return true;
    }

    async function selectNote(noteId, opts = {}) {
      const note = workspaceState.notes.find(n => n.id === noteId);
      if (!note) return;
      const leavingId = workspaceState.activeNoteId;
      const leavingNote = leavingId && leavingId !== noteId
        ? workspaceState.notes.find(n => n.id === leavingId)
        : null;
      if (leavingNote && leavingNote.needsSaveLocation) {
        flushActiveNoteSave();
        const draftText = input ? input.value : getNoteContent(leavingNote.id);
        if (String(draftText || "").trim() && canPromptSaveLocation()) {
          await resolveDraftSaveLocationIfNeeded(leavingNote.id);
        } else {
          leavingNote.needsSaveLocation = false;
        }
      }
      const selectionSeq = ++activeSelectionSequence;
      flushActiveNoteSave();
      if (leavingNote && typeof onLeavingSharedNote === "function") {
        onLeavingSharedNote(leavingNote.id);
      }
      closeAllNoteSwipes();
      if (isMobileViewport() && !(opts && opts.skipMobileScreen)) {
        navigateMobileScreen("note", {
          pushHistory: Boolean(opts && opts.fromUserAction && !opts.skipHistory),
          folderId: note.folderId,
          noteId: note.id,
          skipSync: true
        });
      }
      if (!lastClearedNoteId) {
        lastClearedContent = "";
        lastClearedFileName = "";
        lastClearedNoteTitle = "";
        lastClearedNoteTitleManual = false;
      }
      clearFindMarks();
      if (workspaceState.ui && !(opts && opts.preserveAllView) && workspaceState.ui.sidebarView !== "all") {
        workspaceState.ui.sidebarView = "folder";
      }
      workspaceState.activeFolderId = note.folderId;
      workspaceState.activeNoteId = note.id;
      if (typeof onOpeningSharedNote === "function") {
        onOpeningSharedNote(note.id);
      }
      if (!(opts && opts.preserveLayout)) {
        setEditorLayout("reader", { persist: false, syncButtons: false });
      }
      saveWorkspaceIndex();
      resetStageScrollToTop();
      if (note.kind === "markdown-file" && isIdbActive()) {
        void getBoundNoteFileHandle(note.id);
      }

      const content = isIdbActive() ? await getNoteContentAsync(note.id) : getNoteContent(note.id);
      if (selectionSeq !== activeSelectionSequence || workspaceState.activeNoteId !== note.id) return;
      if (content.length > 45000) {
        // Overlap Web Worker parsing on background thread with main-thread textarea assignment & sidebar sync
        const renderPromise = renderPreview(content);
        if (input) input.value = content;
        setActiveFileName(note.title);
        mirrorLegacyText(content);
        syncWorkspaceView();
        await renderPromise;
      } else {
        if (input) input.value = content;
        setActiveFileName(note.title);
        mirrorLegacyText(content);
        syncWorkspaceView();
        await renderPreview();
      }

      if (selectionSeq !== activeSelectionSequence || workspaceState.activeNoteId !== note.id) return;
      resetStageScrollToTop();
    }

    function reorderNoteInFolder(noteId, targetIndexOrDelta, isDelta = false) {
      const note = workspaceState.notes.find(n => n.id === noteId);
      if (!note || typeof targetIndexOrDelta !== "number" || !Number.isFinite(targetIndexOrDelta)) return false;

      const group = workspaceState.notes
        .filter(n => n.folderId === note.folderId)
        .sort((a, b) => a.order - b.order);
      const currentIdx = group.findIndex(n => n.id === noteId);
      if (currentIdx === -1) return false;

      const rawTarget = isDelta ? currentIdx + targetIndexOrDelta : targetIndexOrDelta;
      const targetIdx = Math.max(0, Math.min(group.length - 1, Math.trunc(rawTarget)));
      if (targetIdx === currentIdx) return false;

      const [moved] = group.splice(currentIdx, 1);
      group.splice(targetIdx, 0, moved);
      group.forEach((item, idx) => {
        item.order = idx;
      });
      note.updatedAt = Date.now();
      saveWorkspaceIndex(group);
      syncWorkspaceView();
      return true;
    }

    function setFolderSortOrder(folderId, sortOrder) {
      if (sortOrder !== "dateModified" && sortOrder !== "name") return false;
      const folder = workspaceState && Array.isArray(workspaceState.folders)
        ? workspaceState.folders.find(f => f.id === folderId)
        : null;
      if (!folder) return false;

      folder.sortOrder = sortOrder;
      folder.updatedAt = Date.now();

      const group = workspaceState.notes.filter(n => n.folderId === folder.id);
      if (sortOrder === "name") {
        group.sort((a, b) => {
          const cmp = String(a.title || "").localeCompare(String(b.title || ""), undefined, { numeric: true, sensitivity: "base" });
          if (cmp !== 0) return cmp;
          return (a.order - b.order) || String(a.id).localeCompare(String(b.id));
        });
      } else {
        group.sort((a, b) => {
          const diff = (Number(b.updatedAt) || 0) - (Number(a.updatedAt) || 0);
          if (diff !== 0) return diff;
          const cDiff = (Number(b.createdAt) || 0) - (Number(a.createdAt) || 0);
          if (cDiff !== 0) return cDiff;
          const cmp = String(a.title || "").localeCompare(String(b.title || ""), undefined, { numeric: true, sensitivity: "base" });
          if (cmp !== 0) return cmp;
          return (a.order - b.order) || String(a.id).localeCompare(String(b.id));
        });
      }
      group.forEach((item, idx) => {
        item.order = idx;
      });
      saveWorkspaceIndex(group);
      syncWorkspaceView();
      return true;
    }

    function reorderNoteInAllNotes(srcId, targetId, before = true) {
      const srcNote = workspaceState.notes.find(n => n.id === srcId);
      const targetNote = workspaceState.notes.find(n => n.id === targetId);
      if (!srcNote || !targetNote || srcNote.id === targetNote.id) return false;
      const sorted = workspaceState.notes
        .slice()
        .sort((a, b) => (b.updatedAt - a.updatedAt) || (a.order - b.order));
      const remaining = sorted.filter(n => n.id !== srcNote.id);
      const dstIdx = remaining.findIndex(n => n.id === targetNote.id);
      if (dstIdx === -1) return false;
      const insertIdx = before ? dstIdx : dstIdx + 1;
      const changed = [];
      const upper = insertIdx > 0 ? remaining[insertIdx - 1] : null;
      const lower = insertIdx < remaining.length ? remaining[insertIdx] : null;
      if (upper && lower) {
        if (upper.updatedAt - lower.updatedAt >= 2) {
          srcNote.updatedAt = lower.updatedAt + Math.floor((upper.updatedAt - lower.updatedAt) / 2);
        } else {
          let minRequired = lower.updatedAt + 2;
          for (let k = insertIdx - 1; k >= 0; k--) {
            if (remaining[k].updatedAt < minRequired) {
              remaining[k].updatedAt = minRequired;
              changed.push(remaining[k]);
            }
            minRequired = remaining[k].updatedAt + 1;
          }
          srcNote.updatedAt = lower.updatedAt + 1;
        }
      } else if (lower) {
        srcNote.updatedAt = lower.updatedAt + 1;
      } else if (upper) {
        srcNote.updatedAt = Math.max(0, upper.updatedAt - 1);
      }
      changed.push(srcNote);
      saveWorkspaceIndex(changed);
      syncWorkspaceView();
      return true;
    }

    function moveNoteToFolder(noteId, targetFolderId, targetIndex) {
      const note = workspaceState.notes.find(n => n.id === noteId);
      const targetFolder = workspaceState.folders.find(f => f.id === targetFolderId);
      if (!note || !targetFolder) return false;

      if (note.folderId === targetFolderId) {
        if (typeof targetIndex === "number" && Number.isFinite(targetIndex)) {
          return reorderNoteInFolder(noteId, targetIndex, false);
        }
        return false;
      }

      const sourceFolderId = note.folderId;
      const targetGroup = workspaceState.notes
        .filter(n => n.folderId === targetFolderId)
        .sort((a, b) => a.order - b.order);

      note.folderId = targetFolderId;
      note.updatedAt = Date.now();
      reindexFolderNotes(sourceFolderId);

      const insertIdx = (typeof targetIndex === "number" && Number.isFinite(targetIndex))
        ? Math.max(0, Math.min(targetGroup.length, Math.trunc(targetIndex)))
        : targetGroup.length;
      targetGroup.splice(insertIdx, 0, note);
      targetGroup.forEach((item, idx) => {
        item.order = idx;
      });

      if (workspaceState.activeNoteId === note.id) {
        workspaceState.activeFolderId = targetFolderId;
      }

      const sourceRemaining = workspaceState.notes.filter(n => n.folderId === sourceFolderId);
      saveWorkspaceIndex(sourceRemaining.concat(targetGroup));
      syncWorkspaceView();
      return true;
    }

    function deleteNote(noteId) {
      const note = workspaceState.notes.find(n => n.id === noteId);
      if (!note) return false;
      flushActiveNoteSave();

      const hasCached = !isIdbActive() || volatileNoteContents.has(note.id) || noteContentCache.has(note.id);
      const deletedContent = hasCached ? getNoteContent(note.id) : "";
      lastClearedContent = "";
      lastClearedNoteId = null;
      lastClearedFileName = "";
      lastClearedNoteTitle = "";
      lastClearedNoteTitleManual = false;
      const undoRecord = {
        type: "note",
        label: note.title,
        workspaceSnapshot: cloneWorkspaceData(workspaceState),
        deletedNoteContents: hasCached ? { [note.id]: deletedContent } : {}
      };
      lastWorkspaceUndo = undoRecord;

      const sourceFolderId = note.folderId;
      const deletedOrder = note.order;
      const wasActive = workspaceState.activeNoteId === note.id;
      if (typeof onSharedNoteDeleted === "function") onSharedNoteDeleted(note);

      workspaceState.notes = workspaceState.notes.filter(n => n.id !== note.id);
      clearNoteFileHandle(note.id);
      volatileNoteContents.delete(note.id);
      evictNoteContent(note.id);
      if (!isIdbActive()) safeRemoveStorage(NOTE_CONTENT_PREFIX + note.id);
      reindexFolderNotes(sourceFolderId);

      let nextNoteToHydrate = null;
      let selectionSeqForHydrate = activeSelectionSequence;
      if (wasActive) {
        selectionSeqForHydrate = ++activeSelectionSequence;
        const remaining = workspaceState.notes
          .filter(n => n.folderId === sourceFolderId)
          .sort((a, b) => a.order - b.order);
        const nextNote = remaining.length > 0
          ? remaining[Math.min(deletedOrder, remaining.length - 1)]
          : null;
        workspaceState.activeNoteId = nextNote ? nextNote.id : null;
        const hasCachedNext = !nextNote || !isIdbActive() || volatileNoteContents.has(nextNote.id) || noteContentCache.has(nextNote.id);
        const nextContent = (nextNote && hasCachedNext) ? getNoteContent(nextNote.id) : "";
        if (nextNote && !hasCachedNext) nextNoteToHydrate = nextNote;
        clearFindMarks();
        suppressScrollSync("both", 300);
        if (input) {
          input.value = nextContent;
          input.scrollTop = 0;
        }
        if (previewShell) previewShell.scrollTop = 0;
        pendingRenderScrollTop = 0;
        setActiveFileName(nextNote ? nextNote.title : "");
        mirrorLegacyText(nextContent);
      }

      if (isIdbActive()) {
        const metaRec = buildWorkspaceMetaRecord();
        const siblings = workspaceState.notes.filter(n => n.folderId === sourceFolderId).map(n => ({ ...n }));
        const deleteOp = (async () => {
          try {
            if (!hasCached) {
              const fetched = await clarityDb.getContent(note.id);
              undoRecord.deletedNoteContents[note.id] = typeof fetched === "string" ? fetched : "";
            }
            await clarityDb.deleteNotesAndContentsBatch([note.id], metaRec, siblings);
          } catch (err) {
            lastStorageError = err;
            if (isQuotaExceededError(err)) notifyStorageQuotaOnce();
          }
        })();
        undoRecord.__snapshotReady = deleteOp;
        trackIdbOp(deleteOp);
      } else {
        saveWorkspaceIndex();
      }
      syncWorkspaceView();
      if (wasActive) {
        if (nextNoteToHydrate) {
          getNoteContentAsync(nextNoteToHydrate.id).then(loadedText => {
            if (selectionSeqForHydrate !== activeSelectionSequence || workspaceState.activeNoteId !== nextNoteToHydrate.id) return;
            if (input) input.value = loadedText;
            renderPreview();
          });
        } else {
          renderPreview();
        }
      }
      showToast(`Note "${note.title}" deleted.`, 5000, true);
      return true;
    }

    // =========================================================================
    // LIBRARY SIDEBAR, INLINE RENAME, DRAG-AND-DROP & MOVE POPOVER (F6 & F7)
    // =========================================================================
    function createSvgIconMarkup(pathMarkup, extraClass = "") {
      return `<svg class="ui-icon ${extraClass}" viewBox="0 0 24 24" aria-hidden="true">${pathMarkup}</svg>`;
    }

    function openNewFolderInline() {
      const row = document.getElementById("newFolderInlineRow");
      const inputEl = document.getElementById("newFolderInput");
      if (!row || !inputEl) return;
      if (typeof row.hidden === "boolean") row.hidden = false;
      if (row.style) row.style.display = "";
      inputEl.value = "";
      if (typeof inputEl.focus === "function") inputEl.focus();
    }

    function closeNewFolderInline() {
      const row = document.getElementById("newFolderInlineRow");
      const inputEl = document.getElementById("newFolderInput");
      if (inputEl) inputEl.value = "";
      if (row) {
        if (typeof row.hidden === "boolean") row.hidden = true;
        if (row.style) row.style.display = "none";
      }
    }

    function positionFloatingPanel(panel, anchorEl, preferredWidth = 220) {
      if (!panel || !panel.style) return;
      const vw = typeof window !== "undefined" && typeof window.innerWidth === "number" ? window.innerWidth : 1280;
      const vh = typeof window !== "undefined" && typeof window.innerHeight === "number" ? window.innerHeight : 800;
      const rect = anchorEl && typeof anchorEl.getBoundingClientRect === "function"
        ? anchorEl.getBoundingClientRect()
        : { left: 120, right: 260, top: 120, bottom: 150 };
      const panelWidth = Math.min(preferredWidth, vw - 24);
      const panelHeight = Math.min(panel.offsetHeight || 240, vh - 24);
      let left = Math.min(rect.right - panelWidth, vw - panelWidth - 12);
      if (left < 12) left = Math.min(rect.left, vw - panelWidth - 12);
      left = Math.max(12, left);
      let top = rect.bottom + 6;
      if (top + panelHeight > vh - 12) {
        top = Math.max(12, rect.top - panelHeight - 6);
      }
      panel.style.left = `${Math.round(left)}px`;
      panel.style.top = `${Math.round(top)}px`;
    }

    function closeRowActionMenu() {
      openRowMenuNoteId = null;
      const menu = document.getElementById("rowActionMenu");
      if (!menu) return;
      if (typeof menu.hidden === "boolean") menu.hidden = true;
      if (menu.style) menu.style.display = "none";
    }

    function downloadNoteMarkdownById(noteId) {
      const note = workspaceState && workspaceState.notes ? workspaceState.notes.find(n => n.id === noteId) : null;
      if (!note) return;
      const raw = (workspaceState.activeNoteId === note.id && input) ? input.value : getNoteContent(note.id);
      const clean = preprocess(raw)
        .replace(/<div class="math-display(?:\s+center)?"[^>]*>([\s\S]*?)<\/div>/g, "$1")
        .trim();
      const base = String(note.title || "note").replace(/\.md$/i, "").replace(/[^a-zA-Z0-9._-]+/g, "-").replace(/^-+|-+$/g, "") || "note";
      const blob = new Blob([clean], { type: "text/markdown;charset=utf-8" });
      const url = URL.createObjectURL(blob);
      const a = document.createElement("a");
      a.href = url;
      a.download = `${base}.md`;
      a.click();
      setTimeout(() => URL.revokeObjectURL(url), 1000);
      showToast("✓ Markdown (.md) file downloaded.");
    }

    async function printNotePdfById(noteId) {
      if (workspaceState && workspaceState.activeNoteId !== noteId) {
        await selectNote(noteId);
      }
      await printDocument();
    }

    function appendExpandableMenuSubmenu(menu, { toggleAction, label, iconMarkup = "", items = [] }) {
      const toggle = document.createElement("button");
      toggle.type = "button";
      toggle.className = "row-menu-submenu-toggle";
      toggle.setAttribute("role", "menuitem");
      toggle.setAttribute("aria-haspopup", "menu");
      toggle.setAttribute("aria-expanded", "false");
      toggle.setAttribute("data-action", toggleAction);
      toggle.innerHTML = `${iconMarkup ? createSvgIconMarkup(iconMarkup) : ""}<span class="row-menu-label">${escapeHtml(label)}</span><span class="row-menu-submenu-caret" aria-hidden="true">▸</span>`;

      const sub = document.createElement("div");
      sub.className = "row-menu-submenu";
      sub.setAttribute("role", "menu");
      sub.hidden = true;

      const setOpen = (next) => {
        sub.hidden = !next;
        toggle.setAttribute("aria-expanded", String(Boolean(next)));
        const caret = toggle.querySelector(".row-menu-submenu-caret");
        if (caret) caret.textContent = next ? "▾" : "▸";
      };

      toggle.addEventListener("click", e => {
        e.stopPropagation();
        setOpen(sub.hidden);
      });
      toggle.addEventListener("keydown", e => {
        if (e.key === "ArrowRight") {
          e.preventDefault();
          setOpen(true);
          const first = sub.querySelector("button");
          if (first && typeof first.focus === "function") first.focus();
        } else if (e.key === "ArrowLeft") {
          e.preventDefault();
          setOpen(false);
        }
      });

      items.forEach(item => {
        if (!item) return;
        sub.appendChild(item);
      });

      menu.appendChild(toggle);
      menu.appendChild(sub);
    }

    function openRowActionMenu(noteId, anchorEl) {
      const menu = document.getElementById("rowActionMenu");
      if (!menu || typeof menu.appendChild !== "function") return;
      const note = workspaceState.notes.find(n => n.id === noteId);
      if (!note) return;

      closeMoreMenu();
      closeMoveNotePopover();

      if (openRowMenuNoteId === noteId && typeof menu.hidden === "boolean" && !menu.hidden) {
        closeRowActionMenu();
        return;
      }

      openRowMenuNoteId = noteId;
      const folderNotes = workspaceState.notes
        .filter(n => n.folderId === note.folderId)
        .sort((a, b) => a.order - b.order);
      const idx = folderNotes.findIndex(n => n.id === note.id);
      const isAllView = Boolean(workspaceState.ui && workspaceState.ui.sidebarView === "all");
      const isFirst = isAllView || idx <= 0;
      const isLast = isAllView || idx === -1 || idx >= folderNotes.length - 1;
      const sharedFolder = (typeof isSharedSpacesEnabled === "function" && isSharedSpacesEnabled() && typeof getSharedFolderById === "function")
        ? getSharedFolderById(note.folderId)
        : null;

      menu.innerHTML = "";

      const makeItem = (action, label, iconMarkup, disabled = false, extraClass = "", shortcut = "") => {
        const btn = document.createElement("button");
        btn.type = "button";
        btn.setAttribute("role", "menuitem");
        btn.setAttribute("data-action", action);
        if (extraClass) btn.className = extraClass;
        if (disabled) btn.setAttribute("aria-disabled", "true");
        const scHtml = shortcut ? `<span class="row-menu-shortcut">${escapeHtml(shortcut)}</span>` : "";
        btn.innerHTML = `${iconMarkup ? createSvgIconMarkup(iconMarkup) : ""}<span class="row-menu-label">${escapeHtml(label)}</span>${scHtml}`;
        return btn;
      };

      const makeSep = () => {
        const s = document.createElement("div");
        s.className = "menu-separator";
        return s;
      };

      const renameBtn = makeItem("rename", t("rename"), '<path d="M12 20h9"/><path d="M16.5 3.5a2.12 2.12 0 0 1 3 3L7 19l-4 1 1-4Z"/>');
      renameBtn.addEventListener("click", e => {
        e.stopPropagation();
        closeRowActionMenu();
        startInlineRename("note", note.id);
      });

      const moveUpBtn = makeItem("move-up", t("moveUp"), '<polyline points="18 15 12 9 6 15"/>', isFirst);
      moveUpBtn.addEventListener("click", e => {
        e.stopPropagation();
        closeRowActionMenu();
        if (!isFirst) reorderNoteInFolder(note.id, -1, true);
      });

      const moveDownBtn = makeItem("move-down", t("moveDown"), '<polyline points="6 9 12 15 18 9"/>', isLast);
      moveDownBtn.addEventListener("click", e => {
        e.stopPropagation();
        closeRowActionMenu();
        if (!isLast) reorderNoteInFolder(note.id, 1, true);
      });

      const moveToBtn = makeItem("move-to", t("moveToFolder"), '<path d="M22 19a2 2 0 0 1-2 2H4a2 2 0 0 1-2-2V5a2 2 0 0 1 2-2h5l2 3h9a2 2 0 0 1 2 2z"/><polyline points="12 11 16 15 12 19"/><line x1="8" y1="15" x2="16" y2="15"/>');
      moveToBtn.addEventListener("click", e => {
        e.stopPropagation();
        const rowAnchor = document.querySelector(`#noteList [data-note-id="${escapeCssAttrSelector(note.id)}"]`) || anchorEl;
        closeRowActionMenu();
        openMoveNotePopover(note.id, rowAnchor);
      });

      const sendCopyMdBtn = makeItem("send-copy-md", t("markdownFile"), '<path d="M21 15v4a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2v-4"/><polyline points="7 10 12 15 17 10"/><line x1="12" y1="15" x2="12" y2="3"/>');
      sendCopyMdBtn.addEventListener("click", e => {
        e.stopPropagation();
        closeRowActionMenu();
        downloadNoteMarkdownById(note.id);
      });

      const sendCopyPdfBtn = makeItem("send-copy-pdf", t("pdfFile"), '<polyline points="6 9 6 2 18 2 18 9"/><path d="M6 18H4a2 2 0 0 1-2-2v-5a2 2 0 0 1 2-2h16a2 2 0 0 1 2 2v5a2 2 0 0 1-2 2h-2"/><rect x="6" y="14" width="12" height="8"/>');
      sendCopyPdfBtn.addEventListener("click", e => {
        e.stopPropagation();
        closeRowActionMenu();
        void printNotePdfById(note.id);
      });

      const createPdfBtn = makeItem("create-pdf", t("createPdf"), '<path d="M14 2H6a2 2 0 0 0-2 2v16a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2V8z"/><polyline points="14 2 14 8 20 8"/><line x1="8" y1="13" x2="16" y2="13"/><line x1="8" y1="17" x2="13" y2="17"/>');
      createPdfBtn.addEventListener("click", e => {
        e.stopPropagation();
        closeRowActionMenu();
        void printNotePdfById(note.id);
      });

      const deleteBtn = makeItem("delete", t("delete"), '<polyline points="3 6 5 6 21 6"/><path d="M19 6l-1 14a2 2 0 0 1-2 2H8a2 2 0 0 1-2-2L5 6"/>', false, "row-menu-danger");
      deleteBtn.addEventListener("click", e => {
        e.stopPropagation();
        closeRowActionMenu();
        deleteNote(note.id);
      });

      if (sharedFolder && typeof appendSharedNoteMenuItems === "function") {
        // §4.5 Shared note order: Copy Link · Version History · Use with AI ▸ · Send a Copy ▸ · ─ · Rename/Move · Create PDF · ─ · Delete
        appendSharedNoteMenuItems(menu, note, makeItem, [sendCopyMdBtn, sendCopyPdfBtn]);
        menu.appendChild(makeSep());
        menu.appendChild(renameBtn);
        menu.appendChild(moveUpBtn);
        menu.appendChild(moveDownBtn);
        menu.appendChild(moveToBtn);
        menu.appendChild(createPdfBtn);
        menu.appendChild(makeSep());
        menu.appendChild(deleteBtn);
      } else {
        menu.appendChild(renameBtn);
        menu.appendChild(moveUpBtn);
        menu.appendChild(moveDownBtn);
        menu.appendChild(moveToBtn);
        appendExpandableMenuSubmenu(menu, {
          toggleAction: "send-copy-toggle",
          label: t("sendCopy"),
          iconMarkup: '<path d="M4 12v8a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2v-8"/><polyline points="16 6 12 2 8 6"/><line x1="12" y1="2" x2="12" y2="15"/>',
          items: [sendCopyMdBtn, sendCopyPdfBtn]
        });
        menu.appendChild(createPdfBtn);
        menu.appendChild(makeSep());
        menu.appendChild(deleteBtn);
      }

      if (typeof menu.hidden === "boolean") menu.hidden = false;
      if (menu.style) menu.style.display = "flex";
      positionFloatingPanel(menu, anchorEl, 240);
    }

    function closeMoveNotePopover() {
      openMovePopoverNoteId = null;
      const pop = document.getElementById("moveNotePopover");
      if (!pop) return;
      if (typeof pop.hidden === "boolean") pop.hidden = true;
      if (pop.style) pop.style.display = "none";
    }

    function openMoveNotePopover(noteId, anchorEl) {
      const pop = document.getElementById("moveNotePopover");
      if (!pop || typeof pop.appendChild !== "function") return;
      const note = workspaceState.notes.find(n => n.id === noteId);
      if (!note) return;

      closeMoreMenu();
      closeRowActionMenu();
      openMovePopoverNoteId = noteId;
      pop.innerHTML = "";

      const header = document.createElement("div");
      header.className = "popover-header";
      header.textContent = "Move to folder…";
      pop.appendChild(header);

      const folderListWrap = document.createElement("div");
      folderListWrap.className = "popover-folder-list";
      const otherFolders = workspaceState.folders
        .slice()
        .sort((a, b) => a.order - b.order)
        .filter(f => f.id !== note.folderId);

      if (otherFolders.length === 0) {
        const emptyHint = document.createElement("div");
        emptyHint.className = "popover-empty-hint";
        emptyHint.textContent = "No other folders yet.";
        folderListWrap.appendChild(emptyHint);
      } else {
        otherFolders.forEach(folder => {
          const count = workspaceState.notes.filter(n => n.folderId === folder.id).length;
          const btn = document.createElement("button");
          btn.type = "button";
          btn.className = "popover-folder-btn";
          btn.setAttribute("data-folder-id", folder.id);

          const nameSpan = document.createElement("span");
          nameSpan.setAttribute("data-role", "folder-name");
          nameSpan.textContent = folder.name;

          const countSpan = document.createElement("span");
          countSpan.className = "sidebar-row-count";
          countSpan.textContent = String(count);

          btn.appendChild(nameSpan);
          btn.appendChild(countSpan);
          btn.addEventListener("click", e => {
            e.stopPropagation();
            moveNoteToFolder(note.id, folder.id);
            closeMoveNotePopover();
          });
          folderListWrap.appendChild(btn);
        });
      }
      pop.appendChild(folderListWrap);

      const divider = document.createElement("div");
      divider.className = "modal-divider";
      pop.appendChild(divider);

      const newSection = document.createElement("div");
      newSection.className = "popover-new-folder";

      const newLabel = document.createElement("div");
      newLabel.className = "popover-header";
      newLabel.textContent = "+ New folder & move";

      const newInput = document.createElement("input");
      newInput.type = "text";
      newInput.id = "moveNoteNewFolderInput";
      newInput.className = "modal-field-input sidebar-inline-input";
      newInput.placeholder = "New folder name...";
      newInput.setAttribute("aria-label", "New folder name");

      const actionRow = document.createElement("div");
      actionRow.className = "popover-new-folder-actions";

      const submitBtn = document.createElement("button");
      submitBtn.type = "button";
      submitBtn.id = "moveNoteNewFolderBtn";
      submitBtn.className = "btn-primary";
      submitBtn.textContent = "Create & Move";

      const commitNewFolderAndMove = () => {
        const clean = (newInput.value || "").trim();
        if (!clean) return;
        const createdFolder = createFolder(clean, { select: false });
        moveNoteToFolder(note.id, createdFolder.id);
        closeMoveNotePopover();
      };

      submitBtn.addEventListener("click", e => {
        e.stopPropagation();
        commitNewFolderAndMove();
      });

      newInput.addEventListener("keydown", e => {
        if (e.key === "Enter") {
          e.preventDefault();
          e.stopPropagation();
          commitNewFolderAndMove();
        } else if (e.key === "Escape") {
          e.preventDefault();
          e.stopPropagation();
          closeMoveNotePopover();
        }
      });

      actionRow.appendChild(submitBtn);
      newSection.appendChild(newLabel);
      newSection.appendChild(newInput);
      newSection.appendChild(actionRow);
      pop.appendChild(newSection);

      if (typeof pop.hidden === "boolean") pop.hidden = false;
      if (pop.style) pop.style.display = "flex";
      positionFloatingPanel(pop, anchorEl, 260);
      if (typeof newInput.focus === "function" && otherFolders.length === 0) {
        newInput.focus();
      }
    }

    let activeInlineRenameCancel = null;

    function cancelActiveInlineRename() {
      if (typeof activeInlineRenameCancel === "function") {
        activeInlineRenameCancel();
      }
    }

    function startInlineRename(type, id) {
      if (activeInlineRename && activeInlineRename.type === type && activeInlineRename.id === id) {
        return;
      }
      cancelActiveInlineRename();
      closeRowActionMenu();
      closeMoveNotePopover();
      closeAllNoteSwipes();

      const searchEl = document.getElementById("librarySearchInput");
      if (searchEl && typeof searchEl.blur === "function") {
        searchEl.blur();
      }

      const escapedId = escapeCssAttrSelector(id);
      const selector = type === "folder"
        ? `#librarySidebar [data-folder-id="${escapedId}"]`
        : `#noteList [data-note-id="${escapedId}"]`;
      const row = typeof document.querySelector === "function" ? document.querySelector(selector) : null;
      if (!row || typeof row.querySelector !== "function") return;

      const labelSel = type === "folder" ? '[data-role="folder-name"]' : '[data-role="note-title"]';
      const labelEl = row.querySelector(labelSel);
      if (!labelEl || !labelEl.parentNode) return;

      const currentText = type === "folder"
        ? ((workspaceState.folders.find(f => f.id === id) || {}).name || labelEl.textContent || "")
        : ((workspaceState.notes.find(n => n.id === id) || {}).title || labelEl.textContent || "");

      const existingInput = row.querySelector("input.inline-rename");
      if (existingInput) {
        if (typeof existingInput.focus === "function") existingInput.focus();
        return;
      }

      if (type === "note") {
        row.draggable = false;
      }

      const inputEl = document.createElement("input");
      inputEl.type = "text";
      inputEl.className = "inline-rename";
      inputEl.value = currentText;
      inputEl.setAttribute("aria-label", type === "folder" ? "Rename folder" : "Rename note");

      if (labelEl.style) labelEl.style.display = "none";
      labelEl.parentNode.insertBefore(inputEl, labelEl);

      activeInlineRename = { type, id };
      let settled = false;

      const cleanup = () => {
        activeInlineRename = null;
        activeInlineRenameCancel = null;
        if (inputEl.parentNode) inputEl.parentNode.removeChild(inputEl);
        if (labelEl.style) labelEl.style.display = "";
        if (type === "note") row.draggable = true;
      };

      const commit = () => {
        if (settled) return;
        settled = true;
        const nextName = (inputEl.value || "").trim();
        cleanup();
        if (nextName && nextName !== currentText) {
          if (type === "folder") renameFolder(id, nextName);
          else renameNote(id, nextName);
        }
      };

      const cancel = () => {
        if (settled) return;
        settled = true;
        cleanup();
      };
      activeInlineRenameCancel = cancel;

      inputEl.addEventListener("click", e => e.stopPropagation());
      inputEl.addEventListener("dblclick", e => e.stopPropagation());
      inputEl.addEventListener("keydown", e => {
        if (e.key === "Enter") {
          e.preventDefault();
          e.stopPropagation();
          commit();
        } else if (e.key === "Escape") {
          e.preventDefault();
          e.stopPropagation();
          cancel();
        }
      });
      inputEl.addEventListener("blur", () => {
        commit();
      });

      const focusRenameField = () => {
        if (settled) return;
        if (typeof inputEl.focus === "function") inputEl.focus();
        if (typeof inputEl.select === "function") inputEl.select();
      };
      focusRenameField();
      if (typeof requestAnimationFrame === "function") requestAnimationFrame(focusRenameField);
    }

    function isInternalNoteDragEvent(e) {
      const types = e && e.dataTransfer ? Array.from(e.dataTransfer.types || []) : [];
      return types.includes("application/x-claritypad-note") || Boolean(draggingNoteId);
    }

    function getDraggedNoteId(e) {
      if (e && e.dataTransfer && typeof e.dataTransfer.getData === "function") {
        try {
          const val = e.dataTransfer.getData("application/x-claritypad-note");
          if (val) return val;
        } catch (err) {}
      }
      return draggingNoteId;
    }

    function clearNoteDragClasses() {
      if (typeof document.querySelectorAll !== "function") return;
      document.querySelectorAll(".sidebar-row.dragging, .sidebar-row.drag-over-before, .sidebar-row.drag-over-after, .sidebar-row.drag-over-folder")
        .forEach(el => {
          if (el.classList) {
            el.classList.remove("dragging", "drag-over-before", "drag-over-after", "drag-over-folder");
          }
        });
    }

    const collapsedProjectIds = new Set();

    const OPEN_FOLDER_SVG_INNER = '<path d="M3 19V6a2 2 0 0 1 2-2h4.2l2 2.4H18a2 2 0 0 1 2 2v1.6"/><path d="M3.6 19.5l2-8.2A1.8 1.8 0 0 1 7.4 10h12.8a1.4 1.4 0 0 1 1.35 1.8l-1.9 7.2a1.8 1.8 0 0 1-1.75 1.3H5a1.4 1.4 0 0 1-1.4-.8z"/>';
    const CLOSED_FOLDER_SVG_INNER = '<path d="M3 6a2 2 0 0 1 2-2h4.5l2 2.4H19a2 2 0 0 1 2 2V18a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2V6z"/><line x1="3" y1="10" x2="21" y2="10"/>';

    function createFolderRowElement(folderId) {
      const li = document.createElement("li");
      li.className = "sidebar-row folder-item";
      li.setAttribute("data-folder-id", folderId);
      li.tabIndex = 0;

      const iconWrap = document.createElement("span");
      iconWrap.className = "sidebar-folder-icon-host";
      iconWrap.innerHTML = createSvgIconMarkup(OPEN_FOLDER_SVG_INNER, "sidebar-row-icon");

      const nameSpan = document.createElement("span");
      nameSpan.className = "sidebar-row-label";
      nameSpan.setAttribute("data-role", "folder-name");

      const unreadDot = document.createElement("span");
      unreadDot.className = "sidebar-unread-dot";
      unreadDot.setAttribute("data-role", "folder-unread-dot");
      unreadDot.hidden = true;

      const sugBadge = document.createElement("span");
      sugBadge.className = "sidebar-suggestion-badge";
      sugBadge.setAttribute("data-role", "folder-suggestion-badge");
      sugBadge.hidden = true;
      sugBadge.addEventListener("click", e => {
        e.stopPropagation();
        if (typeof openSuggestionsModal === "function") openSuggestionsModal(folderId);
      });

      const countSpan = document.createElement("span");
      countSpan.className = "sidebar-row-count";
      countSpan.setAttribute("data-role", "folder-count");
      countSpan.hidden = true;

      const actions = document.createElement("div");
      actions.className = "row-actions";

      const spaceMenuBtn = document.createElement("button");
      spaceMenuBtn.type = "button";
      spaceMenuBtn.className = "row-action-btn";
      spaceMenuBtn.setAttribute("data-action", "folder-menu");
      spaceMenuBtn.setAttribute("aria-label", "Project actions");
      spaceMenuBtn.title = "More actions";
      spaceMenuBtn.textContent = "⋯";
      spaceMenuBtn.addEventListener("click", e => {
        e.stopPropagation();
        if (typeof openFolderActionMenu === "function") openFolderActionMenu(folderId, spaceMenuBtn);
      });

      actions.appendChild(spaceMenuBtn);

      li.appendChild(iconWrap);
      li.appendChild(nameSpan);
      li.appendChild(unreadDot);
      li.appendChild(sugBadge);
      li.appendChild(countSpan);
      li.appendChild(actions);

      li.addEventListener("contextmenu", e => {
        if (e.target && typeof e.target.closest === "function" && e.target.closest("input")) return;
        e.preventDefault();
        e.stopPropagation();
        if (typeof openFolderActionMenu === "function") openFolderActionMenu(folderId, li);
      });

      let preClickCollapsed = null;
      li.addEventListener("click", e => {
        if (e.target && typeof e.target.closest === "function" && e.target.closest("button, input, .row-actions")) return;
        if (e.detail >= 2) return;
        const wasCollapsed = collapsedProjectIds.has(folderId);
        preClickCollapsed = wasCollapsed;
        if (wasCollapsed) collapsedProjectIds.delete(folderId);
        else collapsedProjectIds.add(folderId);
        renderLibrarySidebar();
        const isAllView = Boolean(workspaceState.ui && workspaceState.ui.sidebarView === "all");
        const isMobileFolders = isMobileViewport() && mobileNavScreen === "folders";
        const sameActiveFolder = !isAllView && workspaceState.activeFolderId === folderId;
        if (isMobileFolders || !sameActiveFolder || (wasCollapsed && !workspaceState.activeNoteId)) {
          selectFolder(folderId, { fromUserAction: true });
        }
      });
      li.addEventListener("dblclick", e => {
        if (e.target && typeof e.target.closest === "function" && e.target.closest("button, input, .row-actions")) return;
        e.stopPropagation();
        if (preClickCollapsed !== null) {
          if (preClickCollapsed) collapsedProjectIds.add(folderId);
          else collapsedProjectIds.delete(folderId);
          preClickCollapsed = null;
          renderLibrarySidebar();
        }
        startInlineRename("folder", folderId);
      });
      li.addEventListener("keydown", e => {
        if (e.target !== li) return;
        if (e.key === "F2") {
          e.preventDefault();
          e.stopPropagation();
          startInlineRename("folder", folderId);
        } else if (e.key === "Enter" || e.key === " ") {
          e.preventDefault();
          selectFolder(folderId, { fromUserAction: true });
        }
      });

      li.addEventListener("dragenter", e => {
        if (!isInternalNoteDragEvent(e)) return;
        e.preventDefault();
        li.classList.add("drag-over-folder");
      });
      li.addEventListener("dragover", e => {
        if (!isInternalNoteDragEvent(e)) return;
        e.preventDefault();
        if (e.dataTransfer) e.dataTransfer.dropEffect = "move";
        li.classList.add("drag-over-folder");
      });
      li.addEventListener("dragleave", () => {
        li.classList.remove("drag-over-folder");
      });
      li.addEventListener("drop", e => {
        if (!isInternalNoteDragEvent(e)) return;
        e.preventDefault();
        e.stopPropagation();
        li.classList.remove("drag-over-folder");
        const srcId = getDraggedNoteId(e);
        draggingNoteId = null;
        clearNoteDragClasses();
        if (srcId) {
          moveNoteToFolder(srcId, folderId);
        }
      });

      return li;
    }

    // Note Card Swipe-to-Delete Physics (matches macOS NoteSwipePhysics 1:1 — Trash pill only)
    const NOTE_SWIPE = {
      revealOffset: -56,
      openThreshold: -26,
      closeFromOpenThreshold: -42,
      fullDeleteThreshold: -118,
      minOffset: -152,
      maxRightBounce: 12
    };
    let activeOpenSwipeNoteId = null;

    function setNoteRowSwipeOffset(row, offsetPx, opts = {}) {
      if (!row) return;
      const fg = row.querySelector ? row.querySelector(".note-card-fg") : null;
      const swiping = Boolean(opts.swiping);
      const offset = Number.isFinite(offsetPx) ? Math.max(NOTE_SWIPE.minOffset, Math.min(NOTE_SWIPE.maxRightBounce, offsetPx)) : 0;
      row.setAttribute && row.setAttribute("data-swipe-offset", String(Math.round(offset)));
      if (row.classList) {
        row.classList.toggle("swiping", swiping);
        row.classList.toggle("swipe-open", !swiping && offset <= NOTE_SWIPE.revealOffset + 4);
        row.classList.toggle("swipe-full-delete", offset <= NOTE_SWIPE.fullDeleteThreshold);
      }
      if (fg && fg.style) {
        fg.style.transform = offset === 0 ? "" : `translate3d(${Math.round(offset)}px, 0, 0)`;
      }
    }

    function closeAllNoteSwipes(exceptNoteId = null) {
      activeOpenSwipeNoteId = exceptNoteId || null;
      const listEl = document.getElementById("noteList");
      if (!listEl || typeof listEl.querySelectorAll !== "function") return;
      listEl.querySelectorAll(".sidebar-row.note-item").forEach(row => {
        const nid = row.getAttribute && row.getAttribute("data-note-id");
        if (exceptNoteId && nid === exceptNoteId) return;
        const cur = Number(row.getAttribute && row.getAttribute("data-swipe-offset")) || 0;
        if (cur !== 0 || (row.classList && (row.classList.contains("swipe-open") || row.classList.contains("swiping")))) {
          setNoteRowSwipeOffset(row, 0, { swiping: false });
        }
      });
    }

    function wireNoteSwipeGestures(row, noteId) {
      if (!row || typeof row.addEventListener !== "function") return;
      let offset = 0;
      let wheelTimer = null;
      let touchStartX = 0;
      let touchStartY = 0;
      let touchStartOffset = 0;
      let touchHorizontalLock = null;

      const finishSwipe = (finalOffset) => {
        if (wheelTimer) { clearTimeout(wheelTimer); wheelTimer = null; }
        if (finalOffset <= NOTE_SWIPE.fullDeleteThreshold) {
          offset = 0;
          setNoteRowSwipeOffset(row, 0, { swiping: false });
          deleteNote(noteId);
          return;
        }
        const wasOpen = activeOpenSwipeNoteId === noteId;
        const shouldOpen = wasOpen
          ? finalOffset <= NOTE_SWIPE.closeFromOpenThreshold
          : finalOffset <= NOTE_SWIPE.openThreshold;
        offset = shouldOpen ? NOTE_SWIPE.revealOffset : 0;
        if (shouldOpen) closeAllNoteSwipes(noteId);
        else if (activeOpenSwipeNoteId === noteId) activeOpenSwipeNoteId = null;
        setNoteRowSwipeOffset(row, offset, { swiping: false });
      };

      row.addEventListener("wheel", e => {
        if (!e || Math.abs(e.deltaX) <= Math.abs(e.deltaY) || Math.abs(e.deltaX) < 1) return;
        offset = Number(row.getAttribute("data-swipe-offset")) || 0;
        if (offset === 0 && e.deltaX < 0) return;
        e.preventDefault();
        closeAllNoteSwipes(noteId);
        offset = Math.max(NOTE_SWIPE.minOffset, Math.min(NOTE_SWIPE.maxRightBounce, offset - e.deltaX));
        setNoteRowSwipeOffset(row, offset, { swiping: true });
        if (wheelTimer) clearTimeout(wheelTimer);
        wheelTimer = setTimeout(() => finishSwipe(offset), 140);
      }, { passive: false });

      row.addEventListener("touchstart", e => {
        if (!e.touches || e.touches.length !== 1) return;
        touchStartX = e.touches[0].clientX;
        touchStartY = e.touches[0].clientY;
        touchStartOffset = Number(row.getAttribute("data-swipe-offset")) || 0;
        touchHorizontalLock = null;
      }, { passive: true });

      row.addEventListener("touchmove", e => {
        if (!e.touches || e.touches.length !== 1) return;
        const dx = e.touches[0].clientX - touchStartX;
        const dy = e.touches[0].clientY - touchStartY;
        if (touchHorizontalLock === null) {
          if (Math.abs(dx) < 6 && Math.abs(dy) < 6) return;
          touchHorizontalLock = Math.abs(dx) > Math.abs(dy);
        }
        if (!touchHorizontalLock) return;
        e.preventDefault();
        closeAllNoteSwipes(noteId);
        offset = Math.max(NOTE_SWIPE.minOffset, Math.min(NOTE_SWIPE.maxRightBounce, touchStartOffset + dx));
        setNoteRowSwipeOffset(row, offset, { swiping: true });
      }, { passive: false });

      row.addEventListener("touchend", () => {
        if (touchHorizontalLock) {
          finishSwipe(offset);
        }
        touchHorizontalLock = null;
      });
    }

    function createNoteRowElement(noteId) {
      const li = document.createElement("li");
      li.className = "sidebar-row note-item";
      li.setAttribute("data-note-id", noteId);
      li.draggable = true;
      li.tabIndex = 0;

      const swipeBg = document.createElement("div");
      swipeBg.className = "note-swipe-bg";

      const swipeDeleteBtn = document.createElement("button");
      swipeDeleteBtn.type = "button";
      swipeDeleteBtn.className = "note-swipe-delete-btn";
      swipeDeleteBtn.setAttribute("data-action", "swipe-delete");
      swipeDeleteBtn.setAttribute("aria-label", "Delete note");
      swipeDeleteBtn.title = "Delete note";
      swipeDeleteBtn.innerHTML = createSvgIconMarkup('<polyline points="3 6 5 6 21 6"/><path d="M19 6l-1 14a2 2 0 0 1-2 2H8a2 2 0 0 1-2-2L5 6"/>');
      swipeDeleteBtn.addEventListener("click", e => {
        e.stopPropagation();
        closeAllNoteSwipes();
        deleteNote(noteId);
      });
      swipeBg.appendChild(swipeDeleteBtn);

      const cardFg = document.createElement("div");
      cardFg.className = "note-card-fg";

      const topRow = document.createElement("div");
      topRow.className = "note-row-top";

      const iconHost = document.createElement("span");
      iconHost.className = "sidebar-note-icon-host";

      const unreadDot = document.createElement("span");
      unreadDot.className = "note-unread-dot";
      unreadDot.setAttribute("data-role", "note-unread-dot");
      unreadDot.hidden = true;

      const titleSpan = document.createElement("span");
      titleSpan.className = "sidebar-row-label";
      titleSpan.setAttribute("data-role", "note-title");

      const actions = document.createElement("div");
      actions.className = "row-actions";

      const menuBtn = document.createElement("button");
      menuBtn.type = "button";
      menuBtn.className = "row-action-btn";
      menuBtn.setAttribute("data-action", "menu");
      menuBtn.setAttribute("aria-label", "More note actions");
      menuBtn.title = "More actions";
      menuBtn.textContent = "…";
      menuBtn.addEventListener("click", e => {
        e.stopPropagation();
        openRowActionMenu(noteId, menuBtn);
      });

      actions.appendChild(menuBtn);
      topRow.appendChild(iconHost);
      topRow.appendChild(unreadDot);
      topRow.appendChild(titleSpan);
      topRow.appendChild(actions);

      const metaRow = document.createElement("div");
      metaRow.className = "note-row-meta";
      const dateSpan = document.createElement("span");
      dateSpan.className = "note-row-date";
      dateSpan.setAttribute("data-role", "note-date");
      const snippetSpan = document.createElement("span");
      snippetSpan.className = "note-row-snippet";
      snippetSpan.setAttribute("data-role", "note-snippet");
      metaRow.appendChild(dateSpan);
      metaRow.appendChild(snippetSpan);

      const subdirSpan = document.createElement("span");
      subdirSpan.className = "note-row-subdir";
      subdirSpan.setAttribute("data-role", "note-subdir");
      subdirSpan.hidden = true;

      const suggestedPill = document.createElement("span");
      suggestedPill.className = "note-suggested-pill";
      suggestedPill.setAttribute("data-role", "note-suggested-pill");
      suggestedPill.hidden = true;

      const folderTag = document.createElement("div");
      folderTag.className = "note-row-folder";
      folderTag.hidden = true;
      folderTag.innerHTML = createSvgIconMarkup('<path d="M22 19a2 2 0 0 1-2 2H4a2 2 0 0 1-2-2V5a2 2 0 0 1 2-2h5l2 3h9a2 2 0 0 1 2 2z"/>');
      const folderTagLabel = document.createElement("span");
      folderTagLabel.className = "note-row-folder-label";
      folderTagLabel.setAttribute("data-role", "note-folder-name");
      folderTag.appendChild(folderTagLabel);

      cardFg.appendChild(topRow);
      cardFg.appendChild(metaRow);
      cardFg.appendChild(subdirSpan);
      cardFg.appendChild(suggestedPill);
      cardFg.appendChild(folderTag);

      li.appendChild(swipeBg);
      li.appendChild(cardFg);

      wireNoteSwipeGestures(li, noteId);

      li.addEventListener("click", e => {
        if (e.target && typeof e.target.closest === "function" && e.target.closest("button, input, .row-actions, .note-swipe-bg")) return;
        const swipeOffset = Number(li.getAttribute && li.getAttribute("data-swipe-offset")) || 0;
        if (swipeOffset < -8) {
          closeAllNoteSwipes();
          return;
        }
        if (e.detail >= 2) return;
        selectNote(noteId, { fromUserAction: true });
      });
      li.addEventListener("contextmenu", e => {
        if (e.target && typeof e.target.closest === "function" && e.target.closest("input")) return;
        e.preventDefault();
        e.stopPropagation();
        closeAllNoteSwipes();
        openRowActionMenu(noteId, li);
      });
      li.addEventListener("dblclick", e => {
        if (e.target && typeof e.target.closest === "function" && e.target.closest("button, input, .row-actions, .note-swipe-bg")) return;
        e.stopPropagation();
        startInlineRename("note", noteId);
      });
      li.addEventListener("keydown", e => {
        if (e.target !== li) return;
        if (e.key === "F2") {
          e.preventDefault();
          e.stopPropagation();
          startInlineRename("note", noteId);
        } else if (e.key === "Enter" || e.key === " ") {
          e.preventDefault();
          selectNote(noteId, { fromUserAction: true });
        }
      });

      li.addEventListener("dragstart", e => {
        if (activeInlineRename && activeInlineRename.type === "note" && activeInlineRename.id === noteId) {
          e.preventDefault();
          return;
        }
        closeAllNoteSwipes();
        draggingNoteId = noteId;
        li.classList.add("dragging");
        if (e.dataTransfer) {
          e.dataTransfer.effectAllowed = "move";
          try {
            e.dataTransfer.setData("application/x-claritypad-note", noteId);
          } catch (err) {}
        }
      });

      li.addEventListener("dragenter", e => {
        if (!isInternalNoteDragEvent(e)) return;
        e.preventDefault();
      });

      li.addEventListener("dragover", e => {
        if (!isInternalNoteDragEvent(e)) return;
        e.preventDefault();
        if (e.dataTransfer) e.dataTransfer.dropEffect = "move";
        const srcId = getDraggedNoteId(e);
        if (!srcId || srcId === noteId) return;
        const rect = typeof li.getBoundingClientRect === "function" ? li.getBoundingClientRect() : null;
        const before = rect ? (e.clientY < rect.top + rect.height / 2) : true;
        li.classList.toggle("drag-over-before", before);
        li.classList.toggle("drag-over-after", !before);
      });

      li.addEventListener("dragleave", () => {
        li.classList.remove("drag-over-before", "drag-over-after");
      });

      li.addEventListener("drop", e => {
        if (!isInternalNoteDragEvent(e)) return;
        e.preventDefault();
        e.stopPropagation();
        const rect = typeof li.getBoundingClientRect === "function" ? li.getBoundingClientRect() : null;
        const before = rect ? (e.clientY < rect.top + rect.height / 2) : true;
        const srcId = getDraggedNoteId(e);
        draggingNoteId = null;
        clearNoteDragClasses();
        if (!srcId || srcId === noteId) return;

        const targetNote = workspaceState.notes.find(n => n.id === noteId);
        const srcNote = workspaceState.notes.find(n => n.id === srcId);
        if (!targetNote || !srcNote) return;

        const isAllView = Boolean(workspaceState.ui && workspaceState.ui.sidebarView === "all");
        if (isAllView) {
          reorderNoteInAllNotes(srcId, noteId, before);
          return;
        }

        const folderNotes = workspaceState.notes
          .filter(n => n.folderId === targetNote.folderId)
          .sort((a, b) => a.order - b.order);
        const dstIdx = folderNotes.findIndex(n => n.id === targetNote.id);
        if (dstIdx === -1) return;

        if (srcNote.folderId === targetNote.folderId) {
          const srcIdx = folderNotes.findIndex(n => n.id === srcNote.id);
          let insertIdx = before ? dstIdx : dstIdx + 1;
          if (srcIdx < insertIdx) insertIdx -= 1;
          reorderNoteInFolder(srcId, insertIdx, false);
        } else {
          const insertIdx = before ? dstIdx : dstIdx + 1;
          moveNoteToFolder(srcId, targetNote.folderId, insertIdx);
        }
      });

      li.addEventListener("dragend", () => {
        draggingNoteId = null;
        clearNoteDragClasses();
      });

      return li;
    }

    function reconcileListChildren(listEl, desiredNodes) {
      for (let i = 0; i < desiredNodes.length; i++) {
        const node = desiredNodes[i];
        const currentAtPos = listEl.children[i] || null;
        if (currentAtPos !== node) {
          listEl.insertBefore(node, currentAtPos);
        }
      }
      while (listEl.children.length > desiredNodes.length) {
        const tail = listEl.children[listEl.children.length - 1];
        if (!tail) break;
        listEl.removeChild(tail);
      }
    }

    const VIRTUAL_NOTE_THRESHOLD = 60;
    const VIRTUAL_NOTE_OVERSCAN = 10;
    let virtualNoteState = {
      active: false,
      items: [],
      totalHeight: 0,
      showFolderTags: false,
      folderMap: new Map(),
      renderedStart: -1,
      renderedEnd: -1,
      lastScrolledActiveId: null,
      scrollRaf: null
    };

    function populateNoteRowElement(row, note, folderMap, showFolderTags) {
      if (row.getAttribute && row.getAttribute("data-note-id") !== note.id) {
        row.setAttribute("data-note-id", note.id);
        setNoteRowSwipeOffset(row, 0, { swiping: false });
      }
      const isActive = note.id === workspaceState.activeNoteId;
      if (row.classList) row.classList.toggle("active", isActive);
      if (isActive) row.setAttribute("aria-current", "true");
      else row.removeAttribute("aria-current");

      const iconHost = row.querySelector(".sidebar-note-icon-host");
      const nextKind = note.kind === "markdown-file" ? "markdown-file" : "text-note";
      if (iconHost && iconHost.getAttribute("data-kind") !== nextKind) {
        iconHost.setAttribute("data-kind", nextKind);
        iconHost.innerHTML = nextKind === "markdown-file"
          ? createSvgIconMarkup('<path d="M14 2H6a2 2 0 0 0-2 2v16a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2V8z"/><polyline points="14 2 14 8 20 8"/>', "sidebar-row-icon")
          : "";
      }

      const isEditingThis = Boolean(activeInlineRename && activeInlineRename.type === "note" && activeInlineRename.id === note.id);
      const titleEl = row.querySelector('[data-role="note-title"]');
      if (titleEl && !isEditingThis && titleEl.textContent !== note.title) {
        titleEl.textContent = note.title;
        titleEl.title = note.title;
      }

      const summary = getNoteSummaryInfo(note);
      const dateEl = row.querySelector('[data-role="note-date"]');
      const dateLabel = formatNoteTimestamp(note.updatedAt);
      if (dateEl && dateEl.textContent !== dateLabel) {
        dateEl.textContent = dateLabel;
      }
      const snippetEl = row.querySelector('[data-role="note-snippet"]');
      if (snippetEl && snippetEl.textContent !== summary.snippet) {
        snippetEl.textContent = summary.snippet;
      }

      const spacesOn = typeof isSharedSpacesEnabled === "function" && isSharedSpacesEnabled();
      const unreadNote = Boolean(spacesOn && typeof isSharedNoteUnread === "function" && isSharedNoteUnread(note));
      if (row.classList) row.classList.toggle("is-unread", unreadNote);
      const unreadDotEl = row.querySelector ? row.querySelector('[data-role="note-unread-dot"]') : null;
      if (unreadDotEl && typeof unreadDotEl.hidden === "boolean") {
        unreadDotEl.hidden = !unreadNote;
      }

      const subdirEl = row.querySelector('[data-role="note-subdir"]');
      if (subdirEl && typeof subdirEl.hidden === "boolean") {
        let label = "";
        if (spacesOn && note.remote && typeof note.remote.path === "string") {
          const slashIdx = note.remote.path.lastIndexOf("/");
          const subdir = slashIdx > 0 ? note.remote.path.slice(0, slashIdx) : "";
          let typeLabel = "";
          if (typeof parseSpaceFrontmatter === "function" && typeof getSharedFolderById === "function" && getSharedFolderById(note.folderId)) {
            const rawText = getNoteContent(note.id);
            const fm = parseSpaceFrontmatter(rawText);
            if (fm && fm.type && fm.type !== "other") {
              const typeKey = `noteType_${fm.type.replace(/-/g, "_")}`;
              const loc = typeof t === "function" ? t(typeKey) : fm.type;
              if (loc && loc !== typeKey) typeLabel = loc;
            }
          }
          label = [subdir, typeLabel].filter(Boolean).join(" · ");
        }
        subdirEl.hidden = !label;
        if (subdirEl.textContent !== label) subdirEl.textContent = label;
      }

      const sugPillEl = row.querySelector ? row.querySelector('[data-role="note-suggested-pill"]') : null;
      if (sugPillEl && typeof sugPillEl.hidden === "boolean") {
        const showSug = Boolean(spacesOn && note.remote && note.remote.pendingSuggestionSentAt);
        sugPillEl.hidden = !showSug;
        if (showSug && typeof t === "function") sugPillEl.textContent = t("suggestedWaiting");
      }

      const folderTagEl = row.querySelector(".note-row-folder");
      const folderTagLabelEl = row.querySelector('[data-role="note-folder-name"]');
      if (folderTagEl && typeof folderTagEl.hidden === "boolean") {
        folderTagEl.hidden = !showFolderTags;
      }
      if (folderTagLabelEl) {
        const fname = folderMap.get(note.folderId) || "Notes";
        if (folderTagLabelEl.textContent !== fname) folderTagLabelEl.textContent = fname;
      }
      return row;
    }

    function createVirtualSpacer(which, heightPx, existing) {
      const li = existing || document.createElement("li");
      li.className = "sidebar-virtual-spacer";
      li.setAttribute("data-placeholder", "true");
      li.setAttribute("data-virtual-spacer", which);
      li.setAttribute("aria-hidden", "true");
      if (li.style) li.style.height = `${Math.max(0, Math.round(heightPx))}px`;
      return li;
    }

    function findVirtualIndexAtOffset(items, offsetY) {
      let lo = 0;
      let hi = items.length - 1;
      let ans = items.length - 1;
      while (lo <= hi) {
        const mid = (lo + hi) >> 1;
        if (items[mid].top + items[mid].height >= offsetY) {
          ans = mid;
          hi = mid - 1;
        } else {
          lo = mid + 1;
        }
      }
      return ans;
    }

    function renderVirtualNoteWindow(noteListEl, force = false) {
      if (!virtualNoteState.active || !noteListEl) return;
      const items = virtualNoteState.items;
      if (items.length === 0) return;

      const scrollEl = noteListEl.parentElement;
      const scrollTop = scrollEl ? (scrollEl.scrollTop || 0) : 0;
      const viewportHeight = scrollEl ? (scrollEl.clientHeight || 640) : 640;

      const firstVis = findVirtualIndexAtOffset(items, scrollTop);
      const lastVis = findVirtualIndexAtOffset(items, scrollTop + viewportHeight);
      const start = Math.max(0, firstVis - VIRTUAL_NOTE_OVERSCAN);
      const end = Math.min(items.length - 1, lastVis + VIRTUAL_NOTE_OVERSCAN);

      if (!force && start === virtualNoteState.renderedStart && end === virtualNoteState.renderedEnd) {
        return;
      }
      virtualNoteState.renderedStart = start;
      virtualNoteState.renderedEnd = end;

      const existingNotes = new Map();
      const existingHeaders = new Map();
      let topSpacer = null;
      let bottomSpacer = null;
      Array.from(noteListEl.children).forEach(el => {
        const nid = el.getAttribute && el.getAttribute("data-note-id");
        const grp = el.getAttribute && el.getAttribute("data-date-group");
        const sp = el.getAttribute && el.getAttribute("data-virtual-spacer");
        if (nid) existingNotes.set(nid, el);
        else if (grp) existingHeaders.set(grp, el);
        else if (sp === "top") topSpacer = el;
        else if (sp === "bottom") bottomSpacer = el;
      });

      const desiredNodes = [];
      const topPad = items[start].top;
      const lastItem = items[end];
      const bottomPad = Math.max(0, virtualNoteState.totalHeight - (lastItem.top + lastItem.height));

      if (topPad > 0) {
        desiredNodes.push(createVirtualSpacer("top", topPad, topSpacer));
      }
      for (let i = start; i <= end; i++) {
        const item = items[i];
        if (item.type === "group") {
          let hdr = existingHeaders.get(item.label);
          if (!hdr) {
            hdr = document.createElement("li");
            hdr.className = "sidebar-date-group";
            hdr.setAttribute("data-placeholder", "true");
            hdr.setAttribute("data-date-group", item.label);
          }
          if (hdr.textContent !== item.label) hdr.textContent = item.label;
          desiredNodes.push(hdr);
        } else {
          const row = existingNotes.get(item.note.id) || createNoteRowElement(item.note.id);
          populateNoteRowElement(row, item.note, virtualNoteState.folderMap, virtualNoteState.showFolderTags);
          desiredNodes.push(row);
        }
      }
      if (bottomPad > 0) {
        desiredNodes.push(createVirtualSpacer("bottom", bottomPad, bottomSpacer));
      }

      reconcileListChildren(noteListEl, desiredNodes);
    }

    function renderLibrarySidebar() {
      const folderListEl = document.getElementById("folderList");
      const noteListEl = document.getElementById("noteList");
      if (
        !folderListEl || typeof folderListEl.appendChild !== "function" || typeof folderListEl.querySelectorAll !== "function" ||
        !noteListEl || typeof noteListEl.appendChild !== "function" || typeof noteListEl.querySelectorAll !== "function"
      ) {
        return;
      }

      const spacesActive = Boolean(typeof isSharedSpacesEnabled === "function" && isSharedSpacesEnabled());
      const folders = workspaceState.folders.slice().sort((a, b) => a.order - b.order);
      const folderMap = new Map(folders.map(f => [f.id, f.name]));
      const visibleAllNotes = spacesActive && typeof isSystemHiddenNote === "function"
        ? workspaceState.notes.filter(n => !isSystemHiddenNote(n))
        : workspaceState.notes;
      // Single-pass O(N) folder note counts
      const folderNoteCounts = new Map();
      for (let i = 0; i < visibleAllNotes.length; i++) {
        const fid = visibleAllNotes[i].folderId;
        folderNoteCounts.set(fid, (folderNoteCounts.get(fid) || 0) + 1);
      }

      const folderCountEl = document.getElementById("folderCountLabel");
      if (folderCountEl) folderCountEl.textContent = String(folders.length);

      const isAllView = Boolean(workspaceState.ui && workspaceState.ui.sidebarView === "all");
      const allBtn = document.getElementById("allNotesBtn");
      const allCountEl = document.getElementById("allNotesCountLabel");
      if (allCountEl) allCountEl.textContent = String(visibleAllNotes.length);
      if (allBtn && allBtn.classList) {
        allBtn.classList.toggle("active", isAllView);
        if (isAllView) allBtn.setAttribute("aria-current", "true");
        else allBtn.removeAttribute("aria-current");
      }
      const existingFolders = new Map();
      Array.from(folderListEl.children).forEach(el => {
        const fid = el.getAttribute && el.getAttribute("data-folder-id");
        if (fid) existingFolders.set(fid, el);
      });

      const foldedQ = foldSearchText(librarySearchQuery || "").trim();

      const buildFolderBranchNodes = (folder) => {
        const row = existingFolders.get(folder.id) || createFolderRowElement(folder.id);
        const isActive = !isAllView && folder.id === workspaceState.activeFolderId && !workspaceState.activeNoteId;
        const folderNotes = visibleAllNotes
          .filter(n => n.folderId === folder.id)
          .sort((a, b) => a.order - b.order);
        const filteredFolderNotes = foldedQ
          ? (foldSearchText(folder.name).includes(foldedQ)
              ? folderNotes
              : folderNotes.filter(n => {
                  const summary = getNoteSummaryInfo(n);
                  return foldSearchText(summary.searchText).includes(foldedQ) || foldSearchText(n.title).includes(foldedQ);
                }))
          : folderNotes;
        if (foldedQ && filteredFolderNotes.length === 0 && !foldSearchText(folder.name).includes(foldedQ)) {
          return [];
        }
        const isExpanded = foldedQ ? filteredFolderNotes.length > 0 : !collapsedProjectIds.has(folder.id);
        const count = folderNoteCounts.get(folder.id) || 0;
        const isShared = Boolean(spacesActive && folder.sharedSpace);

        if (row.classList) {
          row.classList.toggle("active", isActive);
          row.classList.toggle("shared-space-row", isShared);
          row.classList.toggle("expanded", isExpanded);
        }
        if (isActive) row.setAttribute("aria-current", "true");
        else row.removeAttribute("aria-current");

        const iconHost = row.querySelector(".sidebar-folder-icon-host");
        const nextIconKind = `${isShared ? "shared" : "local"}:${isExpanded ? "open" : "closed"}`;
        if (iconHost && iconHost.getAttribute("data-icon-kind") !== nextIconKind) {
          iconHost.setAttribute("data-icon-kind", nextIconKind);
          iconHost.innerHTML = createSvgIconMarkup(
            isExpanded ? OPEN_FOLDER_SVG_INNER : CLOSED_FOLDER_SVG_INNER,
            isShared ? "sidebar-row-icon shared-space-icon" : "sidebar-row-icon"
          );
        }

        const menuBtn = row.querySelector('[data-action="folder-menu"]');
        if (menuBtn && menuBtn.style && typeof menuBtn.hidden === "boolean") {
          menuBtn.hidden = false;
          menuBtn.style.display = "";
        }

        const isEditingThis = Boolean(activeInlineRename && activeInlineRename.type === "folder" && activeInlineRename.id === folder.id);
        const nameEl = row.querySelector('[data-role="folder-name"]');
        if (nameEl && !isEditingThis && nameEl.textContent !== folder.name) {
          nameEl.textContent = folder.name;
          nameEl.title = folder.name;
        }
        const countEl = row.querySelector('[data-role="folder-count"]');
        if (countEl && countEl.textContent !== String(count)) {
          countEl.textContent = String(count);
        }
        const fUnreadEl = row.querySelector('[data-role="folder-unread-dot"]');
        if (fUnreadEl && typeof fUnreadEl.hidden === "boolean") {
          const hasUnread = Boolean(isShared && typeof hasSharedFolderUnreadNotes === "function" && hasSharedFolderUnreadNotes(folder.id));
          fUnreadEl.hidden = !hasUnread;
        }
        const fSugEl = row.querySelector('[data-role="folder-suggestion-badge"]');
        if (fSugEl && typeof fSugEl.hidden === "boolean") {
          let pendingSug = 0;
          if (isShared && typeof canDirectEditRole === "function" && canDirectEditRole(folder.sharedSpace.role)) {
            const droppedLen = (typeof spaceRuntime !== "undefined" && spaceRuntime.droppedSuggestionsByFolder)
              ? (spaceRuntime.droppedSuggestionsByFolder.get(folder.id) || []).length
              : 0;
            pendingSug = Number(folder.sharedSpace.openSuggestionsCount || 0) + droppedLen;
          }
          fSugEl.hidden = pendingSug <= 0;
          if (pendingSug > 0) {
            const circled = ["", "①", "②", "③", "④", "⑤", "⑥", "⑦", "⑧", "⑨", "⑩"];
            fSugEl.textContent = pendingSug <= 10 ? circled[pendingSug] : String(pendingSug);
            fSugEl.setAttribute("aria-label", `${pendingSug} ${t("suggestions")}`);
          }
        }
        const nodes = [row];
        if (isExpanded && filteredFolderNotes.length > 0 && typeof document.createElement === "function") {
          const subList = document.createElement("ul");
          subList.className = "tree-note-list";
          subList.setAttribute("role", "list");
          filteredFolderNotes.forEach(note => {
            const nLi = document.createElement("li");
            nLi.className = "tree-note-item";
            const rowDiv = document.createElement("div");
            rowDiv.className = "tree-note-row" + (note.id === workspaceState.activeNoteId ? " active" : "");
            rowDiv.setAttribute("data-note-id", note.id);
            rowDiv.tabIndex = 0;

            const titleSpan = document.createElement("span");
            titleSpan.className = "tree-note-title";
            titleSpan.textContent = note.title || "Untitled Note";
            titleSpan.title = note.title || "Untitled Note";
            rowDiv.appendChild(titleSpan);

            if (spacesActive && !note.isConflictLocalCopy && typeof isSharedNoteUnread === "function" && isSharedNoteUnread(note)) {
              const dot = document.createElement("span");
              dot.className = "sidebar-unread-dot";
              rowDiv.appendChild(dot);
            }

            const noteActions = document.createElement("div");
            noteActions.className = "row-actions";
            const noteMoreBtn = document.createElement("button");
            noteMoreBtn.type = "button";
            noteMoreBtn.className = "row-action-btn";
            noteMoreBtn.setAttribute("data-action", "note-menu");
            noteMoreBtn.setAttribute("aria-label", t("noteActionsLabel"));
            noteMoreBtn.title = "More actions";
            noteMoreBtn.textContent = "⋯";
            noteMoreBtn.addEventListener("click", e => {
              e.stopPropagation();
              if (typeof openRowActionMenu === "function") openRowActionMenu(note.id, noteMoreBtn);
            });
            noteActions.appendChild(noteMoreBtn);
            rowDiv.appendChild(noteActions);

            rowDiv.addEventListener("click", e => {
              if (e.target && typeof e.target.closest === "function" && e.target.closest("button, input, .row-actions")) return;
              void selectNote(note.id);
            });
            rowDiv.addEventListener("keydown", e => {
              if (e.target !== rowDiv) return;
              if (e.key === "Enter" || e.key === " ") {
                e.preventDefault();
                void selectNote(note.id);
              } else if (e.key === "F2") {
                e.preventDefault();
                e.stopPropagation();
                startInlineRename("note", note.id);
              }
            });
            rowDiv.addEventListener("contextmenu", e => {
              if (e.target && typeof e.target.closest === "function" && e.target.closest("input")) return;
              e.preventDefault();
              e.stopPropagation();
              if (typeof openRowActionMenu === "function") openRowActionMenu(note.id, rowDiv);
            });
            nLi.appendChild(rowDiv);
            subList.appendChild(nLi);
          });
          nodes.push(subList);
        }
        return nodes;
      };

      if (spacesActive) {
        reconcileListChildren(folderListEl, folders.flatMap(buildFolderBranchNodes));
        if (typeof renderSidebarPendingInvitations === "function") {
          renderSidebarPendingInvitations();
        }
      } else {
        const localOnlyFolders = folders.filter(f => !f.sharedSpace);
        reconcileListChildren(folderListEl, localOnlyFolders.flatMap(buildFolderBranchNodes));
        const invListEl = document.getElementById("sharedPendingInvitationsList");
        if (invListEl) {
          invListEl.innerHTML = "";
          invListEl.hidden = true;
          if (invListEl.style) invListEl.style.display = "none";
        }
      }

      const activeFolder = folders.find(f => f.id === workspaceState.activeFolderId) || null;
      const baseNotes = (isAllView
        ? visibleAllNotes.slice().sort((a, b) => (b.updatedAt - a.updatedAt) || (a.order - b.order))
        : (activeFolder
            ? visibleAllNotes.filter(n => n.folderId === activeFolder.id).sort((a, b) => a.order - b.order)
            : []));

      const unreadCount = spacesActive
        ? baseNotes.filter(n => !n.isConflictLocalCopy && typeof isSharedNoteUnread === "function" && isSharedNoteUnread(n)).length
        : 0;
      const conflictCount = spacesActive
        ? baseNotes.filter(n => Boolean(n.isConflictLocalCopy || n.conflictSiblingNoteId)).length
        : 0;
      if (!spacesActive || (unreadCount === 0 && conflictCount === 0)) {
        libraryNoteFilter = "all";
      }
      if (typeof syncLibraryFilterChips === "function") {
        syncLibraryFilterChips(unreadCount, conflictCount, spacesActive);
      }
      const chipFilteredNotes = libraryNoteFilter === "unread"
        ? baseNotes.filter(n => !n.isConflictLocalCopy && typeof isSharedNoteUnread === "function" && isSharedNoteUnread(n))
        : (libraryNoteFilter === "conflicts"
            ? baseNotes.filter(n => Boolean(n.isConflictLocalCopy || n.conflictSiblingNoteId))
            : baseNotes);

      const q = foldSearchText((librarySearchQuery || "").trim());
      const visibleNotes = q
        ? chipFilteredNotes.filter(note => {
            const summary = getNoteSummaryInfo(note);
            const fName = foldSearchText(folderMap.get(note.folderId) || "");
            return foldSearchText(summary.searchText).includes(q) || fName.includes(q);
          })
        : chipFilteredNotes;

      const searchClearBtn = document.getElementById("librarySearchClearBtn");
      if (searchClearBtn && typeof searchClearBtn.hidden === "boolean") {
        searchClearBtn.hidden = q.length === 0;
      }

      const notesHeadingEl = document.getElementById("sidebarNotesHeading");
      if (notesHeadingEl) {
        notesHeadingEl.textContent = isAllView ? t("allNotes") : (activeFolder ? activeFolder.name : t("notesLabel"));
      }
      const noteCountEl = document.getElementById("noteCountLabel");
      if (noteCountEl) {
        const count = visibleNotes.length;
        noteCountEl.textContent = `${count} ${count === 1 ? t("noteSingular") : t("notesPlural")}`;
      }
      const notesSharedMetaBtn = document.getElementById("notesSharedMetaBtn");
      if (notesSharedMetaBtn && typeof notesSharedMetaBtn.hidden === "boolean") {
        const showSharedSub = Boolean(spacesActive && !isAllView && activeFolder && activeFolder.sharedSpace);
        notesSharedMetaBtn.hidden = !showSharedSub;
        if (showSharedSub && typeof getSharedFolderPeopleCount === "function") {
          const ppl = getSharedFolderPeopleCount(activeFolder.id);
          notesSharedMetaBtn.textContent = ppl === 1 ? t("sharedWithOne") : tFmt("sharedWithN", { n: ppl });
        }
      }

      if (visibleNotes.length === 0) {
        virtualNoteState.active = false;
        virtualNoteState.items = [];
        virtualNoteState.renderedStart = -1;
        virtualNoteState.renderedEnd = -1;
        if (typeof noteListEl.removeAttribute === "function") {
          noteListEl.removeAttribute("data-virtualized");
          noteListEl.removeAttribute("data-total-items");
        }
        const emptyLi = noteListEl.querySelector("[data-empty]") || document.createElement("li");
        emptyLi.className = "sidebar-list-empty";
        emptyLi.setAttribute("data-empty", "true");
        emptyLi.textContent = (q || libraryNoteFilter !== "all")
          ? "No matching notes."
          : (isAllView ? "No notes yet." : (activeFolder ? "No notes in this folder yet." : "Select a folder."));
        reconcileListChildren(noteListEl, [emptyLi]);
        return;
      }

      const showFolderTags = isAllView || q.length > 0;
      const noteRowH = showFolderTags ? 76 : 60;
      const groupRowH = 30;
      const flatItems = [];
      let currentGroup = null;
      let cursorY = 0;
      let activeItemIndex = -1;

      for (let i = 0; i < visibleNotes.length; i++) {
        const note = visibleNotes[i];
        if (isAllView) {
          const grpLabel = getDateGroupLabel(note.updatedAt);
          if (grpLabel !== currentGroup) {
            currentGroup = grpLabel;
            flatItems.push({ type: "group", label: grpLabel, height: groupRowH, top: cursorY });
            cursorY += groupRowH;
          }
        }
        if (note.id === workspaceState.activeNoteId) {
          activeItemIndex = flatItems.length;
        }
        flatItems.push({ type: "note", note, height: noteRowH, top: cursorY });
        cursorY += noteRowH;
      }

      if (flatItems.length > VIRTUAL_NOTE_THRESHOLD) {
        virtualNoteState.active = true;
        virtualNoteState.items = flatItems;
        virtualNoteState.totalHeight = cursorY;
        virtualNoteState.showFolderTags = showFolderTags;
        virtualNoteState.folderMap = folderMap;
        if (typeof noteListEl.setAttribute === "function") {
          noteListEl.setAttribute("data-virtualized", "true");
          noteListEl.setAttribute("data-total-items", String(visibleNotes.length));
        }
        const scrollEl = noteListEl.parentElement;
        if (
          scrollEl &&
          activeItemIndex !== -1 &&
          workspaceState.activeNoteId &&
          virtualNoteState.lastScrolledActiveId !== workspaceState.activeNoteId
        ) {
          virtualNoteState.lastScrolledActiveId = workspaceState.activeNoteId;
          const activeItem = flatItems[activeItemIndex];
          const viewH = scrollEl.clientHeight || 640;
          const curTop = scrollEl.scrollTop || 0;
          if (activeItem.top < curTop || activeItem.top + activeItem.height > curTop + viewH) {
            scrollEl.scrollTop = Math.max(0, activeItem.top - Math.floor(viewH / 3));
          }
        }
        renderVirtualNoteWindow(noteListEl, true);
        return;
      }

      virtualNoteState.active = false;
      virtualNoteState.items = [];
      virtualNoteState.renderedStart = -1;
      virtualNoteState.renderedEnd = -1;
      if (typeof noteListEl.removeAttribute === "function") {
        noteListEl.removeAttribute("data-virtualized");
        noteListEl.removeAttribute("data-total-items");
      }

      const existingNotes = new Map();
      const existingHeaders = new Map();
      Array.from(noteListEl.children).forEach(el => {
        const nid = el.getAttribute && el.getAttribute("data-note-id");
        const grp = el.getAttribute && el.getAttribute("data-date-group");
        if (nid) existingNotes.set(nid, el);
        else if (grp) existingHeaders.set(grp, el);
      });

      const desiredNodes = [];
      for (let i = 0; i < flatItems.length; i++) {
        const item = flatItems[i];
        if (item.type === "group") {
          let hdr = existingHeaders.get(item.label);
          if (!hdr) {
            hdr = document.createElement("li");
            hdr.className = "sidebar-date-group";
            hdr.setAttribute("data-placeholder", "true");
            hdr.setAttribute("data-date-group", item.label);
          }
          if (hdr.textContent !== item.label) hdr.textContent = item.label;
          desiredNodes.push(hdr);
        } else {
          const row = existingNotes.get(item.note.id) || createNoteRowElement(item.note.id);
          populateNoteRowElement(row, item.note, folderMap, showFolderTags);
          desiredNodes.push(row);
        }
      }

      reconcileListChildren(noteListEl, desiredNodes);
    }

    function setupLibrarySidebar() {
      const noteListEl = document.getElementById("noteList");
      const noteScrollEl = noteListEl && noteListEl.parentElement;
      if (noteScrollEl && typeof noteScrollEl.addEventListener === "function") {
        noteScrollEl.addEventListener("scroll", () => {
          closeAllNoteSwipes();
          if (!virtualNoteState.active) return;
          if (virtualNoteState.scrollRaf) return;
          const schedule = typeof requestAnimationFrame === "function" ? requestAnimationFrame : (fn => setTimeout(fn, 16));
          virtualNoteState.scrollRaf = schedule(() => {
            virtualNoteState.scrollRaf = null;
            renderVirtualNoteWindow(noteListEl, false);
          });
        }, { passive: true });
      }
      const searchInputEl = document.getElementById("librarySearchInput");
      const searchClearEl = document.getElementById("librarySearchClearBtn");
      if (searchInputEl && typeof searchInputEl.addEventListener === "function") {
        searchInputEl.addEventListener("focus", () => {
          cancelActiveInlineRename();
          closeAllNoteSwipes();
        });
        searchInputEl.addEventListener("input", () => {
          cancelActiveInlineRename();
          closeAllNoteSwipes();
          librarySearchQuery = String(searchInputEl.value || "");
          renderLibrarySidebar();
        });
        searchInputEl.addEventListener("keydown", e => {
          if (e.key === "Escape" && librarySearchQuery) {
            e.preventDefault();
            e.stopPropagation();
            librarySearchQuery = "";
            searchInputEl.value = "";
            renderLibrarySidebar();
          }
        });
      }
      if (searchClearEl && typeof searchClearEl.addEventListener === "function") {
        searchClearEl.addEventListener("click", () => {
          librarySearchQuery = "";
          if (searchInputEl) searchInputEl.value = "";
          renderLibrarySidebar();
        });
      }

      const newFolderBtn = document.getElementById("newFolderBtn");
      const newFolderInput = document.getElementById("newFolderInput");
      if (newFolderBtn && typeof newFolderBtn.addEventListener === "function") {
        newFolderBtn.addEventListener("click", e => {
          e.stopPropagation();
          if (typeof isSharedSpacesEnabled === "function" && isSharedSpacesEnabled() && typeof openNewFolderPlusMenu === "function") {
            openNewFolderPlusMenu(newFolderBtn);
          } else {
            openNewFolderInline();
          }
        });
        newFolderBtn.addEventListener("contextmenu", e => {
          if (typeof isSharedSpacesEnabled !== "function" || !isSharedSpacesEnabled()) return;
          e.preventDefault();
          e.stopPropagation();
          if (typeof openNewFolderPlusMenu === "function") openNewFolderPlusMenu(newFolderBtn);
        });
      }
      if (newFolderInput && typeof newFolderInput.addEventListener === "function") {
        newFolderInput.addEventListener("keydown", e => {
          if (e.key === "Enter") {
            e.preventDefault();
            e.stopPropagation();
            const val = (newFolderInput.value || "").trim();
            closeNewFolderInline();
            if (val) {
              createFolder(val, { select: workspaceState.folders.length === 0 });
            }
          } else if (e.key === "Escape") {
            e.preventDefault();
            e.stopPropagation();
            closeNewFolderInline();
          }
        });
        newFolderInput.addEventListener("blur", () => {
          closeNewFolderInline();
        });
      }

      const rowMenu = document.getElementById("rowActionMenu");
      if (rowMenu && typeof rowMenu.addEventListener === "function") {
        rowMenu.addEventListener("click", e => e.stopPropagation());
      }
      const folderMenu = document.getElementById("folderActionMenu");
      if (folderMenu && typeof folderMenu.addEventListener === "function") {
        folderMenu.addEventListener("click", e => e.stopPropagation());
      }
      const movePop = document.getElementById("moveNotePopover");
      if (movePop && typeof movePop.addEventListener === "function") {
        movePop.addEventListener("click", e => e.stopPropagation());
      }

      if (typeof document !== "undefined" && typeof document.addEventListener === "function") {
        document.addEventListener("click", () => {
          closeRowActionMenu();
          if (typeof closeFolderActionMenu === "function") closeFolderActionMenu();
          closeMoveNotePopover();
        });
      }
      if (typeof window !== "undefined" && typeof window.addEventListener === "function") {
        window.addEventListener("resize", () => {
          closeRowActionMenu();
          if (typeof closeFolderActionMenu === "function") closeFolderActionMenu();
          closeMoveNotePopover();
          syncWorkspaceView();
        });
      }
    }
    setupLibrarySidebar();

    // =========================================================================
    // INCREMENTAL BLOCK RENDER ENGINE, WEB WORKER & LAZY VIEWPORT HYDRATION (Faz 3)
    // =========================================================================
    const SANITIZED_BLOCK_CACHE_LIMIT = 2500;
    const BLOCK_HEIGHT_CACHE_LIMIT = 4000;
    const EAGER_BLOCK_THRESHOLD = 40;
    const INITIAL_VIEWPORT_BLOCKS = 12;
    const LAZY_MATH_CHUNK_SIZE = 6;
    const LAZY_HYDRATE_BATCH_BLOCKS = 4;

    const sanitizedBlockCache = new Map();
    const blockHeightCache = new Map();
    const blockErrorCounts = new Map();

    let currentDocBlocks = [];       // [{ key, hash, startLine, endLine, hasMacros, estHeight, raw? }]
    let currentDocStructuredMd = false;
    let currentDocRefDefs = "";
    let currentDocContent = "";
    let currentDocMacroSignature = "";
    let lastRenderedMacroSig = "";
    let docMacrosAppliedForSequence = -1;
    let docMacrosAppliedSignature = "";
    let workerSyncedDocKey = "";
    let committedWorkerDocSeq = 0;
    let previewBlockObserver = null;
    let pendingObserveIndices = new Set();
    let observeFlushRaf = null;
    let observeFlushUsesRaf = false;
    let lazyHydrationToken = 0;
    let activeLazyHydrationToken = 0;
    let activeLazyHydrationPromise = null;
    let exportMaterializingCount = 0;
    const activeBgEnhancePromises = new Set();
    let bgEnhanceQueue = Promise.resolve();
    let renderWorkerSingleton = null;
    let renderWorkerDisabled = false;

    function lruGet(map, key) {
      if (!map.has(key)) return undefined;
      const val = map.get(key);
      map.delete(key);
      map.set(key, val);
      return val;
    }

    function lruSet(map, key, val, limit) {
      if (map.has(key)) map.delete(key);
      map.set(key, val);
      if (map.size > limit) {
        const firstKey = map.keys().next().value;
        if (firstKey !== undefined) map.delete(firstKey);
      }
    }

    function sanitizeBlockHtml(rawHtml) {
      const clean = DOMPurify.sanitize(rawHtml, {
        ADD_ATTR: ["class", "target", "rel", "open", "data-tex", "disabled", "type", "checked", "align", "style"],
        FORBID_TAGS: ["script", "iframe", "object", "embed", "form", "animate", "set", "animateMotion", "animateTransform"],
        FORBID_ATTR: ["id", "name"]
      });
      if (typeof document !== "undefined" && typeof document.createElement === "function") {
        const tmp = document.createElement("div");
        tmp.innerHTML = clean;
        if (typeof tmp.querySelectorAll === "function") {
          tmp.querySelectorAll("[id], [name]").forEach(function(el) {
            if (typeof el.removeAttribute === "function") {
              el.removeAttribute("id");
              el.removeAttribute("name");
            }
          });
        }
        return tmp.innerHTML;
      }
      return clean;
    }

    function renderSingleBlockRawSync(block, docStructuredMd, refDefs) {
      const doc = prepareDocument(block.raw, {
        structuredMd: docStructuredMd,
        allowFrontmatter: Boolean(block.isFrontmatter)
      });
      const mdInput = (refDefs && doc.markdown.indexOf("[") !== -1)
        ? (doc.markdown + "\n\n" + refDefs)
        : doc.markdown;
      let raw = marked.parse(mdInput);
      raw = restoreMathHtml(raw, doc.tokens);
      return raw;
    }

    function getOrBuildSanitizedBlockHtmlSync(blockMeta, blockIndex) {
      const cached = lruGet(sanitizedBlockCache, blockMeta.hash);
      if (cached !== undefined) return cached;
      let rawText = typeof blockMeta.raw === "string" ? blockMeta.raw : null;
      if (rawText === null && currentDocContent) {
        const lines = norm(currentDocContent).split("\n");
        rawText = lines.slice(blockMeta.startLine, blockMeta.endLine + 1).join("\n");
        blockMeta.raw = rawText;
      }
      if (!rawText) return "";
      const rawHtml = renderSingleBlockRawSync(
        { raw: rawText, isFrontmatter: blockIndex === 0 && Boolean(blockMeta.isFrontmatter) },
        currentDocStructuredMd,
        currentDocRefDefs
      );
      const safe = sanitizeBlockHtml(rawHtml);
      lruSet(sanitizedBlockCache, blockMeta.hash, safe, SANITIZED_BLOCK_CACHE_LIMIT);
      return safe;
    }

    function getRenderWorkerClient() {
      if (renderWorkerDisabled) return null;
      if (renderWorkerSingleton) return renderWorkerSingleton;
      if (
        typeof Worker !== "function" ||
        typeof Blob !== "function" ||
        typeof URL === "undefined" ||
        typeof URL.createObjectURL !== "function"
      ) {
        renderWorkerDisabled = true;
        return null;
      }
      try {
        const markedScriptEl = typeof document !== "undefined" && typeof document.getElementById === "function"
          ? document.getElementById("marked-script")
          : null;
        const markedUrl = (markedScriptEl && markedScriptEl.src)
          ? markedScriptEl.src
          : "https://cdn.jsdelivr.net/npm/marked@15.0.12/marked.min.js";
        const workerCode = [
          `try { importScripts(${JSON.stringify(markedUrl)}); } catch (e) { self.postMessage({ type: "worker-fatal", error: String(e && e.message || e) }); }`,
          `if (typeof marked !== "undefined" && typeof marked.setOptions === "function") { marked.setOptions({ gfm: true, breaks: false, mangle: false, headerIds: false }); }`,
          `const utf8Encoder = (typeof TextEncoder !== "undefined") ? new TextEncoder() : null;`,
          `const DEFAULT_NOTE_TITLE = "New Note";`,
          `let mathAlignMode = "left";`,
          `let strictMarkdownMode = true;`,
          `const CMDS = ${JSON.stringify(CMDS)};`,
          `const LATEX_ENVS = ${JSON.stringify(LATEX_ENVS)};`,
          `const LATEX_ENV_REGEX = new RegExp("\\\\\\\\begin\\\\{(" + LATEX_ENVS.join("|") + ")\\\\}");`,
          utf8ByteLength.toString(),
          computeFastHash.toString(),
          stripInlineMarkdownForTitle.toString(),
          _collectContentSummaryLines.toString(),
          _extractVisibleNoteLinesCore.toString(),
          _extractVisibleNoteLines.toString(),
          extractTitleFromFirstLine.toString(),
          extractSnippetFromContent.toString(),
          extractSearchExcerpt.toString(),
          escapeHtml.toString(),
          normalizeTex.toString(),
          replaceAllLiteral.toString(),
          parseFenceOpen.toString(),
          isFenceClose.toString(),
          isolateCodeFencesAndFrontmatter.toString(),
          formatFrontmatterHtml.toString(),
          stripQuotePrefixesIfQuoted.toString(),
          protectMathChunk.toString(),
          protectMathFragments.toString(),
          getMathDisplayClass.toString(),
          restoreMathHtml.toString(),
          norm.toString(),
          sep.toString(),
          isGfmTableSeparator.toString(),
          existing.toString(),
          list.toString(),
          getLatexEnvBegin.toString(),
          isEnvEnd.toString(),
          heading.toString(),
          hasCmd.toString(),
          words.toString(),
          hasNaturalText.toString(),
          startsMath.toString(),
          tiny.toString(),
          labelOnly.toString(),
          formula.toString(),
          protect.toString(),
          cleanGroup.toString(),
          mathBlock.toString(),
          splitTableRow.toString(),
          tabTable.toString(),
          computeGfmTableMask.toString(),
          tables.toString(),
          heads.toString(),
          inlineMath.toString(),
          isCasesBegin.toString(),
          isCasesEnd.toString(),
          cleanCasesGroup.toString(),
          cleanEnvGroup.toString(),
          maths.toString(),
          hasAtLeastTwoMarkdownHeadings.toString(),
          preprocessCore.toString(),
          prepareDocument.toString(),
          extractDocumentRefDefs.toString(),
          countUnescapedDollarPairs.toString(),
          estimateBlockHeight.toString(),
          splitMarkdownBlocks.toString(),
          coalesceLargeDocBlocks.toString(),
          slugifyHeading.toString(),
          decodeBasicHtmlEntitiesForHeading.toString(),
          cleanHeadingTextForOutline.toString(),
          extractHeadingsFromBlocks.toString(),
          `
          const workerHtmlCache = new Map();
          const WORKER_CACHE_LIMIT = 2500;
          function wLruGet(k) {
            if (!workerHtmlCache.has(k)) return undefined;
            const v = workerHtmlCache.get(k);
            workerHtmlCache.delete(k);
            workerHtmlCache.set(k, v);
            return v;
          }
          function wLruSet(k, v) {
            if (workerHtmlCache.has(k)) workerHtmlCache.delete(k);
            workerHtmlCache.set(k, v);
            if (workerHtmlCache.size > WORKER_CACHE_LIMIT) {
              const fk = workerHtmlCache.keys().next().value;
              if (fk !== undefined) workerHtmlCache.delete(fk);
            }
          }
          let curBlocks = [];
          let curMeta = [];
          let curDocStructuredMd = false;
          let curRefDefs = "";
          let curDocKey = "";
          let curStateSeq = 0;
          let curHeadingsSig = "";

          function renderBlockAt(idx) {
            const blk = curBlocks[idx];
            const meta = curMeta[idx];
            if (!blk || !meta) return "";
            const cached = wLruGet(meta.hash);
            if (cached !== undefined) return cached;
            const doc = prepareDocument(blk.raw, {
              structuredMd: curDocStructuredMd,
              allowFrontmatter: Boolean(blk.isFrontmatter)
            });
            const mdInput = (curRefDefs && doc.markdown.indexOf("[") !== -1)
              ? (doc.markdown + "\\n\\n" + curRefDefs)
              : doc.markdown;
            let html = marked.parse(mdInput);
            html = restoreMathHtml(html, doc.tokens);
            wLruSet(meta.hash, html);
            return html;
          }

          self.onmessage = function(e) {
            const msg = e.data || {};
            if (msg.type === "computeNoteMeta") {
              const text = String(msg.content == null ? "" : msg.content);
              const title = String(msg.title || "").trim() || extractTitleFromFirstLine(text) || DEFAULT_NOTE_TITLE;
              self.postMessage({
                jobId: msg.jobId,
                meta: {
                  size: utf8ByteLength(text),
                  hash: computeFastHash(text),
                  snippet: extractSnippetFromContent(text, title),
                  searchText: (title + "\\n" + extractSearchExcerpt(text, 4000)).toLowerCase()
                }
              });
              return;
            }
            if (msg.type === "renderBlocks") {
              const indices = Array.isArray(msg.indices) ? msg.indices : [];
              const rendered = [];
              for (let i = 0; i < indices.length; i++) {
                const idx = indices[i];
                if (idx < 0 || idx >= curMeta.length) continue;
                rendered.push({
                  index: idx,
                  hash: curMeta[idx].hash,
                  key: curMeta[idx].key,
                  rawHtml: renderBlockAt(idx)
                });
              }
              self.postMessage({ jobId: msg.jobId, rendered });
              return;
            }
            if (msg.type === "syncDoc") {
              strictMarkdownMode = Boolean(msg.strictMarkdownMode);
              mathAlignMode = msg.mathAlignMode === "center" ? "center" : "left";
              const content = String(msg.content == null ? "" : msg.content);
              const docStructuredMd = strictMarkdownMode || hasAtLeastTwoMarkdownHeadings(content);
              const refDefs = extractDocumentRefDefs(content);
              const blocks = coalesceLargeDocBlocks(splitMarkdownBlocks(content));
              const flagTag = (strictMarkdownMode ? "S1" : "S0") + (docStructuredMd ? "D1" : "D0") + (mathAlignMode === "center" ? "C1" : "C0") + (refDefs ? computeFastHash(refDefs) : "");

              const occ = Object.create(null);
              const nextMeta = new Array(blocks.length);
              const macroHashes = [];
              for (let i = 0; i < blocks.length; i++) {
                const b = blocks[i];
                const h = computeFastHash(flagTag + "|" + (b.isFrontmatter ? "FM|" : "") + b.raw);
                const c = occ[h] || 0;
                occ[h] = c + 1;
                const key = h + "#" + c;
                if (b.hasMacros) macroHashes.push(h);
                nextMeta[i] = {
                  key,
                  hash: h,
                  startLine: b.startLine,
                  endLine: b.endLine,
                  isFrontmatter: b.isFrontmatter,
                  hasMacros: b.hasMacros,
                  estHeight: b.estHeight
                };
              }

              const reservedSet = new Set(Array.isArray(msg.reservedIds) ? msg.reservedIds : []);
              const headings = extractHeadingsFromBlocks(blocks, docStructuredMd, reservedSet);
              const headingsSig = computeFastHash(headings.map(h => h.level + ":" + h.id + ":" + h.text + ":" + h.blockIndex).join("|"));
              const macroSig = macroHashes.join(",");

              const baseSeqMatches = msg.expectedBaseSeq === undefined
                ? true
                : (Number(msg.expectedBaseSeq) > 0 && Number(msg.expectedBaseSeq) === curStateSeq);
              const canDiff = Boolean(msg.docKey && msg.docKey === curDocKey && baseSeqMatches && curMeta.length > 0 && blocks.length > 0);
              const baseSeq = curStateSeq;
              const nextStateSeq = (typeof msg.seq === "number" && Number.isFinite(msg.seq) && msg.seq > 0)
                ? msg.seq
                : (curStateSeq + 1);
              let diff = null;
              let rendered = [];

              curBlocks = blocks;
              curDocStructuredMd = docStructuredMd;
              curRefDefs = refDefs;
              curDocKey = msg.docKey || "";
              curStateSeq = nextStateSeq;

              const prevMeta = curMeta;
              curMeta = nextMeta;

              if (canDiff) {
                let prefix = 0;
                const minLen = Math.min(prevMeta.length, nextMeta.length);
                while (prefix < minLen && prevMeta[prefix].key === nextMeta[prefix].key) prefix++;
                let suffix = 0;
                while (
                  suffix < (minLen - prefix) &&
                  prevMeta[prevMeta.length - 1 - suffix].key === nextMeta[nextMeta.length - 1 - suffix].key
                ) {
                  suffix++;
                }
                const deleteCount = prevMeta.length - prefix - suffix;
                const insertEnd = nextMeta.length - suffix;
                const inserted = [];
                for (let i = prefix; i < insertEnd; i++) {
                  inserted.push(nextMeta[i]);
                  if (inserted.length <= 40 || nextMeta[i].hasMacros) {
                    rendered.push({
                      index: i,
                      hash: nextMeta[i].hash,
                      key: nextMeta[i].key,
                      rawHtml: renderBlockAt(i)
                    });
                  }
                }
                const lineShifts = [];
                if (deleteCount !== inserted.length || (insertEnd < nextMeta.length && prevMeta[prevMeta.length - suffix] && prevMeta[prevMeta.length - suffix].startLine !== nextMeta[insertEnd].startLine)) {
                  for (let i = insertEnd; i < nextMeta.length; i++) {
                    lineShifts.push([i, nextMeta[i].startLine, nextMeta[i].endLine]);
                  }
                }
                diff = { start: prefix, deleteCount, inserted, lineShifts };
              } else {
                const eagerCount = nextMeta.length <= ${EAGER_BLOCK_THRESHOLD}
                  ? nextMeta.length
                  : Math.min(nextMeta.length, Number(msg.eagerCount) || ${INITIAL_VIEWPORT_BLOCKS});
                const renderSet = new Set();
                for (let i = 0; i < eagerCount; i++) renderSet.add(i);
                for (let i = 0; i < nextMeta.length; i++) {
                  if (nextMeta[i].hasMacros) renderSet.add(i);
                }
                for (const idx of renderSet) {
                  rendered.push({
                    index: idx,
                    hash: nextMeta[idx].hash,
                    key: nextMeta[idx].key,
                    rawHtml: renderBlockAt(idx)
                  });
                }
              }

              const headingsChanged = headingsSig !== curHeadingsSig || !canDiff;
              curHeadingsSig = headingsSig;

              self.postMessage({
                jobId: msg.jobId,
                docStructuredMd,
                refDefs,
                totalBlocks: nextMeta.length,
                macroSig,
                headingsSig,
                headingsChanged,
                headings: headingsChanged ? headings : null,
                baseSeq,
                stateSeq: nextStateSeq,
                diff,
                blocksMeta: diff ? null : nextMeta,
                rendered
              });
            }
          };`
        ].join("\n");

        const blob = new Blob([workerCode], { type: "application/javascript" });
        const blobUrl = URL.createObjectURL(blob);
        const worker = new Worker(blobUrl);
        let seq = 0;
        const pending = new Map();

        const failAll = (err) => {
          renderWorkerDisabled = true;
          renderWorkerSingleton = null;
          for (const entry of pending.values()) entry.reject(err);
          pending.clear();
          try { worker.terminate(); } catch (e) {}
          try { URL.revokeObjectURL(blobUrl); } catch (e) {}
        };

        worker.onmessage = function(e) {
          const data = e.data || {};
          if (data.type === "worker-fatal") {
            failAll(new Error(data.error || "Render worker initialization failed"));
            return;
          }
          const entry = pending.get(data.jobId);
          if (entry) {
            pending.delete(data.jobId);
            entry.resolve(data);
          }
        };
        worker.onerror = function(err) {
          failAll(err || new Error("Render worker runtime error"));
        };

        renderWorkerSingleton = {
          syncDoc(payload) {
            return new Promise((resolve, reject) => {
              const jobId = ++seq;
              pending.set(jobId, { resolve, reject });
              try {
                worker.postMessage({ type: "syncDoc", jobId, ...payload });
              } catch (err) {
                pending.delete(jobId);
                reject(err);
              }
            });
          },
          renderBlocks(indices) {
            return new Promise((resolve, reject) => {
              const jobId = ++seq;
              pending.set(jobId, { resolve, reject });
              try {
                worker.postMessage({ type: "renderBlocks", jobId, indices });
              } catch (err) {
                pending.delete(jobId);
                reject(err);
              }
            });
          },
          computeNoteMeta(content, title) {
            return new Promise((resolve, reject) => {
              const jobId = ++seq;
              pending.set(jobId, { resolve, reject });
              try {
                worker.postMessage({ type: "computeNoteMeta", jobId, content, title });
              } catch (err) {
                pending.delete(jobId);
                reject(err);
              }
            }).then(res => res && res.meta ? res.meta : null);
          },
          terminate() {
            failAll(new Error("Render worker terminated"));
          }
        };
        return renderWorkerSingleton;
      } catch (e) {
        renderWorkerDisabled = true;
        return null;
      }
    }

    function computeBlocksPlanMainThread(content, reservedIds) {
      const docStructuredMd = strictMarkdownMode || hasAtLeastTwoMarkdownHeadings(content);
      const refDefs = extractDocumentRefDefs(content);
      const blocks = coalesceLargeDocBlocks(splitMarkdownBlocks(content));
      const flagTag = (strictMarkdownMode ? "S1" : "S0") + (docStructuredMd ? "D1" : "D0") + (mathAlignMode === "center" ? "C1" : "C0") + (refDefs ? computeFastHash(refDefs) : "");
      const occ = Object.create(null);
      const blocksMeta = new Array(blocks.length);
      const macroHashes = [];
      for (let i = 0; i < blocks.length; i++) {
        const b = blocks[i];
        const h = computeFastHash(flagTag + "|" + (b.isFrontmatter ? "FM|" : "") + b.raw);
        const c = occ[h] || 0;
        occ[h] = c + 1;
        const key = h + "#" + c;
        if (b.hasMacros) macroHashes.push(h);
        blocksMeta[i] = {
          key,
          hash: h,
          startLine: b.startLine,
          endLine: b.endLine,
          isFrontmatter: b.isFrontmatter,
          hasMacros: b.hasMacros,
          estHeight: b.estHeight,
          raw: b.raw
        };
      }
      const headings = extractHeadingsFromBlocks(blocks, docStructuredMd, reservedIds);
      const headingsSig = computeFastHash(headings.map(h => h.level + ":" + h.id + ":" + h.text + ":" + h.blockIndex).join("|"));
      return {
        docStructuredMd,
        refDefs,
        blocksMeta,
        macroSig: macroHashes.join(","),
        headingsSig,
        headingsChanged: true,
        headings,
        baseSeq: 0,
        stateSeq: 0,
        diff: null,
        rendered: []
      };
    }

    function updateMathErrorSummary() {
      const mathErrorBtn = document.getElementById("mathErrorBtn");
      const errors = (preview && typeof preview.querySelectorAll === "function")
        ? preview.querySelectorAll("mjx-merror")
        : [];
      if (errors.length > 0) {
        if (mathStatusDot) {
          mathStatusDot.classList.add("error");
          mathStatusDot.title = `${errors.length} formula syntax error${errors.length > 1 ? "s" : ""} (Click to jump)`;
        }
        if (mathErrorBtn) {
          mathErrorBtn.textContent = `${errors.length} syntax error${errors.length > 1 ? "s" : ""}`;
          mathErrorBtn.hidden = false;
        }
      } else {
        if (mathStatusDot) {
          mathStatusDot.classList.remove("error");
          mathStatusDot.title = "All formulas compiled cleanly";
        }
        if (mathErrorBtn) mathErrorBtn.hidden = true;
      }
    }

    function resetMathJaxUserMacros() {
      try {
        const inputJaxes = window.MathJax && window.MathJax.startup && window.MathJax.startup.document && window.MathJax.startup.document.inputJax;
        if (!Array.isArray(inputJaxes)) return;
        for (let i = 0; i < inputJaxes.length; i++) {
          const po = inputJaxes[i] && inputJaxes[i].parseOptions;
          const handlers = po && po.handlers;
          if (!handlers || typeof handlers.get !== "function") continue;
          ["macro", "environment"].forEach(kind => {
            const h = handlers.get(kind);
            const items = h && h._configuration && h._configuration.items;
            if (!Array.isArray(items)) return;
            for (let j = 0; j < items.length; j++) {
              const item = items[j] && items[j].item;
              if (item && (item.name === "new-Command" || item.name === "new-Environment") && item.map && typeof item.map.clear === "function") {
                item.map.clear();
              }
            }
          });
        }
      } catch (e) {}
    }

    function markMathContainerError(container) {
      if (!container || typeof container.querySelector !== "function") return;
      const svgErr = container.querySelector('[data-mml-node="merror"], [data-mjx-error], merror');
      if (svgErr && !container.querySelector("mjx-merror")) {
        const errBadge = document.createElement("mjx-merror");
        const msg = svgErr.getAttribute("data-mjx-error") || svgErr.getAttribute("title") || "LaTeX syntax error";
        errBadge.setAttribute("title", msg);
        errBadge.textContent = msg;
        container.appendChild(errBadge);
      }
    }

    function yieldFrameBudget() {
      return new Promise(resolve => {
        let settled = false;
        const finish = () => {
          if (settled) return;
          settled = true;
          resolve();
        };
        const t = setTimeout(finish, 32);
        if (typeof requestAnimationFrame === "function" && (typeof document === "undefined" || !document.hidden)) {
          requestAnimationFrame(() => {
            clearTimeout(t);
            finish();
          });
        }
      });
    }

    async function typesetMathInElements(blockElements, expectedSequence, reservedAppIds, options = null) {
      if (!window.MathJax || typeof window.MathJax.typesetPromise !== "function") return;
      const abortCheck = options && typeof options.abortCheck === "function" ? options.abortCheck : null;
      const mathHosts = [];
      const alreadyRenderedBlocks = [];
      for (let bi = 0; bi < blockElements.length; bi++) {
        const blk = blockElements[bi];
        if (!blk || blk.isConnected === false || typeof blk.querySelectorAll !== "function") continue;
        if (blk.getAttribute("data-math-done") === "1") continue;
        const hosts = blk.querySelectorAll(".math-display[data-tex], .math-inline[data-tex]");
        if (hosts.length === 0) {
          blk.setAttribute("data-math-done", "1");
          continue;
        }
        let blockNeedsTypeset = false;
        for (let hi = 0; hi < hosts.length; hi++) {
          if (!hosts[hi].querySelector("mjx-container")) {
            mathHosts.push(hosts[hi]);
            blockNeedsTypeset = true;
          }
        }
        if (!blockNeedsTypeset) {
          alreadyRenderedBlocks.push(blk);
        }
      }
      if (mathHosts.length === 0) {
        for (let bi = 0; bi < alreadyRenderedBlocks.length; bi++) {
          alreadyRenderedBlocks[bi].setAttribute("data-math-done", "1");
        }
        updateMathErrorSummary();
        return;
      }

      const lazyInteractive = Boolean(options && options.lazyInteractive);
      const untypesetNodes = [];
      const resIds = reservedAppIds || collectReservedAppIds();
      const chunkSize = lazyInteractive
        ? LAZY_MATH_CHUNK_SIZE
        : (mathHosts.length <= 24 ? mathHosts.length : LAZY_MATH_CHUNK_SIZE);

      for (let i = 0; i < mathHosts.length; i += chunkSize) {
        if (expectedSequence !== renderSequence || (abortCheck && abortCheck())) return;
        const batch = mathHosts.slice(i, i + chunkSize);
        await window.MathJax.typesetPromise(batch);
        if (expectedSequence !== renderSequence || (abortCheck && abortCheck())) return;
        for (let j = 0; j < batch.length; j++) {
          const el = batch[j];
          if (!el || typeof el.querySelectorAll !== "function") continue;
          const rendered = el.querySelectorAll("mjx-container");
          if (rendered && rendered.length > 0) {
            rendered.forEach(mjx => {
              sanitizeRenderedSvgContainer(mjx, resIds);
              markMathContainerError(mjx);
            });
          } else {
            untypesetNodes.push(el);
          }
        }
        if (i + chunkSize < mathHosts.length) {
          if (lazyInteractive) {
            await yieldFrameBudget();
          } else {
            await new Promise(resolve => setTimeout(resolve, 0));
          }
        }
      }

      if (expectedSequence !== renderSequence || (abortCheck && abortCheck())) return;
      for (let i = 0; i < untypesetNodes.length; i++) {
        const el = untypesetNodes[i];
        const tex = el.getAttribute("data-tex") || "";
        const isDisplay = Boolean(el.classList && el.classList.contains("math-display"));
        let compiledNode = null;
        if (window.MathJax && typeof window.MathJax.tex2svgPromise === "function") {
          try { compiledNode = await window.MathJax.tex2svgPromise(tex, { display: isDisplay }); } catch (e) {}
        } else if (window.MathJax && typeof window.MathJax.tex2svg === "function") {
          try { compiledNode = window.MathJax.tex2svg(tex, { display: isDisplay }); } catch (e) {}
        } else if (window.MathJax && typeof window.MathJax.tex2chtmlPromise === "function") {
          try { compiledNode = await window.MathJax.tex2chtmlPromise(tex, { display: isDisplay }); } catch (e) {}
        } else if (window.MathJax && typeof window.MathJax.tex2chtml === "function") {
          try { compiledNode = window.MathJax.tex2chtml(tex, { display: isDisplay }); } catch (e) {}
        }
        if (expectedSequence !== renderSequence || (abortCheck && abortCheck())) return;
        if (compiledNode) {
          const copyBtn = el.querySelector(".math-copy-btn");
          Array.from(el.childNodes || []).forEach(child => {
            if (child !== copyBtn) el.removeChild(child);
          });
          el.insertBefore(compiledNode, copyBtn || null);
          if (compiledNode.tagName && compiledNode.tagName.toLowerCase() === "mjx-container") {
            sanitizeRenderedSvgContainer(compiledNode, resIds);
            markMathContainerError(compiledNode);
          } else if (typeof compiledNode.querySelectorAll === "function") {
            compiledNode.querySelectorAll("mjx-container").forEach(mjx => {
              sanitizeRenderedSvgContainer(mjx, resIds);
              markMathContainerError(mjx);
            });
          }
        } else {
          const fallbackErr = document.createElement("mjx-merror");
          fallbackErr.setAttribute("title", "LaTeX syntax error");
          fallbackErr.textContent = "LaTeX syntax error";
          el.appendChild(fallbackErr);
        }
      }

      // Mark blocks done & record measured heights into LRU for stable scrollbars
      for (let bi = 0; bi < blockElements.length; bi++) {
        const blk = blockElements[bi];
        if (!blk || blk.isConnected === false) continue;
        blk.setAttribute("data-math-done", "1");
        const h = blk.offsetHeight;
        const bHash = blk.getAttribute("data-block-hash");
        if (h > 0 && bHash) {
          lruSet(blockHeightCache, bHash, h, BLOCK_HEIGHT_CACHE_LIMIT);
          if (blk.getAttribute("data-lazy") === "true" && blk.style) {
            blk.style.containIntrinsicSize = `auto ${h}px`;
          }
        }
      }
      updateMathErrorSummary();
    }

    function createPreviewBlockShell(meta, index, isLazyDoc) {
      const el = document.createElement("div");
      el.className = "preview-block";
      el.setAttribute("data-block-key", meta.key);
      el.setAttribute("data-block-hash", meta.hash);
      el.setAttribute("data-block-index", String(index));
      el.setAttribute("data-source-line", String(meta.startLine));
      el.setAttribute("data-source-end-line", String(meta.endLine));
      el.setAttribute("data-hydrated", "0");
      if (meta.hasMacros) el.setAttribute("data-has-macros", "1");
      if (isLazyDoc) {
        const estH = lruGet(blockHeightCache, meta.hash) || meta.estHeight || 64;
        el.setAttribute("data-lazy", "true");
        if (el.style) {
          el.style.setProperty("--block-est-h", `${estH}px`);
          el.style.containIntrinsicSize = `auto ${estH}px`;
        }
      }
      return el;
    }

    function hydrateBlockElementWithSafeHtml(blkEl, blockIndex, safeHtml, expectedSequence, sharedReservedIds = null) {
      if (!blkEl) return false;
      blkEl.innerHTML = safeHtml;
      blkEl.setAttribute("data-hydrated", "1");
      blkEl.removeAttribute("data-math-done");
      enhancePreview(expectedSequence, blkEl, true);
      applyPrecomputedHeadingIdsToBlock(blkEl, blockIndex, {
        reservedAppIds: sharedReservedIds,
        outlineEntryById: cachedOutlineEntryById
      });
      if (previewBlockObserver) {
        try { previewBlockObserver.unobserve(blkEl); } catch (e) {}
      }
      return true;
    }

    function scheduleBackgroundBlockEnhancement(elements, expectedSequence) {
      if (!Array.isArray(elements) || elements.length === 0) return null;
      const targets = elements.filter(Boolean);
      if (targets.length === 0 || expectedSequence !== renderSequence || exportMaterializingCount > 0) return null;
      const task = bgEnhanceQueue.then(async () => {
        if (expectedSequence !== renderSequence || exportMaterializingCount > 0) return;
        if (activeLazyHydrationPromise) {
          try { await activeLazyHydrationPromise; } catch (e) {}
        }
        if (expectedSequence !== renderSequence || exportMaterializingCount > 0) return;
        const resIds = collectReservedAppIds();
        for (let ni = 0; ni < targets.length; ni++) {
          if (expectedSequence !== renderSequence || exportMaterializingCount > 0) return;
          await renderMermaidDiagrams(expectedSequence, targets[ni]);
        }
        if (expectedSequence !== renderSequence || exportMaterializingCount > 0) return;
        await typesetMathInElements(targets, expectedSequence, resIds, {
          lazyInteractive: true,
          abortCheck: () => (expectedSequence !== renderSequence || exportMaterializingCount > 0)
        });
      });
      const tracked = task.catch(() => {}).finally(() => {
        activeBgEnhancePromises.delete(tracked);
        if (
          expectedSequence === renderSequence &&
          activeLazyHydrationToken === 0 &&
          exportMaterializingCount === 0 &&
          activeBgEnhancePromises.size === 0 &&
          pendingObserveIndices.size > 0
        ) {
          scheduleLazyBlockFlush();
        }
      });
      activeBgEnhancePromises.add(tracked);
      bgEnhanceQueue = tracked;
      return tracked;
    }

    function ensureBlockHydratedSync(blockIndex, skipAsyncEnhance = false) {
      if (blockIndex < 0 || blockIndex >= currentDocBlocks.length || !preview || !preview.children) return null;
      const blkEl = preview.children[blockIndex];
      const meta = currentDocBlocks[blockIndex];
      if (!blkEl || !meta) return null;
      if (blkEl.getAttribute("data-hydrated") === "1") return blkEl;
      const safe = getOrBuildSanitizedBlockHtmlSync(meta, blockIndex);
      hydrateBlockElementWithSafeHtml(blkEl, blockIndex, safe, renderSequence);
      if (!skipAsyncEnhance) {
        // Queue tracked async MathJax / Mermaid enhancement without blocking navigation or overlapping export
        scheduleBackgroundBlockEnhancement([blkEl], renderSequence);
      }
      return blkEl;
    }

    function cancelScheduledLazyBlockFlush() {
      if (!observeFlushRaf) return;
      if (observeFlushUsesRaf && typeof cancelAnimationFrame === "function") {
        cancelAnimationFrame(observeFlushRaf);
      } else {
        clearTimeout(observeFlushRaf);
      }
      observeFlushRaf = null;
      observeFlushUsesRaf = false;
    }

    function scheduleLazyBlockFlush() {
      if (pendingObserveIndices.size === 0 || observeFlushRaf || activeLazyHydrationToken !== 0 || exportMaterializingCount > 0 || activeBgEnhancePromises.size > 0) return;
      const useRaf = typeof requestAnimationFrame === "function";
      observeFlushUsesRaf = useRaf;
      const sched = useRaf ? requestAnimationFrame : (fn => setTimeout(fn, 16));
      observeFlushRaf = sched(() => {
        observeFlushRaf = null;
        observeFlushUsesRaf = false;
        flushObservedLazyBlocks(renderSequence);
      });
    }

    function resetPreviewBlockObserver() {
      if (previewBlockObserver) {
        try { previewBlockObserver.disconnect(); } catch (e) {}
      }
      pendingObserveIndices.clear();
      activeLazyHydrationToken = 0;
      activeLazyHydrationPromise = null;
      cancelScheduledLazyBlockFlush();
      if (typeof IntersectionObserver !== "function" || !previewShell) {
        previewBlockObserver = null;
        return;
      }
      previewBlockObserver = new IntersectionObserver((entries) => {
        for (let i = 0; i < entries.length; i++) {
          const entry = entries[i];
          if (!entry.isIntersecting) continue;
          const el = entry.target;
          if (!el || el.getAttribute("data-hydrated") === "1") continue;
          const idx = Number(el.getAttribute("data-block-index"));
          if (Number.isFinite(idx) && idx >= 0) {
            pendingObserveIndices.add(idx);
          }
        }
        scheduleLazyBlockFlush();
      }, { root: previewShell, rootMargin: "450px 0px", threshold: 0 });
    }

    function flushObservedLazyBlocks(expectedSequence) {
      if (activeLazyHydrationToken !== 0 || exportMaterializingCount > 0 || activeBgEnhancePromises.size > 0 || expectedSequence !== renderSequence || pendingObserveIndices.size === 0) {
        return Promise.resolve();
      }
      const myToken = ++lazyHydrationToken;
      activeLazyHydrationToken = myToken;
      let settled = false;

      const run = (async () => {
        try {
          const rawIndices = Array.from(pendingObserveIndices);
          pendingObserveIndices.clear();

          // Prioritize blocks closest to the live viewport; skip blocks already scrolled completely offscreen
          let selectedIndices = rawIndices.sort((a, b) => a - b);
          if (previewShell && typeof previewShell.getBoundingClientRect === "function" && preview && preview.children) {
            const shellRect = previewShell.getBoundingClientRect();
            if (shellRect && shellRect.height > 0) {
              const minY = shellRect.top - 500;
              const maxY = shellRect.bottom + 700;
              const vpCenter = (shellRect.top + shellRect.bottom) * 0.5;
              const near = [];
              for (let i = 0; i < rawIndices.length; i++) {
                const idx = rawIndices[i];
                const blkEl = preview.children[idx];
                if (!blkEl || blkEl.getAttribute("data-hydrated") === "1") continue;
                if (typeof blkEl.getBoundingClientRect === "function") {
                  const r = blkEl.getBoundingClientRect();
                  if (r.height > 0 && (r.bottom < minY || r.top > maxY)) {
                    // Still observed by IntersectionObserver at data-hydrated="0"; skip burning CPU on flew-past blocks
                    continue;
                  }
                  const dist = Math.abs((r.top + r.bottom) * 0.5 - vpCenter);
                  near.push({ idx, dist });
                } else {
                  near.push({ idx, dist: idx });
                }
              }
              near.sort((a, b) => (a.dist - b.dist) || (a.idx - b.idx));
              if (near.length > LAZY_HYDRATE_BATCH_BLOCKS) {
                for (let i = LAZY_HYDRATE_BATCH_BLOCKS; i < near.length; i++) {
                  pendingObserveIndices.add(near[i].idx);
                }
                selectedIndices = near.slice(0, LAZY_HYDRATE_BATCH_BLOCKS).map(x => x.idx).sort((a, b) => a - b);
              } else {
                selectedIndices = near.map(x => x.idx).sort((a, b) => a - b);
              }
            }
          } else if (selectedIndices.length > LAZY_HYDRATE_BATCH_BLOCKS) {
            for (let i = LAZY_HYDRATE_BATCH_BLOCKS; i < selectedIndices.length; i++) {
              pendingObserveIndices.add(selectedIndices[i]);
            }
            selectedIndices = selectedIndices.slice(0, LAZY_HYDRATE_BATCH_BLOCKS);
          }

          if (selectedIndices.length === 0) return;

          const resIds = collectReservedAppIds();
          const needWorker = [];
          const hydratedNow = [];

          for (let i = 0; i < selectedIndices.length; i++) {
            const idx = selectedIndices[i];
            const meta = currentDocBlocks[idx];
            const blkEl = preview && preview.children ? preview.children[idx] : null;
            if (!meta || !blkEl || blkEl.getAttribute("data-hydrated") === "1") continue;
            const cached = lruGet(sanitizedBlockCache, meta.hash);
            if (cached !== undefined) {
              hydrateBlockElementWithSafeHtml(blkEl, idx, cached, expectedSequence, resIds);
              hydratedNow.push(blkEl);
            } else {
              needWorker.push(idx);
            }
          }

          if (needWorker.length > 0) {
            const worker = (workerSyncedDocKey && committedWorkerDocSeq > 0) ? getRenderWorkerClient() : null;
            const hydratedSet = new Set();
            if (worker) {
              try {
                const res = await worker.renderBlocks(needWorker);
                if (myToken !== activeLazyHydrationToken || expectedSequence !== renderSequence) return;
                const list = Array.isArray(res && res.rendered) ? res.rendered : [];
                for (let i = 0; i < list.length; i++) {
                  const item = list[i];
                  const meta = currentDocBlocks[item.index];
                  const blkEl = preview && preview.children ? preview.children[item.index] : null;
                  if (!meta || !blkEl || item.hash !== meta.hash) continue;
                  hydratedSet.add(item.index);
                  if (blkEl.getAttribute("data-hydrated") === "1") continue;
                  const safe = sanitizeBlockHtml(item.rawHtml);
                  lruSet(sanitizedBlockCache, item.hash, safe, SANITIZED_BLOCK_CACHE_LIMIT);
                  hydrateBlockElementWithSafeHtml(blkEl, item.index, safe, expectedSequence, resIds);
                  hydratedNow.push(blkEl);
                }
              } catch (e) {}
            }
            if (myToken !== activeLazyHydrationToken || expectedSequence !== renderSequence) return;
            for (let i = 0; i < needWorker.length; i++) {
              const idx = needWorker[i];
              if (hydratedSet.has(idx)) continue;
              const blkEl = ensureBlockHydratedSync(idx, true);
              if (blkEl) hydratedNow.push(blkEl);
            }
          }

          if (hydratedNow.length === 0 || myToken !== activeLazyHydrationToken || expectedSequence !== renderSequence) return;
          for (let i = 0; i < hydratedNow.length; i++) {
            if (myToken !== activeLazyHydrationToken || expectedSequence !== renderSequence) return;
            await renderMermaidDiagrams(expectedSequence, hydratedNow[i]);
            if (myToken !== activeLazyHydrationToken || expectedSequence !== renderSequence) return;
          }
          await typesetMathInElements(hydratedNow, expectedSequence, resIds, {
            lazyInteractive: true,
            abortCheck: () => (myToken !== activeLazyHydrationToken || expectedSequence !== renderSequence || exportMaterializingCount > 0)
          });
        } finally {
          settled = true;
          if (activeLazyHydrationToken === myToken) {
            activeLazyHydrationToken = 0;
            activeLazyHydrationPromise = null;
          } else if (activeLazyHydrationPromise === run) {
            activeLazyHydrationPromise = null;
          }
          if (expectedSequence === renderSequence && activeLazyHydrationToken === 0 && exportMaterializingCount === 0 && activeBgEnhancePromises.size === 0 && pendingObserveIndices.size > 0) {
            scheduleLazyBlockFlush();
          }
        }
      })();

      if (!settled && activeLazyHydrationToken === myToken) {
        activeLazyHydrationPromise = run;
      }
      return run;
    }

    function canUseIncrementalBlockDom() {
      return Boolean(
        preview &&
        typeof document !== "undefined" &&
        typeof document.createElement === "function" &&
        typeof document.createDocumentFragment === "function" &&
        typeof preview.appendChild === "function" &&
        typeof preview.insertBefore === "function" &&
        typeof preview.removeChild === "function" &&
        preview.children !== undefined
      );
    }

    async function renderPreview(explicitContent = null) {
      const sequence = ++renderSequence;
      const content = typeof explicitContent === "string" ? explicitContent : input.value;
      const mathErrorBtn = document.getElementById("mathErrorBtn");

      if (!content.trim()) {
        currentDocBlocks = [];
        currentDocContent = "";
        currentDocMacroSignature = "";
        lastRenderedMacroSig = "";
        docMacrosAppliedSignature = "";
        workerSyncedDocKey = "";
        committedWorkerDocSeq = 0;
        lastOutlineSignature = "";
        blockErrorCounts.clear();
        resetPreviewBlockObserver();
        if (window.MathJax && window.MathJax.typesetClear) {
          try { window.MathJax.typesetClear([preview]); } catch (e) {}
        }
        if (window.MathJax && typeof window.MathJax.texReset === "function") {
          try { window.MathJax.texReset(); } catch (e) {}
          resetMathJaxUserMacros();
        }
        preview.innerHTML = `<div class="empty-state empty-state-compact"><div class="empty-state-title">${escapeHtml(t("emptyNote"))}</div></div>`;
        findMatches = [];
        findCurrentIdx = -1;
        if (typeof updateFindCounter === "function") updateFindCounter();
        assignHeadingAnchorsAndOutline();
        if (mathStatusDot) {
          mathStatusDot.classList.remove("error");
          mathStatusDot.title = "Ready";
        }
        if (mathErrorBtn) mathErrorBtn.hidden = true;
        return;
      }

      // Direct full-container fallback ONLY for minimal non-DOM Node vm test mocks
      if (!canUseIncrementalBlockDom()) {
        const doc = prepareDocument(content);
        let raw = marked.parse(doc.markdown);
        raw = restoreMathHtml(raw, doc.tokens);
        if (activeRenderCount === 0 && previewShell) {
          pendingRenderScrollTop = previewShell.scrollTop || 0;
        }
        activeRenderCount++;
        suppressScrollSync("preview", 300);
        try {
          if (window.MathJax && window.MathJax.typesetClear) {
            try { window.MathJax.typesetClear([preview]); } catch (e) {}
          }
          preview.innerHTML = sanitizeBlockHtml(raw);
          enhancePreview(sequence);
          if (previewShell && pendingRenderScrollTop !== null && pendingRenderScrollTop > 0) {
            previewShell.scrollTop = pendingRenderScrollTop;
          }
          const tasks = [renderMermaidDiagrams(sequence)];
          if (window.MathJax && window.MathJax.typesetPromise) {
            tasks.push((async () => {
              try {
                if (window.MathJax && typeof window.MathJax.texReset === "function") {
                  try { window.MathJax.texReset(); } catch (e) {}
                  resetMathJaxUserMacros();
                }
                const reservedAppIds = collectReservedAppIds();
                const MATH_SINGLE_PASS_LIMIT = 300;
                const MATH_BATCH_SIZE = 450;
                const mathHosts = typeof preview.querySelectorAll === "function"
                  ? Array.from(preview.querySelectorAll(".math-display[data-tex], .math-inline[data-tex]"))
                  : [];
                const untypesetNodes = [];
                if (mathHosts.length <= MATH_SINGLE_PASS_LIMIT) {
                  await window.MathJax.typesetPromise([preview]);
                  if (sequence !== renderSequence) return;
                  if (typeof preview.querySelectorAll === "function") {
                    preview.querySelectorAll("mjx-container").forEach(mjx => {
                      sanitizeRenderedSvgContainer(mjx, reservedAppIds);
                      markMathContainerError(mjx);
                    });
                    for (const el of mathHosts) {
                      if (typeof el.querySelector === "function" && !el.querySelector("mjx-container")) {
                        untypesetNodes.push(el);
                      }
                    }
                  }
                } else {
                  for (let i = 0; i < mathHosts.length; i += MATH_BATCH_SIZE) {
                    if (sequence !== renderSequence) return;
                    const batch = mathHosts.slice(i, i + MATH_BATCH_SIZE);
                    await window.MathJax.typesetPromise(batch);
                    if (sequence !== renderSequence) return;
                    for (const el of batch) {
                      if (typeof el.querySelectorAll !== "function") continue;
                      const rendered = el.querySelectorAll("mjx-container");
                      if (rendered && rendered.length > 0) {
                        rendered.forEach(mjx => {
                          sanitizeRenderedSvgContainer(mjx, reservedAppIds);
                          markMathContainerError(mjx);
                        });
                      } else {
                        untypesetNodes.push(el);
                      }
                    }
                    if (i + MATH_BATCH_SIZE < mathHosts.length) {
                      await new Promise(resolve => setTimeout(resolve, 0));
                    }
                  }
                }
                if (sequence !== renderSequence) return;
                for (const el of untypesetNodes) {
                  const tex = el.getAttribute("data-tex") || "";
                  const isDisplay = Boolean(el.classList && el.classList.contains("math-display"));
                  let compiledNode = null;
                  if (window.MathJax && typeof window.MathJax.tex2svgPromise === "function") {
                    try { compiledNode = await window.MathJax.tex2svgPromise(tex, { display: isDisplay }); } catch (e) {}
                  } else if (window.MathJax && typeof window.MathJax.tex2svg === "function") {
                    try { compiledNode = window.MathJax.tex2svg(tex, { display: isDisplay }); } catch (e) {}
                  }
                  if (sequence !== renderSequence) return;
                  if (compiledNode) {
                    const copyBtn = el.querySelector(".math-copy-btn");
                    Array.from(el.childNodes || []).forEach(child => {
                      if (child !== copyBtn) el.removeChild(child);
                    });
                    el.insertBefore(compiledNode, copyBtn || null);
                    if (compiledNode.tagName && compiledNode.tagName.toLowerCase() === "mjx-container") {
                      sanitizeRenderedSvgContainer(compiledNode, reservedAppIds);
                      markMathContainerError(compiledNode);
                    }
                  } else {
                    const fallbackErr = document.createElement("mjx-merror");
                    fallbackErr.setAttribute("title", "LaTeX syntax error");
                    fallbackErr.textContent = "LaTeX syntax error";
                    el.appendChild(fallbackErr);
                  }
                }
                updateMathErrorSummary();
              } catch (e) {
                if (sequence !== renderSequence) return;
                console.error("MathJax typeset error:", e);
                if (mathStatusDot) {
                  mathStatusDot.classList.add("error");
                  mathStatusDot.title = "Formula compilation error";
                }
                if (mathErrorBtn) {
                  mathErrorBtn.textContent = "Syntax error";
                  mathErrorBtn.hidden = false;
                }
              }
            })());
          }
          await Promise.all(tasks);
          if (sequence !== renderSequence) return;
          suppressScrollSync("preview", 250);
          if (previewShell && pendingRenderScrollTop !== null && pendingRenderScrollTop > 0) {
            previewShell.scrollTop = pendingRenderScrollTop;
          }
          const findInputEl = document.getElementById("findInput");
          if (findInputEl && findInputEl.value && document.getElementById("findBar")?.classList.contains("open")) {
            runFindInPreview(findInputEl.value, false);
          }
          if (typeof annotatePreviewChangesIfActive === "function") {
            void annotatePreviewChangesIfActive();
          }
        } finally {
          activeRenderCount = Math.max(0, activeRenderCount - 1);
          if (activeRenderCount === 0) pendingRenderScrollTop = null;
          suppressScrollSync("preview", 250);
        }
        return;
      }

      // Incremental Block Pipeline (Web Worker parse + Main-thread DOMPurify + data-block-key reconciliation + Lazy MathJax/Mermaid)
      if (activeRenderCount === 0 && previewShell) {
        pendingRenderScrollTop = previewShell.scrollTop || 0;
      }
      activeRenderCount++;
      suppressScrollSync("preview", 300);

      try {
        const reservedAppIds = collectReservedAppIds();
        const activeIdTag = (workspaceState && workspaceState.activeNoteId) ? workspaceState.activeNoteId : "__scratch__";
        const prevHadBlocks = Boolean(
          preview.children &&
          preview.children.length > 0 &&
          preview.children[0].classList &&
          preview.children[0].classList.contains("preview-block")
        );

        let plan = null;
        const useWorkerForDoc = content.length > 45000;
        const worker = useWorkerForDoc ? getRenderWorkerClient() : null;
        if (worker) {
          if (!prevHadBlocks || !workerSyncedDocKey.startsWith(activeIdTag + ":")) {
            workerSyncedDocKey = activeIdTag + ":" + sequence;
          }
          try {
            plan = await worker.syncDoc({
              docKey: workerSyncedDocKey,
              seq: sequence,
              expectedBaseSeq: committedWorkerDocSeq,
              content,
              strictMarkdownMode,
              mathAlignMode,
              eagerCount: INITIAL_VIEWPORT_BLOCKS,
              reservedIds: Array.from(reservedAppIds)
            });
          } catch (e) {
            plan = null;
          }
        } else {
          workerSyncedDocKey = "";
          committedWorkerDocSeq = 0;
        }
        if (sequence !== renderSequence) return;

        if (!plan || (plan.diff && plan.baseSeq !== committedWorkerDocSeq && !Array.isArray(plan.blocksMeta))) {
          workerSyncedDocKey = "";
          committedWorkerDocSeq = 0;
          plan = computeBlocksPlanMainThread(content, reservedAppIds);
        }

        currentDocStructuredMd = Boolean(plan.docStructuredMd);
        currentDocRefDefs = plan.refDefs || "";
        currentDocContent = content;
        if (plan.headingsChanged && Array.isArray(plan.headings)) {
          syncPrecomputedHeadingsMap(plan.headings);
        }

        // Index worker-provided raw HTML (sanitized on main thread only for dirty/uncached blocks!)
        const renderedRawByIndex = new Map();
        if (Array.isArray(plan.rendered)) {
          for (let i = 0; i < plan.rendered.length; i++) {
            const item = plan.rendered[i];
            renderedRawByIndex.set(item.index, item.rawHtml);
          }
        }

        const isLazyDoc = plan.totalBlocks > EAGER_BLOCK_THRESHOLD || (plan.blocksMeta && plan.blocksMeta.length > EAGER_BLOCK_THRESHOLD);
        const dirtyBlockElements = [];
        const macroBlockElements = [];
        let fullDomReset = false;

        const canApplyWorkerDiff = Boolean(
          plan.diff &&
          plan.baseSeq === committedWorkerDocSeq &&
          prevHadBlocks &&
          preview.children.length === currentDocBlocks.length
        );

        if (canApplyWorkerDiff) {
          // Fast O(changed) prefix/suffix DOM reconciliation — untouched blocks & compiled MathJax SVGs stay intact!
          const { start, deleteCount, inserted, lineShifts } = plan.diff;
          currentDocBlocks.splice(start, deleteCount, ...inserted);

          for (let d = 0; d < deleteCount; d++) {
            const rm = preview.children[start];
            if (rm) {
              if (previewBlockObserver) { try { previewBlockObserver.unobserve(rm); } catch (e) {} }
              if (window.MathJax && typeof window.MathJax.typesetClear === "function") {
                try { window.MathJax.typesetClear([rm]); } catch (e) {}
              }
              preview.removeChild(rm);
            }
          }

          const insertBeforeNode = preview.children[start] || null;
          for (let k = 0; k < inserted.length; k++) {
            const idx = start + k;
            const meta = inserted[k];
            const shell = createPreviewBlockShell(meta, idx, isLazyDoc);
            let safe = lruGet(sanitizedBlockCache, meta.hash);
            if (safe === undefined && renderedRawByIndex.has(idx)) {
              safe = sanitizeBlockHtml(renderedRawByIndex.get(idx));
              lruSet(sanitizedBlockCache, meta.hash, safe, SANITIZED_BLOCK_CACHE_LIMIT);
            } else if (safe === undefined && (!isLazyDoc || meta.hasMacros || inserted.length <= 20)) {
              safe = getOrBuildSanitizedBlockHtmlSync(meta, idx);
            }
            preview.insertBefore(shell, insertBeforeNode);
            if (safe !== undefined) {
              hydrateBlockElementWithSafeHtml(shell, idx, safe, sequence);
              dirtyBlockElements.push(shell);
            } else if (previewBlockObserver) {
              previewBlockObserver.observe(shell);
            }
          }

          // Update shifted indices & source lines on trailing siblings without recreating DOM nodes
          if (deleteCount !== inserted.length) {
            for (let i = start + inserted.length; i < preview.children.length; i++) {
              preview.children[i].setAttribute("data-block-index", String(i));
            }
          }
          if (Array.isArray(lineShifts) && lineShifts.length > 0) {
            for (let s = 0; s < lineShifts.length; s++) {
              const [idx, sLine, eLine] = lineShifts[s];
              if (currentDocBlocks[idx]) {
                currentDocBlocks[idx].startLine = sLine;
                currentDocBlocks[idx].endLine = eLine;
              }
              const el = preview.children[idx];
              if (el) {
                el.setAttribute("data-source-line", String(sLine));
                el.setAttribute("data-source-end-line", String(eLine));
              }
            }
          }
        } else {
          // Full document mount (or main-thread key-reconciled mount)
          const nextBlocks = Array.isArray(plan.blocksMeta) ? plan.blocksMeta : [];
          const existingByKey = new Map();
          if (prevHadBlocks) {
            Array.from(preview.children).forEach(el => {
              const k = el.getAttribute && el.getAttribute("data-block-key");
              if (k) existingByKey.set(k, el);
            });
          } else {
            fullDomReset = true;
            if (window.MathJax && typeof window.MathJax.typesetClear === "function") {
              try { window.MathJax.typesetClear([preview]); } catch (e) {}
            }
            preview.innerHTML = "";
          }

          resetPreviewBlockObserver();
          currentDocBlocks = nextBlocks;

          const eagerLimit = isLazyDoc ? Math.min(nextBlocks.length, INITIAL_VIEWPORT_BLOCKS) : nextBlocks.length;
          let reuseCount = 0;
          if (!fullDomReset && existingByKey.size > 0) {
            for (let i = 0; i < nextBlocks.length; i++) {
              if (existingByKey.has(nextBlocks[i].key)) reuseCount++;
            }
          }
          const lowOverlapReset = existingByKey.size > 0 && reuseCount < Math.max(1, Math.floor(nextBlocks.length * 0.25));
          if (fullDomReset || existingByKey.size === 0 || lowOverlapReset) {
            fullDomReset = true;
            if (window.MathJax && typeof window.MathJax.typesetClear === "function") {
              try { window.MathJax.typesetClear([preview]); } catch (e) {}
            }
            const frag = document.createDocumentFragment();
            for (let i = 0; i < nextBlocks.length; i++) {
              const meta = nextBlocks[i];
              const shell = createPreviewBlockShell(meta, i, isLazyDoc);
              const shouldHydrateNow = i < eagerLimit || meta.hasMacros;
              if (shouldHydrateNow) {
                let safe = lruGet(sanitizedBlockCache, meta.hash);
                if (safe === undefined && renderedRawByIndex.has(i)) {
                  safe = sanitizeBlockHtml(renderedRawByIndex.get(i));
                  lruSet(sanitizedBlockCache, meta.hash, safe, SANITIZED_BLOCK_CACHE_LIMIT);
                } else if (safe === undefined) {
                  safe = getOrBuildSanitizedBlockHtmlSync(meta, i);
                }
                hydrateBlockElementWithSafeHtml(shell, i, safe, sequence);
                dirtyBlockElements.push(shell);
              } else if (previewBlockObserver) {
                previewBlockObserver.observe(shell);
              }
              frag.appendChild(shell);
            }
            preview.innerHTML = "";
            preview.appendChild(frag);
          } else {
            // Reconcile existing keyed blocks in place preserving untouched MathJax DOM
            const desiredNodes = new Array(nextBlocks.length);
            for (let i = 0; i < nextBlocks.length; i++) {
              const meta = nextBlocks[i];
              const reuse = existingByKey.get(meta.key);
              if (reuse) {
                reuse.setAttribute("data-block-index", String(i));
                reuse.setAttribute("data-source-line", String(meta.startLine));
                reuse.setAttribute("data-source-end-line", String(meta.endLine));
                if (reuse.getAttribute("data-hydrated") !== "1" && (i < eagerLimit || meta.hasMacros)) {
                  let safe = lruGet(sanitizedBlockCache, meta.hash);
                  if (safe === undefined && renderedRawByIndex.has(i)) {
                    safe = sanitizeBlockHtml(renderedRawByIndex.get(i));
                    lruSet(sanitizedBlockCache, meta.hash, safe, SANITIZED_BLOCK_CACHE_LIMIT);
                  } else if (safe === undefined) {
                    safe = getOrBuildSanitizedBlockHtmlSync(meta, i);
                  }
                  hydrateBlockElementWithSafeHtml(reuse, i, safe, sequence);
                  dirtyBlockElements.push(reuse);
                } else if (reuse.getAttribute("data-hydrated") !== "1" && previewBlockObserver) {
                  previewBlockObserver.observe(reuse);
                }
                desiredNodes[i] = reuse;
              } else {
                const shell = createPreviewBlockShell(meta, i, isLazyDoc);
                const shouldHydrateNow = i < eagerLimit || meta.hasMacros;
                if (shouldHydrateNow) {
                  let safe = lruGet(sanitizedBlockCache, meta.hash);
                  if (safe === undefined && renderedRawByIndex.has(i)) {
                    safe = sanitizeBlockHtml(renderedRawByIndex.get(i));
                    lruSet(sanitizedBlockCache, meta.hash, safe, SANITIZED_BLOCK_CACHE_LIMIT);
                  } else if (safe === undefined) {
                    safe = getOrBuildSanitizedBlockHtmlSync(meta, i);
                  }
                  hydrateBlockElementWithSafeHtml(shell, i, safe, sequence);
                  dirtyBlockElements.push(shell);
                } else if (previewBlockObserver) {
                  previewBlockObserver.observe(shell);
                }
                desiredNodes[i] = shell;
              }
            }
            reconcileListChildren(preview, desiredNodes);
          }
        }

        committedWorkerDocSeq = plan.stateSeq || 0;

        // Sync full-document Outline (skips DOM rebuild if headings signature didn't change!)
        if (plan.headingsChanged && Array.isArray(plan.headings)) {
          assignHeadingAnchorsAndOutline(plan.headings, plan.headingsSig);
        } else {
          assignHeadingAnchorsAndOutline(currentDocHeadings, plan.headingsSig);
        }

        if (previewShell && pendingRenderScrollTop !== null && pendingRenderScrollTop > 0) {
          previewShell.scrollTop = pendingRenderScrollTop;
        }

        // Macro ordering guarantee: if doc changed or macro definitions changed, reset TeX & process macro blocks in order first!
        const nextMacroSig = String(plan.macroSig || "");
        if (fullDomReset || !prevHadBlocks) {
          lastRenderedMacroSig = "";
        }
        const macrosChanged = fullDomReset || !prevHadBlocks || nextMacroSig !== currentDocMacroSignature;
        currentDocMacroSignature = nextMacroSig;

        if (macrosChanged && window.MathJax && typeof window.MathJax.texReset === "function") {
          try { window.MathJax.texReset(); } catch (e) {}
          resetMathJaxUserMacros();
          docMacrosAppliedSignature = "";
        }

        const hasMacrosToApply = Boolean(nextMacroSig && (macrosChanged || docMacrosAppliedSignature !== nextMacroSig));
        const macroSetChangedFromLastRender = Boolean(!fullDomReset && prevHadBlocks && lastRenderedMacroSig !== nextMacroSig);

        if (hasMacrosToApply || macroSetChangedFromLastRender) {
          if (hasMacrosToApply) {
            for (let i = 0; i < currentDocBlocks.length; i++) {
              if (currentDocBlocks[i].hasMacros) {
                const mEl = preview.children[i];
                if (mEl) {
                  if (mEl.getAttribute("data-hydrated") !== "1") {
                    ensureBlockHydratedSync(i, true);
                    if (!dirtyBlockElements.includes(mEl)) dirtyBlockElements.push(mEl);
                  }
                  mEl.removeAttribute("data-math-done");
                  macroBlockElements.push(mEl);
                }
              }
            }
          }
          // If macros changed (including deleting the last macro) on an existing doc, re-typeset hydrated math blocks
          if (!fullDomReset && prevHadBlocks) {
            for (let i = 0; i < preview.children.length; i++) {
              const el = preview.children[i];
              if (el.getAttribute("data-hydrated") === "1" && !macroBlockElements.includes(el)) {
                const mathNodes = el.querySelectorAll(".math-display[data-tex], .math-inline[data-tex]");
                if (mathNodes.length > 0) {
                  mathNodes.forEach(host => {
                    const tex = host.getAttribute("data-tex") || "";
                    const isDisp = host.classList.contains("math-display");
                    const copyBtn = host.querySelector(".math-copy-btn");
                    Array.from(host.childNodes).forEach(ch => { if (ch !== copyBtn) host.removeChild(ch); });
                    host.insertBefore(document.createTextNode(isDisp ? `\\[${tex}\\]` : `\\(${tex}\\)`), copyBtn || null);
                  });
                  el.removeAttribute("data-math-done");
                  if (!dirtyBlockElements.includes(el)) dirtyBlockElements.push(el);
                }
              }
            }
          }
        }

        // Render Mermaid & MathJax ONLY on macro blocks (in document order) + dirty blocks!
        const tasks = [];
        for (let i = 0; i < dirtyBlockElements.length; i++) {
          tasks.push(renderMermaidDiagrams(sequence, dirtyBlockElements[i]));
        }
        if (window.MathJax && typeof window.MathJax.typesetPromise === "function") {
          tasks.push((async () => {
            try {
              if (macroBlockElements.length > 0) {
                await typesetMathInElements(macroBlockElements, sequence, reservedAppIds);
                if (sequence !== renderSequence) return;
                docMacrosAppliedSignature = nextMacroSig;
              }
              const remainingDirty = macroBlockElements.length > 0
                ? dirtyBlockElements.filter(el => !macroBlockElements.includes(el))
                : dirtyBlockElements;
              if (remainingDirty.length > 0) {
                await typesetMathInElements(remainingDirty, sequence, reservedAppIds);
              } else {
                updateMathErrorSummary();
              }
            } catch (e) {
              if (sequence !== renderSequence) return;
              console.error("MathJax typeset error:", e);
              if (mathStatusDot) {
                mathStatusDot.classList.add("error");
                mathStatusDot.title = "Formula compilation error";
              }
              if (mathErrorBtn) {
                mathErrorBtn.textContent = "Syntax error";
                mathErrorBtn.hidden = false;
              }
            }
          })());
        }

        await Promise.all(tasks);
        if (sequence !== renderSequence) return;
        lastRenderedMacroSig = nextMacroSig;

        suppressScrollSync("preview", 250);
        if (previewShell && pendingRenderScrollTop !== null && pendingRenderScrollTop > 0) {
          previewShell.scrollTop = pendingRenderScrollTop;
        }
        const findInputEl = document.getElementById("findInput");
        if (findInputEl && findInputEl.value && document.getElementById("findBar")?.classList.contains("open")) {
          runFindInPreview(findInputEl.value, false);
        }
        if (typeof annotatePreviewChangesIfActive === "function") {
          void annotatePreviewChangesIfActive();
        }
      } finally {
        activeRenderCount = Math.max(0, activeRenderCount - 1);
        if (activeRenderCount === 0) {
          pendingRenderScrollTop = null;
        }
        suppressScrollSync("preview", 250);
      }
    }

    function clearUndoState() {
      lastWorkspaceUndo = null;
      lastClearedContent = "";
      lastClearedNoteId = null;
      lastClearedFileName = "";
      lastClearedNoteTitle = "";
      lastClearedNoteTitleManual = false;
    }

    function hideToastUndoButton(undoBtn) {
      if (!undoBtn) return;
      if (typeof undoBtn.hidden === "boolean") undoBtn.hidden = true;
      if (undoBtn.style) undoBtn.style.display = "none";
      if (typeof undoBtn.setAttribute === "function") undoBtn.setAttribute("aria-hidden", "true");
      if (typeof undoBtn.blur === "function" && typeof document !== "undefined" && document.activeElement === undoBtn) {
        undoBtn.blur();
      }
    }

    function showToast(msg, duration = 3000, showUndo = false) {
      const toast = document.getElementById("undoToast");
      const msgEl = document.getElementById("undoToastMessage");
      const undoBtn = document.getElementById("undoBtnAction");
      const canUndo = Boolean(showUndo);
      if (!canUndo) {
        clearUndoState();
      }
      if (!toast || !msgEl) return;
      msgEl.textContent = msg;
      if (undoBtn) {
        if (canUndo) {
          if (typeof undoBtn.hidden === "boolean") undoBtn.hidden = false;
          if (undoBtn.style) undoBtn.style.display = "";
          if (typeof undoBtn.removeAttribute === "function") undoBtn.removeAttribute("aria-hidden");
        } else {
          hideToastUndoButton(undoBtn);
        }
      }
      if (toast.classList) toast.classList.add("show");
      clearTimeout(window.__toastTimer);
      window.__toastTimer = setTimeout(() => {
        if (toast.classList) toast.classList.remove("show");
        hideToastUndoButton(undoBtn);
        if (canUndo) {
          clearUndoState();
        }
      }, duration);
    }

    async function copyToClipboard(text) {
      try {
        if (navigator.clipboard && navigator.clipboard.writeText) {
          await navigator.clipboard.writeText(text);
          return true;
        }
      } catch (err) {}
      const temp = document.createElement("textarea");
      temp.value = text;
      temp.style.position = "fixed";
      temp.style.opacity = "0";
      document.body.appendChild(temp);
      temp.focus();
      temp.select();
      document.execCommand("copy");
      document.body.removeChild(temp);
      return true;
    }

    function closeMoreMenu() {
      const menu = document.getElementById("moreMenu");
      const btn = document.getElementById("moreButton");
      if (menu && menu.classList) menu.classList.remove("open");
      if (btn && typeof btn.setAttribute === "function") btn.setAttribute("aria-expanded", "false");
    }

    function toggleMoreMenu(event) {
      if (event && typeof event.stopPropagation === "function") event.stopPropagation();
      const menu = document.getElementById("moreMenu");
      const btn = document.getElementById("moreButton");
      if (!menu || !menu.classList) {
        openSettingsModal();
        return;
      }
      const open = !menu.classList.contains("open");
      menu.classList.toggle("open", open);
      if (btn && typeof btn.setAttribute === "function") btn.setAttribute("aria-expanded", String(open));
      if (open && typeof refreshStorageEstimate === "function") {
        refreshStorageEstimate(false);
      }
    }

    document.addEventListener("click", (e) => {
      closeMoreMenu();
      if (typeof closeMobileStageMoreMenu === "function") closeMobileStageMoreMenu();
      if (typeof spaceRuntime === "object" && spaceRuntime && spaceRuntime.activeCoachMark) {
        const insidePop = e && e.target && typeof e.target.closest === "function" && e.target.closest("#spaceCoachMarkPopover");
        const isOpeningClick = Boolean(
          typeof coachMarkOpeningEvent !== "undefined" && coachMarkOpeningEvent
            ? (e === coachMarkOpeningEvent)
            : (typeof coachMarkOpenedThisTick === "boolean" && coachMarkOpenedThisTick)
        );
        if (!insidePop && !isOpeningClick) {
          if (typeof dismissCoachMark === "function") dismissCoachMark(true);
        }
      }
    });
    const moreMenuEl = document.getElementById("moreMenu");
    if (moreMenuEl) moreMenuEl.addEventListener("click", e => e.stopPropagation());
    const mobileMoreMenuEl = document.getElementById("mobileStageMoreMenu");
    if (mobileMoreMenuEl) mobileMoreMenuEl.addEventListener("click", e => e.stopPropagation());

    let activeFileName = "";

    function setActiveFileName(name) {
      activeFileName = name || "";
      if (typeof document.title === "string") {
        document.title = activeFileName ? `${activeFileName} — ClarityPad` : "ClarityPad";
      }
    }

    function getExportBaseName() {
      if (!activeFileName) return "claritypad-note";
      return activeFileName.replace(/\.(md|markdown|mkd|txt)$/i, "") || "claritypad-note";
    }

    let exportMaterializationQueue = Promise.resolve();
    function materializeAllPreviewBlocksForExport() {
      const next = exportMaterializationQueue.then(() => runMaterializeAllPreviewBlocksForExport());
      exportMaterializationQueue = next.catch(() => {});
      return next;
    }

    async function runMaterializeAllPreviewBlocksForExport() {
      if (!preview || !preview.children || currentDocBlocks.length === 0) return;
      const seq = renderSequence;
      exportMaterializingCount++;
      try {
        cancelScheduledLazyBlockFlush();
        pendingObserveIndices.clear();
        activeLazyHydrationToken = 0;
        if (activeLazyHydrationPromise) {
          const inflight = activeLazyHydrationPromise;
          activeLazyHydrationPromise = null;
          try { await inflight; } catch (e) {}
        }
        if (activeBgEnhancePromises.size > 0) {
          const bgInflight = Array.from(activeBgEnhancePromises);
          try { await Promise.all(bgInflight); } catch (e) {}
        }
        if (seq !== renderSequence) return;

        const unhydratedIndices = [];
        for (let i = 0; i < currentDocBlocks.length; i++) {
          const el = preview.children[i];
          if (el && el.getAttribute && el.getAttribute("data-hydrated") === "0") {
            unhydratedIndices.push(i);
          }
        }
        if (unhydratedIndices.length > 0) {
          const worker = (workerSyncedDocKey && committedWorkerDocSeq > 0) ? getRenderWorkerClient() : null;
          const BATCH = 100;
          for (let offset = 0; offset < unhydratedIndices.length; offset += BATCH) {
            if (seq !== renderSequence) return;
            const slice = unhydratedIndices.slice(offset, offset + BATCH);
            const hydratedSet = new Set();
            if (worker) {
              try {
                const res = await worker.renderBlocks(slice);
                if (seq !== renderSequence) return;
                const list = Array.isArray(res && res.rendered) ? res.rendered : [];
                for (let i = 0; i < list.length; i++) {
                  const item = list[i];
                  const meta = currentDocBlocks[item.index];
                  const blkEl = preview.children[item.index];
                  if (!meta || !blkEl || item.hash !== meta.hash) continue;
                  hydratedSet.add(item.index);
                  if (blkEl.getAttribute("data-hydrated") === "1") continue;
                  const safe = sanitizeBlockHtml(item.rawHtml);
                  lruSet(sanitizedBlockCache, item.hash, safe, SANITIZED_BLOCK_CACHE_LIMIT);
                  hydrateBlockElementWithSafeHtml(blkEl, item.index, safe, seq);
                }
              } catch (e) {}
            }
            for (let i = 0; i < slice.length; i++) {
              const idx = slice[i];
              if (hydratedSet.has(idx)) continue;
              ensureBlockHydratedSync(idx, true);
            }
          }
        }
        if (seq !== renderSequence) return;
        const resIds = collectReservedAppIds();
        await renderMermaidDiagrams(seq, preview);
        if (seq !== renderSequence) return;
        const needMath = [];
        for (let i = 0; i < currentDocBlocks.length; i++) {
          const blk = preview.children[i];
          if (blk && blk.getAttribute && blk.getAttribute("data-hydrated") === "1" && blk.getAttribute("data-math-done") !== "1") {
            needMath.push(blk);
          }
        }
        if (needMath.length > 0) {
          await typesetMathInElements(needMath, seq, resIds);
        }
      } finally {
        exportMaterializingCount = Math.max(0, exportMaterializingCount - 1);
        if (
          exportMaterializingCount === 0 &&
          activeLazyHydrationToken === 0 &&
          activeBgEnhancePromises.size === 0 &&
          pendingObserveIndices.size > 0
        ) {
          scheduleLazyBlockFlush();
        }
      }
    }

    function materializeAllPreviewBlocksSync() {
      if (!preview || !preview.children || currentDocBlocks.length === 0) return;
      for (let i = 0; i < currentDocBlocks.length; i++) {
        const el = preview.children[i];
        if (el && el.getAttribute && el.getAttribute("data-hydrated") === "0") {
          const safe = getOrBuildSanitizedBlockHtmlSync(currentDocBlocks[i], i);
          hydrateBlockElementWithSafeHtml(el, i, safe, renderSequence);
        }
      }
    }

    function getCleanExportHtml() {
      clearFindMarks();
      if (!preview.cloneNode) return preview.innerHTML || "";
      const clone = preview.cloneNode(true);
      const exportReservedAppIds = collectReservedAppIds();
      // Materialize any lazy offscreen blocks directly inside the export clone so exports are ALWAYS 100% complete
      if (typeof clone.querySelectorAll === "function" && currentDocBlocks.length > 0) {
        const lazyShells = clone.querySelectorAll('.preview-block[data-hydrated="0"]');
        if (lazyShells && lazyShells.length > 0) {
          lazyShells.forEach(shell => {
            const idx = Number(shell.getAttribute("data-block-index"));
            const meta = Number.isFinite(idx) ? currentDocBlocks[idx] : null;
            if (!meta) return;
            const safe = getOrBuildSanitizedBlockHtmlSync(meta, idx);
            shell.innerHTML = safe;
            shell.setAttribute("data-hydrated", "1");
            enhancePreview(renderSequence, shell, true);
            applyPrecomputedHeadingIdsToBlock(shell, idx, {
              updateOutlineRefs: false,
              reservedAppIds: exportReservedAppIds,
              rootContainer: clone
            });
          });
        }
      }
      clone.querySelectorAll(".heading-anchor, .math-copy-btn, .code-copy-btn, .mermaid-actions").forEach(el => el.remove());
      clone.querySelectorAll(".mermaid-card").forEach(card => {
        if (!card.querySelector(".mermaid-error-banner")) {
          card.setAttribute("data-view", "svg");
        }
      });
      if (typeof clone.querySelectorAll === "function") {
        if (typeof window !== "undefined" && window.hljs && typeof window.hljs.highlightElement === "function") {
          clone.querySelectorAll("pre:not(.mermaid-source) code:not(.hljs)").forEach(function(codeEl) {
            if (!codeEl || /\blanguage-mermaid\b/i.test(codeEl.className || "")) return;
            try { window.hljs.highlightElement(codeEl); } catch (e) {}
          });
        }
        clone.querySelectorAll(".mermaid-viewport, mjx-container").forEach(function(container) {
          sanitizeRenderedSvgContainer(container, exportReservedAppIds);
        });
        clone.querySelectorAll("script, iframe, object, embed, form, input, textarea, select, button, animate, set, animateMotion, animateTransform, foreignObject style").forEach(function(el) {
          if (el && typeof el.remove === "function") el.remove();
        });
        clone.querySelectorAll("style").forEach(function(styleEl) {
          if (styleEl && typeof styleEl.textContent === "string" && styleEl.textContent.indexOf("<") !== -1) {
            styleEl.textContent = styleEl.textContent.replace(/</g, "");
          }
        });
        const reservedAppIds = collectReservedAppIds();
        clone.querySelectorAll("*").forEach(function(el) {
          if (!el) return;
          if (el.attributes && typeof el.removeAttribute === "function") {
            Array.from(el.attributes).forEach(function(attr) {
              if (attr && /^on/i.test(attr.name)) el.removeAttribute(attr.name);
            });
          }
          if (typeof el.removeAttribute === "function") el.removeAttribute("name");
          if (typeof el.getAttribute === "function") {
            const tag = (el.tagName || "").toLowerCase();
            const localOnly = tag === "use";
            ["href", "xlink:href"].forEach(function(hrefAttr) {
              const val = el.getAttribute(hrefAttr);
              if (val === null || val === undefined || val === "") return;
              if (!isSafeSvgHref(val, localOnly)) {
                if (typeof el.removeAttribute === "function") el.removeAttribute(hrefAttr);
              }
            });
          }
        });
        clone.querySelectorAll("[id]").forEach(function(el) {
          if (!el || !el.id || typeof el.removeAttribute !== "function") return;
          const tag = (el.tagName || "").toLowerCase();
          if (/^h[1-6]$/.test(tag) && !reservedAppIds.has(el.id) && !reservedAppIds.has(el.id.toLowerCase())) {
            return;
          }
          if (/^(?:cp-mmd-|cp-svg-safe-|MJX-|mjx-eqn:)/.test(el.id) && !reservedAppIds.has(el.id) && !reservedAppIds.has(el.id.toLowerCase())) {
            return;
          }
          el.removeAttribute("id");
        });
      }
      return clone.innerHTML;
    }

    async function copyCleanMarkdown() {
      const clean = preprocess(input.value)
        .replace(/<div class="math-display(?:\s+center)?"[^>]*>([\s\S]*?)<\/div>/g, "$1")
        .trim();
      await copyToClipboard(clean);
      closeMoreMenu();
      showToast("✓ Cleaned GFM Markdown copied to clipboard.");
    }

    async function copyPreviewHtml() {
      await materializeAllPreviewBlocksForExport();
      await copyToClipboard(getCleanExportHtml());
      closeMoreMenu();
      showToast("✓ Preview HTML copied to clipboard.");
    }

    function downloadMarkdown() {
      const clean = preprocess(input.value)
        .replace(/<div class="math-display(?:\s+center)?"[^>]*>([\s\S]*?)<\/div>/g, "$1")
        .trim();
      const blob = new Blob([clean], { type: "text/markdown;charset=utf-8" });
      const url = URL.createObjectURL(blob);
      const a = document.createElement("a");
      a.href = url;
      a.download = getExportBaseName() + ".md";
      a.click();
      setTimeout(() => URL.revokeObjectURL(url), 1000);
      closeMoreMenu();
      showToast("✓ Markdown (.md) file downloaded.");
    }

    function escapeLatexText(str) {
      return str.replace(/([%&#_$])/g, "\\$1");
    }

    function convertMarkdownToTex(md) {
      let tex = norm(md);

      const codeBlocks = [];
      const rawLines = tex.split("\n");
      const outLines = [];
      let activeFence = null;
      let fenceBuf = [];
      for (let i = 0; i < rawLines.length; i++) {
        const l = rawLines[i];
        if (!activeFence) {
          const open = parseFenceOpen(l);
          if (open) {
            activeFence = open;
            fenceBuf = [];
            continue;
          }
          outLines.push(l);
        } else {
          if (isFenceClose(l, activeFence)) {
            const id = "@@CLARITYTEXCODE" + codeBlocks.length + "@@";
            const lang = (activeFence.info || "").split(/\s+/)[0].toLowerCase();
            if (lang === "mermaid") {
              const cleanLabel = getMermaidDiagramLabel(fenceBuf.join("\n")).replace(/\s*•\s*/g, " - ");
              codeBlocks.push(`% [Mermaid diagram omitted in LaTeX export]\n\\begin{quote}\n\\textit{[${escapeLatexText(cleanLabel)}]}\n\\end{quote}`);
            } else {
              codeBlocks.push(`\\begin{lstlisting}[language=${lang || "text"}]\n${fenceBuf.join("\n").trim()}\n\\end{lstlisting}`);
            }
            outLines.push(id);
            activeFence = null;
            fenceBuf = [];
          } else {
            fenceBuf.push(l);
          }
        }
      }
      tex = outLines.join("\n");

      const inlineCodeBlocks = [];
      tex = tex.replace(/`([^`\n]+)`/g, function(_, code) {
        const id = "@@CLARITYTEXCODEINLINE" + inlineCodeBlocks.length + "@@";
        inlineCodeBlocks.push(`\\texttt{${escapeLatexText(code)}}`);
        return id;
      });

      tex = tex.replace(/<think>([\s\S]*?)<\/think>/gi, function(_, content) {
        return `\n\\begin{quotation}\n\\noindent\\textbf{\\textsf{AI Thinking Process:}}\\\\\n\\textit{${content.trim()}}\n\\end{quotation}\n`;
      });

      const displayMathBlocks = [];
      tex = tex.replace(/\$\$([\s\S]*?)\$\$/g, function(_, math) {
        const id = "@@CLARITYTEXMATH" + displayMathBlocks.length + "@@";
        displayMathBlocks.push(`\\[\n${math.trim()}\n\\]`);
        return id;
      });

      const inlineMathBlocks = [];
      tex = tex.replace(/\$([^\$\n]+?)\$/g, function(_, math) {
        const id = "@@CLARITYTEXINLINE" + inlineMathBlocks.length + "@@";
        inlineMathBlocks.push(`$${math.trim()}$`);
        return id;
      });

      tex = tex.replace(/^####\s+(.+)$/gm, "\\paragraph{$1}");
      tex = tex.replace(/^###\s+(.+)$/gm, "\\subsubsection{$1}");
      tex = tex.replace(/^##\s+(.+)$/gm, "\\subsection{$1}");
      tex = tex.replace(/^#\s+(.+)$/gm, "\\section{$1}");
      tex = tex.replace(/^[-*_]{3,}$/gm, "\\medskip\\hrule\\medskip");
      tex = tex.replace(/\*\*(.+?)\*\*/g, "\\textbf{$1}");
      tex = tex.replace(/\*(.+?)\*/g, "\\textit{$1}");

      // Convert top-level bullet lists cleanly
      tex = tex.replace(/(?:^[-*+]\s+.+(?:\n|$))+/gm, function(block) {
        const items = block.trim().split("\n").map(line => "  \\item " + line.replace(/^[-*+]\s+/, "").trim());
        return "\\begin{itemize}\n" + items.join("\n") + "\n\\end{itemize}\n";
      });

      inlineCodeBlocks.forEach((v, i) => { tex = replaceAllLiteral(tex, "@@CLARITYTEXCODEINLINE" + i + "@@", v); });
      codeBlocks.forEach((v, i) => { tex = replaceAllLiteral(tex, "@@CLARITYTEXCODE" + i + "@@", v); });
      displayMathBlocks.forEach((v, i) => { tex = replaceAllLiteral(tex, "@@CLARITYTEXMATH" + i + "@@", v); });
      inlineMathBlocks.forEach((v, i) => { tex = replaceAllLiteral(tex, "@@CLARITYTEXINLINE" + i + "@@", v); });

      return tex;
    }

    function downloadTex() {
      const cleanMd = preprocess(input.value)
        .replace(/<div class="math-display(?:\s+center)?"[^>]*>([\s\S]*?)<\/div>/g, "$1")
        .trim();
      const bodyTex = convertMarkdownToTex(cleanMd);

      const content = `% =========================================================================
% Exported from ClarityPad — The Apple-grade Math & Markdown Notebook
% Compatible with Overleaf, TeX Live, and MacTeX
% =========================================================================

\\documentclass[11pt,a4paper]{article}
\\usepackage[utf8]{inputenc}
\\usepackage[margin=1in]{geometry}
\\usepackage{amsmath,amssymb,amsfonts,amsthm}
\\usepackage{mathtools}
\\usepackage{bm}
\\usepackage{booktabs}
\\usepackage{graphicx}
\\usepackage{xcolor}
\\usepackage{listings}
\\usepackage{hyperref}

\\hypersetup{
    colorlinks=true,
    linkcolor=blue,
    citecolor=blue,
    urlcolor=cyan,
    pdftitle={${escapeLatexText(getExportBaseName())}}
}

\\lstset{
    basicstyle=\\ttfamily\\small,
    breaklines=true,
    frame=single,
    backgroundcolor=\\color{black!3},
    rulecolor=\\color{black!15}
}

\\title{${escapeLatexText(getExportBaseName())}}
\\author{Exported via ClarityPad}
\\date{\\today}

\\begin{document}
\\maketitle

${bodyTex}

\\end{document}
`;

      const blob = new Blob([content], { type: "application/x-tex;charset=utf-8" });
      const url = URL.createObjectURL(blob);
      const a = document.createElement("a");
      a.href = url;
      a.download = getExportBaseName() + ".tex";
      a.click();
      setTimeout(() => URL.revokeObjectURL(url), 1000);
      closeMoreMenu();
      showToast("✓ LaTeX (.tex) file downloaded (Overleaf compatible).");
    }

    async function downloadHtml() {
      await materializeAllPreviewBlocksForExport();
      const css = document.querySelector("style").innerHTML;
      const isDark = document.body.classList.contains("dark");
      const exportedBody = getCleanExportHtml();
      const content = `<!DOCTYPE html>
<html lang="en">
<head>
  <meta charset="UTF-8">
  <meta name="viewport" content="width=device-width, initial-scale=1.0">
  <title>${escapeHtml(getExportBaseName())}</title>
  <style>
    ${css}
    body { padding: 40px 20px; }
  </style>
  <script>
    window.MathJax = {
      tex: { inlineMath: [['\\\\(','\\\\)']], displayMath: [['\\\\[','\\\\]'],['$$','$$']], processEscapes: true, packages: {'[-]': ['html', 'require'], '[+]': ['ams', 'color', 'newcommand']} },
      svg: { fontCache: 'global' }
    };
  <\/script>
  <script defer src="https://cdn.jsdelivr.net/npm/mathjax@3.2.2/es5/tex-svg-full.js" integrity="sha384-4kE/rQ11E8xT9QgrCBTyvenkuPfQo8rXYQvJZuMgxyPOoUfpatjQPlgdv6V5yhUK" crossorigin="anonymous"><\/script>
</head>
<body class="${isDark ? 'dark' : ''}">
  <main class="preview">
    ${exportedBody}
  </main>
  <script>
    document.querySelectorAll(".code-copy-btn").forEach(function(btn) {
      btn.onclick = function() {
        var wrapper = btn.closest(".code-block-wrapper");
        var pre = wrapper ? wrapper.querySelector("pre") : null;
        var text = pre ? pre.innerText : "";
        if (navigator.clipboard && navigator.clipboard.writeText) {
          navigator.clipboard.writeText(text).then(function() {
            btn.textContent = "Copied!";
            setTimeout(function() { btn.textContent = "Copy"; }, 1500);
          });
        }
      };
    });
  <\/script>
</body>
</html>`;

      const blob = new Blob([content], { type: "text/html;charset=utf-8" });
      const url = URL.createObjectURL(blob);
      const a = document.createElement("a");
      a.href = url;
      a.download = getExportBaseName() + ".html";
      a.click();
      setTimeout(() => URL.revokeObjectURL(url), 1000);
      closeMoreMenu();
      showToast("✓ Standalone HTML exported.");
    }

    async function printDocument() {
      closeMoreMenu();
      await materializeAllPreviewBlocksForExport();
      if (typeof window !== "undefined" && typeof window.print === "function") {
        window.print();
      }
    }

    function toggleTheme() {
      const currentlyDark = typeof document !== "undefined" && document.body && document.body.classList && document.body.classList.contains("dark");
      setThemePreference(currentlyDark ? "light" : "dark");
      closeMoreMenu();
    }

    function hideEditor() {
      if (workspaceState && (workspaceState.folders.length === 0 || !workspaceState.activeNoteId)) {
        return;
      }
      setEditorLayout("reader", { persist: true, syncButtons: true });
    }

    function showEditor() {
      setEditorLayout("split", { persist: true, syncButtons: true, focusEditor: true });
    }

    function toggleReaderMode() {
      const wrap = document.getElementById("wrap");
      if (!wrap || !wrap.classList) {
        closeMoreMenu();
        return;
      }
      if (workspaceState && (workspaceState.folders.length === 0 || !workspaceState.activeNoteId)) {
        setEditorLayout("reader", { persist: false, syncButtons: true });
        closeMoreMenu();
        return;
      }
      const cur = getEditorLayout();
      if (cur === "reader") {
        showEditor();
      } else {
        hideEditor();
      }
      closeMoreMenu();
    }

    function cycleMathAlign() {
      const next = mathAlignMode === "center" ? "left" : "center";
      setMathAlignMode(next);
      closeMoreMenu();
      showToast(mathAlignMode === "center" ? "Math alignment: Center." : "Math alignment: Left.");
    }

    function clearNote() {
      if (!input.value) {
        closeMoreMenu();
        return;
      }
      flushActiveNoteSave();
      activeEditVersion++;
      activeSavedVersion = activeEditVersion;
      pendingMetaSaveVersion = 0;
      hasPendingInputSave = false;
      lastWorkspaceUndo = null;
      const activeNote = workspaceState.activeNoteId
        ? (workspaceState.notes.find(n => n.id === workspaceState.activeNoteId) || null)
        : null;
      lastClearedContent = input.value;
      lastClearedNoteId = workspaceState.activeNoteId || null;
      lastClearedFileName = activeFileName;
      lastClearedNoteTitle = activeNote ? activeNote.title : activeFileName;
      lastClearedNoteTitleManual = Boolean(activeNote && activeNote.titleManual);
      input.value = "";
      if (workspaceState.activeNoteId) {
        saveNoteContent(workspaceState.activeNoteId, "");
      } else {
        safeSetStorage(LEGACY_TEXT_KEY, "");
        setActiveFileName("");
      }
      syncWorkspaceView();
      renderPreview();
      closeMoreMenu();
      showToast("Note cleared.", 5000, true);
    }

    function handleUndo() {
      if (!lastWorkspaceUndo && !lastClearedContent) {
        const toast = document.getElementById("undoToast");
        const undoBtn = document.getElementById("undoBtnAction");
        if (toast && toast.classList) toast.classList.remove("show");
        hideToastUndoButton(undoBtn);
        return;
      }
      if (lastWorkspaceUndo) {
        const undoPayload = lastWorkspaceUndo;
        lastWorkspaceUndo = null;
        flushActiveNoteSave();
        activeEditVersion++;
        activeSavedVersion = activeEditVersion;
        pendingMetaSaveVersion = 0;
        hasPendingInputSave = false;
        activeSelectionSequence++;
        if (isIdbActive()) {
          const restoreSeq = activeSelectionSequence;
          const undoOp = (async () => {
            if (undoPayload.__snapshotReady) {
              try { await undoPayload.__snapshotReady; } catch (e) {}
            }
            activeEditVersion++;
            activeSavedVersion = activeEditVersion;
            pendingMetaSaveVersion = 0;
            hasPendingInputSave = false;
            workspaceState = normalizeWorkspaceState(undoPayload.workspaceSnapshot);
            noteSummaryCache.clear();
            const contents = undoPayload.deletedNoteContents || {};
            const restoredEntries = [];
            Object.keys(contents).forEach(nId => {
              const noteText = String(contents[nId] == null ? "" : contents[nId]);
              const nRec = workspaceState.notes.find(n => n.id === nId);
              if (nRec) {
                enrichNoteMeta(nRec, noteText);
                restoredEntries.push({ note: { ...nRec }, content: noteText });
              }
              cacheNoteContent(nId, noteText);
            });
            let persistedOk = true;
            let quotaFailureSeen = false;
            try {
              const metaRec = buildWorkspaceMetaRecord();
              const BATCH = 50;
              if (restoredEntries.length === 0) {
                await clarityDb.putMeta(metaRec);
              } else {
                for (let i = 0; i < restoredEntries.length; i += BATCH) {
                  await clarityDb.putNotesAndContentsBatch(
                    restoredEntries.slice(i, i + BATCH),
                    i === 0 ? metaRec : null
                  );
                }
              }
              Object.keys(contents).forEach(nId => volatileNoteContents.delete(nId));
            } catch (err) {
              persistedOk = false;
              lastStorageError = err;
              if (isQuotaExceededError(err)) quotaFailureSeen = true;
              Object.keys(contents).forEach(nId => {
                volatileNoteContents.set(nId, String(contents[nId] == null ? "" : contents[nId]));
              });
            }
            if (restoreSeq !== activeSelectionSequence) return;
            applyWorkspaceUiState();
            const activeNote = workspaceState.activeNoteId
              ? workspaceState.notes.find(n => n.id === workspaceState.activeNoteId)
              : null;
            const activeContent = activeNote
              ? (Object.prototype.hasOwnProperty.call(contents, activeNote.id)
                  ? String(contents[activeNote.id] == null ? "" : contents[activeNote.id])
                  : await getNoteContentAsync(activeNote.id))
              : "";
            if (restoreSeq !== activeSelectionSequence) return;
            clearFindMarks();
            suppressScrollSync("both", 300);
            if (input) {
              input.value = activeContent;
              input.scrollTop = 0;
            }
            if (previewShell) previewShell.scrollTop = 0;
            pendingRenderScrollTop = 0;
            setActiveFileName(activeNote ? activeNote.title : "");
            syncWorkspaceView();
            renderPreview();
            const activeStillVolatile = Boolean(activeNote && volatileNoteContents.has(activeNote.id));
            if (!persistedOk || quotaFailureSeen || activeStillVolatile) {
              storageWarned = true;
              showToast("⚠️ Restored in memory only — browser storage quota exceeded; export notes before closing.", 5000);
            } else {
              if (volatileNoteContents.size === 0) storageWarned = false;
              showToast(
                undoPayload.type === "folder"
                  ? `✓ Folder "${undoPayload.label}" restored (Undo).`
                  : `✓ Note "${undoPayload.label}" restored (Undo).`
              );
            }
          })();
          trackIdbOp(undoOp);
          return;
        }
        workspaceState = normalizeWorkspaceState(undoPayload.workspaceSnapshot);
        noteSummaryCache.clear();
        const contents = undoPayload.deletedNoteContents || {};
        let allContentsPersisted = true;
        let quotaFailureSeen = false;
        Object.keys(contents).forEach(nId => {
          const noteText = String(contents[nId] == null ? "" : contents[nId]);
          const ok = safeSetStorage(NOTE_CONTENT_PREFIX + nId, noteText);
          if (!ok) {
            allContentsPersisted = false;
            volatileNoteContents.set(nId, noteText);
            if (isQuotaExceededError(lastStorageError)) {
              quotaFailureSeen = true;
            }
          } else {
            volatileNoteContents.delete(nId);
          }
        });
        const indexPersisted = saveWorkspaceIndex();
        if (!indexPersisted && isQuotaExceededError(lastStorageError)) {
          quotaFailureSeen = true;
        }
        applyWorkspaceUiState();
        const activeNote = workspaceState.activeNoteId
          ? workspaceState.notes.find(n => n.id === workspaceState.activeNoteId)
          : null;
        const activeContent = activeNote
          ? (Object.prototype.hasOwnProperty.call(contents, activeNote.id)
              ? String(contents[activeNote.id] == null ? "" : contents[activeNote.id])
              : getNoteContent(activeNote.id))
          : "";
        clearFindMarks();
        suppressScrollSync("both", 300);
        if (input) {
          input.value = activeContent;
          input.scrollTop = 0;
        }
        if (previewShell) previewShell.scrollTop = 0;
        pendingRenderScrollTop = 0;
        setActiveFileName(activeNote ? activeNote.title : "");
        mirrorLegacyText(activeContent);
        syncWorkspaceView();
        renderPreview();
        const activeStillVolatile = Boolean(activeNote && volatileNoteContents.has(activeNote.id));
        if (!allContentsPersisted || !indexPersisted || quotaFailureSeen || activeStillVolatile) {
          storageWarned = true;
          showToast("⚠️ Restored in memory only — browser storage quota exceeded; export notes before closing.", 5000);
        } else {
          if (volatileNoteContents.size === 0) storageWarned = false;
          showToast(
            undoPayload.type === "folder"
              ? `✓ Folder "${undoPayload.label}" restored (Undo).`
              : `✓ Note "${undoPayload.label}" restored (Undo).`
          );
        }
        return;
      }
      if (lastClearedContent) {
        const restoredNoteId = lastClearedNoteId;
        const targetNote = restoredNoteId
          ? (workspaceState.notes.find(n => n.id === restoredNoteId) || null)
          : null;
        if (restoredNoteId && !targetNote) {
          lastClearedContent = "";
          lastClearedNoteId = null;
          lastClearedFileName = "";
          lastClearedNoteTitle = "";
          lastClearedNoteTitleManual = false;
          showToast("Original note no longer exists.", 3000);
          return;
        }
        if (!restoredNoteId && workspaceState.activeNoteId !== null) {
          lastClearedContent = "";
          lastClearedNoteId = null;
          lastClearedFileName = "";
          lastClearedNoteTitle = "";
          lastClearedNoteTitleManual = false;
          showToast("Scratchpad undo expired after switching to a folder note.", 3000);
          return;
        }
        flushActiveNoteSave();
        activeEditVersion++;
        activeSavedVersion = activeEditVersion;
        pendingMetaSaveVersion = 0;
        hasPendingInputSave = false;
        activeSelectionSequence++;
        const restored = lastClearedContent;
        const restoredFileName = lastClearedFileName;
        const restoredTitle = lastClearedNoteTitle;
        const restoredTitleManual = lastClearedNoteTitleManual;
        lastClearedContent = "";
        lastClearedNoteId = null;
        lastClearedFileName = "";
        lastClearedNoteTitle = "";
        lastClearedNoteTitleManual = false;
        let indexPersisted = true;
        if (targetNote) {
          workspaceState.activeFolderId = targetNote.folderId;
          workspaceState.activeNoteId = targetNote.id;
          if (restoredTitle) {
            targetNote.title = restoredTitle;
            targetNote.titleManual = restoredTitleManual;
          }
          targetNote.updatedAt = Date.now();
          enrichNoteMeta(targetNote, restored);
          cacheNoteContent(targetNote.id, restored);
          noteSummaryCache.clear();
          if (isIdbActive()) {
            const metaRec = buildWorkspaceMetaRecord();
            const noteCopy = { ...targetNote };
            const op = clarityDb.putNoteAndContent(noteCopy, restored, metaRec).then(
              () => {
                volatileNoteContents.delete(noteCopy.id);
                if (volatileNoteContents.size === 0) storageWarned = false;
                return true;
              },
              err => {
                lastStorageError = err;
                volatileNoteContents.set(noteCopy.id, restored);
                if (isQuotaExceededError(err)) notifyStorageQuotaOnce();
                return false;
              }
            );
            trackIdbOp(op);
          } else {
            const contentOk = safeSetStorage(NOTE_CONTENT_PREFIX + targetNote.id, restored);
            if (!contentOk) {
              volatileNoteContents.set(targetNote.id, restored);
              if (isQuotaExceededError(lastStorageError)) {
                notifyStorageQuotaOnce();
              }
            } else {
              volatileNoteContents.delete(targetNote.id);
            }
            indexPersisted = saveWorkspaceIndex();
          }
          mirrorLegacyText(restored);
          setActiveFileName(targetNote.title);
        } else if (restoredFileName) {
          mirrorLegacyText(restored);
          setActiveFileName(restoredFileName);
        }
        clearFindMarks();
        suppressScrollSync("both", 300);
        if (input) {
          input.value = restored;
          input.scrollTop = 0;
        }
        if (previewShell) previewShell.scrollTop = 0;
        pendingRenderScrollTop = 0;
        syncWorkspaceView();
        renderPreview();
        const clearedNoteVolatile = Boolean(targetNote && volatileNoteContents.has(targetNote.id));
        const legacyQuotaFail = Boolean(!targetNote && restored.length > 0 && isQuotaExceededError(lastStorageError));
        if (!indexPersisted || clearedNoteVolatile || legacyQuotaFail) {
          storageWarned = true;
          showToast("⚠️ Restored in memory only — browser storage quota exceeded; export notes before closing.", 5000);
        } else {
          showToast("✓ Note successfully restored (Undo).");
        }
      }
    }

    // Direct Apple Notes Compose & Local .md File Ingestion
    let pendingImportContext = null;

    function getActiveTargetFolderId() {
      const folders = Array.isArray(workspaceState.folders) ? workspaceState.folders : [];
      if (workspaceState.ui && workspaceState.ui.sidebarView === "all") {
        const notesFld = folders.find(f => f.name === "Notes");
        if (notesFld) return notesFld.id;
      }
      if (workspaceState.activeFolderId && folders.some(f => f.id === workspaceState.activeFolderId)) {
        return workspaceState.activeFolderId;
      }
      return folders.length > 0 ? folders[0].id : null;
    }

    function resolveTargetFolderId(targetSpec) {
      const folders = Array.isArray(workspaceState.folders) ? workspaceState.folders : [];
      const spec = targetSpec && typeof targetSpec === "object" ? targetSpec : null;

      if (spec) {
        const typedName = typeof spec.newFolderName === "string" ? spec.newFolderName.trim() : "";
        if (typedName) {
          const created = createFolder(typedName, { select: false });
          return created.id;
        }
        if (spec.folderId && folders.some(f => f.id === spec.folderId)) {
          return spec.folderId;
        }
        if (spec.forceNewFolder) {
          const created = createFolder("Notes", { select: false });
          return created.id;
        }
      }

      if (workspaceState.ui && workspaceState.ui.sidebarView === "all") {
        const notesFld = folders.find(f => f.name === "Notes");
        if (notesFld) return notesFld.id;
      }
      if (workspaceState.activeFolderId && folders.some(f => f.id === workspaceState.activeFolderId)) {
        return workspaceState.activeFolderId;
      }
      if (folders.length > 0) {
        return folders[0].id;
      }
      const defaultFolder = createFolder("Notes", { select: false });
      return defaultFolder.id;
    }

    function createNewNoteDirectly(preferredFolderId) {
      closeMoreMenu();
      toggleCommandPalette(false);
      closeRowActionMenu();
      closeMoveNotePopover();
      closeAllNoteSwipes();
      pendingImportContext = null;

      const targetSpec = preferredFolderId ? { folderId: preferredFolderId } : null;
      const folderId = resolveTargetFolderId(targetSpec);

      const prevActive = workspaceState && workspaceState.activeNoteId
        ? workspaceState.notes.find(n => n.id === workspaceState.activeNoteId)
        : null;
      const targetFolder = workspaceState && Array.isArray(workspaceState.folders)
        ? workspaceState.folders.find(f => f.id === folderId)
        : null;
      const isInSharedSpace = Boolean(targetFolder && targetFolder.sharedSpace);
      const note = createNote(folderId, {
        content: "",
        kind: "text-note",
        titleManual: false,
        needsSaveLocation: !isInSharedSpace,
        select: true
      });
      if (prevActive && prevActive.id !== note.id && prevActive.needsSaveLocation) {
        const prevText = getNoteContent(prevActive.id);
        if (String(prevText || "").trim() && canPromptSaveLocation()) {
          void resolveDraftSaveLocationIfNeeded(prevActive.id);
        } else {
          prevActive.needsSaveLocation = false;
        }
      }

      setEditorLayout("split", { persist: true, syncButtons: true, focusEditor: true });
      resetStageScrollToTop();
      return note;
    }

    async function openMarkdownFilesWithPicker(preferredFolderId) {
      if (typeof window === "undefined" || typeof window.showOpenFilePicker !== "function") {
        return false;
      }
      try {
        const handles = await window.showOpenFilePicker({
          multiple: true,
          types: [
            {
              description: "Markdown & Text Notes",
              accept: {
                "text/markdown": [".md", ".markdown", ".mkd"],
                "text/plain": [".txt"]
              }
            }
          ]
        });
        if (!Array.isArray(handles) || handles.length === 0) {
          pendingImportContext = null;
          return true;
        }
        const entries = [];
        for (let i = 0; i < handles.length; i++) {
          const handle = handles[i];
          if (!handle || typeof handle.getFile !== "function") continue;
          const file = await handle.getFile();
          entries.push({ file, relativePath: "", handle });
        }
        if (entries.length > 0) {
          const target = preferredFolderId ? { folderId: preferredFolderId } : pendingImportContext;
          pendingImportContext = null;
          await importMarkdownFiles(entries, target);
        } else {
          pendingImportContext = null;
        }
        return true;
      } catch (err) {
        if (err && err.name === "AbortError") {
          pendingImportContext = null;
          return true;
        }
        return false;
      }
    }

    function triggerFileOpen(preservePendingContext = false) {
      closeMoreMenu();
      if (!preservePendingContext) {
        pendingImportContext = null;
      }
      const canUsePicker = typeof window !== "undefined" &&
        typeof window.showOpenFilePicker === "function" &&
        !(typeof navigator !== "undefined" && navigator.webdriver);
      if (canUsePicker) {
        const targetId = pendingImportContext && pendingImportContext.folderId ? pendingImportContext.folderId : null;
        openMarkdownFilesWithPicker(targetId).then(handled => {
          if (!handled) {
            const fileInput = document.getElementById("fileInput");
            if (fileInput && typeof fileInput.click === "function") {
              fileInput.click();
            }
          }
        });
        return;
      }
      const fileInput = document.getElementById("fileInput");
      if (fileInput && typeof fileInput.click === "function") {
        fileInput.click();
      }
    }

    function triggerDirectFileImport(preferredFolderId) {
      pendingImportContext = preferredFolderId ? { folderId: preferredFolderId } : null;
      triggerFileOpen(true);
    }

    function isSupportedMarkdownFile(file) {
      if (!file) return false;
      const name = String(file.name || "");
      const type = String(file.type || "").toLowerCase().split(";")[0].trim();
      if (/\.(md|markdown|mkd|txt)$/i.test(name)) {
        return true;
      }
      return type === "text/markdown" || type === "text/x-markdown" || type === "text/plain";
    }

    async function readFileTextSafe(file) {
      if (!file) return null;
      let text = "";
      if (typeof file.text === "function") {
        text = await file.text();
      } else if (typeof FileReader !== "undefined") {
        text = await new Promise((resolve, reject) => {
          const reader = new FileReader();
          reader.onload = () => resolve(String(reader.result || ""));
          reader.onerror = reject;
          reader.readAsText(file);
        });
      } else {
        return null;
      }
      if (typeof text !== "string" || text.includes("\u0000")) {
        return null;
      }
      return text;
    }

    let importCompletionSeq = 0;
    let activeImportControl = null;

    function cancelActiveImport() {
      if (activeImportControl && !activeImportControl.cancelled) {
        activeImportControl.cancelled = true;
        const cancelBtn = document.getElementById("importCancelBtn");
        if (cancelBtn) {
          cancelBtn.disabled = true;
          cancelBtn.textContent = "Stopping…";
        }
      }
    }

    function updateImportProgressUi(visible, doneCount = 0, totalCount = 0, doneBytes = 0, totalBytes = 0) {
      const bar = document.getElementById("importProgressBar");
      const textEl = document.getElementById("importProgressText");
      const fillEl = document.getElementById("importProgressFill");
      const cancelBtn = document.getElementById("importCancelBtn");
      if (!bar) return;
      if (!visible) {
        bar.hidden = true;
        if (cancelBtn) {
          cancelBtn.disabled = false;
          cancelBtn.textContent = "Cancel";
        }
        return;
      }
      bar.hidden = false;
      const pct = totalCount > 0 ? Math.min(100, Math.round((doneCount / totalCount) * 100)) : 0;
      const doneMb = (doneBytes / (1024 * 1024)).toFixed(1);
      const totalMb = (Math.max(totalBytes, doneBytes) / (1024 * 1024)).toFixed(1);
      if (textEl) {
        textEl.textContent = totalBytes >= 1024 * 1024
          ? `Importing ${doneCount} / ${totalCount} · ${doneMb} / ${totalMb} MB`
          : `Importing ${doneCount} / ${totalCount} files…`;
      }
      if (fillEl && fillEl.style) {
        fillEl.style.width = `${pct}%`;
      }
    }

    function createImportWorkerClient() {
      if (
        typeof Worker !== "function" ||
        typeof Blob !== "function" ||
        typeof URL === "undefined" ||
        typeof URL.createObjectURL !== "function"
      ) {
        return null;
      }
      let worker = null;
      let blobUrl = null;
      let seq = 0;
      const pending = new Map();
      try {
        const workerSource = [
          'const utf8Encoder = (typeof TextEncoder !== "undefined") ? new TextEncoder() : null;',
          utf8ByteLength.toString(),
          computeFastHash.toString(),
          stripInlineMarkdownForTitle.toString(),
          _collectContentSummaryLines.toString(),
          _extractVisibleNoteLinesCore.toString(),
          _extractVisibleNoteLines.toString(),
          extractTitleFromFirstLine.toString(),
          extractSnippetFromContent.toString(),
          extractSearchExcerpt.toString(),
          `self.onmessage = function(e) {
            const msg = e.data || {};
            const items = Array.isArray(msg.items) ? msg.items : [];
            const results = new Array(items.length);
            for (let i = 0; i < items.length; i++) {
              const it = items[i];
              const text = String(it.text == null ? "" : it.text);
              const title = String(it.name || "").trim() || extractTitleFromFirstLine(text) || "New Note";
              results[i] = {
                idx: it.idx,
                size: utf8ByteLength(text),
                hash: computeFastHash(text),
                title: title,
                snippet: extractSnippetFromContent(text, title),
                searchText: (title + "\\n" + extractSearchExcerpt(text, 4000)).toLowerCase()
              };
            }
            self.postMessage({ jobId: msg.jobId, results: results });
          };`
        ].join("\n");
        const blob = new Blob([workerSource], { type: "application/javascript" });
        blobUrl = URL.createObjectURL(blob);
        worker = new Worker(blobUrl);
        worker.onmessage = function(e) {
          const data = e.data || {};
          const entry = pending.get(data.jobId);
          if (entry) {
            pending.delete(data.jobId);
            entry.resolve(data.results || []);
          }
        };
        worker.onerror = function(err) {
          for (const entry of pending.values()) {
            entry.reject(err);
          }
          pending.clear();
        };
      } catch (err) {
        if (blobUrl) { try { URL.revokeObjectURL(blobUrl); } catch (e) {} }
        return null;
      }

      return {
        processBatch(items) {
          return new Promise((resolve, reject) => {
            const jobId = ++seq;
            pending.set(jobId, { resolve, reject });
            try {
              worker.postMessage({ jobId, items });
            } catch (err) {
              pending.delete(jobId);
              reject(err);
            }
          });
        },
        terminate() {
          for (const entry of pending.values()) {
            entry.reject(new Error("Import worker terminated"));
          }
          pending.clear();
          if (worker) { try { worker.terminate(); } catch (e) {} worker = null; }
          if (blobUrl) { try { URL.revokeObjectURL(blobUrl); } catch (e) {} blobUrl = null; }
        }
      };
    }

    function computeImportMetaFallback(items) {
      return items.map(it => {
        const text = String(it.text == null ? "" : it.text);
        const title = String(it.name || "").trim() || extractTitleFromFirstLine(text) || DEFAULT_NOTE_TITLE;
        return {
          idx: it.idx,
          size: utf8ByteLength(text),
          hash: computeFastHash(text),
          title,
          snippet: extractSnippetFromContent(text, title),
          searchText: (title + "\n" + extractSearchExcerpt(text, 4000)).toLowerCase()
        };
      });
    }

    function normalizeRelativeDirectoryPath(rawRelPath) {
      if (!rawRelPath || typeof rawRelPath !== "string") return "";
      const cleaned = rawRelPath.replace(/\\/g, "/").replace(/^\/+/, "");
      const slashIdx = cleaned.lastIndexOf("/");
      if (slashIdx <= 0) return "";
      const dirPart = cleaned.slice(0, slashIdx)
        .split("/")
        .map(seg => seg.trim())
        .filter(seg => seg && seg !== "." && seg !== "..")
        .join("/");
      return dirPart;
    }

    function resolveSubfolderIdForRelativePath(relativePath, fallbackFolderId, folderPathCache, autoCreatedFolderIds) {
      const dirPath = normalizeRelativeDirectoryPath(relativePath);
      if (!dirPath) return fallbackFolderId;
      const cacheKey = dirPath.toLowerCase();
      if (folderPathCache.has(cacheKey)) return folderPathCache.get(cacheKey);

      const existing = workspaceState.folders.find(f => (f.name || "").toLowerCase() === cacheKey);
      if (existing) {
        folderPathCache.set(cacheKey, existing.id);
        return existing.id;
      }

      // Link parentId if an ancestor folder already exists
      let parentId = null;
      const lastSlash = dirPath.lastIndexOf("/");
      if (lastSlash > 0) {
        const parentPath = dirPath.slice(0, lastSlash).toLowerCase();
        if (folderPathCache.has(parentPath)) {
          parentId = folderPathCache.get(parentPath);
        } else {
          const parentFolder = workspaceState.folders.find(f => (f.name || "").toLowerCase() === parentPath);
          if (parentFolder) parentId = parentFolder.id;
        }
      }

      const now = Date.now();
      const folder = {
        id: generateId("fld"),
        name: dirPath,
        order: workspaceState.folders.length,
        parentId,
        createdAt: now,
        updatedAt: now
      };
      workspaceState.folders.push(folder);
      folderPathCache.set(cacheKey, folder.id);
      autoCreatedFolderIds.add(folder.id);
      return folder.id;
    }

    async function readDirectoryEntryRecursive(entry, prefix = "", out = []) {
      if (!entry) return out;
      if (entry.isFile) {
        const file = await new Promise((resolve) => {
          try {
            entry.file(f => resolve(f), () => resolve(null));
          } catch (e) {
            resolve(null);
          }
        });
        if (file) {
          const relPath = prefix ? `${prefix}/${file.name}` : file.name;
          out.push({ file, relativePath: relPath });
        }
        return out;
      }
      if (entry.isDirectory && typeof entry.createReader === "function") {
        const reader = entry.createReader();
        const dirPrefix = prefix ? `${prefix}/${entry.name}` : entry.name;
        const readBatch = () => new Promise((resolve) => {
          try {
            reader.readEntries(entries => resolve(Array.from(entries || [])), () => resolve([]));
          } catch (e) {
            resolve([]);
          }
        });
        while (true) {
          const children = await readBatch();
          if (!children || children.length === 0) break;
          for (const child of children) {
            await readDirectoryEntryRecursive(child, dirPrefix, out);
          }
        }
      }
      return out;
    }

    async function collectDroppedFileEntries(dataTransfer) {
      if (!dataTransfer) return [];
      // Snapshot FileList synchronously before any await clears DataTransfer in Chromium/WebKit
      const rawFiles = Array.from(dataTransfer.files || []).filter(Boolean);
      const items = dataTransfer.items ? Array.from(dataTransfer.items) : [];
      const rootEntries = [];
      const droppedHandlePromises = [];
      for (const item of items) {
        if (item && typeof item.webkitGetAsEntry === "function") {
          try {
            const entry = item.webkitGetAsEntry();
            if (entry) rootEntries.push(entry);
          } catch (e) {}
        }
        if (item && typeof item.getAsFileSystemHandle === "function") {
          droppedHandlePromises.push(item.getAsFileSystemHandle().catch(() => null));
        } else {
          droppedHandlePromises.push(null);
        }
      }
      if (rootEntries.length > 0 && rootEntries.some(ent => ent.isDirectory)) {
        const collected = [];
        for (const ent of rootEntries) {
          await readDirectoryEntryRecursive(ent, "", collected);
        }
        if (collected.length > 0) return collected;
      }
      return rawFiles.map((file, idx) => ({
        file,
        relativePath: typeof file.webkitRelativePath === "string" ? file.webkitRelativePath : "",
        handlePromise: droppedHandlePromises[idx] || null
      }));
    }

    function triggerFolderImport() {
      closeMoreMenu();
      const folderInput = document.getElementById("folderInput");
      if (folderInput && typeof folderInput.click === "function") {
        folderInput.value = "";
        folderInput.click();
      } else {
        showToast("⚠️ Folder import is not supported in this browser; drop a folder or select .md files.", 4000);
      }
    }

    function normalizeImportLookupKey(value) {
      return String(value || "").trim().replace(/\\/g, "/").replace(/^\/+|\/+$/g, "").toLowerCase();
    }

    function findExistingImportedNote(folderId, item, extraNotes = null) {
      if (!folderId || !item) return null;
      const cleanPathKey = normalizeImportLookupKey(item.relativePath || "");
      const cleanNameKey = normalizeImportLookupKey(item.name || "");
      const pools = Array.isArray(extraNotes) && extraNotes.length > 0
        ? [extraNotes, workspaceState.notes]
        : [workspaceState.notes];
      for (let p = 0; p < pools.length; p++) {
        const list = pools[p];
        for (let i = 0; i < list.length; i++) {
          const n = list[i];
          if (!n || n.folderId !== folderId) continue;
          if (cleanPathKey && n.sourcePath && normalizeImportLookupKey(n.sourcePath) === cleanPathKey) {
            return n;
          }
          if (cleanNameKey) {
            const srcNameKey = normalizeImportLookupKey(n.sourceFileName || "");
            const titleKey = n.kind === "markdown-file" ? normalizeImportLookupKey(n.title || "") : "";
            if (srcNameKey === cleanNameKey || titleKey === cleanNameKey) {
              return n;
            }
          }
        }
      }
      return null;
    }

    async function importMarkdownFiles(fileList, targetSpec) {
      if (typeof document !== "undefined" && document.body && typeof document.body.setAttribute === "function") {
        document.body.setAttribute("data-importing", "true");
      }
      const control = { cancelled: false };
      activeImportControl = control;
      let workerClient = null;
      const rawInputs = Array.from(fileList || []).filter(Boolean);
      const entries = rawInputs.map(entry => {
        if (entry && entry.file && (typeof entry.relativePath === "string" || entry.handle || entry.handlePromise)) {
          return {
            file: entry.file,
            relativePath: typeof entry.relativePath === "string" ? entry.relativePath : "",
            handle: entry.handle || null,
            handlePromise: entry.handlePromise || null
          };
        }
        return {
          file: entry,
          relativePath: entry && typeof entry.webkitRelativePath === "string" ? entry.webkitRelativePath : "",
          handle: null,
          handlePromise: null
        };
      });
      const totalFiles = entries.length;
      let totalBytes = 0;
      for (let i = 0; i < entries.length; i++) {
        totalBytes += Number(entries[i].file && entries[i].file.size) || 0;
      }
      const showProgress = totalFiles >= 2 || totalBytes >= 262144;

      try {
        if (totalFiles === 0) return [];

        flushActiveNoteSave();
        const prevFolderIds = new Set(workspaceState.folders.map(f => f.id));
        const prevActiveFolderId = workspaceState.activeFolderId;
        const prevActiveNoteId = workspaceState.activeNoteId;
        const hasRelativeDirs = entries.some(e => Boolean(normalizeRelativeDirectoryPath(e.relativePath)));
        let fallbackFolderId = null;
        const autoCreatedFolderIds = new Set();
        const folderPathCache = new Map();
        const touchedFolderIds = new Set();

        const getFallbackFolderId = () => {
          if (fallbackFolderId) return fallbackFolderId;
          fallbackFolderId = resolveTargetFolderId(targetSpec);
          if (!prevFolderIds.has(fallbackFolderId)) {
            autoCreatedFolderIds.add(fallbackFolderId);
          }
          return fallbackFolderId;
        };

        const folderNextOrder = new Map();
        const getNextOrderForFolder = (fid) => {
          if (!folderNextOrder.has(fid)) {
            let count = 0;
            for (let i = 0; i < workspaceState.notes.length; i++) {
              if (workspaceState.notes[i].folderId === fid) count++;
            }
            folderNextOrder.set(fid, count);
          }
          const ord = folderNextOrder.get(fid);
          folderNextOrder.set(fid, ord + 1);
          return ord;
        };

        const IMPORT_CONCURRENCY = 4;
        const IDB_BATCH_SIZE = 50;
        const created = [];
        const updatedIds = new Set();
        let createdCount = 0;
        let updatedCount = 0;
        const failedQuotaFiles = [];
        let rejectedCount = 0;
        let processedFiles = 0;
        let processedBytes = 0;
        let validSeenCount = 0;
        let lastCreatedNoteId = null;
        let lastCreatedText = "";
        let lastProgressAt = 0;

        const maybePaintProgress = (force = false) => {
          if (!showProgress) return;
          const now = Date.now();
          if (force || now - lastProgressAt >= 40) {
            lastProgressAt = now;
            updateImportProgressUi(true, processedFiles, totalFiles, processedBytes, totalBytes);
          }
        };

        maybePaintProgress(true);
        if (isIdbActive() && totalFiles >= 2) {
          workerClient = createImportWorkerClient();
        }

        const readChunkConcurrent = async (chunkEntries) => {
          const results = new Array(chunkEntries.length);
          let cursor = 0;
          const workerCount = Math.min(IMPORT_CONCURRENCY, chunkEntries.length);
          const runners = [];
          for (let w = 0; w < workerCount; w++) {
            runners.push((async () => {
              while (!control.cancelled) {
                const idx = cursor++;
                if (idx >= chunkEntries.length) break;
                const entry = chunkEntries[idx];
                const file = entry.file;
                const fSize = Number(file && file.size) || 0;
                if (!isSupportedMarkdownFile(file)) {
                  rejectedCount++;
                  processedFiles++;
                  processedBytes += fSize;
                  results[idx] = null;
                  maybePaintProgress(false);
                  continue;
                }
                try {
                  const [text, resolvedHandle] = await Promise.all([
                    readFileTextSafe(file),
                    entry.handlePromise ? entry.handlePromise : Promise.resolve(entry.handle || null)
                  ]);
                  const fileHandle = resolvedHandle && resolvedHandle.kind === "file" ? resolvedHandle : null;
                  processedFiles++;
                  processedBytes += fSize || (text ? text.length : 0);
                  if (text === null) {
                    rejectedCount++;
                    results[idx] = null;
                  } else {
                    results[idx] = {
                      name: String(file.name || "document.md").trim() || "document.md",
                      relativePath: entry.relativePath,
                      handle: fileHandle,
                      text
                    };
                  }
                } catch (e) {
                  rejectedCount++;
                  processedFiles++;
                  processedBytes += fSize;
                  results[idx] = null;
                }
                maybePaintProgress(false);
              }
            })());
          }
          await Promise.all(runners);
          return results.filter(Boolean);
        };

        for (let offset = 0; offset < totalFiles; offset += IDB_BATCH_SIZE) {
          if (control.cancelled) break;
          const chunk = entries.slice(offset, offset + IDB_BATCH_SIZE);
          const validChunk = await readChunkConcurrent(chunk);
          if (validChunk.length === 0) {
            if (showProgress && !control.cancelled) {
              await new Promise(r => setTimeout(r, 0));
            }
            continue;
          }
          validSeenCount += validChunk.length;

          if (isIdbActive()) {
            const metaInputs = validChunk.map((item, idx) => ({ idx, name: item.name, text: item.text }));
            let computedMetas;
            if (workerClient) {
              try {
                computedMetas = await workerClient.processBatch(metaInputs);
              } catch (wErr) {
                workerClient.terminate();
                workerClient = null;
                computedMetas = computeImportMetaFallback(metaInputs);
              }
            } else {
              computedMetas = computeImportMetaFallback(metaInputs);
            }

            const nowBatch = Date.now();
            const batchEntries = [];
            const batchTouchedNotes = [];
            for (let i = 0; i < validChunk.length; i++) {
              const item = validChunk[i];
              const m = computedMetas[i] || computeImportMetaFallback([metaInputs[i]])[0];
              const targetFid = hasRelativeDirs && normalizeRelativeDirectoryPath(item.relativePath)
                ? resolveSubfolderIdForRelativePath(item.relativePath, null, folderPathCache, autoCreatedFolderIds)
                : getFallbackFolderId();
              touchedFolderIds.add(targetFid);
              const existing = findExistingImportedNote(targetFid, item, batchTouchedNotes);
              if (existing) {
                const updatedNote = {
                  ...existing,
                  title: item.name,
                  titleManual: true,
                  kind: "markdown-file",
                  sourceFileName: item.name,
                  sourcePath: item.relativePath || existing.sourcePath || "",
                  updatedAt: Math.max(nowBatch, (existing.updatedAt || 0) + 1),
                  size: m.size,
                  hash: m.hash,
                  snippet: m.snippet,
                  searchText: m.searchText
                };
                const existingBatchEntry = batchEntries.find(e => e.note.id === existing.id);
                if (existingBatchEntry) {
                  existingBatchEntry.note = updatedNote;
                  existingBatchEntry.content = item.text;
                  if (item.handle) existingBatchEntry.handle = item.handle;
                  const idxInTouched = batchTouchedNotes.findIndex(n => n.id === existing.id);
                  if (idxInTouched !== -1) batchTouchedNotes[idxInTouched] = updatedNote;
                } else {
                  batchEntries.push({
                    note: updatedNote,
                    content: item.text,
                    handle: item.handle || null,
                    isUpdate: true,
                    targetExisting: existing
                  });
                  batchTouchedNotes.push(updatedNote);
                }
              } else {
                const note = {
                  id: generateId("nte"),
                  folderId: targetFid,
                  title: item.name,
                  titleManual: true,
                  kind: "markdown-file",
                  sourceFileName: item.name,
                  order: getNextOrderForFolder(targetFid),
                  createdAt: nowBatch,
                  updatedAt: nowBatch,
                  size: m.size,
                  hash: m.hash,
                  snippet: m.snippet,
                  searchText: m.searchText
                };
                if (item.relativePath) note.sourcePath = item.relativePath;
                batchEntries.push({
                  note,
                  content: item.text,
                  handle: item.handle || null,
                  isUpdate: false,
                  targetExisting: null
                });
                batchTouchedNotes.push(note);
              }
            }

            const applyCommittedBatchEntry = (entry) => {
              if (entry.isUpdate && entry.targetExisting) {
                Object.assign(entry.targetExisting, entry.note);
                noteSummaryCache.delete(entry.note.id);
                cacheNoteContent(entry.note.id, entry.content);
                updatedIds.add(entry.note.id);
                updatedCount++;
              } else {
                workspaceState.notes.push(entry.note);
                createdCount++;
              }
              savedNoteSignatures.set(entry.note.id, { hash: entry.note.hash, size: entry.note.size });
              volatileNoteContents.delete(entry.note.id);
              if (entry.handle) {
                bindNoteFileHandle(entry.note.id, entry.handle, entry.note.title);
              }
              created.push({ ...entry.note });
              lastCreatedNoteId = entry.note.id;
              lastCreatedText = entry.content;
            };

            try {
              await clarityDb.putNotesAndContentsBatch(batchEntries.map(e => ({ note: e.note, content: e.content })));
              for (let i = 0; i < batchEntries.length; i++) {
                applyCommittedBatchEntry(batchEntries[i]);
              }
            } catch (err) {
              lastStorageError = err;
              if (isQuotaExceededError(err)) notifyStorageQuotaOnce();
              for (let i = 0; i < batchEntries.length; i++) {
                const entry = batchEntries[i];
                try {
                  await clarityDb.putNoteAndContent(entry.note, entry.content);
                  applyCommittedBatchEntry(entry);
                } catch (itemErr) {
                  lastStorageError = itemErr;
                  if (isQuotaExceededError(itemErr)) notifyStorageQuotaOnce();
                  failedQuotaFiles.push(entry.note.title);
                }
              }
            }
          } else {
            for (let i = 0; i < validChunk.length; i++) {
              if (control.cancelled) break;
              const item = validChunk[i];
              const targetFid = hasRelativeDirs && normalizeRelativeDirectoryPath(item.relativePath)
                ? resolveSubfolderIdForRelativePath(item.relativePath, null, folderPathCache, autoCreatedFolderIds)
                : getFallbackFolderId();
              touchedFolderIds.add(targetFid);
              const existing = findExistingImportedNote(targetFid, item);
              if (existing) {
                const savedOk = safeSetStorage(NOTE_CONTENT_PREFIX + existing.id, item.text);
                if (!savedOk) {
                  if (isQuotaExceededError(lastStorageError)) notifyStorageQuotaOnce();
                  failedQuotaFiles.push(item.name);
                  continue;
                }
                existing.title = item.name;
                existing.titleManual = true;
                existing.kind = "markdown-file";
                existing.sourceFileName = item.name;
                if (item.relativePath) existing.sourcePath = item.relativePath;
                existing.updatedAt = Math.max(Date.now(), (existing.updatedAt || 0) + 1);
                enrichNoteMeta(existing, item.text);
                noteSummaryCache.delete(existing.id);
                cacheNoteContent(existing.id, item.text);
                savedNoteSignatures.set(existing.id, { hash: existing.hash, size: existing.size });
                volatileNoteContents.delete(existing.id);
                if (existing.id === workspaceState.activeNoteId) {
                  mirrorLegacyText(item.text);
                }
                saveWorkspaceIndex();
                if (item.handle) {
                  bindNoteFileHandle(existing.id, item.handle, existing.title);
                }
                updatedIds.add(existing.id);
                updatedCount++;
                created.push({ ...existing });
                lastCreatedNoteId = existing.id;
                lastCreatedText = item.text;
              } else {
                const note = createNote(targetFid, {
                  title: item.name,
                  content: item.text,
                  kind: "markdown-file",
                  sourceFileName: item.name,
                  sourcePath: item.relativePath || "",
                  select: false,
                  rollbackOnStorageFailure: true
                });
                if (note) {
                  if (item.handle) {
                    bindNoteFileHandle(note.id, item.handle, note.title);
                  }
                  createdCount++;
                  created.push(note);
                  lastCreatedNoteId = note.id;
                  lastCreatedText = item.text;
                } else {
                  failedQuotaFiles.push(item.name);
                }
              }
            }
          }

          maybePaintProgress(true);
          if (offset + IDB_BATCH_SIZE < totalFiles && !control.cancelled) {
            await new Promise(r => setTimeout(r, 0));
          }
        }

        if (validSeenCount === 0 && !control.cancelled) {
          if (autoCreatedFolderIds.size > 0) {
            workspaceState.folders = workspaceState.folders.filter(f => !autoCreatedFolderIds.has(f.id));
            workspaceState.activeFolderId = prevActiveFolderId;
            workspaceState.activeNoteId = prevActiveNoteId;
            reindexFolders();
            saveWorkspaceIndex();
          }
          showToast("⚠️ Unsupported or binary file. Please choose .md, .markdown, or .txt files.", 3500);
          return [];
        }

        if (created.length === 0) {
          if (autoCreatedFolderIds.size > 0) {
            workspaceState.folders = workspaceState.folders.filter(f => !autoCreatedFolderIds.has(f.id));
            workspaceState.activeFolderId = prevActiveFolderId;
            workspaceState.activeNoteId = prevActiveNoteId;
            reindexFolders();
            saveWorkspaceIndex();
          }
          syncWorkspaceView();
          if (control.cancelled) {
            showToast("Import cancelled.", 3000);
            return [];
          }
          storageWarned = true;
          const failedLabel = failedQuotaFiles.length === 1
            ? failedQuotaFiles[0]
            : `${failedQuotaFiles.length} file(s) (${failedQuotaFiles.slice(0, 2).join(", ")}${failedQuotaFiles.length > 2 ? ", …" : ""})`;
          showToast(`⚠️ Storage quota exceeded — could not import ${failedLabel}.`, 5000);
          return [];
        }

        // Remove any auto-created folders that ended up with 0 notes (e.g., partial quota failure or cancel)
        if (autoCreatedFolderIds.size > 0) {
          const populatedFolderIds = new Set(workspaceState.notes.map(n => n.folderId));
          workspaceState.folders = workspaceState.folders.filter(f => !autoCreatedFolderIds.has(f.id) || populatedFolderIds.has(f.id));
          reindexFolders();
        }

        if (isIdbActive()) {
          for (const fid of touchedFolderIds) {
            reindexFolderNotes(fid);
          }
          if (workspaceState.activeFolderId === null && created[0]) {
            workspaceState.activeFolderId = created[0].folderId;
          }
          await clarityDb.putMeta(buildWorkspaceMetaRecord()).catch(err => {
            lastStorageError = err;
            if (isQuotaExceededError(err)) notifyStorageQuotaOnce();
          });
          if (lastCreatedNoteId) {
            cacheNoteContent(lastCreatedNoteId, lastCreatedText);
          }
        }

        setEditorLayout("reader", { persist: true, syncButtons: false });

        if (workspaceState.activeNoteId && updatedIds.has(workspaceState.activeNoteId)) {
          const freshActiveText = getNoteContent(workspaceState.activeNoteId);
          if (input) input.value = freshActiveText;
          activeEditVersion++;
          activeSavedVersion = activeEditVersion;
          pendingMetaSaveVersion = 0;
          hasPendingInputSave = false;
        }

        const lastCreated = created[created.length - 1];
        if (lastCreated) {
          await selectNote(lastCreated.id);
        }

        if (control.cancelled) {
          showToast(`Import cancelled — saved ${created.length} of ${totalFiles} files.`, 4500);
        } else if (failedQuotaFiles.length > 0) {
          storageWarned = true;
          const failedLabel = failedQuotaFiles.length === 1
            ? failedQuotaFiles[0]
            : `${failedQuotaFiles.length} file(s) (${failedQuotaFiles.slice(0, 2).join(", ")}${failedQuotaFiles.length > 2 ? ", …" : ""})`;
          const skippedNote = rejectedCount > 0 ? `; skipped ${rejectedCount} unsupported` : "";
          showToast(`⚠️ Imported ${created.length} file(s); storage quota exceeded — could not import ${failedLabel}${skippedNote}.`, 5000);
        } else if (lastCreated && volatileNoteContents.has(lastCreated.id)) {
          storageWarned = true;
          showToast("⚠️ Imported in memory only — browser storage quota exceeded; export notes before closing.", 5000);
        } else if (updatedCount > 0 && createdCount === 0 && rejectedCount === 0) {
          showToast(updatedCount === 1 ? `✓ Updated ${created[0].title}` : `✓ Updated ${updatedCount} existing files.`, 3500);
        } else if (created.length === 1 && rejectedCount === 0) {
          showToast(`✓ Imported ${created[0].title}`, 3500);
        } else if (rejectedCount === 0) {
          showToast(`✓ Imported ${created.length} files.`, 3500);
        } else {
          showToast(`✓ Imported ${created.length} file(s); skipped ${rejectedCount} unsupported file(s).`, 4000);
        }
        return created;
      } finally {
        if (workerClient) {
          workerClient.terminate();
          workerClient = null;
        }
        if (activeImportControl === control) {
          activeImportControl = null;
        }
        updateImportProgressUi(false);
        importCompletionSeq++;
        if (typeof document !== "undefined" && document.body) {
          if (typeof document.body.removeAttribute === "function") {
            document.body.removeAttribute("data-importing");
          }
          if (typeof document.body.setAttribute === "function") {
            document.body.setAttribute("data-import-seq", String(importCompletionSeq));
          }
        }
      }
    }

    async function loadMarkdownFile(file, targetSpec) {
      if (!file) return [];
      return importMarkdownFiles([file], targetSpec || null);
    }



    let resetDropOverlayState = null;

    function setupFileIngestion() {
      const fileInput = document.getElementById("fileInput");
      if (fileInput && fileInput.addEventListener) {
        fileInput.addEventListener("change", async function() {
          const files = Array.from(this.files || []);
          const target = pendingImportContext;
          pendingImportContext = null;
          this.value = "";
          if (files.length > 0) {
            await importMarkdownFiles(files, target);
          }
        });
        fileInput.addEventListener("cancel", () => {
          pendingImportContext = null;
        });
      }

      const folderInput = document.getElementById("folderInput");
      if (folderInput && folderInput.addEventListener) {
        folderInput.addEventListener("change", async function() {
          const files = Array.from(this.files || []);
          this.value = "";
          if (files.length > 0) {
            await importMarkdownFiles(files, null);
          }
        });
      }

      const dropOverlay = document.getElementById("dropOverlay");
      if (typeof window === "undefined" || !window || !window.addEventListener || !dropOverlay) return;
      let dragDepth = 0;
      resetDropOverlayState = () => {
        dragDepth = 0;
        if (dropOverlay && dropOverlay.classList) {
          dropOverlay.classList.remove("active");
        }
      };

      window.addEventListener("dragenter", e => {
        if (isInternalNoteDragEvent(e)) return;
        if (e.dataTransfer && Array.from(e.dataTransfer.types || []).includes("Files")) {
          e.preventDefault();
          dragDepth += 1;
          dropOverlay.classList.add("active");
        }
      });

      window.addEventListener("dragover", e => {
        if (isInternalNoteDragEvent(e)) {
          e.preventDefault();
          if (e.dataTransfer) e.dataTransfer.dropEffect = "move";
          return;
        }
        if (e.dataTransfer && Array.from(e.dataTransfer.types || []).includes("Files")) {
          e.preventDefault();
          e.dataTransfer.dropEffect = "copy";
        }
      });

      window.addEventListener("dragleave", () => {
        dragDepth = Math.max(0, dragDepth - 1);
        if (dragDepth === 0) dropOverlay.classList.remove("active");
      });

      window.addEventListener("drop", async e => {
        if (isInternalNoteDragEvent(e)) {
          e.preventDefault();
          draggingNoteId = null;
          clearNoteDragClasses();
          return;
        }
        if (!e.dataTransfer || !Array.from(e.dataTransfer.types || []).includes("Files")) {
          dragDepth = 0;
          dropOverlay.classList.remove("active");
          return;
        }
        e.preventDefault();
        dragDepth = 0;
        dropOverlay.classList.remove("active");
        const droppedEntries = await collectDroppedFileEntries(e.dataTransfer);
        if (droppedEntries.length > 0) {
          if (typeof tryHandleDroppedSuggestionFiles === "function") {
            const handled = await tryHandleDroppedSuggestionFiles(droppedEntries);
            if (handled) return;
          }
          await importMarkdownFiles(droppedEntries, null);
        }
      });
    }
    setupFileIngestion();

    // In-Preview Search (State 5: Match / No Results)
    let findMatches = [];
    let findCurrentIdx = -1;

    function clearFindMarks() {
      findMatches = [];
      findCurrentIdx = -1;
      if (!preview || !preview.querySelectorAll) return;
      const marks = preview.querySelectorAll("mark.find-match");
      if (!marks.length) return;
      marks.forEach(mark => {
        const parent = mark.parentNode;
        if (parent) {
          parent.replaceChild(document.createTextNode(mark.textContent || ""), mark);
          parent.normalize();
        }
      });
    }

    function updateFindCounter() {
      const countEl = document.getElementById("findCount");
      const prevBtn = document.getElementById("findPrevBtn");
      const nextBtn = document.getElementById("findNextBtn");
      const query = (document.getElementById("findInput")?.value || "").trim();
      const hasQuery = Boolean(query);
      const hasMatches = hasQuery && findMatches.length > 0;
      if (prevBtn && typeof prevBtn.hidden === "boolean") {
        prevBtn.hidden = !hasMatches;
        if (prevBtn.style) prevBtn.style.display = hasMatches ? "" : "none";
      }
      if (nextBtn && typeof nextBtn.hidden === "boolean") {
        nextBtn.hidden = !hasMatches;
        if (nextBtn.style) nextBtn.style.display = hasMatches ? "" : "none";
      }
      if (!countEl) return;
      if (!hasQuery) {
        countEl.textContent = "0/0";
        if (typeof countEl.hidden === "boolean") countEl.hidden = true;
        if (countEl.style) countEl.style.display = "none";
        if (countEl.classList) countEl.classList.remove("none");
        return;
      }
      if (typeof countEl.hidden === "boolean") countEl.hidden = false;
      if (countEl.style) countEl.style.display = "";
      if (findMatches.length === 0) {
        countEl.textContent = "0/0";
        if (countEl.classList) countEl.classList.add("none");
      } else {
        countEl.textContent = `${findCurrentIdx + 1}/${findMatches.length}`;
        if (countEl.classList) countEl.classList.remove("none");
      }
    }

    function foldFlexibleChar(ch) {
      switch (ch) {
        case "İ": case "I": case "ı": case "i": return "i";
        case "Ş": case "ş": return "s";
        case "Ğ": case "ğ": return "g";
        case "Ü": case "ü": return "u";
        case "Ö": case "ö": return "o";
        case "Ç": case "ç": return "c";
        case "Ä": case "ä": return "a";
        case "ß": case "ẞ": return "ss";
        default: {
          const code = ch.charCodeAt(0);
          if (code >= 65 && code <= 90) return String.fromCharCode(code + 32);
          if ((code >= 97 && code <= 122) || (code >= 48 && code <= 57)) return ch;
          return ch.toLowerCase().normalize("NFD").replace(/[\u0300-\u036f]/g, "");
        }
      }
    }

    function isFlexibleIntraWordJoiner(ch) {
      return ch === "-" || ch === "\u2010" || ch === "\u2011" || ch === "\u2012" ||
             ch === "\u2013" || ch === "\u2014" || ch === "\u2212" ||
             ch === "_" || ch === "/" || ch === "\\" || ch === "\u00b7" ||
             ch === "'" || ch === "\u2019";
    }

    function isFlexibleAlnumChar(ch) {
      return /[\p{L}\p{N}]/u.test(ch);
    }

    function tokenizeFlexibleQuery(query) {
      const tokens = [];
      let cur = "";
      for (const ch of String(query || "")) {
        if (/[\u0300-\u036f]/.test(ch)) continue;
        if (isFlexibleAlnumChar(ch)) {
          cur += foldFlexibleChar(ch);
        } else if (cur.length > 0) {
          tokens.push(cur);
          cur = "";
        }
      }
      if (cur.length > 0) tokens.push(cur);
      return tokens;
    }

    function findFlexibleMatchRanges(text, query) {
      const str = String(text || "");
      const q = String(query || "");
      if (!str || !q) return [];

      const tokens = tokenizeFlexibleQuery(q);
      if (tokens.length === 0) {
        const trimmed = q.trim();
        if (!trimmed) return [];
        const out = [];
        let pos = 0;
        let idx = str.indexOf(q, pos);
        while (idx !== -1) {
          out.push({ start: idx, end: idx + q.length });
          pos = idx + Math.max(q.length, 1);
          idx = str.indexOf(q, pos);
        }
        return out;
      }

      const units = [];
      let lastWasSpace = true;
      let i = 0;
      while (i < str.length) {
        const cp = str.codePointAt(i);
        const charLen = cp > 0xffff ? 2 : 1;
        const ch = str.slice(i, i + charLen);
        const start = i;
        const end = i + charLen;
        i = end;

        if (/^[\u0300-\u036f]$/.test(ch)) {
          if (units.length > 0 && !units[units.length - 1].isSpace) {
            units[units.length - 1].end = end;
          }
          continue;
        }
        if (isFlexibleAlnumChar(ch)) {
          const folded = foldFlexibleChar(ch);
          for (let k = 0; k < folded.length; k++) {
            units.push({ ch: folded[k], start, end, isSpace: false });
          }
          lastWasSpace = false;
        } else if (isFlexibleIntraWordJoiner(ch)) {
          continue;
        } else if (!lastWasSpace) {
          units.push({ ch: " ", start, end, isSpace: true });
          lastWasSpace = true;
        }
      }

      const ranges = [];
      const uLen = units.length;
      let u = 0;
      while (u < uLen) {
        if (units[u].isSpace) { u++; continue; }
        let cursor = u;
        let lastMatched = u;
        let ok = true;
        for (let t = 0; t < tokens.length; t++) {
          if (t > 0 && cursor < uLen && units[cursor].isSpace) {
            cursor++;
          }
          const tok = tokens[t];
          if (cursor + tok.length > uLen) { ok = false; break; }
          for (let c = 0; c < tok.length; c++) {
            const unit = units[cursor];
            if (unit.isSpace || unit.ch !== tok[c]) { ok = false; break; }
            lastMatched = cursor;
            cursor++;
          }
          if (!ok) break;
        }
        if (ok) {
          const mStart = units[u].start;
          const mEnd = units[lastMatched].end;
          if (mEnd > mStart) ranges.push({ start: mStart, end: mEnd });
          u = lastMatched + 1;
        } else {
          u++;
        }
      }
      return ranges;
    }

    function highlightCurrentFindMatch(shouldScroll = true) {
      findMatches.forEach((m, i) => m.classList.toggle("current", i === findCurrentIdx));
      const active = findMatches[findCurrentIdx];
      if (shouldScroll && active) {
        scrollElementInPreview(active, "center", false);
      }
      updateFindCounter();
    }

    function stepFindMatch(delta) {
      if (!findMatches.length) return;
      findCurrentIdx = (findCurrentIdx + delta + findMatches.length) % findMatches.length;
      highlightCurrentFindMatch(true);
    }

    function runFindInPreview(query, shouldScroll = true) {
      clearFindMarks();
      const q = (query || "").trim();
      if (!q || typeof document.createTreeWalker !== "function") {
        updateFindCounter();
        return;
      }

      // Hydrate matching lazy offscreen blocks before walking preview text so Find covers the entire document
      if (currentDocBlocks.length > 0 && currentDocContent && preview && preview.children) {
        let hasLazy = false;
        for (let i = 0; i < currentDocBlocks.length; i++) {
          const el = preview.children[i];
          if (el && el.getAttribute && el.getAttribute("data-hydrated") === "0") { hasLazy = true; break; }
        }
        if (hasLazy) {
          const docLines = norm(currentDocContent).split("\n");
          const newlyHydrated = [];
          for (let i = 0; i < currentDocBlocks.length; i++) {
            const el = preview.children[i];
            if (!el || !el.getAttribute || el.getAttribute("data-hydrated") !== "0") continue;
            const meta = currentDocBlocks[i];
            const raw = typeof meta.raw === "string"
              ? meta.raw
              : docLines.slice(meta.startLine, meta.endLine + 1).join("\n");
            if (findFlexibleMatchRanges(raw, q).length > 0) {
              meta.raw = raw;
              const blkEl = ensureBlockHydratedSync(i, true);
              if (blkEl) newlyHydrated.push(blkEl);
            }
          }
          if (newlyHydrated.length > 0 && typeof scheduleBackgroundBlockEnhancement === "function") {
            scheduleBackgroundBlockEnhancement(newlyHydrated, renderSequence);
          }
        }
      }

      const nodesToSearch = [];
      const walker = document.createTreeWalker(preview, NodeFilter.SHOW_TEXT, {
        acceptNode(node) {
          if (!node.nodeValue || !node.nodeValue.trim()) return NodeFilter.FILTER_REJECT;
          const parent = node.parentElement;
          if (!parent) return NodeFilter.FILTER_REJECT;
          if (parent.closest("script, style, mjx-container, .mermaid-source, .heading-anchor, .math-copy-btn, .code-copy-btn, .mermaid-actions")) {
            return NodeFilter.FILTER_REJECT;
          }
          if (parent.closest("svg") && !parent.closest("foreignObject")) {
            return NodeFilter.FILTER_REJECT;
          }
          return NodeFilter.FILTER_ACCEPT;
        }
      });

      let n;
      while ((n = walker.nextNode())) {
        const ranges = findFlexibleMatchRanges(n.nodeValue, q);
        if (ranges.length > 0) nodesToSearch.push({ node: n, ranges });
      }

      nodesToSearch.forEach(({ node: textNode, ranges }) => {
        const text = textNode.nodeValue;
        const frag = document.createDocumentFragment();
        let lastIdx = 0;
        for (let r = 0; r < ranges.length; r++) {
          const { start, end } = ranges[r];
          if (start > lastIdx) frag.appendChild(document.createTextNode(text.slice(lastIdx, start)));
          const mark = document.createElement("mark");
          mark.className = "find-match";
          mark.textContent = text.slice(start, end);
          frag.appendChild(mark);
          findMatches.push(mark);
          lastIdx = end;
        }
        if (lastIdx < text.length) frag.appendChild(document.createTextNode(text.slice(lastIdx)));
        if (textNode.parentNode) textNode.parentNode.replaceChild(frag, textNode);
      });

      if (findMatches.length > 0) {
        findCurrentIdx = 0;
        highlightCurrentFindMatch(shouldScroll);
      } else {
        updateFindCounter();
      }
    }

    function toggleFindBar(force) {
      const bar = document.getElementById("findBar");
      const inputEl = document.getElementById("findInput");
      const btnEl = document.getElementById("findToggleBtn");
      if (!bar || !bar.classList) return;
      const open = force !== undefined ? force : !bar.classList.contains("open");
      bar.classList.toggle("open", open);
      if (btnEl && btnEl.classList) btnEl.classList.toggle("active", open);
      if (btnEl && typeof btnEl.setAttribute === "function") btnEl.setAttribute("aria-pressed", String(open));
      if (open && inputEl) {
        if (getEditorLayout() === "editor") {
          setEditorLayout("split", { persist: true, syncButtons: true });
        }
        inputEl.focus();
        if (typeof inputEl.select === "function") inputEl.select();
        if (inputEl.value) runFindInPreview(inputEl.value);
      } else {
        if (inputEl) inputEl.value = "";
        clearFindMarks();
        updateFindCounter();
      }
    }

    const findInputEl = document.getElementById("findInput");
    if (findInputEl && findInputEl.addEventListener) {
      findInputEl.addEventListener("input", function() {
        runFindInPreview(this.value);
      });
      findInputEl.addEventListener("keydown", function(e) {
        if (e.key === "Enter") {
          e.preventDefault();
          stepFindMatch(e.shiftKey ? -1 : 1);
        }
      });
    }

    // Preview Reading Progress, Back-to-Top & Outline Scroll-Spy
    function scrollPreviewTo(top, smooth = true) {
      if (!previewShell) return;
      const targetTop = Math.max(0, top);
      programmaticPreviewScrollUntil = smooth ? Date.now() + 1400 : 0;
      suppressScrollSync("preview", smooth ? 1400 : 250);
      if (typeof previewShell.scrollTo === "function") {
        previewShell.scrollTo({ top: targetTop, behavior: smooth ? "smooth" : "auto" });
      } else {
        previewShell.scrollTop = targetTop;
      }
    }

    function scrollElementInPreview(el, block = "start", smooth = true) {
      if (!el) return;
      if (!previewShell || typeof el.getBoundingClientRect !== "function" || typeof previewShell.getBoundingClientRect !== "function") {
        if (typeof el.scrollIntoView === "function") {
          programmaticPreviewScrollUntil = smooth ? Date.now() + 1200 : 0;
          suppressScrollSync("preview", smooth ? 1200 : 250);
          el.scrollIntoView({ behavior: smooth ? "smooth" : "auto", block });
        }
        return;
      }
      const shellRect = previewShell.getBoundingClientRect();
      const elRect = el.getBoundingClientRect();
      const currentTop = previewShell.scrollTop || 0;
      const offset = block === "center"
        ? (elRect.top - shellRect.top) - Math.max(0, (previewShell.clientHeight - elRect.height) / 2)
        : (elRect.top - shellRect.top) - 24;
      scrollPreviewTo(currentTop + offset, smooth);
    }

    function scrollToPreviewTop() {
      scrollPreviewTo(0, true);
      if (input && isSyncScrollEnabled() && (input.scrollTop || 0) > 0) {
        const wrapEl = document.getElementById("wrap");
        const isHidden = Boolean(wrapEl && wrapEl.classList && wrapEl.classList.contains("reading-only"));
        if (!isHidden && typeof input.scrollTo === "function") {
          programmaticInputScrollUntil = Date.now() + 1400;
          suppressScrollSync("both", 1400);
          input.scrollTo({ top: 0, behavior: "smooth" });
        } else {
          programmaticInputScrollUntil = 0;
          suppressScrollSync("input", 250);
          input.scrollTop = 0;
        }
      }
    }

    let scrollUiQueued = false;
    let lastScrollProgressText = "";
    let lastTopBtnVisible = null;
    function isOutlineHeadingVisible(el) {
      if (!el || el.isConnected === false || typeof el.getBoundingClientRect !== "function") {
        return false;
      }
      if (typeof el.getClientRects === "function" && el.getClientRects().length === 0) {
        return false;
      }
      let prev = el;
      let cur = el.parentNode;
      while (cur && cur !== preview && cur !== document && cur.nodeType !== 9) {
        const tag = (cur.tagName || "").toUpperCase();
        if (tag === "DETAILS") {
          const isOpen = Boolean(cur.open) || (typeof cur.hasAttribute === "function" && cur.hasAttribute("open"));
          const viaSummary = Boolean(prev && (prev.tagName || "").toUpperCase() === "SUMMARY" && prev.parentNode === cur);
          if (!isOpen && !viaSummary) {
            return false;
          }
        }
        prev = cur;
        cur = cur.parentNode;
      }
      return true;
    }

    function updatePreviewScrollUi() {
      if (scrollUiQueued || !previewShell || typeof previewShell.scrollHeight !== "number") return;
      scrollUiQueued = true;
      window.requestAnimationFrame(() => {
        scrollUiQueued = false;
        const scrollTop = previewShell.scrollTop;
        const maxScroll = previewShell.scrollHeight - previewShell.clientHeight;
        const ratio = maxScroll > 0 ? Math.min(1, Math.max(0, scrollTop / maxScroll)) : 0;
        const progressWidth = `${(ratio * 100).toFixed(1)}%`;
        const showTopBtn = scrollTop > 360;

        let nextActiveEntry = null;
        if (cachedOutlineEntries.length > 0 && previewShell.getBoundingClientRect) {
          const shellTop = previewShell.getBoundingClientRect().top;
          const thresholdTop = shellTop + 48;
          let lo = 0;
          let hi = cachedOutlineEntries.length - 1;
          let bestIdx = -1;
          while (lo <= hi) {
            const mid = (lo + hi) >> 1;
            let p = mid;
            while (p >= lo && !isOutlineHeadingVisible(cachedOutlineEntries[p].headingEl)) {
              p--;
            }
            if (p >= lo) {
              if (cachedOutlineEntries[p].headingEl.getBoundingClientRect().top <= thresholdTop) {
                bestIdx = p;
                lo = mid + 1;
              } else {
                hi = p - 1;
              }
            } else {
              p = mid + 1;
              while (p <= hi && !isOutlineHeadingVisible(cachedOutlineEntries[p].headingEl)) {
                p++;
              }
              if (p > hi) break;
              if (cachedOutlineEntries[p].headingEl.getBoundingClientRect().top <= thresholdTop) {
                bestIdx = p;
                lo = p + 1;
              } else {
                break;
              }
            }
          }
          if (bestIdx === -1) {
            for (let i = 0; i < cachedOutlineEntries.length; i++) {
              if (isOutlineHeadingVisible(cachedOutlineEntries[i].headingEl)) {
                bestIdx = i;
                break;
              }
            }
          }
          nextActiveEntry = bestIdx !== -1 ? (cachedOutlineEntries[bestIdx] || null) : null;
        }

        if (progressWidth !== lastScrollProgressText) {
          const bar = document.getElementById("readingProgress");
          if (bar && bar.style) bar.style.width = progressWidth;
          lastScrollProgressText = progressWidth;
        }

        if (showTopBtn !== lastTopBtnVisible) {
          const topBtn = document.getElementById("backToTopBtn");
          if (topBtn && topBtn.classList) topBtn.classList.toggle("visible", showTopBtn);
          lastTopBtnVisible = showTopBtn;
        }

        if (nextActiveEntry !== cachedOutlineActiveEntry) {
          if (cachedOutlineActiveEntry && cachedOutlineActiveEntry.linkEl && cachedOutlineActiveEntry.linkEl.classList) {
            cachedOutlineActiveEntry.linkEl.classList.remove("active");
          }
          if (nextActiveEntry && nextActiveEntry.linkEl && nextActiveEntry.linkEl.classList) {
            nextActiveEntry.linkEl.classList.add("active");
          }
          cachedOutlineActiveEntry = nextActiveEntry;
        }
      });
    }

    // Synchronized scrolling (with loop & render-clamp suppression)
    let isSyncing = false;
    let activeRenderCount = 0;
    let pendingRenderScrollTop = null;
    let programmaticPreviewScrollUntil = 0;
    let programmaticInputScrollUntil = 0;
    const syncSuppressUntil = { input: 0, preview: 0 };

    function suppressScrollSync(pane, durationMs = 150) {
      const until = Date.now() + durationMs;
      if (pane === "both") {
        syncSuppressUntil.input = Math.max(syncSuppressUntil.input, until);
        syncSuppressUntil.preview = Math.max(syncSuppressUntil.preview, until);
      } else if (pane === "input" || pane === "preview") {
        syncSuppressUntil[pane] = Math.max(syncSuppressUntil[pane], until);
      }
    }

    let syncScrollEnabled = true;

    function isSyncScrollEnabled() {
      const btn = document.getElementById("syncScroll");
      if (btn && typeof btn.checked === "boolean") return btn.checked;
      return syncScrollEnabled;
    }

    function toggleSyncScroll() {
      syncScrollEnabled = !isSyncScrollEnabled();
      const btn = document.getElementById("syncScroll");
      if (btn) {
        if (typeof btn.checked === "boolean") btn.checked = syncScrollEnabled;
        if (btn.classList && typeof btn.classList.toggle === "function") {
          btn.classList.toggle("active", syncScrollEnabled);
        }
        if (typeof btn.setAttribute === "function") {
          btn.setAttribute("aria-pressed", String(syncScrollEnabled));
        }
      }
      const valueEl = document.getElementById("syncScrollValue");
      if (valueEl) valueEl.textContent = syncScrollEnabled ? "On" : "Off";
      if (syncScrollEnabled) {
        programmaticPreviewScrollUntil = 0;
        programmaticInputScrollUntil = 0;
        syncSuppressUntil.input = 0;
        syncSuppressUntil.preview = 0;
      }
      showToast(syncScrollEnabled ? "Scroll sync enabled." : "Scroll sync paused.", 1800);
    }

    function syncScroll(source, target) {
      if (!isSyncScrollEnabled() || isSyncing) return;
      if (source === previewShell && (activeRenderCount > 0 || Date.now() < programmaticPreviewScrollUntil)) return;
      if (source === input && Date.now() < programmaticInputScrollUntil) return;
      const sourceKey = source === input ? "input" : "preview";
      const targetKey = target === input ? "input" : "preview";
      if (Date.now() < syncSuppressUntil[sourceKey]) return;

      isSyncing = true;
      window.requestAnimationFrame(() => {
        try {
          if (source === previewShell && (activeRenderCount > 0 || Date.now() < programmaticPreviewScrollUntil)) return;
          if (source === input && Date.now() < programmaticInputScrollUntil) return;
          if (Date.now() < syncSuppressUntil[sourceKey]) return;
          const maxS = source.scrollHeight - source.clientHeight;
          const maxT = target.scrollHeight - target.clientHeight;
          if (maxS > 0 && maxT > 0) {
            const nextTop = (source.scrollTop / maxS) * maxT;
            if (Math.abs(target.scrollTop - nextTop) >= 1) {
              suppressScrollSync(targetKey, 200);
              target.scrollTop = nextTop;
            }
          }
        } finally {
          isSyncing = false;
        }
      });
    }

    // Keyboard Shortcuts & Tab handling
    input.addEventListener("keydown", function(e) {
      if (e.key === "Tab") {
        e.preventDefault();
        const start = this.selectionStart;
        const end = this.selectionEnd;
        const val = this.value;

        if (e.shiftKey) {
          const lineStart = val.lastIndexOf("\n", start - 1) + 1;
          if (val.slice(lineStart, lineStart + 2) === "  ") {
            this.value = val.slice(0, lineStart) + val.slice(lineStart + 2);
            this.selectionStart = Math.max(lineStart, start - 2);
            this.selectionEnd = Math.max(lineStart, end - 2);
          }
        } else {
          this.value = val.substring(0, start) + "  " + val.substring(end);
          this.selectionStart = this.selectionEnd = start + 2;
        }
        scheduleActiveNoteSave(300);
        renderPreview();
        return;
      }

      if (e.ctrlKey || e.metaKey) {
        if (e.key === "s" || e.key === "S") {
          e.preventDefault();
          flushActiveNoteSave();
          const curNote = workspaceState && workspaceState.activeNoteId
            ? workspaceState.notes.find(n => n.id === workspaceState.activeNoteId)
            : null;
          if (curNote && curNote.needsSaveLocation && canPromptSaveLocation()) {
            void resolveDraftSaveLocationIfNeeded(curNote.id);
          } else if (!storageWarned) {
            showToast("✓ Note saved locally.");
          }
          return;
        }
        if (e.key === "Enter") {
          e.preventDefault();
          flushActiveNoteSave(true);
          renderPreview();
          return;
        }
        if (e.key === "b" || e.key === "B") {
          e.preventDefault();
          wrapSelection(this, "**", "**");
          return;
        }
        if (e.key === "i" || e.key === "I") {
          e.preventDefault();
          wrapSelection(this, "*", "*");
          return;
        }
        if (e.key === "m" || e.key === "M") {
          e.preventDefault();
          wrapSelection(this, "$", "$");
          return;
        }
      }
    });

    function wrapSelection(textarea, before, after) {
      const start = textarea.selectionStart;
      const end = textarea.selectionEnd;
      const val = textarea.value;
      const selected = val.substring(start, end);
      textarea.value = val.substring(0, start) + before + selected + after + val.substring(end);
      textarea.selectionStart = start + before.length;
      textarea.selectionEnd = end + before.length;
      scheduleActiveNoteSave(300);
      renderPreview();
    }

    function insertSnippet(snippet) {
      const start = input.selectionStart;
      const end = input.selectionEnd;
      const val = input.value;
      const before = val.substring(0, start);
      const after = val.substring(end);
      const padBefore = (before.length > 0 && !before.endsWith("\n\n")) ? (before.endsWith("\n") ? "\n" : "\n\n") : "";
      const padAfter = (after.length > 0 && !after.startsWith("\n\n")) ? (after.startsWith("\n") ? "\n" : "\n\n") : "";
      const insertText = padBefore + snippet + padAfter;

      input.value = before + insertText + after;
      input.selectionStart = input.selectionEnd = before.length + padBefore.length + snippet.length;
      scheduleActiveNoteSave(300);
      renderPreview();
      input.focus();
      showToast("✓ Template snippet inserted.");
    }

    function scrollToEditorIndex(idx) {
      suppressScrollSync("input", 150);
      if (typeof window.getComputedStyle === "function" && document.body && document.body.appendChild) {
        try {
          const style = window.getComputedStyle(input);
          const mirror = document.createElement("div");
          mirror.style.position = "fixed";
          mirror.style.visibility = "hidden";
          mirror.style.top = "-9999px";
          mirror.style.left = "-9999px";
          mirror.style.whiteSpace = "pre-wrap";
          mirror.style.wordWrap = "break-word";
          mirror.style.boxSizing = "border-box";
          mirror.style.width = input.clientWidth + "px";
          mirror.style.fontFamily = style.fontFamily;
          mirror.style.fontSize = style.fontSize;
          mirror.style.lineHeight = style.lineHeight;
          mirror.style.padding = style.padding;
          mirror.textContent = input.value.substring(0, idx);
          document.body.appendChild(mirror);
          const targetTop = mirror.scrollHeight;
          document.body.removeChild(mirror);
          input.scrollTop = Math.max(0, targetTop - Math.max(60, input.clientHeight * 0.25));
          return;
        } catch (e) {}
      }
      const textBefore = input.value.substring(0, idx);
      const lineCount = (textBefore.match(/\n/g) || []).length;
      const totalLines = (input.value.match(/\n/g) || []).length + 1;
      const targetRatio = lineCount / Math.max(1, totalLines);
      const maxScroll = input.scrollHeight - input.clientHeight;
      if (maxScroll > 0) {
        input.scrollTop = Math.max(0, targetRatio * maxScroll - 40);
      }
    }

    function stripInlineMarkdown(s) {
      return (s || "")
        .replace(/\[([^\]]+)\]\([^)]*\)/g, "$1")
        .replace(/[*_`~]/g, "")
        .trim();
    }

    function getLineStartCharOffset(text, targetLine) {
      if (!targetLine || targetLine <= 0) return 0;
      let line = 0;
      let pos = 0;
      while (line < targetLine && pos < text.length) {
        const nl = text.indexOf("\n", pos);
        if (nl === -1) return text.length;
        pos = nl + 1;
        line++;
      }
      return pos;
    }

    function jumpToText(rawTarget, hintRange = null) {
      if (!rawTarget) return;
      const cleanTarget = rawTarget.replace(/^[#\s>*-]+/, "").trim();
      const firstLine = cleanTarget.split("\n")[0].trim().slice(0, 35);
      if (!firstLine) return;

      let idx = -1;
      if (hintRange && Number.isFinite(hintRange.startLine) && hintRange.startLine >= 0) {
        const sliceStart = getLineStartCharOffset(input.value, hintRange.startLine);
        const sliceEnd = Number.isFinite(hintRange.endLine) && hintRange.endLine >= hintRange.startLine
          ? getLineStartCharOffset(input.value, hintRange.endLine + 1)
          : input.value.length;
        const localSlice = input.value.slice(sliceStart, sliceEnd);
        let rel = localSlice.indexOf(firstLine);
        if (rel === -1) rel = localSlice.toLowerCase().indexOf(firstLine.toLowerCase());
        if (rel !== -1) {
          idx = sliceStart + rel;
        }
      }
      if (idx === -1) {
        idx = input.value.indexOf(firstLine);
      }
      if (idx === -1) {
        idx = input.value.toLowerCase().indexOf(firstLine.toLowerCase());
      }
      if (idx === -1) {
        const plainQuery = stripInlineMarkdown(firstLine).toLowerCase();
        if (plainQuery) {
          const lines = input.value.split("\n");
          let offset = 0;
          for (const line of lines) {
            if (stripInlineMarkdown(line).toLowerCase().includes(plainQuery)) {
              idx = offset;
              break;
            }
            offset += line.length + 1;
          }
        }
      }
      if (idx === -1) {
        const normTarget = cleanTarget.replace(/\s+/g, " ").trim().toLowerCase();
        if (normTarget) {
          const normProbe = normTarget.slice(0, 24);
          const src = input.value;
          const idxMap = [];
          let collapsed = "";
          let prevSpace = false;
          for (let i = 0; i < src.length; i++) {
            const ch = src[i];
            if (/\s/.test(ch)) {
              if (!prevSpace && collapsed.length > 0) {
                collapsed += " ";
                idxMap.push(i);
              }
              prevSpace = true;
            } else {
              collapsed += ch.toLowerCase();
              idxMap.push(i);
              prevSpace = false;
            }
          }
          const hit = collapsed.indexOf(normProbe);
          if (hit !== -1 && idxMap[hit] !== undefined) {
            idx = idxMap[hit];
          }
        }
      }
      if (idx === -1) {
        const envMatch = cleanTarget.match(/\\begin\{([a-zA-Z*]+)\}/);
        if (envMatch) {
          idx = input.value.indexOf(`\\begin{${envMatch[1]}}`);
        }
      }
      if (idx !== -1) {
        if (document.getElementById("wrap")?.classList.contains("reading-only")) {
          showEditor();
        }
        suppressScrollSync("input", 200);
        input.focus();
        if (typeof input.setSelectionRange === "function") {
          input.setSelectionRange(idx, idx + Math.min(firstLine.length, input.value.length - idx));
        }
        scrollToEditorIndex(idx);
        showToast("🎯 Jumped to editor location", 1500);
      }
    }

    function jumpToMathError() {
      const errorEl = preview.querySelector("mjx-merror");
      if (!errorEl) {
        showToast("No syntax errors detected.");
        return;
      }
      const displayContainer = errorEl.closest(".math-display, .math-inline");
      let targetTex = displayContainer ? (displayContainer.getAttribute("data-tex") || "") : "";
      if (!targetTex) {
        targetTex = errorEl.getAttribute("title") || errorEl.innerText || "";
      }

      let idx = -1;
      if (targetTex) {
        idx = input.value.indexOf(targetTex);
        if (idx === -1) {
          const chunk = targetTex.trim().slice(0, 25);
          idx = input.value.indexOf(chunk);
        }
      }
      if (idx === -1) {
        const errMatch = input.value.search(/\\[a-zA-Z]+\{[^}]*$/m);
        if (errMatch !== -1) idx = errMatch;
      }

      if (idx !== -1) {
        if (document.getElementById("wrap")?.classList.contains("reading-only")) {
          showEditor();
        }
        suppressScrollSync("input", 200);
        if (typeof input.focus === "function") input.focus();
        if (typeof input.setSelectionRange === "function") {
          input.setSelectionRange(idx, idx + (targetTex ? targetTex.length : 10));
        }
        scrollToEditorIndex(idx);
        showToast("⚠️ Jumped to syntax error in editor", 2500);
      } else {
        showToast("⚠️ Syntax error located in preview", 2000);
      }
    }

    function jumpToHeading(rawLine, cleanTitle) {
      toggleCommandPalette(false);
      if (rawLine) {
        const idx = input.value.indexOf(rawLine);
        if (idx !== -1) {
          input.focus();
          if (typeof input.setSelectionRange === "function") {
            input.setSelectionRange(idx, idx + rawLine.length);
          }
          suppressScrollSync("both", 650);
          scrollToEditorIndex(idx);
          scrollToPreviewAnchor(slugifyHeading(cleanTitle || rawLine.replace(/^#{1,6}\s+/, "")));
          return;
        }
      }
      jumpToText(cleanTitle || rawLine);
    }

    function updatePaletteLibrary() {
      const container = document.getElementById("cmdDynamicLibrary");
      if (!container || typeof container.appendChild !== "function") return;
      container.innerHTML = "";
      const folders = (workspaceState && Array.isArray(workspaceState.folders))
        ? workspaceState.folders.slice().sort((a, b) => a.order - b.order)
        : [];
      const notes = (workspaceState && Array.isArray(workspaceState.notes))
        ? workspaceState.notes.slice()
        : [];
      if (folders.length === 0 && notes.length === 0) return;

      const folderMap = new Map(folders.map(f => [f.id, f.name]));

      if (notes.length > 0) {
        const notesHdr = document.createElement("div");
        notesHdr.className = "cmd-section-header";
        notesHdr.innerHTML = `<span>Notes (${notes.length})</span><span>Switch</span>`;
        container.appendChild(notesHdr);

        notes.sort((a, b) => {
          const fa = folders.findIndex(f => f.id === a.folderId);
          const fb = folders.findIndex(f => f.id === b.folderId);
          return (fa - fb) || (a.order - b.order);
        }).forEach(note => {
          const item = document.createElement("div");
          item.className = "cmd-item";
          const titleSpan = document.createElement("span");
          titleSpan.textContent = note.title;
          const folderSpan = document.createElement("span");
          folderSpan.className = "cmd-shortcut";
          folderSpan.textContent = folderMap.get(note.folderId) || "Note";
          item.appendChild(titleSpan);
          item.appendChild(folderSpan);
          item.onclick = function() {
            toggleCommandPalette(false);
            selectNote(note.id);
          };
          container.appendChild(item);
        });
      }

      if (folders.length > 0) {
        const fldHdr = document.createElement("div");
        fldHdr.className = "cmd-section-header";
        fldHdr.innerHTML = `<span>Folders (${folders.length})</span><span>Open</span>`;
        container.appendChild(fldHdr);

        folders.forEach(folder => {
          const item = document.createElement("div");
          item.className = "cmd-item";
          const titleSpan = document.createElement("span");
          titleSpan.textContent = `Folder: ${folder.name}`;
          const count = notes.filter(n => n.folderId === folder.id).length;
          const countSpan = document.createElement("span");
          countSpan.className = "cmd-shortcut";
          countSpan.textContent = `${count} note${count === 1 ? "" : "s"}`;
          item.appendChild(titleSpan);
          item.appendChild(countSpan);
          item.onclick = function() {
            toggleCommandPalette(false);
            selectFolder(folder.id);
          };
          container.appendChild(item);
        });
      }
    }

    function updatePaletteHeadings() {
      const container = document.getElementById("cmdDynamicHeadings");
      if (!container) return;
      container.innerHTML = "";
      if (!workspaceState || !workspaceState.activeNoteId) return;
      const lines = norm(input.value).split("\n");
      const headings = [];
      let activeFence = null;
      lines.forEach(l => {
        if (!activeFence) {
          const open = parseFenceOpen(l);
          if (open) { activeFence = open; return; }
        } else {
          if (isFenceClose(l, activeFence)) activeFence = null;
          return;
        }
        const m = l.match(/^\s{0,3}(#{1,4})\s+(.+)$/);
        if (m) {
          const rawTitle = m[2].trim();
          headings.push({ level: m[1].length, rawLine: l, title: stripInlineMarkdown(rawTitle) });
        }
      });
      if (headings.length === 0) return;

      const sep = document.createElement("div");
      sep.className = "cmd-section-header";
      sep.innerHTML = `<span>Document Headings (${headings.length})</span><span class="cmd-shortcut">Jump</span>`;
      container.appendChild(sep);

      headings.forEach(h => {
        const item = document.createElement("div");
        item.className = "cmd-item";
        const pad = h.level === 1 ? "" : (h.level === 2 ? "  " : (h.level === 3 ? "    " : "      "));
        const marker = h.level === 1 ? "" : "› ";
        item.innerHTML = `<span>${pad}${marker}${escapeHtml(h.title)}</span><span class="cmd-shortcut">H${h.level}</span>`;
        item.onclick = function() {
          jumpToHeading(h.rawLine, h.title);
        };
        container.appendChild(item);
      });
    }

    function isCommandItemAllowed(item) {
      if (!item || typeof item.getAttribute !== "function") return true;
      const hasNote = Boolean(workspaceState && workspaceState.activeNoteId);
      const hasWorkspace = Boolean(workspaceState && (workspaceState.folders.length > 0 || workspaceState.notes.length > 0));
      if (item.getAttribute("data-shared-spaces-cmd") === "true") {
        if (typeof isSharedSpacesEnabled !== "function" || !isSharedSpacesEnabled()) return false;
        const activeFolder = workspaceState && workspaceState.activeFolderId
          ? workspaceState.folders.find(f => f.id === workspaceState.activeFolderId) || null
          : null;
        const activeNote = hasNote ? workspaceState.notes.find(n => n.id === workspaceState.activeNoteId) || null : null;
        const activeNoteFolder = activeNote ? workspaceState.folders.find(f => f.id === activeNote.folderId) || null : activeFolder;
        if (item.getAttribute("data-requires-local-folder") === "true" && (!activeFolder || activeFolder.sharedSpace)) return false;
        if (item.getAttribute("data-requires-shared-folder") === "true" && (!activeNoteFolder || !activeNoteFolder.sharedSpace)) return false;
        if (item.getAttribute("data-requires-shared-note") === "true" && (!activeNote || !activeNoteFolder || !activeNoteFolder.sharedSpace)) return false;
      }
      if (item.getAttribute("data-requires-note") === "true" && !hasNote) return false;
      if (item.getAttribute("data-requires-workspace") === "true" && !hasWorkspace) return false;
      return true;
    }

    function filterCommandPaletteItems(query) {
      const q = (query || "").toLowerCase().trim();
      document.querySelectorAll("#cmdBackdrop .cmd-item").forEach(item => {
        if (!isCommandItemAllowed(item)) {
          item.hidden = true;
          item.style.display = "none";
          return;
        }
        const text = (item.textContent || "").toLowerCase();
        const match = !q || text.includes(q);
        item.hidden = !match;
        item.style.display = match ? "flex" : "none";
      });
    }

    // Command Palette
    function toggleCommandPalette(force) {
      const palette = document.getElementById("cmdBackdrop");
      if (!palette || !palette.classList) return;
      const open = force !== undefined ? force : !palette.classList.contains("open");
      palette.classList.toggle("open", open);
      if (open) {
        const inputEl = document.getElementById("cmdInput");
        if (inputEl) {
          inputEl.value = "";
          inputEl.focus();
        }
        updatePaletteLibrary();
        updatePaletteHeadings();
        filterCommandPaletteItems("");
      }
    }

    function focusSearchAllNotes() {
      if (!isSidebarCurrentlyOpen()) toggleLibrarySidebar(true);
      const searchEl = document.getElementById("librarySearchInput");
      if (searchEl && typeof searchEl.focus === "function") {
        searchEl.focus();
        if (typeof searchEl.select === "function") searchEl.select();
      }
    }

    function executeCmd(cmd) {
      toggleCommandPalette(false);
      const hasNote = Boolean(workspaceState && workspaceState.activeNoteId);
      if (cmd === 'new-note' || cmd === 'add-content') {
        createNewNoteDirectly();
        return;
      }
      if (cmd === 'new-folder') {
        if (!isSidebarCurrentlyOpen()) toggleLibrarySidebar(true);
        openNewFolderInline();
        return;
      }
      if (cmd === 'new-shared-folder' && typeof createNewSharedFolderFlow === "function") {
        createNewSharedFolderFlow();
        return;
      }
      if (cmd === 'search-all-notes') {
        focusSearchAllNotes();
        return;
      }
      if (cmd === 'getting-started-guide' && typeof openGettingStartedGuide === "function") {
        openGettingStartedGuide();
        return;
      }
      if (cmd === 'toggle-sidebar') { toggleLibrarySidebar(); return; }
      if (cmd === 'open-file') { triggerFileOpen(); return; }
      if (cmd === 'import-folder') { triggerFolderImport(); return; }
      if (cmd === 'open-settings') { openSettingsModal(); return; }
      if (cmd === 'open-backup') { openBackupPanel(); return; }
      if (cmd === 'toggle-theme') { toggleTheme(); return; }
      if (cmd === 'zoom-in') { adjustDocZoom(0.08); return; }
      if (cmd === 'zoom-out') { adjustDocZoom(-0.08); return; }
      if (cmd === 'zoom-reset') { resetDocZoom(); return; }
      if ((cmd === 'open-invite' || cmd === 'join-space') && typeof openJoinSpaceModal === "function") { openJoinSpaceModal(); return; }
      if (cmd === 'share-active-folder' && typeof openShareSpaceModal === "function") {
        if (workspaceState && workspaceState.activeFolderId) openShareSpaceModal(workspaceState.activeFolderId);
        return;
      }
      if (cmd === 'space-copy-ai' && typeof openCopyForAiModal === "function") {
        const activeNote = hasNote ? workspaceState.notes.find(n => n.id === workspaceState.activeNoteId) : null;
        const fid = activeNote ? activeNote.folderId : (workspaceState && workspaceState.activeFolderId);
        if (fid) openCopyForAiModal(fid, null);
        return;
      }
      if (cmd === 'space-prompts' && typeof openSpacePromptsModal === "function") {
        const activeNote = hasNote ? workspaceState.notes.find(n => n.id === workspaceState.activeNoteId) : null;
        const fid = activeNote ? activeNote.folderId : (workspaceState && workspaceState.activeFolderId);
        if (fid) openSpacePromptsModal(fid);
        return;
      }
      if (cmd === 'space-paste-ai' && typeof openPasteAiModal === "function") {
        const activeNote = hasNote ? workspaceState.notes.find(n => n.id === workspaceState.activeNoteId) : null;
        const fid = activeNote ? activeNote.folderId : (workspaceState && workspaceState.activeFolderId);
        if (fid) openPasteAiModal(fid);
        return;
      }
      if (!hasNote) return;
      if (cmd === 'space-version-history' && typeof openVersionHistoryModal === "function") {
        openVersionHistoryModal(workspaceState.activeNoteId);
        return;
      }
      if (cmd === 'space-copy-note-link' && typeof copySharedNoteLink === "function") {
        copySharedNoteLink(workspaceState.activeNoteId);
        return;
      }
      if (cmd === 'layout-reader') { setEditorLayout("reader", { persist: true }); return; }
      if (cmd === 'layout-split') { setEditorLayout("split", { persist: true, focusEditor: true }); return; }
      if (cmd === 'toggle-outline') toggleOutline();
      if (cmd === 'find-in-doc') toggleFindBar(true);
      if (cmd === 'copy-md') copyCleanMarkdown();
      if (cmd === 'dl-md') downloadMarkdown();
      if (cmd === 'dl-tex') downloadTex();
      if (cmd === 'snippet-matrix-2') insertSnippet('$$\n\\begin{pmatrix}\na & b \\\\\nc & d\n\\end{pmatrix}\n$$');
      if (cmd === 'snippet-matrix-3') insertSnippet('$$\n\\begin{pmatrix}\na_{11} & a_{12} & a_{13} \\\\\na_{21} & a_{22} & a_{23} \\\\\na_{31} & a_{32} & a_{33}\n\\end{pmatrix}\n$$');
      if (cmd === 'snippet-cases') insertSnippet('$$\nf(x) = \\begin{cases}\n1 & \\text{if } x > 0 \\\\\n0 & \\text{if } x = 0 \\\\\n-1 & \\text{if } x < 0\n\\end{cases}\n$$');
      if (cmd === 'snippet-aligned') insertSnippet('$$\n\\begin{aligned}\nA &= B + C \\\\\n&= D + E\n\\end{aligned}\n$$');
      if (cmd === 'clear-note') clearNote();
      if (cmd === 'toggle-reader') toggleReaderMode();
      if (cmd === 'math-align') cycleMathAlign();
    }

    const cmdInputEl = document.getElementById("cmdInput");
    if (cmdInputEl) {
      cmdInputEl.addEventListener("input", function() {
        filterCommandPaletteItems(this.value);
      });
      cmdInputEl.addEventListener("keydown", function(e) {
        if (e.key === "Enter") {
          e.preventDefault();
          const visible = Array.from(document.querySelectorAll("#cmdBackdrop .cmd-item")).find(it => it.style.display !== "none" && !it.hidden);
          if (visible) visible.click();
        }
      });
    }

    document.addEventListener("keydown", function(e) {
      if ((e.metaKey || e.ctrlKey) && e.key === ",") {
        e.preventDefault();
        toggleSettingsModal();
        return;
      }
      if ((e.metaKey || e.ctrlKey) && (e.key === "=" || e.key === "+")) {
        e.preventDefault();
        adjustDocZoom(0.08);
        return;
      }
      if ((e.metaKey || e.ctrlKey) && (e.key === "-" || e.key === "_")) {
        e.preventDefault();
        adjustDocZoom(-0.08);
        return;
      }
      if ((e.metaKey || e.ctrlKey) && e.key === "0") {
        e.preventDefault();
        resetDocZoom();
        return;
      }
      if ((e.metaKey || e.ctrlKey) && (e.key === "\\" || e.code === "Backslash")) {
        e.preventDefault();
        toggleLibrarySidebar();
        return;
      }
      if ((e.metaKey || e.ctrlKey) && e.shiftKey && !e.altKey && (e.key === "n" || e.key === "N" || e.code === "KeyN")) {
        e.preventDefault();
        if (!isSidebarCurrentlyOpen()) toggleLibrarySidebar(true);
        openNewFolderInline();
        return;
      }
      if ((e.metaKey || e.ctrlKey) && e.altKey && e.shiftKey && (e.key === "h" || e.key === "H" || e.code === "KeyH")) {
        if (workspaceState && workspaceState.activeNoteId && typeof openVersionHistoryModal === "function" && typeof getSharedFolderForNote === "function" && getSharedFolderForNote(workspaceState.activeNoteId)) {
          e.preventDefault();
          openVersionHistoryModal(workspaceState.activeNoteId);
          return;
        }
      }
      if ((e.metaKey || e.ctrlKey) && (e.key === "e" || e.key === "E")) {
        e.preventDefault();
        toggleReaderMode();
        return;
      }
      if ((e.metaKey || e.ctrlKey) && (e.key === "k" || e.key === "K")) {
        e.preventDefault();
        toggleCommandPalette();
        return;
      }
      if ((e.metaKey || e.ctrlKey) && (e.key === "o" || e.key === "O") && !e.shiftKey) {
        e.preventDefault();
        triggerFileOpen();
        return;
      }
      if ((e.metaKey || e.ctrlKey) && e.shiftKey && (e.key === "o" || e.key === "O")) {
        e.preventDefault();
        toggleOutline();
        return;
      }
      if ((e.metaKey || e.ctrlKey) && e.altKey && !e.shiftKey && (e.key === "f" || e.key === "F" || e.code === "KeyF")) {
        e.preventDefault();
        focusSearchAllNotes();
        return;
      }
      if ((e.metaKey || e.ctrlKey) && !e.altKey && (e.key === "f" || e.key === "F" || e.code === "KeyF")) {
        e.preventDefault();
        toggleFindBar(true);
        return;
      }
      if (((e.metaKey || e.ctrlKey) && !e.altKey && (e.key === "g" || e.key === "G" || e.code === "KeyG")) || e.key === "F3") {
        const findBarEl = document.getElementById("findBar");
        if (findBarEl && findBarEl.classList && findBarEl.classList.contains("open") && findMatches.length > 0) {
          e.preventDefault();
          stepFindMatch(e.shiftKey ? -1 : 1);
          return;
        }
      }
      if ((e.metaKey || e.ctrlKey) && e.shiftKey && (e.key === "c" || e.key === "C")) {
        e.preventDefault();
        copyCleanMarkdown();
        return;
      }
      if ((e.metaKey || e.ctrlKey) && (e.key === "d" || e.key === "D")) {
        e.preventDefault();
        downloadMarkdown();
        return;
      }
      if ((e.metaKey || e.ctrlKey) && e.altKey && (e.key === "t" || e.key === "T")) {
        e.preventDefault();
        downloadTex();
        return;
      }
      if (e.key === "Escape") {
        const dropOverlayEl = document.getElementById("dropOverlay");
        if (dropOverlayEl && dropOverlayEl.classList && dropOverlayEl.classList.contains("active")) {
          if (typeof resetDropOverlayState === "function") {
            resetDropOverlayState();
          } else {
            dropOverlayEl.classList.remove("active");
          }
          return;
        }
        const diagramModalEl = document.getElementById("diagramModal");
        if (diagramModalEl && diagramModalEl.classList && diagramModalEl.classList.contains("open")) {
          closeDiagramModal();
          return;
        }
        if (typeof closeTopSharedSpacesModal === "function" && closeTopSharedSpacesModal()) {
          return;
        }
        const backupBackdropEl = document.getElementById("backupBackdrop");
        if (backupBackdropEl && backupBackdropEl.classList && backupBackdropEl.classList.contains("open")) {
          closeBackupPanel();
          return;
        }
        const settingsBackdropEl = document.getElementById("settingsBackdrop");
        if (settingsBackdropEl && settingsBackdropEl.classList && settingsBackdropEl.classList.contains("open")) {
          closeSettingsModal();
          return;
        }
        const cmdBackdropEl = document.getElementById("cmdBackdrop");
        if (cmdBackdropEl && cmdBackdropEl.classList && cmdBackdropEl.classList.contains("open")) {
          toggleCommandPalette(false);
          return;
        }

        const movePop = document.getElementById("moveNotePopover");
        if (movePop && typeof movePop.hidden === "boolean" && !movePop.hidden) {
          closeMoveNotePopover();
          return;
        }
        const rowMenu = document.getElementById("rowActionMenu");
        if (rowMenu && typeof rowMenu.hidden === "boolean" && !rowMenu.hidden) {
          closeRowActionMenu();
          return;
        }
        const menuEl = document.getElementById("moreMenu");
        if (menuEl && menuEl.classList && menuEl.classList.contains("open")) {
          closeMoreMenu();
          return;
        }
        const findBarEl = document.getElementById("findBar");
        if (findBarEl && findBarEl.classList && findBarEl.classList.contains("open")) {
          toggleFindBar(false);
          return;
        }
        if (isMobileViewport() && mobileSidebarOpen) {
          toggleLibrarySidebar(false);
          return;
        }
        if (typeof resetDropOverlayState === "function") {
          resetDropOverlayState();
        } else if (dropOverlayEl && dropOverlayEl.classList) {
          dropOverlayEl.classList.remove("active");
        }
      }
    });

    // Preview interactions: Anchor Links, SyncTeX Double-Click Jump & Error Navigation
    if (preview && preview.addEventListener) {
      preview.addEventListener("dblclick", function(e) {
        const blockEl = e.target && typeof e.target.closest === "function" ? e.target.closest(".preview-block") : null;
        const hintRange = blockEl
          ? {
              startLine: Number(blockEl.getAttribute("data-source-line")),
              endLine: Number(blockEl.getAttribute("data-source-end-line"))
            }
          : null;
        const mermaidCard = e.target.closest(".mermaid-card");
        if (mermaidCard) {
          const code = mermaidCard.querySelector(".mermaid-source code");
          if (code && code.textContent) { jumpToText(code.textContent.trim().slice(0, 35), hintRange); return; }
        }
        const mathBlock = e.target.closest(".math-display, .math-inline");
        if (mathBlock) {
          const tex = mathBlock.getAttribute("data-tex") || mathBlock.innerText.trim();
          if (tex) { jumpToText(tex, hintRange); return; }
        }
        const heading = e.target.closest("h1, h2, h3, h4, h5, h6");
        if (heading) {
          jumpToText(heading.innerText.replace(/#$/, "").trim(), hintRange);
          return;
        }
        const pre = e.target.closest("pre");
        if (pre) {
          const code = pre.innerText.trim().slice(0, 30);
          if (code) { jumpToText(code, hintRange); return; }
        }
        const p = e.target.closest("p, blockquote, td, li");
        if (p) {
          const text = p.innerText.trim().slice(0, 35);
          if (text) { jumpToText(text, hintRange); }
        }
      });

      preview.addEventListener("click", function(e) {
        const anchorLink = e.target.closest('a[href^="#"]');
        if (anchorLink) {
          e.preventDefault();
          const hash = anchorLink.getAttribute("href").slice(1);
          scrollToPreviewAnchor(hash);
          return;
        }
        const merror = e.target.closest("mjx-merror");
        if (merror) {
          jumpToMathError();
        }
      });
    }

    // 8-State Matrix Interactive Trigger for Verification
    function triggerState(state) {
      if (state === 'empty') {
        input.value = "";
        renderPreview();
        showToast("State 1: Empty Screen");
      } else if (state === 'loading') {
        saveDot.classList.add("saving");
        showToast("State 2: Loading (Live Compilation & Save)");
        setTimeout(() => saveDot.classList.remove("saving"), 2000);
      } else if (state === 'success') {
        input.value = "# Formula Verification\n\n$$E = mc^2$$";
        renderPreview();
        showToast("State 3: Success (All Formulas Compiled)");
      } else if (state === 'error') {
        input.value = "# Sample LaTeX Syntax Error\n\n\\frac{missing denominator}\n\n\\sqrt[}";
        renderPreview();
        showToast("State 4: Actionable Error (LaTeX Syntax Error Displayed)");
      } else if (state === 'no-results') {
        showToast("State 5: No Results (Search term not found in document)");
      } else if (state === 'disabled') {
        showToast("State 6: Disabled (Read-only Mode Lock)");
      } else if (state === 'confirmation') {
        clearNote();
      } else if (state === 'recovery') {
        const saved = (workspaceState && workspaceState.activeNoteId)
          ? getNoteContent(workspaceState.activeNoteId)
          : (safeGetStorage("clarityPadText") || "");
        input.value = saved;
        renderPreview();
        showToast("State 8: Recovery (Session restored from localStorage)");
      }
    }

    // System theme, zoom, font, language & View Mode gesture initialization
    const savedTheme = safeGetStorage("clarityPadTheme");
    themePreference = (savedTheme === "dark" || savedTheme === "light") ? savedTheme : "auto";
    applyThemeFromPreference(false);

    if (window.matchMedia) {
      const darkMedia = window.matchMedia('(prefers-color-scheme: dark)');
      const onMediaThemeChange = () => {
        if (themePreference === "auto") applyThemeFromPreference(true);
      };
      if (typeof darkMedia.addEventListener === "function") {
        darkMedia.addEventListener("change", onMediaThemeChange);
      } else if (typeof darkMedia.addListener === "function") {
        darkMedia.addListener(onMediaThemeChange);
      }
    }

    const savedZoom = parseFloat(safeGetStorage("clarityPadFontScale") || "");
    if (Number.isFinite(savedZoom) && savedZoom >= 0.7 && savedZoom <= 1.8) {
      applyDocZoom(savedZoom, false);
    }
    const savedFont = safeGetStorage("clarityPadFontFamily");
    if (savedFont === "serif" || savedFont === "mono" || savedFont === "system") {
      setDocFontFamily(savedFont, false);
    }
    const savedLang = safeGetStorage("clarityPadAppLanguage") || safeGetStorage("ClarityPad.appLanguage");
    if (savedLang === "tr" || savedLang === "de" || savedLang === "en") {
      appLanguage = savedLang;
    }
    applyAppLanguage();
    setupDelayedTooltips();

    input.addEventListener("scroll", () => syncScroll(input, previewShell));
    previewShell.addEventListener("scroll", () => {
      syncScroll(previewShell, input);
      updatePreviewScrollUi();
    });
    if (previewShell.addEventListener) {
      const cancelAutoScrollOwnership = () => {
        if (activeRenderCount > 0) pendingRenderScrollTop = null;
        programmaticPreviewScrollUntil = 0;
        syncSuppressUntil.preview = 0;
      };
      previewShell.addEventListener("wheel", cancelAutoScrollOwnership, { passive: true });
      previewShell.addEventListener("touchstart", cancelAutoScrollOwnership, { passive: true });
      previewShell.addEventListener("pointerdown", cancelAutoScrollOwnership, { passive: true });
      previewShell.addEventListener("scrollend", () => {
        programmaticPreviewScrollUntil = 0;
        suppressScrollSync("preview", 120);
      });
    }
    if (input.addEventListener) {
      const cancelInputAutoScrollOwnership = () => {
        programmaticInputScrollUntil = 0;
        syncSuppressUntil.input = 0;
      };
      input.addEventListener("wheel", cancelInputAutoScrollOwnership, { passive: true });
      input.addEventListener("touchstart", cancelInputAutoScrollOwnership, { passive: true });
      input.addEventListener("pointerdown", cancelInputAutoScrollOwnership, { passive: true });
      input.addEventListener("scrollend", () => {
        programmaticInputScrollUntil = 0;
        suppressScrollSync("input", 120);
      });
    }

    input.addEventListener("input", () => {
      const len = input.value.length;
      if (window.__titleSyncTimer) {
        clearTimeout(window.__titleSyncTimer);
        window.__titleSyncTimer = null;
      }
      if (workspaceState && workspaceState.activeNoteId) {
        if (len <= 20000) {
          syncNoteTitleFromContent(workspaceState.activeNoteId, input.value, false);
        } else {
          const targetId = workspaceState.activeNoteId;
          window.__titleSyncTimer = setTimeout(() => {
            window.__titleSyncTimer = null;
            if (workspaceState && workspaceState.activeNoteId === targetId) {
              syncNoteTitleFromContent(targetId, input.value, false);
            }
          }, 180);
        }
      }
      // Decoupled async save debounce (~300 ms) independent of preview render
      scheduleActiveNoteSave(300);

      // Independent preview render debounce (snappy thanks to incremental worker block diffing)
      if (window.__inputTimer) {
        clearTimeout(window.__inputTimer);
        window.__inputTimer = null;
      }
      const delay = len > 20000 ? 260 : 200;
      window.__inputTimer = setTimeout(async () => {
        window.__inputTimer = null;
        if (window.__titleSyncTimer) {
          clearTimeout(window.__titleSyncTimer);
          window.__titleSyncTimer = null;
        }
        if (workspaceState && workspaceState.activeNoteId && len > 20000) {
          syncNoteTitleFromContent(workspaceState.activeNoteId, input.value, false);
        }
        await renderPreview();
      }, delay);
    });

    if (input.addEventListener) {
      input.addEventListener("paste", (e) => {
        if (typeof handleInputImagePaste === "function") {
          void handleInputImagePaste(e);
        }
      });
    }

    const mathScript = document.getElementById("mathjax-script");
    if (mathScript) {
      mathScript.addEventListener("load", renderPreview);
    }

    const mermaidScript = document.getElementById("mermaid-script");
    if (mermaidScript) {
      mermaidScript.addEventListener("load", async () => {
        const savedTop = previewShell ? (previewShell.scrollTop || 0) : 0;
        activeRenderCount++;
        suppressScrollSync("preview", 300);
        try {
          await renderMermaidDiagrams(renderSequence);
          if (previewShell && savedTop > 0) {
            previewShell.scrollTop = savedTop;
          }
        } finally {
          activeRenderCount = Math.max(0, activeRenderCount - 1);
          suppressScrollSync("preview", 250);
        }
      });
    }

    const hljsScript = document.getElementById("hljs-script");
    if (hljsScript) {
      hljsScript.addEventListener("load", () => {
        if (window.hljs && preview.querySelectorAll) {
          preview.querySelectorAll("pre:not(.mermaid-source) code").forEach(el => {
            try { window.hljs.highlightElement(el); } catch (e) {}
          });
        }
      });
    }

    if (typeof window !== "undefined" && typeof window.addEventListener === "function") {
      window.addEventListener("beforeunload", () => flushActiveNoteSave(true));
      window.addEventListener("pagehide", () => flushActiveNoteSave(true));
      window.addEventListener("beforeprint", () => materializeAllPreviewBlocksSync());
    }
    if (typeof document !== "undefined" && typeof document.addEventListener === "function") {
      document.addEventListener("visibilitychange", () => {
        if (document.visibilityState === "hidden") {
          flushActiveNoteSave(true);
          if (typeof triggerVisibilityBackupIfDirty === "function") {
            triggerVisibilityBackupIfDirty();
          }
          if (typeof onAppBackgroundForSpaces === "function") {
            onAppBackgroundForSpaces();
          }
        } else if (document.visibilityState === "visible") {
          if (typeof onAppFocusForSpaces === "function") {
            onAppFocusForSpaces();
          }
        }
      });
    }

    // =========================================================================
    // BACKUP CORE, CRYPTO, SNAPSHOT RETENTION & LOCAL / ICLOUD / ZIP PROVIDERS (Faz 4)
    // =========================================================================
    const CLARITY_APP_VERSION = "6.2.0";
    const BACKUP_SCHEMA_VERSION = 1;
    const BACKUP_KEYCHECK_PLAINTEXT = "CLARITYPAD_BACKUP_KEYCHECK_V1";
    const BACKUP_SETTINGS_KEY = "backupSettings";
    const BACKUP_LAST_MANIFEST_KEY = "lastBackupManifest";
    const BACKUP_SAFETY_SNAPSHOT_KEY = "preRestoreSafetySnapshot";

    const backupState = {
      activeTarget: "local-fs",
      intervalMinutes: 0,
      retention: { keepRecent: 10, keepDaily: 7, keepWeekly: 4 },
      encryptionEnabled: false,
      lastBackupAt: null,
      lastBackupSummary: "",
      lastBackupWorkspaceFingerprint: "",
      busy: false,
      connectedProviderId: null,
      connectedLabel: "",
      needsPermission: false,
      snapshots: [],
      selectedSnapshot: null,
      selectedSnapshotProvider: null,
      selectedSnapshotContents: null, // populated for ZIP or local safety restore
      selectedDiff: null,
      hasLocalSafetySnapshot: false,
      autoTimer: null
    };

    const backupProviders = new Map();

    function encodeUtf8Bytes(str) {
      const s = String(str == null ? "" : str);
      if (typeof TextEncoder !== "undefined") return new TextEncoder().encode(s);
      const out = [];
      for (let i = 0; i < s.length; i++) {
        let c = s.charCodeAt(i);
        if (c < 0x80) out.push(c);
        else if (c < 0x800) { out.push(0xc0 | (c >> 6), 0x80 | (c & 0x3f)); }
        else if (c >= 0xd800 && c <= 0xdbff && i + 1 < s.length) {
          const c2 = s.charCodeAt(++i);
          const cp = 0x10000 + (((c & 0x3ff) << 10) | (c2 & 0x3ff));
          out.push(0xf0 | (cp >> 18), 0x80 | ((cp >> 12) & 0x3f), 0x80 | ((cp >> 6) & 0x3f), 0x80 | (cp & 0x3f));
        } else {
          out.push(0xe0 | (c >> 12), 0x80 | ((c >> 6) & 0x3f), 0x80 | (c & 0x3f));
        }
      }
      return new Uint8Array(out);
    }

    function decodeUtf8Bytes(bytes) {
      const u8 = bytes instanceof Uint8Array ? bytes : new Uint8Array(bytes || 0);
      if (typeof TextDecoder !== "undefined") return new TextDecoder().decode(u8);
      let out = "";
      for (let i = 0; i < u8.length; i++) out += String.fromCharCode(u8[i]);
      return out;
    }

    function bytesToBase64(bytes) {
      const u8 = bytes instanceof Uint8Array ? bytes : new Uint8Array(bytes);
      let bin = "";
      const chunk = 0x8000;
      for (let i = 0; i < u8.length; i += chunk) {
        bin += String.fromCharCode.apply(null, u8.subarray(i, i + chunk));
      }
      return typeof btoa === "function" ? btoa(bin) : Buffer.from(u8).toString("base64");
    }

    function base64ToBytes(b64) {
      if (typeof atob === "function") {
        const bin = atob(String(b64 || ""));
        const out = new Uint8Array(bin.length);
        for (let i = 0; i < bin.length; i++) out[i] = bin.charCodeAt(i);
        return out;
      }
      return new Uint8Array(Buffer.from(String(b64 || ""), "base64"));
    }

    // Pure-JS RFC 6234 SHA-256 fallback (for file:// or environments without crypto.subtle)
    const SHA256_K = new Uint32Array([
      0x428a2f98,0x71374491,0xb5c0fbcf,0xe9b5dba5,0x3956c25b,0x59f111f1,0x923f82a4,0xab1c5ed5,
      0xd807aa98,0x12835b01,0x243185be,0x550c7dc3,0x72be5d74,0x80deb1fe,0x9bdc06a7,0xc19bf174,
      0xe49b69c1,0xefbe4786,0x0fc19dc6,0x240ca1cc,0x2de92c6f,0x4a7484aa,0x5cb0a9dc,0x76f988da,
      0x983e5152,0xa831c66d,0xb00327c8,0xbf597fc7,0xc6e00bf3,0xd5a79147,0x06ca6351,0x14292967,
      0x27b70a85,0x2e1b2138,0x4d2c6dfc,0x53380d13,0x650a7354,0x766a0abb,0x81c2c92e,0x92722c85,
      0xa2bfe8a1,0xa81a664b,0xc24b8b70,0xc76c51a3,0xd192e819,0xd6990624,0xf40e3585,0x106aa070,
      0x19a4c116,0x1e376c08,0x2748774c,0x34b0bcb5,0x391c0cb3,0x4ed8aa4a,0x5b9cca4f,0x682e6ff3,
      0x748f82ee,0x78a5636f,0x84c87814,0x8cc70208,0x90befffa,0xa4506ceb,0xbef9a3f7,0xc67178f2
    ]);

    function sha256PureJsHex(u8) {
      const len = u8.length;
      const bitLen = len * 8;
      const paddedLen = Math.ceil((len + 9) / 64) * 64;
      const buf = new Uint8Array(paddedLen);
      buf.set(u8);
      buf[len] = 0x80;
      const view = new DataView(buf.buffer);
      view.setUint32(paddedLen - 8, Math.floor(bitLen / 0x100000000), false);
      view.setUint32(paddedLen - 4, bitLen >>> 0, false);

      let h0 = 0x6a09e667, h1 = 0xbb67ae85, h2 = 0x3c6ef372, h3 = 0xa54ff53a;
      let h4 = 0x510e527f, h5 = 0x9b05688c, h6 = 0x1f83d9ab, h7 = 0x5be0cd19;
      const w = new Uint32Array(64);

      for (let off = 0; off < paddedLen; off += 64) {
        for (let i = 0; i < 16; i++) w[i] = view.getUint32(off + i * 4, false);
        for (let i = 16; i < 64; i++) {
          const s0 = ((w[i - 15] >>> 7) | (w[i - 15] << 25)) ^ ((w[i - 15] >>> 18) | (w[i - 15] << 14)) ^ (w[i - 15] >>> 3);
          const s1 = ((w[i - 2] >>> 17) | (w[i - 2] << 15)) ^ ((w[i - 2] >>> 19) | (w[i - 2] << 13)) ^ (w[i - 2] >>> 10);
          w[i] = (w[i - 16] + s0 + w[i - 7] + s1) >>> 0;
        }
        let a = h0, b = h1, c = h2, d = h3, e = h4, f = h5, g = h6, h = h7;
        for (let i = 0; i < 64; i++) {
          const S1 = ((e >>> 6) | (e << 26)) ^ ((e >>> 11) | (e << 21)) ^ ((e >>> 25) | (e << 7));
          const ch = (e & f) ^ (~e & g);
          const temp1 = (h + S1 + ch + SHA256_K[i] + w[i]) >>> 0;
          const S0 = ((a >>> 2) | (a << 30)) ^ ((a >>> 13) | (a << 19)) ^ ((a >>> 22) | (a << 10));
          const maj = (a & b) ^ (a & c) ^ (b & c);
          const temp2 = (S0 + maj) >>> 0;
          h = g; g = f; f = e; e = (d + temp1) >>> 0;
          d = c; c = b; b = a; a = (temp1 + temp2) >>> 0;
        }
        h0 = (h0 + a) >>> 0; h1 = (h1 + b) >>> 0; h2 = (h2 + c) >>> 0; h3 = (h3 + d) >>> 0;
        h4 = (h4 + e) >>> 0; h5 = (h5 + f) >>> 0; h6 = (h6 + g) >>> 0; h7 = (h7 + h) >>> 0;
      }
      return [h0, h1, h2, h3, h4, h5, h6, h7].map(v => v.toString(16).padStart(8, "0")).join("");
    }

    async function sha256Hex(textOrBytes) {
      const u8 = textOrBytes instanceof Uint8Array ? textOrBytes : encodeUtf8Bytes(textOrBytes);
      const subtle = (typeof crypto !== "undefined" && crypto && crypto.subtle)
        || (typeof window !== "undefined" && window.crypto && window.crypto.subtle);
      if (subtle && typeof subtle.digest === "function") {
        try {
          const digest = await subtle.digest("SHA-256", u8);
          const arr = new Uint8Array(digest);
          let hex = "";
          for (let i = 0; i < arr.length; i++) hex += arr[i].toString(16).padStart(2, "0");
          return hex;
        } catch (e) {}
      }
      return sha256PureJsHex(u8);
    }

    function getWebCrypto() {
      if (typeof crypto !== "undefined" && crypto && crypto.subtle && typeof crypto.getRandomValues === "function") {
        return crypto;
      }
      if (typeof window !== "undefined" && window.crypto && window.crypto.subtle && typeof window.crypto.getRandomValues === "function") {
        return window.crypto;
      }
      return null;
    }

    async function deriveAesGcmKey(passphrase, saltBytes, iterations = 210000) {
      const wc = getWebCrypto();
      if (!wc) throw new Error("WebCrypto AES-GCM encryption requires a secure context (HTTPS or localhost).");
      const keyMaterial = await wc.subtle.importKey(
        "raw",
        encodeUtf8Bytes(passphrase),
        { name: "PBKDF2" },
        false,
        ["deriveKey"]
      );
      return wc.subtle.deriveKey(
        { name: "PBKDF2", salt: saltBytes, iterations, hash: "SHA-256" },
        keyMaterial,
        { name: "AES-GCM", length: 256 },
        false,
        ["encrypt", "decrypt"]
      );
    }

    async function encryptBackupText(plainText, passphrase) {
      if (!passphrase || typeof passphrase !== "string") {
        throw new Error("Passphrase is required for encrypted backup.");
      }
      const wc = getWebCrypto();
      if (!wc) throw new Error("WebCrypto AES-GCM is unavailable in this environment.");
      const salt = wc.getRandomValues(new Uint8Array(16));
      const iv = wc.getRandomValues(new Uint8Array(12));
      const iterations = 210000;
      const key = await deriveAesGcmKey(passphrase, salt, iterations);
      const cipherBuf = await wc.subtle.encrypt(
        { name: "AES-GCM", iv },
        key,
        encodeUtf8Bytes(plainText)
      );
      return JSON.stringify({
        v: 1,
        alg: "AES-GCM",
        kdf: "PBKDF2-SHA256",
        iter: iterations,
        salt: bytesToBase64(salt),
        iv: bytesToBase64(iv),
        ct: bytesToBase64(new Uint8Array(cipherBuf))
      });
    }

    async function decryptBackupText(envelopeText, passphrase) {
      if (!passphrase || typeof passphrase !== "string") {
        throw new Error("Enter the backup passphrase to decrypt this snapshot.");
      }
      let env;
      try {
        env = typeof envelopeText === "string" ? JSON.parse(envelopeText) : envelopeText;
      } catch (e) {
        throw new Error("Encrypted backup payload is malformed.");
      }
      if (!env || env.alg !== "AES-GCM" || !env.salt || !env.iv || !env.ct) {
        throw new Error("Unsupported encrypted backup format.");
      }
      const wc = getWebCrypto();
      if (!wc) throw new Error("WebCrypto AES-GCM is unavailable in this environment.");
      try {
        const salt = base64ToBytes(env.salt);
        const iv = base64ToBytes(env.iv);
        const ct = base64ToBytes(env.ct);
        const rawIter = (env.iter === undefined || env.iter === null || env.iter === "") ? NaN : Number(env.iter);
        const iter = Number.isFinite(rawIter) ? Math.min(2000000, Math.max(10000, Math.floor(rawIter))) : 210000;
        const key = await deriveAesGcmKey(passphrase, salt, iter);
        const plainBuf = await wc.subtle.decrypt({ name: "AES-GCM", iv }, key, ct);
        return decodeUtf8Bytes(new Uint8Array(plainBuf));
      } catch (e) {
        throw new Error("Incorrect passphrase or corrupted encrypted backup.");
      }
    }

    const WINDOWS_RESERVED_NAMES = /^(?:CON|PRN|AUX|NUL|COM[1-9]|LPT[1-9])$/i;

    function sanitizeBackupSegment(raw, fallback = "Untitled") {
      let s = String(raw == null ? "" : raw)
        .replace(/[\u0000-\u001f\u007f]/g, "")
        .replace(/[<>:"/\\|?*]/g, "_")
        .replace(/\s+/g, " ")
        .replace(/^[.\s]+|[.\s]+$/g, "");
      if (!s) s = fallback;
      if (WINDOWS_RESERVED_NAMES.test(s)) s = "_" + s;
      if (s.length > 96) s = s.slice(0, 96).trim() || fallback;
      return s;
    }

    function buildBackupNotePaths(folders, notes, encrypted = false) {
      const folderMap = new Map((folders || []).map(f => [f.id, f.name || "Notes"]));
      const usedPaths = new Set();
      const pathByNoteId = new Map();
      const ext = encrypted ? ".md.enc" : ".md";

      for (let i = 0; i < (notes || []).length; i++) {
        const n = notes[i];
        const rawFolder = folderMap.get(n.folderId) || "Notes";
        const folderParts = String(rawFolder)
          .replace(/\\/g, "/")
          .split("/")
          .map(seg => sanitizeBackupSegment(seg, "Notes"))
          .filter(Boolean);
        const dirRel = folderParts.length > 0 ? folderParts.join("/") : "Notes";

        let baseTitle = String(n.title || "Untitled").replace(/\.(md|markdown|mkd|txt)$/i, "");
        baseTitle = sanitizeBackupSegment(baseTitle, "Untitled");

        let candidate = `notes/${dirRel}/${baseTitle}${ext}`;
        let candidateKey = candidate.toLowerCase();
        let suffix = 2;
        while (usedPaths.has(candidateKey)) {
          candidate = `notes/${dirRel}/${baseTitle} (${suffix})${ext}`;
          candidateKey = candidate.toLowerCase();
          suffix++;
        }
        usedPaths.add(candidateKey);
        pathByNoteId.set(n.id, candidate);
      }
      return pathByNoteId;
    }

    function formatSnapshotId(ts = Date.now()) {
      const d = new Date(ts);
      const pad = (n, len = 2) => String(n).padStart(len, "0");
      return `${d.getUTCFullYear()}-${pad(d.getUTCMonth() + 1)}-${pad(d.getUTCDate())}T${pad(d.getUTCHours())}-${pad(d.getUTCMinutes())}-${pad(d.getUTCSeconds())}-${pad(d.getUTCMilliseconds(), 3)}Z`;
    }

    function getIsoWeekKey(ts) {
      const d = new Date(ts);
      const date = new Date(Date.UTC(d.getUTCFullYear(), d.getUTCMonth(), d.getUTCDate()));
      const dayNum = date.getUTCDay() || 7;
      date.setUTCDate(date.getUTCDate() + 4 - dayNum);
      const yearStart = new Date(Date.UTC(date.getUTCFullYear(), 0, 1));
      const weekNo = Math.ceil((((date - yearStart) / 86400000) + 1) / 7);
      return `${date.getUTCFullYear()}-W${String(weekNo).padStart(2, "0")}`;
    }

    function selectSnapshotsToRetain(snapshots, policy = { keepRecent: 10, keepDaily: 7, keepWeekly: 4 }) {
      const sorted = (snapshots || []).slice().sort((a, b) => (b.timestamp || 0) - (a.timestamp || 0));
      const keepRecent = Math.max(1, Number(policy && policy.keepRecent) || 10);
      const keepDaily = Math.max(0, Number(policy && policy.keepDaily) || 0);
      const keepWeekly = Math.max(0, Number(policy && policy.keepWeekly) || 0);

      const keptIds = new Set();
      const seenDays = new Set();
      const seenWeeks = new Set();

      for (let i = 0; i < sorted.length; i++) {
        const snap = sorted[i];
        const sid = snap.snapshotId;
        if (!sid) continue;
        if (i < keepRecent) {
          keptIds.add(sid);
          continue;
        }
        const ts = Number(snap.timestamp) || 0;
        const dayKey = new Date(ts).toISOString().slice(0, 10);
        if (keepDaily > 0 && !seenDays.has(dayKey) && seenDays.size < keepDaily) {
          seenDays.add(dayKey);
          keptIds.add(sid);
          continue;
        }
        const weekKey = getIsoWeekKey(ts);
        if (keepWeekly > 0 && !seenWeeks.has(weekKey) && seenWeeks.size < keepWeekly) {
          seenWeeks.add(weekKey);
          keptIds.add(sid);
        }
      }

      return {
        keep: sorted.filter(s => keptIds.has(s.snapshotId)),
        prune: sorted.filter(s => !keptIds.has(s.snapshotId))
      };
    }

    function computeWorkspaceFingerprint() {
      if (!workspaceState) return "";
      const fPart = (workspaceState.folders || []).map(f => `${f.id}:${f.name}:${f.order}:${f.parentId || ""}`).join("|");
      const nPart = (workspaceState.notes || []).map(n => `${n.id}:${n.folderId}:${n.title}:${n.order}:${n.hash || ""}:${n.updatedAt}`).join("|");
      return computeFastHash(`${workspaceState.activeFolderId}|${workspaceState.activeNoteId}|${fPart}|${nPart}`);
    }

    async function readAllWorkspaceNoteContents() {
      flushActiveNoteSave(true);
      const map = new Map();
      const notes = workspaceState.notes || [];
      const missingIds = [];
      for (let i = 0; i < notes.length; i++) {
        const n = notes[i];
        if (volatileNoteContents.has(n.id)) {
          map.set(n.id, volatileNoteContents.get(n.id));
        } else if (noteContentCache.has(n.id)) {
          map.set(n.id, noteContentCache.get(n.id));
        } else if (isIdbActive()) {
          missingIds.push(n.id);
        } else {
          map.set(n.id, getNoteContent(n.id));
        }
      }
      if (isIdbActive() && missingIds.length > 0) {
        const BATCH = 100;
        for (let i = 0; i < missingIds.length; i += BATCH) {
          const batchIds = missingIds.slice(i, i + BATCH);
          const fetched = await clarityDb.getContentsBatch(batchIds);
          for (let j = 0; j < batchIds.length; j++) {
            const id = batchIds[j];
            map.set(id, typeof fetched[id] === "string" ? fetched[id] : "");
          }
        }
      }
      return map;
    }

    // ---- Backup Providers implementing: { id, label, isAvailable(), connect(), list(), readFile(path), writeFile(path, data), deleteFile(path) } ----
    function createMemoryBackupProvider(id = "memory-test", label = "Memory Backup") {
      const files = new Map();
      let connected = false;
      return {
        id,
        label,
        isAvailable: () => true,
        isConnected: () => connected,
        needsPermission: () => false,
        getDisplayTarget: () => connected ? label : "",
        async connect() { connected = true; return { ok: true, label }; },
        async reauthorize() { connected = true; return true; },
        async disconnect() { connected = false; },
        async list() { return Array.from(files.keys()).sort(); },
        async readFile(path) {
          const key = String(path || "").replace(/^\/+/, "");
          if (!files.has(key)) return null;
          return files.get(key);
        },
        async writeFile(path, data) {
          const key = String(path || "").replace(/^\/+/, "");
          files.set(key, data);
        },
        async deleteFile(path) {
          const key = String(path || "").replace(/^\/+/, "");
          files.delete(key);
        },
        _files: files
      };
    }

    function createLocalFsBackupProvider(id, label, handleKey) {
      let dirHandle = null;
      let permissionState = "prompt";

      async function getParentAndName(relPath, createDirs = false) {
        if (!dirHandle) throw new Error("Backup folder is not connected.");
        const parts = String(relPath || "").replace(/\\/g, "/").replace(/^\/+/, "").split("/").filter(Boolean);
        if (parts.length === 0) throw new Error("Invalid backup file path.");
        let cur = dirHandle;
        for (let i = 0; i < parts.length - 1; i++) {
          cur = await cur.getDirectoryHandle(parts[i], { create: createDirs });
        }
        return { parent: cur, name: parts[parts.length - 1] };
      }

      async function listDirRecursive(handle, prefix = "", out = []) {
        for await (const [name, entry] of handle.entries()) {
          const p = prefix ? `${prefix}/${name}` : name;
          if (entry.kind === "directory") {
            await listDirRecursive(entry, p, out);
          } else if (entry.kind === "file") {
            out.push(p);
          }
        }
        return out;
      }

      async function queryPerm(handle) {
        if (!handle || typeof handle.queryPermission !== "function") return "granted";
        try {
          return await handle.queryPermission({ mode: "readwrite" });
        } catch (e) {
          return "prompt";
        }
      }

      return {
        id,
        label,
        isAvailable: () => typeof window !== "undefined" && typeof window.showDirectoryPicker === "function",
        isConnected: () => Boolean(dirHandle && permissionState === "granted"),
        hasSavedHandle: () => Boolean(dirHandle),
        needsPermission: () => Boolean(dirHandle && permissionState !== "granted"),
        getDisplayTarget: () => dirHandle ? (dirHandle.name || label) : "",
        async restoreSavedHandle() {
          if (!isIdbActive()) return false;
          try {
            const rec = await clarityDb.getHandle(handleKey);
            if (rec && rec.handle) {
              dirHandle = rec.handle;
              permissionState = await queryPerm(dirHandle);
              return true;
            }
          } catch (e) {}
          return false;
        },
        async connect() {
          if (typeof window === "undefined" || typeof window.showDirectoryPicker !== "function") {
            throw new Error("Local folder access is not supported in this browser. Use ZIP Archive instead.");
          }
          const picked = await window.showDirectoryPicker({ id: "claritypad-" + id, mode: "readwrite" });
          dirHandle = picked;
          permissionState = await queryPerm(dirHandle);
          if (permissionState !== "granted" && typeof dirHandle.requestPermission === "function") {
            permissionState = await dirHandle.requestPermission({ mode: "readwrite" });
          }
          if (isIdbActive()) {
            await clarityDb.putHandle(handleKey, dirHandle, dirHandle.name || label).catch(() => {});
          }
          return { ok: permissionState === "granted", label: dirHandle.name || label };
        },
        async reauthorize() {
          if (!dirHandle) return false;
          if (typeof dirHandle.requestPermission === "function") {
            permissionState = await dirHandle.requestPermission({ mode: "readwrite" });
          } else {
            permissionState = "granted";
          }
          return permissionState === "granted";
        },
        async disconnect() {
          dirHandle = null;
          permissionState = "prompt";
          if (isIdbActive()) await clarityDb.deleteHandle(handleKey).catch(() => {});
        },
        async list() {
          if (!dirHandle || permissionState !== "granted") return [];
          return (await listDirRecursive(dirHandle, "", [])).sort();
        },
        async readFile(relPath) {
          try {
            const { parent, name } = await getParentAndName(relPath, false);
            const fh = await parent.getFileHandle(name, { create: false });
            const file = await fh.getFile();
            return await file.text();
          } catch (e) {
            return null;
          }
        },
        async writeFile(relPath, data) {
          const { parent, name } = await getParentAndName(relPath, true);
          const fh = await parent.getFileHandle(name, { create: true });
          const writable = await fh.createWritable();
          try {
            await writable.write(typeof data === "string" ? data : new Uint8Array(data));
          } finally {
            await writable.close();
          }
        },
        async deleteFile(relPath) {
          try {
            const { parent, name } = await getParentAndName(relPath, false);
            await parent.removeEntry(name);
          } catch (e) {}
        }
      };
    }

    function createZipBackupProvider() {
      const stagedFiles = new Map();
      return {
        id: "local-zip",
        label: "ZIP Archive",
        isAvailable: () => true,
        isConnected: () => true,
        needsPermission: () => false,
        getDisplayTarget: () => "Downloadable .zip archive",
        async connect() { return { ok: true, label: "ZIP Archive" }; },
        async reauthorize() { return true; },
        async list() { return Array.from(stagedFiles.keys()).sort(); },
        async readFile(path) {
          const k = String(path || "").replace(/^\/+/, "");
          return stagedFiles.has(k) ? stagedFiles.get(k) : null;
        },
        async writeFile(path, data) {
          const k = String(path || "").replace(/^\/+/, "");
          stagedFiles.set(k, data);
        },
        async deleteFile(path) {
          const k = String(path || "").replace(/^\/+/, "");
          stagedFiles.delete(k);
        },
        clear() { stagedFiles.clear(); },
        exportZipBytes() {
          if (typeof fflate === "undefined" || !fflate || typeof fflate.zipSync !== "function") {
            throw new Error("ZIP engine (fflate) is not loaded yet. Please retry in a moment.");
          }
          const zipObj = {};
          for (const [k, v] of stagedFiles.entries()) {
            zipObj[k] = v instanceof Uint8Array ? v : encodeUtf8Bytes(String(v == null ? "" : v));
          }
          return fflate.zipSync(zipObj, { level: 6 });
        },
        loadZipBytes(u8) {
          if (typeof fflate === "undefined" || !fflate || typeof fflate.unzipSync !== "function") {
            throw new Error("ZIP engine (fflate) is not loaded yet.");
          }
          const ZIP_MAX_ENTRIES = 10000;
          const ZIP_MAX_ENTRY_BYTES = 64 * 1024 * 1024;
          const ZIP_MAX_TOTAL_BYTES = 256 * 1024 * 1024;
          const UNSAFE_SEGMENTS = new Set(["..", "__proto__", "constructor", "prototype"]);
          const rawBytes = u8 instanceof Uint8Array ? u8 : new Uint8Array(u8);

          const validateEntryPath = (rawName) => {
            const rawStr = String(rawName || "").replace(/\\/g, "/");
            const isDir = rawStr.endsWith("/");
            const normalized = rawStr.replace(/^\/+/, "");
            const checkPart = isDir ? normalized.slice(0, -1) : normalized;
            if (!checkPart && isDir) return null;
            if (!checkPart) {
              throw new Error(`Unsafe ZIP entry path rejected: "${rawName}"`);
            }
            const segs = checkPart.split("/");
            for (let i = 0; i < segs.length; i++) {
              const seg = segs[i];
              if (!seg || seg === "." || UNSAFE_SEGMENTS.has(seg)) {
                throw new Error(`Unsafe ZIP entry path rejected: "${rawName}"`);
              }
            }
            return isDir ? null : normalized;
          };

          let seenFiles = 0;
          let declaredTotalBytes = 0;
          const unpacked = fflate.unzipSync(rawBytes, {
            filter(file) {
              const rawName = file && file.name ? String(file.name) : "";
              if (!rawName) return false;
              const cleanPath = validateEntryPath(rawName);
              if (!cleanPath) return false;
              seenFiles++;
              if (seenFiles > ZIP_MAX_ENTRIES) {
                throw new Error(`ZIP archive exceeds maximum entry limit (${ZIP_MAX_ENTRIES}).`);
              }
              const estSize = Math.max(0, Number(file && file.originalSize) || 0);
              if (estSize > ZIP_MAX_ENTRY_BYTES) {
                throw new Error(`ZIP entry "${rawName}" exceeds 64 MB limit.`);
              }
              declaredTotalBytes += estSize;
              if (declaredTotalBytes > ZIP_MAX_TOTAL_BYTES) {
                throw new Error("ZIP archive exceeds 256 MB uncompressed size limit.");
              }
              return true;
            }
          });

          const nextFiles = new Map();
          let actualTotalBytes = 0;
          let actualEntries = 0;
          for (const [k, bytes] of Object.entries(unpacked)) {
            if (!k) continue;
            const cleanPath = validateEntryPath(k);
            if (!cleanPath) continue;
            actualEntries++;
            const len = bytes ? bytes.byteLength : 0;
            if (actualEntries > ZIP_MAX_ENTRIES || len > ZIP_MAX_ENTRY_BYTES || (actualTotalBytes + len) > ZIP_MAX_TOTAL_BYTES) {
              throw new Error("ZIP archive exceeds uncompressed safety limits.");
            }
            actualTotalBytes += len;
            nextFiles.set(cleanPath, decodeUtf8Bytes(bytes));
          }
          stagedFiles.clear();
          for (const [k, v] of nextFiles.entries()) {
            stagedFiles.set(k, v);
          }
          return Array.from(stagedFiles.keys());
        }
      };
    }

    // Opt-in Google Drive Configuration (leave empty for 100% local-only builds; see README.md for OAuth setup)
    const GOOGLE_DRIVE_CLIENT_ID = "";
    const GOOGLE_DRIVE_SCOPE = "https://www.googleapis.com/auth/drive.file";
    const GOOGLE_DRIVE_ROOT_FOLDER_NAME = "ClarityPad Backups";
    const GOOGLE_DRIVE_MULTIPART_LIMIT = 5 * 1024 * 1024;
    const GOOGLE_DRIVE_API_BASE = "https://www.googleapis.com/drive/v3";
    const GOOGLE_DRIVE_UPLOAD_BASE = "https://www.googleapis.com/upload/drive/v3";

    function getGoogleDriveClientId() {
      if (typeof GOOGLE_DRIVE_CLIENT_ID === "string" && GOOGLE_DRIVE_CLIENT_ID.trim()) {
        return GOOGLE_DRIVE_CLIENT_ID.trim();
      }
      if (typeof window !== "undefined" && typeof window.__CLARITYPAD_GOOGLE_CLIENT_ID === "string" && window.__CLARITYPAD_GOOGLE_CLIENT_ID.trim()) {
        return window.__CLARITYPAD_GOOGLE_CLIENT_ID.trim();
      }
      return "";
    }

    function escapeDriveQueryValue(val) {
      return String(val == null ? "" : val).replace(/\\/g, "\\\\").replace(/'/g, "\\'");
    }

    let gisLoadPromise = null;
    function loadGoogleIdentityScript() {
      if (typeof window !== "undefined" && window.google && window.google.accounts && window.google.accounts.oauth2) {
        return Promise.resolve();
      }
      if (gisLoadPromise) return gisLoadPromise;
      gisLoadPromise = new Promise((resolve, reject) => {
        if (typeof document === "undefined" || !document.head || typeof document.createElement !== "function") {
          reject(new Error("Google Identity Services cannot be loaded in this environment."));
          return;
        }
        const script = document.createElement("script");
        script.src = "https://accounts.google.com/gsi/client";
        script.async = true;
        script.defer = true;
        script.onload = () => {
          if (window.google && window.google.accounts && window.google.accounts.oauth2) {
            resolve();
          } else {
            gisLoadPromise = null;
            reject(new Error("Google Identity Services loaded without oauth2 client."));
          }
        };
        script.onerror = () => {
          gisLoadPromise = null;
          reject(new Error("Failed to load Google Identity Services (check network/ad-blocker)."));
        };
        document.head.appendChild(script);
      });
      return gisLoadPromise;
    }

    function createGoogleDriveBackupProvider(options = {}) {
      const customFetch = typeof options.fetchFn === "function" ? options.fetchFn : null;
      const customGisLoader = typeof options.loadGisFn === "function" ? options.loadGisFn : loadGoogleIdentityScript;
      const customProtocolFn = typeof options.getProtocol === "function"
        ? options.getProtocol
        : () => (typeof location !== "undefined" && location && location.protocol ? location.protocol : "https:");
      const customClientIdFn = typeof options.getClientId === "function" ? options.getClientId : getGoogleDriveClientId;
      const retryBaseMs = typeof options.retryBaseMs === "number" ? options.retryBaseMs : 400;
      const maxRetries = typeof options.maxRetries === "number" ? options.maxRetries : 4;
      const resumableChunkBytes = typeof options.resumableChunkBytes === "number" ? options.resumableChunkBytes : (2 * 1024 * 1024);

      let tokenClient = null;
      let accessToken = "";
      let tokenExpiresAt = 0;
      let rootFolderId = "";
      const folderIdCache = new Map(); // normalized dir path -> Drive folder ID
      const fileIdCache = new Map();   // normalized file path -> Drive file ID

      function doFetch(url, init) {
        const fn = customFetch || (typeof fetch === "function" ? fetch : null);
        if (!fn) throw new Error("Fetch API is unavailable.");
        return fn(url, init);
      }

      function getDisabledReason() {
        const proto = String(customProtocolFn() || "").toLowerCase();
        if (proto === "file:") {
          return "Google Drive OAuth cannot run on file:// URLs. Open ClarityPad via HTTPS (e.g. GitHub Pages) or localhost.";
        }
        if (!customClientIdFn()) {
          return "Google Drive backup is not configured yet (GOOGLE_DRIVE_CLIENT_ID is empty). See README.md for OAuth setup.";
        }
        return "";
      }

      function isAvailable() {
        return getDisabledReason() === "";
      }

      function requestTokenWithPrompt(promptValue) {
        return new Promise((resolve, reject) => {
          const cid = customClientIdFn();
          if (!cid) {
            reject(new Error(getDisabledReason()));
            return;
          }
          const oauth2 = (typeof window !== "undefined" && window.google && window.google.accounts && window.google.accounts.oauth2)
            ? window.google.accounts.oauth2
            : null;
          if (!oauth2 || typeof oauth2.initTokenClient !== "function") {
            reject(new Error("Google Identity Services oauth2 client unavailable."));
            return;
          }
          tokenClient = oauth2.initTokenClient({
            client_id: cid,
            scope: GOOGLE_DRIVE_SCOPE,
            callback: (resp) => {
              if (!resp || resp.error || !resp.access_token) {
                reject(new Error((resp && (resp.error_description || resp.error)) || "Google sign-in failed."));
                return;
              }
              accessToken = resp.access_token;
              const expiresIn = Math.max(60, Number(resp.expires_in) || 3600);
              tokenExpiresAt = Date.now() + (expiresIn - 60) * 1000;
              resolve(accessToken);
            },
            error_callback: (err) => {
              reject(new Error((err && (err.message || err.type)) || "Google sign-in cancelled."));
            }
          });
          tokenClient.requestAccessToken({ prompt: promptValue });
        });
      }

      async function ensureValidToken(allowInteractiveFallback = true) {
        if (accessToken && Date.now() < tokenExpiresAt) {
          return accessToken;
        }
        await customGisLoader();
        try {
          // 1. Silent refresh first
          return await requestTokenWithPrompt("");
        } catch (silentErr) {
          if (!allowInteractiveFallback) {
            accessToken = "";
            tokenExpiresAt = 0;
            throw new Error("Google Drive session expired — click Sign in with Google to reconnect.");
          }
          // 2. Interactive consent fallback
          return await requestTokenWithPrompt("consent");
        }
      }

      async function driveFetchWithRetry(url, init = {}, allowAuthRetry = true) {
        let attempt = 0;
        let authRetried = false;
        while (true) {
          const token = await ensureValidToken(false).catch(() => accessToken);
          const headers = Object.assign({}, init.headers || {});
          if (token && !headers.Authorization) {
            headers.Authorization = `Bearer ${token}`;
          }
          let resp;
          try {
            resp = await doFetch(url, { ...init, headers });
          } catch (netErr) {
            if (attempt >= maxRetries) throw netErr;
            const waitMs = retryBaseMs * Math.pow(2, attempt);
            attempt++;
            await new Promise(r => setTimeout(r, waitMs));
            continue;
          }

          if (resp.status === 401 && allowAuthRetry && !authRetried) {
            authRetried = true;
            accessToken = "";
            tokenExpiresAt = 0;
            await ensureValidToken(true);
            continue;
          }

          if ((resp.status === 429 || (resp.status >= 500 && resp.status <= 599)) && attempt < maxRetries) {
            const retryAfterHdr = resp.headers && typeof resp.headers.get === "function" ? resp.headers.get("Retry-After") : null;
            const retryAfterSec = retryAfterHdr ? Number(retryAfterHdr) : NaN;
            const backoffMs = Number.isFinite(retryAfterSec) && retryAfterSec > 0
              ? Math.min(30000, retryAfterSec * 1000)
              : retryBaseMs * Math.pow(2, attempt);
            attempt++;
            await new Promise(r => setTimeout(r, backoffMs));
            continue;
          }

          return resp;
        }
      }

      async function findChildByName(parentId, name, wantFolder) {
        const mimeClause = wantFolder
          ? "mimeType = 'application/vnd.google-apps.folder'"
          : "mimeType != 'application/vnd.google-apps.folder'";
        const parentClause = parentId ? `'${escapeDriveQueryValue(parentId)}' in parents` : "'root' in parents";
        const q = `name = '${escapeDriveQueryValue(name)}' and ${parentClause} and ${mimeClause} and trashed = false`;
        const url = `${GOOGLE_DRIVE_API_BASE}/files?q=${encodeURIComponent(q)}&fields=files(id,name,mimeType)&pageSize=10`;
        const resp = await driveFetchWithRetry(url, { method: "GET" });
        if (!resp.ok) throw new Error(`Google Drive query failed (${resp.status}).`);
        const json = await resp.json();
        return (json && Array.isArray(json.files) && json.files[0]) ? json.files[0] : null;
      }

      async function createDriveFolder(parentId, name) {
        const meta = {
          name,
          mimeType: "application/vnd.google-apps.folder"
        };
        if (parentId) meta.parents = [parentId];
        const resp = await driveFetchWithRetry(`${GOOGLE_DRIVE_API_BASE}/files?fields=id,name`, {
          method: "POST",
          headers: { "Content-Type": "application/json; charset=UTF-8" },
          body: JSON.stringify(meta)
        });
        if (!resp.ok) throw new Error(`Failed to create Drive folder "${name}" (${resp.status}).`);
        const json = await resp.json();
        return json.id;
      }

      async function ensureRootFolder() {
        if (rootFolderId) return rootFolderId;
        const found = await findChildByName(null, GOOGLE_DRIVE_ROOT_FOLDER_NAME, true);
        if (found && found.id) {
          rootFolderId = found.id;
        } else {
          rootFolderId = await createDriveFolder(null, GOOGLE_DRIVE_ROOT_FOLDER_NAME);
        }
        folderIdCache.set("", rootFolderId);
        return rootFolderId;
      }

      async function ensureFolderPath(dirPath, createMissing = true) {
        const cleanDir = String(dirPath || "").replace(/\\/g, "/").replace(/^\/+|\/+$/g, "");
        if (!cleanDir) return ensureRootFolder();
        if (folderIdCache.has(cleanDir)) return folderIdCache.get(cleanDir);
        const segs = cleanDir.split("/").filter(Boolean);
        let curParent = await ensureRootFolder();
        let accPath = "";
        for (let i = 0; i < segs.length; i++) {
          accPath = accPath ? `${accPath}/${segs[i]}` : segs[i];
          if (folderIdCache.has(accPath)) {
            curParent = folderIdCache.get(accPath);
            continue;
          }
          const found = await findChildByName(curParent, segs[i], true);
          if (found && found.id) {
            curParent = found.id;
          } else if (createMissing) {
            curParent = await createDriveFolder(curParent, segs[i]);
          } else {
            return null;
          }
          folderIdCache.set(accPath, curParent);
        }
        return curParent;
      }

      async function resolveFileId(relPath) {
        const clean = String(relPath || "").replace(/\\/g, "/").replace(/^\/+/, "");
        if (fileIdCache.has(clean)) return fileIdCache.get(clean);
        const slash = clean.lastIndexOf("/");
        const dirPart = slash > 0 ? clean.slice(0, slash) : "";
        const fileName = slash >= 0 ? clean.slice(slash + 1) : clean;
        const parentId = await ensureFolderPath(dirPart, false);
        if (!parentId) return null;
        const found = await findChildByName(parentId, fileName, false);
        if (found && found.id) {
          fileIdCache.set(clean, found.id);
          return found.id;
        }
        return null;
      }

      async function listFolderRecursive(folderId, prefix, out) {
        let pageToken = "";
        do {
          const q = `'${escapeDriveQueryValue(folderId)}' in parents and trashed = false`;
          const url = `${GOOGLE_DRIVE_API_BASE}/files?q=${encodeURIComponent(q)}&fields=nextPageToken,files(id,name,mimeType)&pageSize=100`
            + (pageToken ? `&pageToken=${encodeURIComponent(pageToken)}` : "");
          const resp = await driveFetchWithRetry(url, { method: "GET" });
          if (!resp.ok) throw new Error(`Google Drive list failed (${resp.status}).`);
          const json = await resp.json();
          const files = Array.isArray(json && json.files) ? json.files : [];
          for (let i = 0; i < files.length; i++) {
            const f = files[i];
            const rel = prefix ? `${prefix}/${f.name}` : f.name;
            if (f.mimeType === "application/vnd.google-apps.folder") {
              folderIdCache.set(rel, f.id);
              await listFolderRecursive(f.id, rel, out);
            } else {
              fileIdCache.set(rel, f.id);
              out.push(rel);
            }
          }
          pageToken = json && json.nextPageToken ? json.nextPageToken : "";
        } while (pageToken);
        return out;
      }

      return {
        id: "google-drive",
        label: "Google Drive",
        isAvailable,
        getDisabledReason,
        isConnected: () => Boolean(accessToken && Date.now() < tokenExpiresAt),
        needsPermission: () => false,
        getDisplayTarget: () => (accessToken ? `Google Drive / ${GOOGLE_DRIVE_ROOT_FOLDER_NAME}` : ""),
        async connect() {
          if (!isAvailable()) throw new Error(getDisabledReason());
          await customGisLoader();
          await requestTokenWithPrompt("consent");
          await ensureRootFolder();
          return { ok: true, label: `Google Drive (${GOOGLE_DRIVE_ROOT_FOLDER_NAME})` };
        },
        async reauthorize() {
          await ensureValidToken(true);
          return Boolean(accessToken);
        },
        async disconnect() {
          accessToken = "";
          tokenExpiresAt = 0;
          rootFolderId = "";
          folderIdCache.clear();
          fileIdCache.clear();
        },
        async list() {
          if (!accessToken) return [];
          const rootId = await ensureRootFolder();
          const out = [];
          await listFolderRecursive(rootId, "", out);
          return out.sort();
        },
        async readFile(relPath) {
          const fid = await resolveFileId(relPath);
          if (!fid) return null;
          const resp = await driveFetchWithRetry(`${GOOGLE_DRIVE_API_BASE}/files/${encodeURIComponent(fid)}?alt=media`, { method: "GET" });
          if (resp.status === 404) {
            fileIdCache.delete(String(relPath || "").replace(/^\/+/, ""));
            return null;
          }
          if (!resp.ok) throw new Error(`Google Drive read failed (${resp.status}).`);
          return await resp.text();
        },
        async writeFile(relPath, data) {
          const clean = String(relPath || "").replace(/\\/g, "/").replace(/^\/+/, "");
          const slash = clean.lastIndexOf("/");
          const dirPart = slash > 0 ? clean.slice(0, slash) : "";
          const fileName = slash >= 0 ? clean.slice(slash + 1) : clean;
          const mimeType = fileName.endsWith(".json") ? "application/json" : "text/plain; charset=UTF-8";
          const bodyBytes = data instanceof Uint8Array ? data : encodeUtf8Bytes(String(data == null ? "" : data));
          const existingId = await resolveFileId(clean);
          const parentId = existingId ? null : await ensureFolderPath(dirPart, true);

          const metadata = existingId ? { name: fileName } : { name: fileName, parents: [parentId] };

          if (bodyBytes.byteLength < GOOGLE_DRIVE_MULTIPART_LIMIT) {
            // Multipart upload (< 5 MB)
            const boundary = "claritypad_mp_" + Date.now().toString(36) + "_" + Math.random().toString(36).slice(2, 8);
            const textPayload = typeof data === "string" ? data : decodeUtf8Bytes(bodyBytes);
            const multipartBody =
              `--${boundary}\r\nContent-Type: application/json; charset=UTF-8\r\n\r\n${JSON.stringify(metadata)}\r\n` +
              `--${boundary}\r\nContent-Type: ${mimeType}\r\n\r\n${textPayload}\r\n` +
              `--${boundary}--`;
            const url = existingId
              ? `${GOOGLE_DRIVE_UPLOAD_BASE}/files/${encodeURIComponent(existingId)}?uploadType=multipart&fields=id`
              : `${GOOGLE_DRIVE_UPLOAD_BASE}/files?uploadType=multipart&fields=id`;
            const resp = await driveFetchWithRetry(url, {
              method: existingId ? "PATCH" : "POST",
              headers: { "Content-Type": `multipart/related; boundary=${boundary}` },
              body: multipartBody
            });
            if (!resp.ok) throw new Error(`Google Drive multipart upload failed (${resp.status}).`);
            const json = await resp.json();
            if (json && json.id) fileIdCache.set(clean, json.id);
            return;
          }

          // Resumable upload (>= 5 MB)
          const initUrl = existingId
            ? `${GOOGLE_DRIVE_UPLOAD_BASE}/files/${encodeURIComponent(existingId)}?uploadType=resumable&fields=id`
            : `${GOOGLE_DRIVE_UPLOAD_BASE}/files?uploadType=resumable&fields=id`;
          const initResp = await driveFetchWithRetry(initUrl, {
            method: existingId ? "PATCH" : "POST",
            headers: {
              "Content-Type": "application/json; charset=UTF-8",
              "X-Upload-Content-Type": mimeType,
              "X-Upload-Content-Length": String(bodyBytes.byteLength)
            },
            body: JSON.stringify(metadata)
          });
          if (!initResp.ok) throw new Error(`Google Drive resumable session init failed (${initResp.status}).`);
          const uploadUri = initResp.headers && typeof initResp.headers.get === "function"
            ? (initResp.headers.get("Location") || initResp.headers.get("location"))
            : null;
          if (!uploadUri) throw new Error("Google Drive resumable upload missing Location URI.");
          const trimmedUploadUri = String(uploadUri).trim();
          let isHttpsUpload = /^https:\/\//i.test(trimmedUploadUri) && !/\s/.test(trimmedUploadUri);
          if (isHttpsUpload && typeof URL === "function") {
            try {
              isHttpsUpload = new URL(trimmedUploadUri).protocol === "https:";
            } catch (e) {
              isHttpsUpload = false;
            }
          }
          if (!isHttpsUpload) {
            throw new Error("Google Drive resumable upload rejected non-HTTPS Location URI.");
          }

          const totalLen = bodyBytes.byteLength;
          let offset = 0;
          let lastResp = null;
          while (offset < totalLen) {
            const end = Math.min(totalLen, offset + resumableChunkBytes);
            const slice = bodyBytes.subarray(offset, end);
            lastResp = await driveFetchWithRetry(trimmedUploadUri, {
              method: "PUT",
              headers: {
                "Content-Type": mimeType,
                "Content-Range": `bytes ${offset}-${end - 1}/${totalLen}`
              },
              body: slice
            });
            if (lastResp.status === 308) {
              offset = end;
              continue;
            }
            if (!lastResp.ok) throw new Error(`Google Drive resumable chunk upload failed (${lastResp.status}).`);
            const json = await lastResp.json().catch(() => null);
            if (json && json.id) fileIdCache.set(clean, json.id);
            break;
          }
        },
        async deleteFile(relPath) {
          const clean = String(relPath || "").replace(/\\/g, "/").replace(/^\/+/, "");
          const fid = await resolveFileId(clean);
          if (!fid) return;
          const resp = await driveFetchWithRetry(`${GOOGLE_DRIVE_API_BASE}/files/${encodeURIComponent(fid)}`, { method: "DELETE" });
          if (resp.ok || resp.status === 404) {
            fileIdCache.delete(clean);
          }
        }
      };
    }

    backupProviders.set("local-fs", createLocalFsBackupProvider("local-fs", "Local Folder", "local-fs"));
    backupProviders.set("icloud-drive", createLocalFsBackupProvider("icloud-drive", "iCloud Drive", "icloud-drive"));
    backupProviders.set("local-zip", createZipBackupProvider());
    backupProviders.set("google-drive", createGoogleDriveBackupProvider());

    function getHistPathForEntry(entry, isEnc) {
      if (!entry) return "";
      if (isEnc) {
        const key = entry.cipherSha256 || entry.sha256;
        return key ? `history/${key}.md.enc` : "";
      }
      return entry.sha256 ? `history/${entry.sha256}.md` : "";
    }

    // ---- Core Incremental Backup Engine ----
    async function runIncrementalBackup(provider, opts = {}) {
      if (!provider) throw new Error("No backup provider selected.");
      const encrypted = Boolean(opts.encrypted);
      const passphrase = opts.passphrase || "";
      if (encrypted && !passphrase) {
        throw new Error("Enter a passphrase to create an encrypted backup.");
      }
      const onProgress = typeof opts.onProgress === "function" ? opts.onProgress : null;
      const retentionPolicy = opts.retention || backupState.retention;
      const reason = opts.reason || "manual";

      // Load previous manifest from provider to perform true incremental diff
      let prevManifest = null;
      try {
        const prevRaw = await provider.readFile("manifest.json");
        if (typeof prevRaw === "string" && prevRaw.trim()) {
          prevManifest = JSON.parse(prevRaw);
        }
      } catch (e) {
        prevManifest = null;
      }

      const prevNotesById = new Map();
      if (prevManifest && Array.isArray(prevManifest.notes)) {
        for (let i = 0; i < prevManifest.notes.length; i++) {
          const pn = prevManifest.notes[i];
          if (pn && pn.id && !pn.deleted) prevNotesById.set(pn.id, pn);
        }
      }

      let sameEncryptionKey = false;
      if (prevManifest && prevManifest.encrypted && encrypted) {
        if (typeof prevManifest.keyCheck === "string" && prevManifest.keyCheck) {
          try {
            const decKeyCheck = await decryptBackupText(prevManifest.keyCheck, passphrase);
            sameEncryptionKey = (decKeyCheck === BACKUP_KEYCHECK_PLAINTEXT);
          } catch (e) {
            sameEncryptionKey = false;
          }
        } else {
          // Legacy encrypted manifest without keyCheck: probe a previous encrypted note blob
          for (const pn of prevNotesById.values()) {
            if (!pn || !pn.path) continue;
            const prevRaw = await provider.readFile(pn.path);
            if (prevRaw !== null) {
              try {
                const dec = await decryptBackupText(String(prevRaw), passphrase);
                sameEncryptionKey = (!pn.sha256 || (await sha256Hex(dec)) === pn.sha256);
              } catch (e) {
                sameEncryptionKey = false;
              }
              break;
            }
          }
        }
      }

      const contentsMap = await readAllWorkspaceNoteContents();
      const ws = cloneWorkspaceData(workspaceState);
      const pathByNoteId = buildBackupNotePaths(ws.folders, ws.notes, encrypted);
      const now = Date.now();
      const snapshotId = formatSnapshotId(now);

      const manifestNotes = [];
      let writtenCount = 0;
      let unchangedCount = 0;
      let deletedCount = 0;

      const newActivePaths = new Set();
      const totalNotes = ws.notes.length;
      const plannedNotes = [];
      const plannedById = new Map();

      const prevIsEncrypted = Boolean(prevManifest && prevManifest.encrypted);
      for (let i = 0; i < totalNotes; i++) {
        const n = ws.notes[i];
        const content = contentsMap.get(n.id) ?? "";
        const sha = await sha256Hex(content);
        const targetPath = pathByNoteId.get(n.id);
        newActivePaths.add(targetPath);

        const prev = prevNotesById.get(n.id);
        const sameContent = Boolean(
          prev &&
          prev.sha256 === sha &&
          prevIsEncrypted === encrypted &&
          (!encrypted || sameEncryptionKey)
        );
        const samePath = Boolean(prev && prev.path === targetPath);
        const planItem = { n, content, sha, targetPath, prev, sameContent, samePath };
        plannedNotes.push(planItem);
        plannedById.set(n.id, planItem);
      }

      // Phase 1: Archive every modified, moved/renamed, encryption-changed, key-rotated, or deleted prev.path into history/ BEFORE any write or delete
      const archivedHistPaths = new Set();
      for (const [oldId, prev] of prevNotesById.entries()) {
        if (!prev || !prev.sha256 || !prev.path) continue;
        const curPlan = plannedById.get(oldId);
        const needsArchive = !curPlan || !curPlan.sameContent || !curPlan.samePath;
        if (!needsArchive) continue;
        const histPath = getHistPathForEntry(prev, prevIsEncrypted);
        if (!histPath || archivedHistPaths.has(histPath)) continue;
        archivedHistPaths.add(histPath);
        const existingHist = await provider.readFile(histPath);
        if (existingHist === null) {
          const oldData = await provider.readFile(prev.path);
          if (oldData !== null) {
            await provider.writeFile(histPath, oldData);
          }
        }
      }

      // Phase 2: Write new/updated/moved/re-encrypted files, then delete stale prev.path entries not in newActivePaths
      for (let i = 0; i < plannedNotes.length; i++) {
        const { n, content, sha, targetPath, prev, sameContent, samePath } = plannedNotes[i];
        let cipherSha256 = null;
        if (sameContent && samePath) {
          unchangedCount++;
          if (encrypted) {
            if (prev && prev.cipherSha256) {
              cipherSha256 = prev.cipherSha256;
            } else {
              const existingPayload = await provider.readFile(targetPath);
              if (existingPayload !== null) {
                cipherSha256 = await sha256Hex(String(existingPayload));
                if (prevIsEncrypted && prev && !prev.cipherSha256 && sha) {
                  const legacyHistPath = `history/${sha}.md.enc`;
                  const existingLegacyHist = await provider.readFile(legacyHistPath);
                  if (existingLegacyHist === null) {
                    await provider.writeFile(legacyHistPath, existingPayload);
                  }
                }
              }
            }
          }
        } else {
          const payload = encrypted ? await encryptBackupText(content, passphrase) : content;
          if (encrypted) {
            cipherSha256 = await sha256Hex(payload);
          }
          await provider.writeFile(targetPath, payload);
          writtenCount++;
        }

        const noteManifestEntry = {
          id: n.id,
          folderId: n.folderId,
          title: n.title,
          titleManual: Boolean(n.titleManual),
          kind: n.kind || "text-note",
          sourceFileName: n.sourceFileName || "",
          sourcePath: n.sourcePath || "",
          order: n.order,
          createdAt: n.createdAt,
          updatedAt: n.updatedAt,
          size: utf8ByteLength(content),
          sha256: sha,
          path: targetPath,
          deleted: false
        };
        if (encrypted && cipherSha256) {
          noteManifestEntry.cipherSha256 = cipherSha256;
        }
        manifestNotes.push(noteManifestEntry);

        if (onProgress && ((i + 1) % 25 === 0 || i + 1 === totalNotes)) {
          onProgress(i + 1, totalNotes);
        }
      }

      const currentIds = new Set(ws.notes.map(n => n.id));
      for (const [oldId, prev] of prevNotesById.entries()) {
        if (!currentIds.has(oldId)) {
          deletedCount++;
          if (prev.path && !newActivePaths.has(prev.path)) {
            await provider.deleteFile(prev.path);
          }
          manifestNotes.push({
            ...prev,
            deleted: true,
            deletedAt: now
          });
        } else if (prev.path && !newActivePaths.has(prev.path)) {
          await provider.deleteFile(prev.path);
        }
      }

      const keyCheck = encrypted ? await encryptBackupText(BACKUP_KEYCHECK_PLAINTEXT, passphrase) : null;
      const manifest = {
        schemaVersion: BACKUP_SCHEMA_VERSION,
        appVersion: CLARITY_APP_VERSION,
        snapshotId,
        timestamp: now,
        reason,
        encrypted,
        ...(keyCheck ? { keyCheck } : {}),
        workspace: {
          activeFolderId: ws.activeFolderId,
          activeNoteId: ws.activeNoteId,
          ui: ws.ui ? { ...ws.ui } : {},
          folders: (ws.folders || []).map(f => ({ ...f }))
        },
        notes: manifestNotes
      };

      const manifestJson = JSON.stringify(manifest, null, 2);
      await provider.writeFile(`snapshots/${snapshotId}.json`, manifestJson);
      await provider.writeFile("manifest.json", manifestJson);

      // Apply snapshot retention policy (skip pruning for one-shot ZIP export)
      let prunedCount = 0;
      if (provider.id !== "local-zip" && !opts.skipRetention) {
        const allPaths = await provider.list();
        const snapPaths = allPaths.filter(p => /^snapshots\/[^/]+\.json$/.test(p));
        const loadedSnaps = [];
        for (let i = 0; i < snapPaths.length; i++) {
          try {
            const raw = await provider.readFile(snapPaths[i]);
            if (raw) {
              const parsed = JSON.parse(raw);
              if (parsed && parsed.snapshotId) loadedSnaps.push(parsed);
            }
          } catch (e) {}
        }
        const { keep, prune } = selectSnapshotsToRetain(loadedSnaps, retentionPolicy);
        for (let i = 0; i < prune.length; i++) {
          await provider.deleteFile(`snapshots/${prune[i].snapshotId}.json`);
          prunedCount++;
        }
        // Garbage-collect unreferenced history/<sha256|cipherSha256> blobs
        const referencedHistPaths = new Set();
        for (let i = 0; i < keep.length; i++) {
          const snap = keep[i];
          const snapEnc = Boolean(snap && snap.encrypted);
          const ns = (snap && snap.notes) || [];
          for (let j = 0; j < ns.length; j++) {
            const sn = ns[j];
            if (!sn || sn.deleted) continue;
            if (snapEnc) {
              if (sn.cipherSha256) referencedHistPaths.add(`history/${sn.cipherSha256}.md.enc`);
              if (sn.sha256) referencedHistPaths.add(`history/${sn.sha256}.md.enc`);
            } else if (sn.sha256) {
              referencedHistPaths.add(`history/${sn.sha256}.md`);
            }
          }
        }
        const histPaths = allPaths.filter(p => /^history\/[0-9a-f]{64}\.md(?:\.enc)?$/.test(p));
        for (let i = 0; i < histPaths.length; i++) {
          if (!referencedHistPaths.has(histPaths[i])) {
            await provider.deleteFile(histPaths[i]);
          }
        }
      }

      if (isIdbActive()) {
        await clarityDb.putBackupState(BACKUP_LAST_MANIFEST_KEY, {
          providerId: provider.id,
          snapshotId,
          timestamp: now,
          writtenCount,
          unchangedCount,
          deletedCount,
          totalNotes,
          encrypted
        }).catch(() => {});
      }

      backupState.lastBackupAt = now;
      backupState.lastBackupSummary = `${writtenCount} written, ${unchangedCount} unchanged${deletedCount ? `, ${deletedCount} removed` : ""}`;
      backupState.lastBackupWorkspaceFingerprint = computeWorkspaceFingerprint();
      saveBackupSettings();

      return { manifest, snapshotId, timestamp: now, writtenCount, unchangedCount, deletedCount, prunedCount, totalNotes };
    }

    async function listBackupSnapshots(provider) {
      if (!provider) return [];
      const paths = await provider.list();
      const snapPaths = paths.filter(p => /^snapshots\/[^/]+\.json$/.test(p));
      const snaps = [];
      for (let i = 0; i < snapPaths.length; i++) {
        try {
          const raw = await provider.readFile(snapPaths[i]);
          if (raw) {
            const parsed = JSON.parse(raw);
            if (parsed && parsed.snapshotId) snaps.push(parsed);
          }
        } catch (e) {}
      }
      if (snaps.length === 0 && paths.includes("manifest.json")) {
        try {
          const raw = await provider.readFile("manifest.json");
          if (raw) {
            const parsed = JSON.parse(raw);
            if (parsed && parsed.workspace) {
              if (!parsed.snapshotId) parsed.snapshotId = formatSnapshotId(parsed.timestamp || Date.now());
              snaps.push(parsed);
            }
          }
        } catch (e) {}
      }
      return snaps.sort((a, b) => (b.timestamp || 0) - (a.timestamp || 0));
    }

    async function computeSnapshotRestoreDiff(manifest) {
      const activeSnapshotNotes = (manifest && Array.isArray(manifest.notes))
        ? manifest.notes.filter(n => n && n.id && !n.deleted)
        : [];
      const currentNotes = workspaceState.notes || [];
      const currentById = new Map(currentNotes.map(n => [n.id, n]));
      const snapIds = new Set(activeSnapshotNotes.map(n => n.id));
      const currentContents = await readAllWorkspaceNoteContents();

      const added = [];
      const changed = [];
      const deleted = [];

      for (let i = 0; i < activeSnapshotNotes.length; i++) {
        const sn = activeSnapshotNotes[i];
        const cur = currentById.get(sn.id);
        if (!cur) {
          added.push({ id: sn.id, title: sn.title });
        } else {
          const curText = currentContents.get(cur.id) ?? "";
          const curSha = await sha256Hex(curText);
          if (curSha !== sn.sha256 || cur.title !== sn.title || cur.folderId !== sn.folderId || cur.order !== sn.order) {
            changed.push({ id: sn.id, title: sn.title });
          }
        }
      }

      for (let i = 0; i < currentNotes.length; i++) {
        const cn = currentNotes[i];
        if (!snapIds.has(cn.id)) {
          deleted.push({ id: cn.id, title: cn.title });
        }
      }

      return { added, changed, deleted, totalInSnapshot: activeSnapshotNotes.length };
    }

    async function captureLocalPreRestoreSafetyBackup() {
      const contentsMap = await readAllWorkspaceNoteContents();
      const contentsObj = Object.create(null);
      for (const [id, text] of contentsMap.entries()) contentsObj[id] = text;
      const now = Date.now();
      const ws = cloneWorkspaceData(workspaceState);
      const manifestNotes = [];
      for (let i = 0; i < ws.notes.length; i++) {
        const n = ws.notes[i];
        const txt = contentsObj[n.id] ?? "";
        manifestNotes.push({
          ...n,
          sha256: await sha256Hex(txt),
          size: utf8ByteLength(txt),
          deleted: false
        });
      }
      const safetyRecord = {
        manifest: {
          schemaVersion: BACKUP_SCHEMA_VERSION,
          appVersion: CLARITY_APP_VERSION,
          snapshotId: "pre-restore-" + formatSnapshotId(now),
          timestamp: now,
          reason: "pre-restore",
          encrypted: false,
          workspace: {
            activeFolderId: ws.activeFolderId,
            activeNoteId: ws.activeNoteId,
            ui: ws.ui ? { ...ws.ui } : {},
            folders: ws.folders || []
          },
          notes: manifestNotes
        },
        contents: contentsObj
      };
      if (isIdbActive()) {
        await clarityDb.putBackupState(BACKUP_SAFETY_SNAPSHOT_KEY, safetyRecord).catch(() => {});
      }
      window.__lastPreRestoreSafetyBackup = safetyRecord;
      backupState.hasLocalSafetySnapshot = true;
      return safetyRecord;
    }

    async function restoreFromBackupSnapshot(provider, manifest, opts = {}) {
      if (!manifest || !manifest.workspace || !Array.isArray(manifest.notes)) {
        throw new Error("Invalid backup manifest.");
      }
      const mode = opts.mode === "merge" ? "merge" : "replace";
      const passphrase = opts.passphrase || "";
      const inlineContents = opts.inlineContents || null; // Map or plain object for ZIP/safety snapshots
      const isEncrypted = Boolean(manifest.encrypted);
      const activeSnapNotes = manifest.notes.filter(n => n && n.id && !n.deleted);

      // Step 1: Read & decrypt ALL notes BEFORE mutating workspace so wrong passphrase / missing file never corrupts current data!
      if (isEncrypted) {
        if (!passphrase || typeof passphrase !== "string") {
          throw new Error("Enter the backup passphrase to decrypt this snapshot.");
        }
        if (typeof manifest.keyCheck === "string" && manifest.keyCheck) {
          const kc = await decryptBackupText(manifest.keyCheck, passphrase);
          if (kc !== BACKUP_KEYCHECK_PLAINTEXT) {
            throw new Error("Incorrect passphrase or corrupted encrypted backup.");
          }
        }
      }
      const restoredContents = new Map();
      for (let i = 0; i < activeSnapNotes.length; i++) {
        const sn = activeSnapNotes[i];
        let rawPayload = null;
        if (inlineContents) {
          rawPayload = inlineContents instanceof Map ? inlineContents.get(sn.id) : inlineContents[sn.id];
          if (rawPayload === undefined && sn.path) {
            rawPayload = inlineContents instanceof Map ? inlineContents.get(sn.path) : inlineContents[sn.path];
          }
        }
        if ((rawPayload === null || rawPayload === undefined) && provider) {
          // Prefer content-addressed history if active file hash changed since this snapshot
          const activeRaw = sn.path ? await provider.readFile(sn.path) : null;
          if (!isEncrypted) {
            if (activeRaw !== null && sn.sha256) {
              const activeSha = await sha256Hex(String(activeRaw));
              if (activeSha === sn.sha256) {
                rawPayload = activeRaw;
              }
            }
            if (rawPayload === null && sn.sha256) {
              const histRaw = await provider.readFile(`history/${sn.sha256}.md`);
              if (histRaw !== null) rawPayload = histRaw;
            }
            if (rawPayload === null && activeRaw !== null) {
              rawPayload = activeRaw;
            }
          } else {
            let activeErr = null;
            let resolvedPlain = null;
            if (sn.cipherSha256) {
              if (activeRaw !== null && (await sha256Hex(String(activeRaw))) === sn.cipherSha256) {
                rawPayload = activeRaw;
              }
              if (rawPayload === null) {
                const histCipherRaw = await provider.readFile(`history/${sn.cipherSha256}.md.enc`);
                if (histCipherRaw !== null) rawPayload = histCipherRaw;
              }
              if (rawPayload === null && sn.sha256) {
                const histLegacyRaw = await provider.readFile(`history/${sn.sha256}.md.enc`);
                if (histLegacyRaw !== null) rawPayload = histLegacyRaw;
              }
            } else {
              if (activeRaw !== null) {
                try {
                  const dec = await decryptBackupText(String(activeRaw), passphrase);
                  if (!sn.sha256 || (await sha256Hex(dec)) === sn.sha256) {
                    resolvedPlain = dec;
                  }
                } catch (e) {
                  activeErr = e;
                }
              }
              if (resolvedPlain === null) {
                if (sn.sha256) {
                  const histRaw = await provider.readFile(`history/${sn.sha256}.md.enc`);
                  if (histRaw !== null) rawPayload = histRaw;
                }
                if (rawPayload === null && activeRaw !== null) {
                  if (activeErr) throw activeErr;
                  rawPayload = activeRaw;
                }
              }
            }
            if (resolvedPlain !== null) {
              restoredContents.set(sn.id, resolvedPlain);
              continue;
            }
          }
        }

        if (rawPayload === null || rawPayload === undefined) {
          throw new Error(`Missing backup content file for "${sn.title}" (${sn.path || sn.id}).`);
        }

        const plain = isEncrypted ? await decryptBackupText(String(rawPayload), passphrase) : String(rawPayload);
        if (sn.sha256 && (await sha256Hex(plain)) !== sn.sha256) {
          throw new Error(`Backup integrity check failed for "${sn.title}" (${sn.path || sn.id}).`);
        }
        restoredContents.set(sn.id, plain);
      }

      // Step 2: Mandatory automatic pre-restore safety backup!
      if (!opts.skipSafetyBackup) {
        await captureLocalPreRestoreSafetyBackup();
        if (provider && provider.id !== "local-zip" && typeof provider.isConnected === "function" && provider.isConnected() && !isEncrypted && !backupState.encryptionEnabled) {
          try {
            await runIncrementalBackup(provider, { reason: "pre-restore", skipRetention: true });
          } catch (e) {}
        }
      }

      // Step 3: Build next workspace state
      const snapFolders = Array.isArray(manifest.workspace.folders) ? manifest.workspace.folders.map(f => ({ ...f })) : [];
      let nextFolders;
      let nextNotes;
      let nextActiveFolderId;
      let nextActiveNoteId;
      let nextUi;

      if (mode === "replace") {
        nextFolders = snapFolders;
        nextNotes = activeSnapNotes.map(sn => {
          const text = restoredContents.get(sn.id) ?? "";
          const noteRec = {
            id: sn.id,
            folderId: sn.folderId,
            title: sn.title,
            titleManual: Boolean(sn.titleManual),
            kind: sn.kind || "text-note",
            sourceFileName: sn.sourceFileName || "",
            sourcePath: sn.sourcePath || "",
            order: typeof sn.order === "number" ? sn.order : 0,
            createdAt: sn.createdAt || Date.now(),
            updatedAt: sn.updatedAt || Date.now()
          };
          enrichNoteMeta(noteRec, text);
          return noteRec;
        });
        nextActiveFolderId = manifest.workspace.activeFolderId ?? null;
        nextActiveNoteId = manifest.workspace.activeNoteId ?? null;
        nextUi = manifest.workspace.ui ? { ...workspaceState.ui, ...manifest.workspace.ui } : { ...workspaceState.ui };
      } else {
        // Merge mode: retain existing folders/notes, add missing, update differing
        const folderById = new Map((workspaceState.folders || []).map(f => [f.id, { ...f }]));
        for (let i = 0; i < snapFolders.length; i++) {
          if (!folderById.has(snapFolders[i].id)) {
            folderById.set(snapFolders[i].id, { ...snapFolders[i] });
          }
        }
        nextFolders = Array.from(folderById.values());

        const noteById = new Map((workspaceState.notes || []).map(n => [n.id, { ...n }]));
        for (let i = 0; i < activeSnapNotes.length; i++) {
          const sn = activeSnapNotes[i];
          const text = restoredContents.get(sn.id) ?? "";
          const noteRec = {
            id: sn.id,
            folderId: sn.folderId,
            title: sn.title,
            titleManual: Boolean(sn.titleManual),
            kind: sn.kind || "text-note",
            sourceFileName: sn.sourceFileName || "",
            sourcePath: sn.sourcePath || "",
            order: typeof sn.order === "number" ? sn.order : noteById.size,
            createdAt: sn.createdAt || Date.now(),
            updatedAt: sn.updatedAt || Date.now()
          };
          enrichNoteMeta(noteRec, text);
          noteById.set(sn.id, noteRec);
        }
        nextNotes = Array.from(noteById.values());
        nextActiveFolderId = workspaceState.activeFolderId || manifest.workspace.activeFolderId || (nextFolders[0] ? nextFolders[0].id : null);
        nextActiveNoteId = workspaceState.activeNoteId || manifest.workspace.activeNoteId || (nextNotes[0] ? nextNotes[0].id : null);
        nextUi = { ...workspaceState.ui };
      }

      // Step 4: Persist restored state cleanly to IndexedDB (or localStorage fallback)
      const prevIds = (workspaceState.notes || []).map(n => n.id);
      activeEditVersion++;
      activeSavedVersion = activeEditVersion;
      pendingMetaSaveVersion = 0;
      hasPendingInputSave = false;
      const unsafeNoteRemap = new Map();
      for (let i = 0; i < nextNotes.length; i++) {
        const n = nextNotes[i];
        if (!isSafeWorkspaceId(n.id)) {
          const safeId = generateId("nte");
          unsafeNoteRemap.set(n.id, safeId);
          if (restoredContents.has(n.id)) {
            restoredContents.set(safeId, restoredContents.get(n.id));
            restoredContents.delete(n.id);
          }
          n.id = safeId;
        }
      }
      if (nextActiveNoteId && unsafeNoteRemap.has(nextActiveNoteId)) {
        nextActiveNoteId = unsafeNoteRemap.get(nextActiveNoteId);
      }
      workspaceState = normalizeWorkspaceState({
        version: 2,
        activeFolderId: nextActiveFolderId,
        activeNoteId: nextActiveNoteId,
        ui: nextUi,
        folders: nextFolders,
        notes: nextNotes
      });

      volatileNoteContents.clear();
      savedNoteSignatures.clear();
      clearNoteContentCache();
      noteSummaryCache.clear();
      clearSaveTimers(true);

      if (isIdbActive()) {
        if (mode === "replace") {
          await clarityDb.clearWorkspaceStores();
        }
        const entriesToWrite = [];
        for (let i = 0; i < workspaceState.notes.length; i++) {
          const n = workspaceState.notes[i];
          if (restoredContents.has(n.id)) {
            entriesToWrite.push({ note: n, content: restoredContents.get(n.id) });
            savedNoteSignatures.set(n.id, { hash: n.hash, size: n.size });
          }
        }
        const BATCH = 50;
        for (let i = 0; i < entriesToWrite.length; i += BATCH) {
          await clarityDb.putNotesAndContentsBatch(entriesToWrite.slice(i, i + BATCH));
        }
        await clarityDb.putMeta(buildWorkspaceMetaRecord());
      } else {
        if (mode === "replace") {
          for (let i = 0; i < prevIds.length; i++) safeRemoveStorage(NOTE_CONTENT_PREFIX + prevIds[i]);
        }
        for (const [id, text] of restoredContents.entries()) {
          safeSetStorage(NOTE_CONTENT_PREFIX + id, text);
        }
        saveWorkspaceIndex();
      }

      applyWorkspaceUiState();
      if (workspaceState.activeNoteId) {
        const activeNote = workspaceState.notes.find(n => n.id === workspaceState.activeNoteId) || null;
        const activeText = restoredContents.has(workspaceState.activeNoteId)
          ? restoredContents.get(workspaceState.activeNoteId)
          : (isIdbActive() ? await getNoteContentAsync(workspaceState.activeNoteId) : getNoteContent(workspaceState.activeNoteId));
        cacheNoteContent(workspaceState.activeNoteId, activeText);
        if (input) input.value = activeText;
        setActiveFileName(activeNote ? activeNote.title : "");
      } else {
        if (input) input.value = "";
        setActiveFileName("");
      }
      syncWorkspaceView();
      await renderPreview();
      return { restoredNotes: restoredContents.size, mode, totalNotes: workspaceState.notes.length };
    }

    // ---- Backup Settings, Triggers & Liquid Glass UI Controller ----
    function saveBackupSettings() {
      const payload = {
        activeTarget: backupState.activeTarget,
        intervalMinutes: backupState.intervalMinutes,
        retention: { ...backupState.retention },
        encryptionEnabled: backupState.encryptionEnabled,
        lastBackupAt: backupState.lastBackupAt,
        lastBackupSummary: backupState.lastBackupSummary
      };
      if (isIdbActive()) {
        trackIdbOp(clarityDb.putBackupState(BACKUP_SETTINGS_KEY, payload).catch(() => {}));
      } else {
        safeSetStorage("clarityPadBackupSettings", JSON.stringify(payload));
      }
    }

    async function loadBackupSettingsAndHandles() {
      let saved = null;
      if (isIdbActive()) {
        saved = await clarityDb.getBackupState(BACKUP_SETTINGS_KEY).catch(() => null);
        const safety = await clarityDb.getBackupState(BACKUP_SAFETY_SNAPSHOT_KEY).catch(() => null);
        backupState.hasLocalSafetySnapshot = Boolean(safety && safety.manifest);
      } else {
        try {
          const raw = safeGetStorage("clarityPadBackupSettings");
          if (raw) saved = JSON.parse(raw);
        } catch (e) {}
      }
      if (saved && typeof saved === "object") {
        if (typeof saved.activeTarget === "string" && backupProviders.has(saved.activeTarget)) {
          backupState.activeTarget = saved.activeTarget;
        }
        if (typeof saved.intervalMinutes === "number" && saved.intervalMinutes >= 0) {
          backupState.intervalMinutes = saved.intervalMinutes;
        }
        if (saved.retention && typeof saved.retention === "object") {
          const parseRet = (val, def, min, max) => {
            const n = (val === undefined || val === null || val === "") ? NaN : Number(val);
            return Number.isFinite(n) ? Math.max(min, Math.min(max, Math.floor(n))) : def;
          };
          backupState.retention = {
            keepRecent: parseRet(saved.retention.keepRecent, 10, 1, 100),
            keepDaily: parseRet(saved.retention.keepDaily, 7, 0, 60),
            keepWeekly: parseRet(saved.retention.keepWeekly, 4, 0, 52)
          };
        }
        backupState.encryptionEnabled = Boolean(saved.encryptionEnabled);
        backupState.lastBackupAt = saved.lastBackupAt || null;
        backupState.lastBackupSummary = saved.lastBackupSummary || "";
      }
      for (const pid of ["local-fs", "icloud-drive"]) {
        const p = backupProviders.get(pid);
        if (p && typeof p.restoreSavedHandle === "function") {
          await p.restoreSavedHandle();
        }
      }
      restartPeriodicBackupTimer();
      renderBackupPanelUi();
    }

    function restartPeriodicBackupTimer() {
      if (backupState.autoTimer) {
        clearInterval(backupState.autoTimer);
        backupState.autoTimer = null;
      }
      if (backupState.intervalMinutes > 0 && typeof setInterval === "function") {
        const ms = backupState.intervalMinutes * 60 * 1000;
        backupState.autoTimer = setInterval(() => {
          triggerAutoBackupIfDirty("periodic");
        }, ms);
      }
    }

    async function triggerAutoBackupIfDirty(reason = "periodic") {
      if (backupState.busy || backupState.encryptionEnabled) return; // Never prompt or encrypt without user passphrase
      const provider = backupProviders.get(backupState.activeTarget);
      if (!provider || provider.id === "local-zip" || !provider.isConnected()) return;
      const fp = computeWorkspaceFingerprint();
      if (fp === backupState.lastBackupWorkspaceFingerprint) return;
      try {
        backupState.busy = true;
        renderBackupPanelUi();
        await runIncrementalBackup(provider, { reason, encrypted: false });
      } catch (e) {
        // Silent background error surfaced on panel badge
      } finally {
        backupState.busy = false;
        renderBackupPanelUi();
      }
    }

    function triggerVisibilityBackupIfDirty() {
      if (backupState.intervalMinutes <= 0) return;
      triggerAutoBackupIfDirty("visibility");
    }

    function setBackupBanner(text, kind = "info") {
      const el = document.getElementById("backupFeedbackBanner");
      if (!el) return;
      if (!text) {
        el.hidden = true;
        el.textContent = "";
        el.className = "backup-banner";
        return;
      }
      el.hidden = false;
      el.textContent = text;
      el.className = "backup-banner" + (kind && kind !== "info" ? " " + kind : "");
    }

    function renderBackupPanelUi() {
      const provider = backupProviders.get(backupState.activeTarget);
      const isAvail = Boolean(provider && provider.isAvailable());
      const isConn = Boolean(provider && provider.isConnected());
      const needsPerm = Boolean(provider && typeof provider.needsPermission === "function" && provider.needsPermission());

      // Status badge & #moreMenu pill
      const badge = document.getElementById("backupStatusBadge");
      const menuVal = document.getElementById("backupMenuStatusValue");
      let statusText = "Not configured";
      let statusCls = "";
      let menuLabel = "Off";
      if (backupState.busy) {
        statusText = "Working…";
        statusCls = "busy";
        menuLabel = "Syncing";
      } else if (needsPerm) {
        statusText = "Permission needed";
        statusCls = "err";
        menuLabel = "Reconnect";
      } else if (backupState.lastBackupAt) {
        statusText = isConn ? "Ready" : "Saved";
        statusCls = "ok";
        menuLabel = backupState.intervalMinutes > 0 ? `Auto (${backupState.intervalMinutes}m)` : "Ready";
      } else if (isConn && backupState.activeTarget !== "local-zip") {
        statusText = "Connected";
        statusCls = "ok";
        menuLabel = "Ready";
      }
      if (badge) {
        badge.textContent = statusText;
        badge.className = "backup-status-badge" + (statusCls ? " " + statusCls : "");
      }
      if (menuVal) menuVal.textContent = menuLabel;

      // Target tabs
      const tabsWrap = document.getElementById("backupProviderTabs");
      if (tabsWrap && tabsWrap.querySelectorAll) {
        tabsWrap.querySelectorAll("[data-provider]").forEach(btn => {
          const pid = btn.getAttribute("data-provider");
          btn.classList.toggle("active", pid === backupState.activeTarget);
        });
      }

      // Target-specific guidance (8-State Matrix: Empty / Disabled / Recovery)
      const hintEl = document.getElementById("backupTargetHint");
      const connectBtn = document.getElementById("backupConnectBtn");
      const reconnectBtn = document.getElementById("backupReconnectBtn");
      const nowBtn = document.getElementById("backupNowBtn");
      const targetName = provider && typeof provider.getDisplayTarget === "function" ? provider.getDisplayTarget() : "";

      if (hintEl) {
        if (backupState.activeTarget === "local-fs") {
          if (!isAvail) {
            hintEl.textContent = "Direct folder access requires Chrome, Edge, or Arc. On Safari/Firefox, use Download ZIP and Restore from ZIP below.";
          } else if (needsPerm) {
            hintEl.textContent = `Folder "${targetName}" was remembered from your last session. Click Grant Permission to resume backups.`;
          } else if (isConn) {
            hintEl.textContent = `Connected folder: "${targetName}". Notes are saved as readable Markdown files plus incremental snapshots.`;
          } else {
            hintEl.textContent = "Pick any local folder. ClarityPad stores readable notes/<Folder>/<Title>.md files and incremental snapshots.";
          }
        } else if (backupState.activeTarget === "icloud-drive") {
          if (!isAvail) {
            hintEl.textContent = "Safari/Firefox does not expose direct folder handles. Click Download ZIP and save the archive inside iCloud Drive; macOS syncs it across your devices.";
          } else if (needsPerm) {
            hintEl.textContent = `iCloud Drive folder "${targetName}" needs permission re-confirmation for this session.`;
          } else if (isConn) {
            hintEl.textContent = `Connected to iCloud Drive subfolder "${targetName}". macOS automatically syncs changes to iCloud.`;
          } else {
            hintEl.textContent = "Choose a subfolder inside iCloud Drive (e.g. iCloud Drive/ClarityPad Backups). Note: Chrome blocks selecting the root iCloud Drive directory directly, so pick or create a subfolder inside it.";
          }
        } else if (backupState.activeTarget === "local-zip") {
          hintEl.textContent = "Works in every browser (Safari, Firefox, Chrome, file://). Download a full readable .zip snapshot or restore from any previous ClarityPad .zip archive.";
        } else if (backupState.activeTarget === "google-drive") {
          const disabledReason = provider && typeof provider.getDisabledReason === "function" ? provider.getDisabledReason() : "";
          if (!isAvail) {
            hintEl.textContent = disabledReason || "Google Drive is opt-in and currently unavailable.";
          } else if (isConn) {
            hintEl.textContent = `Connected to Google Drive ("ClarityPad Backups" folder, drive.file scope only).`;
          } else {
            hintEl.textContent = "Opt-in cloud backup to your own Google Drive (ClarityPad Backups folder, drive.file scope only). Off by default — zero external requests until you sign in.";
          }
        }
      }

      if (connectBtn) {
        connectBtn.hidden = backupState.activeTarget === "local-zip";
        connectBtn.disabled = !isAvail || backupState.busy;
        connectBtn.textContent = backupState.activeTarget === "google-drive"
          ? (isConn ? "Reconnect Google Drive" : "Sign in with Google")
          : (isConn ? "Change Folder" : "Choose Folder");
      }
      if (reconnectBtn) {
        reconnectBtn.hidden = !needsPerm;
        reconnectBtn.disabled = backupState.busy;
      }
      if (nowBtn) {
        nowBtn.disabled = backupState.busy || (!isConn && backupState.activeTarget !== "local-zip");
        nowBtn.textContent = backupState.busy ? "Backing up…" : (backupState.activeTarget === "local-zip" ? "Create ZIP Backup" : "Backup Now");
      }

      // Last backup + storage summary
      const summaryEl = document.getElementById("backupLastSummary");
      if (summaryEl) {
        const lastStr = backupState.lastBackupAt ? new Date(backupState.lastBackupAt).toLocaleString() : "Never";
        const estStr = storageEstimateCache && storageEstimateCache.available && storageEstimateCache.quota > 0
          ? `${formatStorageBytes(storageEstimateCache.usage)} / ${formatStorageBytes(storageEstimateCache.quota)}`
          : (isIdbActive() ? "IndexedDB" : "localStorage");
        const detail = backupState.lastBackupSummary ? ` (${backupState.lastBackupSummary})` : "";
        summaryEl.textContent = `Last backup: ${lastStr}${detail} · Storage: ${estStr}`;
      }

      // Auto-backup interval pills
      const intWrap = document.getElementById("backupIntervalPills");
      if (intWrap && intWrap.querySelectorAll) {
        intWrap.querySelectorAll("[data-interval]").forEach(btn => {
          const val = Number(btn.getAttribute("data-interval"));
          btn.classList.toggle("active", val === backupState.intervalMinutes);
        });
      }

      // Retention inputs
      const rEl = document.getElementById("backupKeepRecent");
      const dEl = document.getElementById("backupKeepDaily");
      const wEl = document.getElementById("backupKeepWeekly");
      if (rEl && document.activeElement !== rEl) rEl.value = String(backupState.retention.keepRecent);
      if (dEl && document.activeElement !== dEl) dEl.value = String(backupState.retention.keepDaily);
      if (wEl && document.activeElement !== wEl) wEl.value = String(backupState.retention.keepWeekly);

      // Encryption toggle & passphrase field
      const encBtn = document.getElementById("backupEncryptToggle");
      const passInput = document.getElementById("backupPassphraseInput");
      if (encBtn) {
        encBtn.classList.toggle("active", backupState.encryptionEnabled);
        encBtn.setAttribute("aria-pressed", String(backupState.encryptionEnabled));
        encBtn.textContent = backupState.encryptionEnabled ? "Encryption: AES-GCM On" : "Encryption: Off";
      }
      if (passInput) {
        passInput.hidden = !backupState.encryptionEnabled && !(backupState.selectedSnapshot && backupState.selectedSnapshot.encrypted);
      }

      const safetyBtn = document.getElementById("backupRestoreSafetyBtn");
      if (safetyBtn) safetyBtn.hidden = !backupState.hasLocalSafetySnapshot;

      renderBackupSnapshotListUi();
    }

    function renderBackupSnapshotListUi() {
      const listEl = document.getElementById("backupSnapshotList");
      if (!listEl) return;
      listEl.innerHTML = "";
      if (!backupState.snapshots || backupState.snapshots.length === 0) {
        const li = document.createElement("li");
        li.className = "backup-meta-line";
        li.textContent = "No snapshots found in this destination yet.";
        listEl.appendChild(li);
        return;
      }
      for (let i = 0; i < backupState.snapshots.length; i++) {
        const snap = backupState.snapshots[i];
        const activeCount = (snap.notes || []).filter(n => !n.deleted).length;
        const folderCount = (snap.workspace && snap.workspace.folders ? snap.workspace.folders.length : 0);
        const li = document.createElement("li");
        li.className = "backup-snapshot-row" + (backupState.selectedSnapshot && backupState.selectedSnapshot.snapshotId === snap.snapshotId ? " selected" : "");
        const info = document.createElement("div");
        info.className = "backup-snapshot-info";
        const strong = document.createElement("strong");
        strong.textContent = `${new Date(snap.timestamp || Date.now()).toLocaleString()}${snap.encrypted ? " 🔒" : ""}`;
        const meta = document.createElement("span");
        meta.textContent = `${activeCount} notes · ${folderCount} folders${snap.reason && snap.reason !== "manual" ? ` · ${snap.reason}` : ""}`;
        info.appendChild(strong);
        info.appendChild(meta);

        const btn = document.createElement("button");
        btn.type = "button";
        btn.className = "backup-pill";
        btn.textContent = "Preview Restore";
        btn.onclick = () => previewBackupSnapshot(snap, backupProviders.get(backupState.activeTarget), null);

        li.appendChild(info);
        li.appendChild(btn);
        listEl.appendChild(li);
      }
    }

    async function openBackupPanel() {
      closeMoreMenu();
      const backdrop = document.getElementById("backupBackdrop");
      if (backdrop && backdrop.classList) backdrop.classList.add("open");
      setBackupBanner("");
      await refreshStorageEstimate(false);
      renderBackupPanelUi();
      const provider = backupProviders.get(backupState.activeTarget);
      if (provider && provider.isConnected() && provider.id !== "local-zip") {
        await refreshBackupSnapshots();
      }
    }

    function closeBackupPanel() {
      const backdrop = document.getElementById("backupBackdrop");
      if (backdrop && backdrop.classList) backdrop.classList.remove("open");
      const passInput = document.getElementById("backupPassphraseInput");
      if (passInput) passInput.value = "";
      clearBackupDiffPreview();
    }

    function selectBackupTarget(targetId) {
      if (!backupProviders.has(targetId)) return;
      backupState.activeTarget = targetId;
      backupState.snapshots = [];
      clearBackupDiffPreview();
      setBackupBanner("");
      saveBackupSettings();
      renderBackupPanelUi();
      const provider = backupProviders.get(targetId);
      if (provider && provider.isConnected() && provider.id !== "local-zip") {
        refreshBackupSnapshots();
      }
    }

    function setBackupIntervalMinutes(minutes) {
      backupState.intervalMinutes = Math.max(0, Number(minutes) || 0);
      saveBackupSettings();
      restartPeriodicBackupTimer();
      renderBackupPanelUi();
    }

    function updateBackupRetentionFromUi() {
      const rEl = document.getElementById("backupKeepRecent");
      const dEl = document.getElementById("backupKeepDaily");
      const wEl = document.getElementById("backupKeepWeekly");
      const parseNum = (el, def, min, max) => {
        const raw = el && el.value !== "" && el.value !== null && el.value !== undefined ? Number(el.value) : NaN;
        return Number.isFinite(raw) ? Math.max(min, Math.min(max, Math.floor(raw))) : def;
      };
      backupState.retention = {
        keepRecent: parseNum(rEl, 10, 1, 100),
        keepDaily: parseNum(dEl, 7, 0, 60),
        keepWeekly: parseNum(wEl, 4, 0, 52)
      };
      saveBackupSettings();
    }

    function toggleBackupEncryption() {
      backupState.encryptionEnabled = !backupState.encryptionEnabled;
      saveBackupSettings();
      renderBackupPanelUi();
      if (backupState.encryptionEnabled) {
        const passInput = document.getElementById("backupPassphraseInput");
        if (passInput && typeof passInput.focus === "function") passInput.focus();
      }
    }

    async function connectActiveBackupProvider() {
      const provider = backupProviders.get(backupState.activeTarget);
      if (!provider) return;
      setBackupBanner("");
      try {
        backupState.busy = true;
        renderBackupPanelUi();
        const res = await provider.connect();
        if (res && res.ok) {
          setBackupBanner(`Connected to ${res.label || provider.label}.`, "success");
          await refreshBackupSnapshots();
        } else {
          setBackupBanner("Folder permission was not granted.", "warning");
        }
      } catch (err) {
        const msg = err && err.message ? err.message : String(err);
        if (err && err.name === "AbortError") {
          setBackupBanner("Folder selection cancelled.", "info");
        } else if (/system files|blocked|security/i.test(msg) && backupState.activeTarget === "icloud-drive") {
          setBackupBanner("Chrome blocks selecting the root iCloud Drive folder. Create or pick a subfolder inside iCloud Drive (e.g. iCloud Drive/ClarityPad Backups).", "error");
        } else {
          setBackupBanner(msg, "error");
        }
      } finally {
        backupState.busy = false;
        renderBackupPanelUi();
      }
    }

    async function reauthorizeActiveBackupProvider() {
      const provider = backupProviders.get(backupState.activeTarget);
      if (!provider || typeof provider.reauthorize !== "function") return;
      try {
        const ok = await provider.reauthorize();
        if (ok) {
          setBackupBanner("Folder permission restored.", "success");
          await refreshBackupSnapshots();
        } else {
          setBackupBanner("Permission denied. Click Choose Folder to pick a folder.", "warning");
        }
      } catch (err) {
        setBackupBanner(err && err.message ? err.message : "Could not restore permission.", "error");
      }
      renderBackupPanelUi();
    }

    async function runBackupNow() {
      if (backupState.activeTarget === "local-zip") {
        return exportBackupZipNow();
      }
      const provider = backupProviders.get(backupState.activeTarget);
      if (!provider || !provider.isConnected()) {
        setBackupBanner("Connect a backup destination first.", "warning");
        return null;
      }
      const passInput = document.getElementById("backupPassphraseInput");
      const passphrase = passInput ? passInput.value : "";
      if (backupState.encryptionEnabled && !passphrase) {
        setBackupBanner("Enter a passphrase to encrypt this backup (passphrase is never stored).", "error");
        if (passInput && typeof passInput.focus === "function") passInput.focus();
        return null;
      }
      try {
        backupState.busy = true;
        setBackupBanner("Running incremental backup…", "info");
        renderBackupPanelUi();
        const res = await runIncrementalBackup(provider, {
          reason: "manual",
          encrypted: backupState.encryptionEnabled,
          passphrase,
          onProgress: (done, total) => setBackupBanner(`Backing up ${done} / ${total} notes…`, "info")
        });
        setBackupBanner(`Backup complete: ${res.writtenCount} written, ${res.unchangedCount} unchanged${res.deletedCount ? `, ${res.deletedCount} removed` : ""}.`, "success");
        await refreshBackupSnapshots();
        return res;
      } catch (err) {
        setBackupBanner(err && err.message ? err.message : "Backup failed.", "error");
        return null;
      } finally {
        backupState.busy = false;
        renderBackupPanelUi();
      }
    }

    async function exportBackupZipNow() {
      const zipProvider = backupProviders.get("local-zip");
      const passInput = document.getElementById("backupPassphraseInput");
      const passphrase = passInput ? passInput.value : "";
      if (backupState.encryptionEnabled && !passphrase) {
        setBackupBanner("Enter a passphrase for encrypted ZIP backup.", "error");
        if (passInput && typeof passInput.focus === "function") passInput.focus();
        return null;
      }
      try {
        backupState.busy = true;
        zipProvider.clear();
        setBackupBanner("Packaging ZIP backup…", "info");
        renderBackupPanelUi();
        const res = await runIncrementalBackup(zipProvider, {
          reason: "zip-export",
          encrypted: backupState.encryptionEnabled,
          passphrase,
          skipRetention: true
        });
        const zipBytes = zipProvider.exportZipBytes();
        const blob = new Blob([zipBytes], { type: "application/zip" });
        const url = URL.createObjectURL(blob);
        const a = document.createElement("a");
        a.href = url;
        a.download = `claritypad-backup-${new Date().toISOString().slice(0, 10)}.zip`;
        a.click();
        setTimeout(() => URL.revokeObjectURL(url), 1500);
        setBackupBanner(`ZIP backup downloaded (${res.totalNotes} notes, ${formatStorageBytes(zipBytes.byteLength)}).`, "success");
        return res;
      } catch (err) {
        setBackupBanner(err && err.message ? err.message : "ZIP export failed.", "error");
        return null;
      } finally {
        backupState.busy = false;
        renderBackupPanelUi();
      }
    }

    function triggerZipRestorePicker() {
      const inp = document.getElementById("backupZipInput");
      if (inp && typeof inp.click === "function") {
        inp.value = "";
        inp.click();
      }
    }

    async function loadZipFileForRestore(file) {
      if (!file) return;
      const zipProvider = backupProviders.get("local-zip");
      try {
        const buf = await file.arrayBuffer();
        zipProvider.loadZipBytes(new Uint8Array(buf));
        const snaps = await listBackupSnapshots(zipProvider);
        if (snaps.length === 0) {
          setBackupBanner("This ZIP does not contain a valid ClarityPad manifest.json.", "error");
          return;
        }
        backupState.snapshots = snaps;
        await previewBackupSnapshot(snaps[0], zipProvider, null);
        setBackupBanner(`Loaded ZIP archive (${snaps[0].notes.filter(n => !n.deleted).length} notes). Review diff below before restoring.`, "info");
      } catch (err) {
        setBackupBanner(err && err.message ? err.message : "Failed to read ZIP archive.", "error");
      }
      renderBackupPanelUi();
    }

    async function refreshBackupSnapshots() {
      const provider = backupProviders.get(backupState.activeTarget);
      if (!provider || !provider.isConnected() || provider.id === "local-zip") {
        backupState.snapshots = [];
        renderBackupSnapshotListUi();
        return [];
      }
      try {
        backupState.snapshots = await listBackupSnapshots(provider);
      } catch (err) {
        backupState.snapshots = [];
        setBackupBanner(err && err.message ? err.message : "Could not list snapshots.", "error");
      }
      renderBackupSnapshotListUi();
      return backupState.snapshots;
    }

    async function previewBackupSnapshot(manifest, provider, inlineContents = null) {
      backupState.selectedSnapshot = manifest;
      backupState.selectedSnapshotProvider = provider;
      backupState.selectedSnapshotContents = inlineContents;
      const diff = await computeSnapshotRestoreDiff(manifest);
      backupState.selectedDiff = diff;

      const diffPanel = document.getElementById("backupDiffPanel");
      const diffHeading = document.getElementById("backupDiffHeading");
      const diffCounts = document.getElementById("backupDiffCounts");
      const diffSamples = document.getElementById("backupDiffSamples");
      if (diffPanel) diffPanel.hidden = false;
      if (diffHeading) {
        diffHeading.textContent = `Snapshot from ${new Date(manifest.timestamp || Date.now()).toLocaleString()}${manifest.encrypted ? " (Encrypted — passphrase required)" : ""}`;
      }
      if (diffCounts) {
        diffCounts.innerHTML =
          `<span class="diff-chip add">+${diff.added.length} added</span>` +
          `<span class="diff-chip mod">~${diff.changed.length} changed</span>` +
          `<span class="diff-chip del">-${diff.deleted.length} removed (Replace mode)</span>`;
      }
      if (diffSamples) {
        diffSamples.innerHTML = "";
        const lines = [];
        diff.added.slice(0, 4).forEach(x => lines.push(`+ ${x.title}`));
        diff.changed.slice(0, 4).forEach(x => lines.push(`~ ${x.title}`));
        diff.deleted.slice(0, 4).forEach(x => lines.push(`- ${x.title}`));
        if (lines.length === 0) lines.push("Workspace already matches this snapshot.");
        lines.forEach(txt => {
          const li = document.createElement("li");
          li.textContent = txt;
          diffSamples.appendChild(li);
        });
      }
      renderBackupPanelUi();
    }

    async function previewLocalSafetyBackup() {
      let safety = window.__lastPreRestoreSafetyBackup || null;
      if (!safety && isIdbActive()) {
        safety = await clarityDb.getBackupState(BACKUP_SAFETY_SNAPSHOT_KEY).catch(() => null);
      }
      if (!safety || !safety.manifest) {
        setBackupBanner("No pre-restore safety backup found.", "warning");
        return;
      }
      await previewBackupSnapshot(safety.manifest, null, safety.contents || {});
      setBackupBanner("Previewing automatic pre-restore safety backup.", "info");
    }

    function clearBackupDiffPreview() {
      backupState.selectedSnapshot = null;
      backupState.selectedSnapshotProvider = null;
      backupState.selectedSnapshotContents = null;
      backupState.selectedDiff = null;
      const diffPanel = document.getElementById("backupDiffPanel");
      if (diffPanel) diffPanel.hidden = true;
    }

    async function applySelectedSnapshotRestore(mode) {
      if (!backupState.selectedSnapshot) return null;
      const passInput = document.getElementById("backupPassphraseInput");
      const passphrase = passInput ? passInput.value : "";
      if (backupState.selectedSnapshot.encrypted && !passphrase) {
        setBackupBanner("This snapshot is encrypted. Enter its passphrase above before restoring.", "error");
        if (passInput) {
          passInput.hidden = false;
          if (typeof passInput.focus === "function") passInput.focus();
        }
        return null;
      }
      try {
        backupState.busy = true;
        setBackupBanner("Creating automatic safety backup and restoring…", "info");
        renderBackupPanelUi();
        const res = await restoreFromBackupSnapshot(
          backupState.selectedSnapshotProvider,
          backupState.selectedSnapshot,
          {
            mode,
            passphrase,
            inlineContents: backupState.selectedSnapshotContents
          }
        );
        clearBackupDiffPreview();
        setBackupBanner(`Restore complete (${res.mode}): ${res.totalNotes} notes in workspace.`, "success");
        showToast(`✓ Restored ${res.restoredNotes} notes (${res.mode}).`, 3500);
        return res;
      } catch (err) {
        setBackupBanner(err && err.message ? err.message : "Restore failed.", "error");
        return null;
      } finally {
        backupState.busy = false;
        renderBackupPanelUi();
      }
    }

    const backupZipInputEl = document.getElementById("backupZipInput");
    if (backupZipInputEl && typeof backupZipInputEl.addEventListener === "function") {
      backupZipInputEl.addEventListener("change", async function() {
        const f = this.files && this.files[0];
        this.value = "";
        if (f) await loadZipFileForRestore(f);
      });
    }

    if (typeof window !== "undefined") {
      window.__clarityBackup = {
        providers: backupProviders,
        state: backupState,
        GOOGLE_DRIVE_CLIENT_ID,
        GOOGLE_DRIVE_SCOPE,
        createMemoryBackupProvider,
        createGoogleDriveBackupProvider,
        runIncrementalBackup,
        listBackupSnapshots,
        computeSnapshotRestoreDiff,
        restoreFromBackupSnapshot,
        selectSnapshotsToRetain,
        buildBackupNotePaths,
        encryptBackupText,
        decryptBackupText,
        sha256Hex
      };
    }

