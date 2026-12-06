#!/usr/bin/env node
/**
 * Lightweight static WCAG / accessibility & UI invariants verifier for ClarityPad.
 * Validates `index.html` and `src/` zero-dependency without needing a browser.
 */
import fs from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const rootDir = path.resolve(__dirname, "..");
const htmlPath = path.join(rootDir, "index.html");

function getAttr(attrs, name) {
  const re = new RegExp(`(?:^|\\s)${name}\\s*=\\s*(?:"([^"]*)"|'([^']*)'|([^\\s>]+))`, "i");
  const m = attrs.match(re);
  if (!m) return null;
  return m[1] ?? m[2] ?? m[3] ?? "";
}

function stripTagsAndSvg(inner) {
  return String(inner || "")
    .replace(/<svg[\s\S]*?<\/svg>/gi, "")
    .replace(/<[^>]+>/g, "")
    .trim();
}

function runChecks() {
  if (!fs.existsSync(htmlPath)) {
    console.error("FAIL: index.html missing.");
    process.exit(1);
  }
  const html = fs.readFileSync(htmlPath, "utf8");
  const violations = [];

  // 1. Document language & title
  const htmlTag = html.match(/<html\b([^>]*)>/i);
  const lang = htmlTag ? getAttr(htmlTag[1], "lang") : null;
  if (!lang || !lang.trim()) {
    violations.push("Missing non-empty lang attribute on <html>.");
  }

  const titleMatch = html.match(/<title>([\s\S]*?)<\/title>/i);
  if (!titleMatch || !titleMatch[1].trim()) {
    violations.push("Missing non-empty <title> element.");
  }

  // 2. Banned patterns across HTML/CSS/JS
  if (/<select\b/i.test(html)) {
    violations.push("Forbidden <select> element detected (must use custom accessible menus/buttons).");
  }
  if (html.includes("10.5px")) {
    violations.push("Forbidden sub-11px CSS font-size '10.5px' detected.");
  }

  // 3. CSS focus & reduced-motion + accessible contrast token checks
  if (!html.includes(":focus-visible")) {
    violations.push("Missing :focus-visible keyboard focus styling.");
  }
  if (!html.includes("@media (prefers-reduced-motion: reduce)")) {
    violations.push("Missing @media (prefers-reduced-motion: reduce) CSS rule.");
  }
  if (!html.includes("--accent-prominent")) {
    violations.push("Missing WCAG AA --accent-prominent contrast token.");
  }

  // 4. Static DOM landmark & interactive accessible-name audit
  const bodyMatch = html.match(/<body>([\s\S]*)<\/body>/i);
  if (!bodyMatch) {
    violations.push("Missing <body> landmark container.");
  } else {
    const body = bodyMatch[1]
      .replace(/<script[\s\S]*?<\/script>/gi, "")
      .replace(/<style[\s\S]*?<\/style>/gi, "")
      .replace(/<!--[\s\S]*?-->/g, "");

    if (!/<main\b/i.test(body)) violations.push("Missing <main> landmark.");
    if (!/<aside\b/i.test(body)) violations.push("Missing <aside> landmark.");
    if (!/(?:<nav\b|role\s*=\s*["']navigation["'])/i.test(body)) {
      violations.push("Missing navigation landmark (<nav> or role='navigation').");
    }

    let buttonCount = 0;
    for (const m of body.matchAll(/<button\b([^>]*)>([\s\S]*?)<\/button>/gi)) {
      buttonCount++;
      const attrs = m[1];
      const text = stripTagsAndSvg(m[2]);
      if (!getAttr(attrs, "aria-label") && !getAttr(attrs, "aria-labelledby") && !getAttr(attrs, "title") && !text) {
        violations.push(`Button lacks accessible name: ${m[0].slice(0, 100)}`);
      }
    }

    let linkCount = 0;
    for (const m of body.matchAll(/<a\b([^>]*)>([\s\S]*?)<\/a>/gi)) {
      linkCount++;
      const attrs = m[1];
      const text = stripTagsAndSvg(m[2]);
      if (!getAttr(attrs, "aria-label") && !getAttr(attrs, "aria-labelledby") && !getAttr(attrs, "title") && !text) {
        violations.push(`Link lacks accessible name: ${m[0].slice(0, 100)}`);
      }
    }

    const labelFors = new Set(
      [...body.matchAll(/<label\b[^>]*for\s*=\s*(?:"([^"]*)"|'([^']*)')/gi)].map((m) => m[1] || m[2] || "")
    );
    let inputCount = 0;
    for (const m of body.matchAll(/<(input|textarea)\b([^>]*)>/gi)) {
      const tag = m[1].toLowerCase();
      const attrs = m[2];
      const type = (getAttr(attrs, "type") || "").toLowerCase();
      if (tag === "input" && type === "hidden") continue;
      inputCount++;
      const id = getAttr(attrs, "id");
      const before = body.slice(Math.max(0, m.index - 400), m.index);
      const insideLabel = before.lastIndexOf("<label") > before.lastIndexOf("</label>");
      if (
        !getAttr(attrs, "aria-label") &&
        !getAttr(attrs, "aria-labelledby") &&
        !(id && labelFors.has(id)) &&
        !insideLabel
      ) {
        violations.push(`Form control <${tag}> lacks accessible label: ${m[0].slice(0, 100)}`);
      }
    }

    let imgCount = 0;
    for (const m of body.matchAll(/<img\b([^>]*)>/gi)) {
      imgCount++;
      if (getAttr(m[1], "alt") === null) {
        violations.push(`<img> lacks alt attribute: ${m[0].slice(0, 100)}`);
      }
    }

    if (violations.length === 0) {
      console.log(
        `OK: a11y-check passed (lang="${lang}", ${buttonCount} buttons, ${linkCount} links, ${inputCount} inputs/textareas, ${imgCount} imgs, 0 <select>)`
      );
      return;
    }
  }

  console.error(`FAIL: ${violations.length} accessibility violation(s) found:`);
  violations.forEach((v, idx) => console.error(`  ${idx + 1}. ${v}`));
  process.exit(1);
}

runChecks();
