// Deterministic seeded synthetic corpus generator for ClarityPad performance benchmarks.
// Generates 1000 mixed-size Markdown documents (50KB-300KB + 1MB-5MB) with realistic
// frontmatter, <think> cards, inline/display LaTeX, matrices, cases, tables, code fences, and Mermaid.

export const DEFAULT_SEED = 20261127;

export const CORPUS_FOLDERS = [
  'Algorithms',
  'Linear Algebra',
  'Machine Learning',
  'Distributed Systems',
  'Operating Systems',
  'Physics',
  'Calculus',
  'Databases',
  'Compilers',
  'Cryptography',
  'Statistics',
  'Architecture',
];

export function mulberry32(seed) {
  let a = seed >>> 0;
  return function next() {
    a |= 0;
    a = (a + 0x6d2b79f5) | 0;
    let t = Math.imul(a ^ (a >>> 15), 1 | a);
    t = (t + Math.imul(t ^ (t >>> 7), 61 | t)) ^ t;
    return ((t ^ (t >>> 14)) >>> 0) / 4294967296;
  };
}

function buildSectionChunk(docIndex, secIndex) {
  const variants = secIndex % 4;
  if (variants === 0) {
    return [
      `## Section ${secIndex}: Gradient Dynamics & Stability (${docIndex}.${secIndex})`,
      '',
      `For iteration $k = ${secIndex}$, parameter vector $\\theta_k \\in \\mathbb{R}^d$ updates with learning rate \\eta_k and regularization \\lambda_k = 0.0${(secIndex % 9) + 1} while inference cost stays at $12.50 per million tokens.`,
      '',
      `$$\\mathcal{L}_{${secIndex}}(\\theta) = \\frac{1}{N}\\sum_{i=1}^{N} (y_i - \\hat{y}_i)^2 + \\lambda \\lVert \\theta \\rVert_2^2$$`,
      '',
      '| Stage | Baseline (ms) | Candidate (ms) | Speedup |',
      '| :--- | ---: | ---: | ---: |',
      `| Parse ${secIndex} | ${140 + (secIndex % 50)} | ${18 + (secIndex % 11)} | 7.8x |`,
      `| Render ${secIndex} | ${620 + (secIndex % 90)} | ${45 + (secIndex % 19)} | 13.7x |`,
      '',
      '```javascript',
      `export function updateStep_${secIndex}(weights, grads, lr = 0.01) {`,
      '  let normSq = 0;',
      '  for (let i = 0; i < weights.length; i++) {',
      '    weights[i] -= lr * grads[i];',
      '    normSq += weights[i] * weights[i];',
      '  }',
      '  return Math.sqrt(normSq);',
      '}',
      '```',
      '',
    ].join('\n');
  }

  if (variants === 1) {
    return [
      `### Subsection ${secIndex}: Matrix Decomposition & Piecewise Bounds`,
      '',
      `Observe that inline transform $A_${secIndex} = U \\Sigma V^T$ preserves norm bounds ||x - y|| <= ||x|| + ||y|| and maps $\\alpha_${secIndex} \\to \\beta_${secIndex}$.`,
      '',
      '$$',
      '\\begin{pmatrix}',
      `a_{11}^{(${secIndex})} & a_{12} \\\\`,
      `a_{21} & a_{22}^{(${secIndex})}`,
      '\\end{pmatrix}',
      '\\begin{pmatrix} x_1 \\\\ x_2 \\end{pmatrix}',
      '=',
      '\\begin{cases}',
      '\\lambda_1 x_1 + \\epsilon & \\text{if } x_1 \\ge 0 \\\\',
      '-\\lambda_2 x_2 & \\text{otherwise}',
      '\\end{cases}',
      '$$',
      '',
      `Reference code \`decomposeBlock_${secIndex}(matrix)\` and endpoint https://example.org/spec/${docIndex}/${secIndex} remain verbatim.`,
      '',
    ].join('\n');
  }

  if (variants === 2) {
    return [
      `## Section ${secIndex}: Consensus & Storage Throughput`,
      '',
      '> [!NOTE]',
      `> Batching transactions at checkpoint ${secIndex} eliminates synchronous main-thread stalls while retaining deterministic checksums.`,
      '',
      `Throughput follows $\\mu_${secIndex} = \\frac{B}{T_{\\text{commit}} + T_{\\text{hash}}}$ with $99.9\\%$ tail latency below $45\\,\\text{ms}$ and estimated budget $29.99.`,
      '',
      '```python',
      `def verify_batch_${secIndex}(records):`,
      '    total = 0',
      '    for rec in records:',
      '        total += rec["bytes"]',
      '    return total',
      '```',
      '',
    ].join('\n');
  }

  return [
    `### Section ${secIndex}: Signal Analysis & Convergence`,
    '',
    `Given $\\int_0^\\infty e^{-s t} f_{${secIndex}}(t)\\,dt = F_{${secIndex}}(s)$, spectral energy concentrates around $\\omega_${secIndex} = 2\\pi f_0$ with residual error $\\varepsilon < 10^{-6}$.`,
    '',
    `$$\\operatorname{Attention}_{${secIndex}}(Q, K, V) = \\operatorname{softmax}\\left(\\frac{Q K^T}{\\sqrt{d_k}}\\right) V$$`,
    '',
    `- Checkpoint ${secIndex}.a: Verify invariant $\\nabla \\cdot E = \\rho / \\varepsilon_0$.`,
    `- Checkpoint ${secIndex}.b: Keep inline code \`hashChunk(${secIndex})\` intact without math leakage.`,
    '',
  ].join('\n');
}

