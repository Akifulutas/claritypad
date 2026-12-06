#!/usr/bin/env node
/**
 * Zero-dependency build pipeline assembling root single-file `index.html` from `src/`.
 * Usage:
 *   node scripts/build.mjs          Write `index.html` from `src/`
 *   node scripts/build.mjs --check  Verify `index.html` matches `src/` byte-for-byte
 */
import fs from "node:fs";
import path from "node:path";
import crypto from "node:crypto";
import { fileURLToPath } from "node:url";

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const rootDir = path.resolve(__dirname, "..");
const srcDir = path.join(rootDir, "src");
const outFile = path.join(rootDir, "index.html");

const REQUIRED_PARTS = [
  "head.html",
  "styles.css",
  "body.html",
  "app-core.js",
  "shared-spaces.js",
  "tail.html"
];

function readPart(filename) {
  const full = path.join(srcDir, filename);
  if (!fs.existsSync(full)) {
    throw new Error(`Missing source module: src/${filename}`);
  }
  return fs.readFileSync(full, "utf8");
}

function assembleHtml() {
  const parts = Object.fromEntries(REQUIRED_PARTS.map((name) => [name, readPart(name)]));
  return (
    parts["head.html"] +
    "  <style>\n" +
    parts["styles.css"] +
    "  </style>\n" +
    parts["body.html"] +
    "  <script>\n" +
    parts["app-core.js"] +
    parts["shared-spaces.js"] +
    "  </script>\n" +
    parts["tail.html"]
  );
}

function sha256(buf) {
  return crypto.createHash("sha256").update(buf).digest("hex");
}

function main() {
  const checkMode = process.argv.includes("--check");
  const built = assembleHtml();
  const builtBuf = Buffer.from(built, "utf8");
  const digest = sha256(builtBuf);

  if (checkMode) {
    if (!fs.existsSync(outFile)) {
      console.error("ERROR: index.html does not exist. Run `npm run build`.");
      process.exit(1);
    }
    const currentBuf = fs.readFileSync(outFile);
    if (Buffer.compare(currentBuf, builtBuf) !== 0) {
      console.error(
        `ERROR: index.html (${currentBuf.length} B, sha256:${sha256(currentBuf).slice(0, 12)}) ` +
        `is out of date with src/ (${builtBuf.length} B, sha256:${digest.slice(0, 12)}). Run \`npm run build\`.`
      );
      process.exit(1);
    }
    console.log(`OK: index.html matches src/ (${builtBuf.length} bytes, sha256:${digest.slice(0, 12)})`);
    return;
  }

  fs.writeFileSync(outFile, builtBuf);
  console.log(`Built index.html from src/ (${builtBuf.length} bytes, sha256:${digest.slice(0, 12)})`);
}

main();