export function generateDocumentContent({ docIndex, title, folder, targetBytes, includeMermaid = true, includeThink = false }) {
  const parts = [
    '---',
    `title: ${title}`,
    `folder: ${folder}`,
    `docId: synthetic-${String(docIndex).padStart(4, '0')}`,
    `targetBytes: ${targetBytes}`,
    '---',
    '',
    `# ${title}`,
    '',
  ];

  if (includeThink) {
    parts.push(
      '<think>',
      `Deriving outline for ${title}: verify LaTeX macro consistency, table column stability, and block partitioning.`,
      '</think>',
      ''
    );
  }

  if (includeMermaid) {
    parts.push(
      '```mermaid',
      'flowchart LR',
      `  A[Input ${docIndex}] --> B[Worker Parser]`,
      '  B --> C[DOMPurify]',
      '  C --> D[Lazy MathJax]',
      '```',
      ''
    );
  }

  let currentLen = parts.join('\n').length;
  let sec = 1;
  // Build repeating pool of 16 distinct section templates per doc for speed on 3MB-5MB files
  const blockPool = [];
  for (let p = 0; p < 16; p++) {
    blockPool.push(buildSectionChunk(docIndex, p + 1));
  }

  while (currentLen < targetBytes) {
    const chunk = sec <= 16
      ? blockPool[sec - 1]
      : blockPool[(sec - 1) % 16].replace(/Section \d+:/, `Section ${sec}:`).replace(/Subsection \d+:/, `Subsection ${sec}:`);
    parts.push(chunk);
    currentLen += chunk.length + 1;
    sec++;
  }

  return parts.join('\n');
}

/**
 * Produces deterministic metadata descriptors for N files (default 1000).
 * Distribution for count=1000:
 *  - doc 0: exact 1.0 MB canonical document (used for 1 MB open benchmark)
 *  - doc 1: exact 3.0 MB canonical document (used for 3 MB typing & render benchmark)
 *  - doc 2: exact 5.0 MB canonical document
 *  - docs 3..4: 3.5 MB, 4.2 MB
 *  - docs 5..24 (20 docs): 1.0 MB - 2.0 MB
 *  - remaining docs: 50 KB - 260 KB (mostly 50-300 KB as specified)
 */
export function buildCorpusPlan({ count = 1000, seed = DEFAULT_SEED } = {}) {
  const rand = mulberry32(seed);
  const plan = [];

  for (let i = 0; i < count; i++) {
    const folder = CORPUS_FOLDERS[i % CORPUS_FOLDERS.length];
    let targetBytes;
    let role = 'standard';

    if (i === 0) {
      targetBytes = 1024 * 1024; // 1.0 MB
      role = 'canonical-1mb';
    } else if (i === 1) {
      targetBytes = 3 * 1024 * 1024; // 3.0 MB
      role = 'canonical-3mb';
    } else if (i === 2 && count >= 10) {
      targetBytes = 5 * 1024 * 1024; // 5.0 MB
      role = 'canonical-5mb';
    } else if (i === 3 && count >= 50) {
      targetBytes = Math.round(3.5 * 1024 * 1024);
      role = 'large-multi-mb';
    } else if (i === 4 && count >= 50) {
      targetBytes = Math.round(4.2 * 1024 * 1024);
      role = 'large-multi-mb';
    } else if (i >= 5 && i < 25 && count >= 100) {
      targetBytes = Math.round((1.0 + rand() * 1.0) * 1024 * 1024); // 1-2 MB
      role = 'large-1to2mb';
    } else {
      targetBytes = Math.round((50 + rand() * 210) * 1024); // 50-260 KB
    }

    const padded = String(i + 1).padStart(4, '0');
    const slugTag = role === 'standard' ? 'note' : role;
    const fileName = `${padded}_${folder.toLowerCase().replace(/\s+/g, '_')}_${slugTag}.md`;
    const title = `${folder} Spec ${padded}`;

    plan.push({
      docIndex: i,
      fileName,
      title,
      folder,
      targetBytes,
      role,
      includeMermaid: i % 5 === 0 || role !== 'standard',
      includeThink: i % 4 === 0 || role !== 'standard',
    });
  }

  return plan;
}
