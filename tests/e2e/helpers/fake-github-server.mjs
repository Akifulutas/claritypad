import crypto from 'node:crypto';
import http from 'node:http';

export function gitBlobSha1(content) {
  const buf = Buffer.from(String(content ?? ''), 'utf8');
  const header = Buffer.from(`blob ${buf.length}\0`, 'utf8');
  return crypto.createHash('sha1').update(header).update(buf).digest('hex');
}

function sha1Hex(input) {
  return crypto.createHash('sha1').update(input).digest('hex');
}

function computeTreeSha(entriesMap) {
  const lines = Array.from(entriesMap.entries())
    .sort(([a], [b]) => (a < b ? -1 : a > b ? 1 : 0))
    .map(([p, sha]) => `100644 ${p}\0${sha}`);
  return sha1Hex(`tree ${lines.length}\0${lines.join('\n')}`);
}

function computeCommitSha({ treeSha, parents, message, author, seq }) {
  return sha1Hex(
    JSON.stringify({ treeSha, parents, message, author, seq })
  );
}

function normalizePath(p) {
  return String(p || '').replace(/^\/+/, '');
}

function parseBody(rawBuf, contentType = '') {
  const text = rawBuf.toString('utf8');
  if (!text) return {};
  const ct = String(contentType || '').toLowerCase();
  if (ct.includes('application/x-www-form-urlencoded')) {
    const params = new URLSearchParams(text);
    const out = {};
    for (const [k, v] of params.entries()) out[k] = v;
    return out;
  }
  try {
    return JSON.parse(text);
  } catch {
    const params = new URLSearchParams(text);
    const out = {};
    for (const [k, v] of params.entries()) out[k] = v;
    return out;
  }
}

function corsHeaders(origin) {
  return {
    'Access-Control-Allow-Origin': origin || '*',
    'Access-Control-Allow-Methods': 'GET, POST, PUT, PATCH, DELETE, OPTIONS, HEAD',
    'Access-Control-Allow-Headers': 'Authorization, Content-Type, Accept, If-None-Match, X-GitHub-Api-Version, X-Requested-With',
    'Access-Control-Expose-Headers': 'ETag, X-RateLimit-Limit, X-RateLimit-Remaining, X-RateLimit-Reset, Retry-After, X-OAuth-Scopes, X-GitHub-Api-Version',
    'Access-Control-Max-Age': '86400',
    'Vary': 'Origin',
  };
}

function buildUnifiedPatch(oldText, newText) {
  const oldLines = oldText ? oldText.split('\n') : [];
  const newLines = newText ? newText.split('\n') : [];
  const lines = [`@@ -1,${oldLines.length} +1,${newLines.length} @@`];
  for (const l of oldLines) lines.push(`-${l}`);
  for (const l of newLines) lines.push(`+${l}`);
  return lines.join('\n');
}

export async function startFakeGitHubServer(options = {}) {
  let baseUrl = '';
  let nextId = 100;
  let commitSeq = 1;
  let requestSeq = 1;

  const usersByLogin = new Map();
  const usersByToken = new Map();
  const repos = new Map(); // key: `${owner.toLowerCase()}/${name.toLowerCase()}`
  const deviceSessions = new Map(); // device_code -> session
  const requests = [];
  const nextPatchHooks = new Map(); // repoKey -> Array<fn>

  const deviceFlowConfig = {
    login: options.defaultDeviceLogin || 'alice',
    userCode: options.defaultUserCode || 'ABCD-1234',
    autoAuthorizeAfterPolls: options.autoAuthorizeAfterPolls ?? 1,
    interval: options.devicePollInterval ?? 1,
    error: options.error || null,
  };

  const faultConfig = {
    asyncForkChecks: 0,
    rateLimitStatus: null, // e.g. 403 or 429
    rateLimitRetryAfter: 1,
    rateLimitRemaining: 4999,
    rateLimitLimit: 5000,
    customHandler: null,
  };

  function makeAvatarUrl(login) {
    return `${baseUrl}/avatars/${encodeURIComponent(login)}.svg`;
  }

  function registerUser({ login, token, name, email, id } = {}) {
    const cleanLogin = String(login);
    const user = {
      login: cleanLogin,
      id: id || ++nextId,
      name: name || cleanLogin,
      email: email || `${cleanLogin}@example.com`,
      token: token || `gho_fake_${cleanLogin}_token`,
      scopes: 'repo',
      get avatar_url() {
        return makeAvatarUrl(cleanLogin);
      },
      get html_url() {
        return `${baseUrl}/users/${encodeURIComponent(cleanLogin)}`;
      },
    };
    usersByLogin.set(cleanLogin.toLowerCase(), user);
    usersByToken.set(user.token, user);
    return user;
  }

  function serializeUser(u) {
    if (!u) return null;
    return {
      login: u.login,
      id: u.id,
      type: 'User',
      name: u.name,
      email: u.email,
      avatar_url: u.avatar_url,
      html_url: u.html_url,
    };
  }

  // Seed default test personas
  registerUser({ login: 'alice', token: 'gho_fake_alice_token', name: 'Alice Owner', email: 'alice@example.com', id: 1001 });
  registerUser({ login: 'bob', token: 'gho_fake_bob_token', name: 'Bob Editor', email: 'bob@example.com', id: 1002 });
  registerUser({ login: 'carol', token: 'gho_fake_carol_token', name: 'Carol Contributor', email: 'carol@example.com', id: 1003 });
  registerUser({ login: 'dave', token: 'gho_fake_dave_token', name: 'Dave Reader', email: 'dave@example.com', id: 1004 });

  function getUserByLogin(login) {
    const key = String(login || '').toLowerCase();
    const byLogin = usersByLogin.get(key);
    if (byLogin) return byLogin;
    if (key.includes('@')) {
      for (const u of usersByLogin.values()) {
        if (String(u.email || '').toLowerCase() === key) return u;
      }
    }
    return null;
  }

  function repoKey(owner, name) {
    return `${String(owner || '').toLowerCase()}/${String(name || '').toLowerCase()}`;
  }

  function getRepoRecord(owner, name) {
    return repos.get(repoKey(owner, name)) || null;
  }

  function resolvePermissions(repo, authUser) {
    if (!authUser) {
      return null;
    }
    const loginLc = authUser.login.toLowerCase();
    if (repo.owner.toLowerCase() === loginLc) {
      return { admin: true, maintain: true, push: true, pull: true };
    }
    const collab = repo.collaborators.get(loginLc);
    if (collab) {
      return { ...collab.permissions };
    }
    if (!repo.private) {
      return { admin: false, maintain: false, push: false, pull: true };
    }
    return null;
  }

  function canReadRepo(repo, authUser) {
    if (!repo.private) return true;
    return Boolean(resolvePermissions(repo, authUser)?.pull);
  }

  function canPushRepo(repo, authUser) {
    return Boolean(resolvePermissions(repo, authUser)?.push);
  }

  function canAdminRepo(repo, authUser) {
    return Boolean(resolvePermissions(repo, authUser)?.admin);
  }

  function serializeRepo(repo, authUser) {
    const ownerUser = getUserByLogin(repo.owner) || {
      login: repo.owner,
      id: 9000,
      avatar_url: makeAvatarUrl(repo.owner),
      html_url: `${baseUrl}/users/${encodeURIComponent(repo.owner)}`,
    };
    const perms = resolvePermissions(repo, authUser);
    const out = {
      id: repo.id,
      name: repo.name,
      full_name: `${repo.owner}/${repo.name}`,
      private: repo.private,
      visibility: repo.private ? 'private' : 'public',
      default_branch: repo.defaultBranch,
      description: repo.description || '',
      topics: [...repo.topics],
      fork: Boolean(repo.fork),
      owner: serializeUser(ownerUser),
      html_url: `${baseUrl}/${repo.owner}/${repo.name}`,
      updated_at: repo.updatedAt,
    };
    if (perms) {
      out.permissions = perms;
    }
    if (repo.parent) {
      out.parent = { full_name: repo.parent };
    }
    return out;
  }

  function storeBlob(repo, content) {
    const text = String(content ?? '');
    const sha = gitBlobSha1(text);
    const size = Buffer.byteLength(text, 'utf8');
    repo.blobs.set(sha, { sha, content: text, size });
    return sha;
  }

  function resolveTreeFromRefOrSha(repo, refOrSha) {
    if (!refOrSha) return null;
    if (repo.trees.has(refOrSha)) {
      return { treeSha: refOrSha, entries: repo.trees.get(refOrSha) };
    }
    if (repo.commits.has(refOrSha)) {
      const c = repo.commits.get(refOrSha);
      return { treeSha: c.treeSha, entries: repo.trees.get(c.treeSha) };
    }
    const branchKey = refOrSha.startsWith('heads/') ? refOrSha : `heads/${refOrSha}`;
    if (repo.refs.has(branchKey)) {
      const commitSha = repo.refs.get(branchKey);
      const c = repo.commits.get(commitSha);
      if (c) return { treeSha: c.treeSha, entries: repo.trees.get(c.treeSha) };
    }
    return null;
  }

  function resolveCommitSha(repo, refOrSha) {
    if (!refOrSha) {
      return repo.refs.get(`heads/${repo.defaultBranch}`) || null;
    }
    if (repo.commits.has(refOrSha)) return refOrSha;
    const branchKey = refOrSha.startsWith('heads/') ? refOrSha : `heads/${refOrSha}`;
    if (repo.refs.has(branchKey)) return repo.refs.get(branchKey);
    return null;
  }

  function isAncestor(repo, ancestorSha, descendantSha) {
    if (!ancestorSha || !descendantSha) return false;
    if (ancestorSha === descendantSha) return true;
    const visited = new Set();
    const stack = [descendantSha];
    while (stack.length > 0) {
      const cur = stack.pop();
      if (visited.has(cur)) continue;
      visited.add(cur);
      const c = repo.commits.get(cur);
      if (!c) continue;
      for (const p of c.parents) {
        if (p === ancestorSha) return true;
        if (!visited.has(p)) stack.push(p);
      }
    }
    return false;
  }

  function buildTreePayload(repo, treeSha, recursive = false) {
    const entries = repo.trees.get(treeSha) || new Map();
    const out = [];
    const dirs = new Set();

    for (const [filePath, blobSha] of entries.entries()) {
      const blob = repo.blobs.get(blobSha);
      const parts = filePath.split('/');
      if (recursive) {
        for (let i = 1; i < parts.length; i++) {
          dirs.add(parts.slice(0, i).join('/'));
        }
        out.push({
          path: filePath,
          mode: '100644',
          type: 'blob',
          sha: blobSha,
          size: blob ? blob.size : 0,
        });
      } else if (parts.length === 1) {
        out.push({
          path: filePath,
          mode: '100644',
          type: 'blob',
          sha: blobSha,
          size: blob ? blob.size : 0,
        });
      } else {
        dirs.add(parts[0]);
      }
    }

    for (const d of dirs) {
      out.push({
        path: d,
        mode: '040000',
        type: 'tree',
        sha: sha1Hex(`dir:${treeSha}:${d}`),
      });
    }

    out.sort((a, b) => (a.path < b.path ? -1 : a.path > b.path ? 1 : 0));
    return {
      sha: treeSha,
      truncated: false,
      tree: out,
    };
  }

  function createCommitOnRepo(repo, {
    files = {},
    deletes = [],
    message = 'Update notes',
    authorLogin = repo.owner,
    branch = repo.defaultBranch,
    date = null,
    parents = null,
  } = {}) {
    const branchKey = branch.startsWith('heads/') ? branch : `heads/${branch}`;
    const prevCommitSha = repo.refs.get(branchKey) || null;
    const prevCommit = prevCommitSha ? repo.commits.get(prevCommitSha) : null;
    const baseEntries = prevCommit ? new Map(repo.trees.get(prevCommit.treeSha) || []) : new Map();

    for (const delPath of deletes) {
      baseEntries.delete(normalizePath(delPath));
    }
    for (const [filePath, content] of Object.entries(files)) {
      const norm = normalizePath(filePath);
      if (content === null) {
        baseEntries.delete(norm);
      } else {
        const blobSha = storeBlob(repo, content);
        baseEntries.set(norm, blobSha);
      }
    }

    const treeSha = computeTreeSha(baseEntries);
    repo.trees.set(treeSha, baseEntries);

    const user = getUserByLogin(authorLogin) || {
      login: authorLogin,
      name: authorLogin,
      email: `${authorLogin}@example.com`,
      avatar_url: makeAvatarUrl(authorLogin),
    };
    const commitDate = date || new Date(Date.now() + commitSeq * 1000).toISOString();
    const author = {
      name: user.name || user.login,
      email: user.email || `${user.login}@example.com`,
      date: commitDate,
    };
    const parentList = parents !== null ? parents : (prevCommitSha ? [prevCommitSha] : []);
    const sha = computeCommitSha({
      treeSha,
      parents: parentList,
      message,
      author,
      seq: commitSeq++,
    });

    const commitRec = {
      sha,
      treeSha,
      parents: parentList,
      message,
      author,
      committer: author,
      authorLogin: user.login,
    };
    repo.commits.set(sha, commitRec);
    repo.refs.set(branchKey, sha);
    repo.updatedAt = commitDate;
    return commitRec;
  }

  function serializeRestCommit(commitRec) {
    const user = getUserByLogin(commitRec.authorLogin) || {
      login: commitRec.authorLogin,
      id: 9000,
      avatar_url: makeAvatarUrl(commitRec.authorLogin),
      html_url: `${baseUrl}/users/${encodeURIComponent(commitRec.authorLogin)}`,
    };
    return {
      sha: commitRec.sha,
      commit: {
        message: commitRec.message,
        author: commitRec.author,
        committer: commitRec.committer,
        tree: { sha: commitRec.treeSha },
      },
      author: serializeUser(user),
      committer: serializeUser(user),
      parents: commitRec.parents.map(p => ({ sha: p })),
    };
  }

  function serializeGitCommit(commitRec) {
    return {
      sha: commitRec.sha,
      message: commitRec.message,
      tree: { sha: commitRec.treeSha },
      parents: commitRec.parents.map(p => ({ sha: p })),
      author: commitRec.author,
      committer: commitRec.committer,
    };
  }

  function serializeInvitation(inv, repo) {
    return {
      id: inv.id,
      repository: serializeRepo(repo, getUserByLogin(repo.owner)),
      invitee: serializeUser(inv.invitee),
      inviter: serializeUser(inv.inviter),
      permissions: inv.permissions || 'write',
      created_at: inv.created_at,
      expired: false,
      url: `${baseUrl}/repos/${repo.owner}/${repo.name}/invitations/${inv.id}`,
    };
  }

  function computePullMergeable(baseRepo, pr) {
    if (pr.forceConflict) return false;
    if (pr.state !== 'open') return false;
    const headRepo = getRepoRecord(pr.head.owner, pr.head.repoName);
    if (!headRepo) return false;
    const baseHeadSha = baseRepo.refs.get(`heads/${pr.base.ref}`);
    const baseOriginSha = pr.base.sha;
    if (baseHeadSha === baseOriginSha) return true;

    const originTree = resolveTreeFromRefOrSha(baseRepo, baseOriginSha)?.entries || new Map();
    const currentTree = resolveTreeFromRefOrSha(baseRepo, baseHeadSha)?.entries || new Map();
    const prTree = resolveTreeFromRefOrSha(headRepo, pr.head.sha)?.entries || new Map();

    const allPaths = new Set([...originTree.keys(), ...currentTree.keys(), ...prTree.keys()]);
    for (const p of allPaths) {
      const o = originTree.get(p) || null;
      const c = currentTree.get(p) || null;
      const h = prTree.get(p) || null;
      if (c !== o && h !== o && c !== h) {
        return false;
      }
    }
    return true;
  }

  function serializePull(baseRepo, pr) {
    const headRepo = getRepoRecord(pr.head.owner, pr.head.repoName);
    const mergeable = computePullMergeable(baseRepo, pr);
    return {
      id: pr.id,
      number: pr.number,
      state: pr.state,
      merged: Boolean(pr.merged),
      title: pr.title,
      body: pr.body || '',
      user: serializeUser(pr.user),
      created_at: pr.created_at,
      updated_at: pr.updated_at,
      mergeable,
      mergeable_state: mergeable ? 'clean' : 'dirty',
      head: {
        ref: pr.head.ref,
        label: `${pr.head.owner}:${pr.head.ref}`,
        sha: pr.head.sha,
        user: serializeUser(getUserByLogin(pr.head.owner)),
        repo: headRepo ? serializeRepo(headRepo, pr.user) : null,
      },
      base: {
        ref: pr.base.ref,
        label: `${baseRepo.owner}:${pr.base.ref}`,
        sha: pr.base.sha,
        user: serializeUser(getUserByLogin(baseRepo.owner)),
        repo: serializeRepo(baseRepo, getUserByLogin(baseRepo.owner)),
      },
    };
  }

  function createRepoInternal({
    owner,
    name,
    isPrivate = true,
    description = '',
    defaultBranch = 'main',
    autoInit = true,
    topics = [],
    files = null,
    collaborators = [],
    invitations = [],
    fork = false,
    parent = null,
  }) {
    const key = repoKey(owner, name);
    const now = new Date().toISOString();
    const repo = {
      id: ++nextId,
      owner,
      name,
      private: Boolean(isPrivate),
      description,
      defaultBranch,
      topics: [...topics],
      fork,
      parent,
      updatedAt: now,
      blobs: new Map(),
      trees: new Map(),
      commits: new Map(),
      refs: new Map(),
      collaborators: new Map(),
      invitations: new Map(),
      pulls: new Map(),
      nextPullNumber: 1,
      inviteLimitRemaining: null, // null = unlimited; number = remaining invites before 50/day error
      notReadyChecksRemaining: 0,
    };

    for (const c of collaborators) {
      const login = typeof c === 'string' ? c : c.login;
      const u = getUserByLogin(login) || registerUser({ login });
      const perms = (typeof c === 'object' && c.permissions) || { admin: false, maintain: false, push: true, pull: true };
      repo.collaborators.set(u.login.toLowerCase(), { user: u, permissions: perms });
    }

    for (const invSpec of invitations) {
      const login = typeof invSpec === 'string' ? invSpec : invSpec.login;
      const invitee = getUserByLogin(login) || registerUser({ login });
      const inviter = getUserByLogin(owner) || registerUser({ login: owner });
      const invId = ++nextId;
      repo.invitations.set(invId, {
        id: invId,
        invitee,
        inviter,
        permissions: (typeof invSpec === 'object' && invSpec.permissions) || 'write',
        created_at: now,
      });
    }

    if (files && Object.keys(files).length > 0) {
      createCommitOnRepo(repo, {
        files,
        message: `Create space ${name}`,
        authorLogin: owner,
        branch: defaultBranch,
      });
    } else if (autoInit) {
      createCommitOnRepo(repo, {
        files: { 'README.md': `# ${name}\n` },
        message: 'Initial commit',
        authorLogin: owner,
        branch: defaultBranch,
      });
    }

    repos.set(key, repo);
    return repo;
  }

  function sendJson(res, origin, status, payload, extraHeaders = {}) {
    const body = payload === null ? Buffer.alloc(0) : Buffer.from(JSON.stringify(payload), 'utf8');
    const headers = {
      ...corsHeaders(origin),
      'X-GitHub-Api-Version': '2022-11-28',
      'X-RateLimit-Limit': String(faultConfig.rateLimitLimit),
      'X-RateLimit-Remaining': String(faultConfig.rateLimitRemaining),
      'X-RateLimit-Reset': String(Math.floor(Date.now() / 1000) + 3600),
      'Cache-Control': 'no-store',
      ...extraHeaders,
    };
    if (payload !== null) {
      headers['Content-Type'] = 'application/json; charset=utf-8';
      headers['Content-Length'] = String(body.length);
    }
    res.writeHead(status, headers);
    res.end(body);
    return status;
  }

  function checkEtag(req, res, origin, etag) {
    const inm = req.headers['if-none-match'];
    if (inm && (inm === etag || inm === `W/${etag}` || `W/${inm}` === etag)) {
      res.writeHead(304, {
        ...corsHeaders(origin),
        'ETag': etag,
        'X-GitHub-Api-Version': '2022-11-28',
        'X-RateLimit-Limit': String(faultConfig.rateLimitLimit),
        'X-RateLimit-Remaining': String(faultConfig.rateLimitRemaining),
      });
      res.end();
      return true;
    }
    return false;
  }

  const server = http.createServer(async (req, res) => {
    const origin = req.headers.origin || '*';
    const method = (req.method || 'GET').toUpperCase();
    const reqUrl = new URL(req.url || '/', 'http://127.0.0.1');
    const pathname = reqUrl.pathname;

    const chunks = [];
    for await (const chunk of req) chunks.push(chunk);
    const rawBuf = Buffer.concat(chunks);
    const parsedBody = method === 'GET' || method === 'HEAD' || method === 'OPTIONS'
      ? null
      : parseBody(rawBuf, req.headers['content-type']);

    const reqRecord = {
      seq: requestSeq++,
      timestamp: Date.now(),
      method,
      url: req.url || '/',
      pathname,
      query: Object.fromEntries(reqUrl.searchParams.entries()),
      headers: { ...req.headers },
      body: parsedBody,
      status: 0,
    };
    requests.push(reqRecord);

    const finishJson = (status, payload, extraHeaders = {}) => {
      reqRecord.status = sendJson(res, origin, status, payload, extraHeaders);
    };

    try {
      if (method === 'OPTIONS') {
        res.writeHead(204, corsHeaders(origin));
        res.end();
        reqRecord.status = 204;
        return;
      }

      if (typeof faultConfig.customHandler === 'function') {
        const handled = await faultConfig.customHandler(req, res, reqRecord, { finishJson, corsHeaders });
        if (handled) return;
      }

      // ---- Local SVG avatars (zero external CDN traffic) ----
      const avatarMatch = pathname.match(/^\/avatars\/([^/]+)\.svg$/);
      if (method === 'GET' && avatarMatch) {
        const label = decodeURIComponent(avatarMatch[1]).slice(0, 2).toUpperCase();
        const svg = `<svg xmlns="http://www.w3.org/2000/svg" width="32" height="32" viewBox="0 0 32 32"><rect width="32" height="32" rx="16" fill="#007aff"/><text x="16" y="21" text-anchor="middle" fill="#fff" font-family="sans-serif" font-size="13">${label}</text></svg>`;
        const buf = Buffer.from(svg, 'utf8');
        res.writeHead(200, {
          ...corsHeaders(origin),
          'Content-Type': 'image/svg+xml; charset=utf-8',
          'Content-Length': String(buf.length),
          'Cache-Control': 'public, max-age=3600',
        });
        res.end(buf);
        reqRecord.status = 200;
        return;
      }

      // ---- Device Flow Relay Endpoints ----
      if (method === 'POST' && pathname === '/login/device/code') {
        const clientId = String(parsedBody?.client_id || '').trim();
        if (!clientId) {
          return finishJson(400, { error: 'invalid_request', error_description: 'Missing client_id' });
        }
        const scope = String(parsedBody?.scope || 'repo');
        const deviceCode = `dev_${crypto.randomBytes(8).toString('hex')}`;
        const userCode = deviceFlowConfig.userCode;
        deviceSessions.set(deviceCode, {
          deviceCode,
          userCode,
          clientId,
          scope,
          login: deviceFlowConfig.login,
          pollCount: 0,
          approved: false,
          autoAuthorizeAfterPolls: deviceFlowConfig.autoAuthorizeAfterPolls,
          error: deviceFlowConfig.error,
        });
        return finishJson(200, {
          device_code: deviceCode,
          user_code: userCode,
          verification_uri: 'https://github.com/login/device',
          expires_in: 900,
          interval: deviceFlowConfig.interval,
        });
      }

      if (method === 'POST' && pathname === '/login/oauth/access_token') {
        const deviceCode = String(parsedBody?.device_code || '').trim();
        const session = deviceSessions.get(deviceCode);
        if (!session) {
          return finishJson(200, { error: 'expired_token', error_description: 'Unknown or expired device_code' });
        }
        if (session.error) {
          return finishJson(200, { error: session.error, error_description: `Simulated ${session.error}` });
        }
        session.pollCount += 1;
        if (!session.approved && session.pollCount <= session.autoAuthorizeAfterPolls) {
          return finishJson(200, {
            error: 'authorization_pending',
            error_description: 'The authorization request is still pending.',
          });
        }
        session.approved = true;
        const user = getUserByLogin(session.login) || registerUser({ login: session.login });
        return finishJson(200, {
          access_token: user.token,
          token_type: 'bearer',
          scope: session.scope,
        });
      }

      // ---- Simulated Rate-Limit Injection ----
      if (faultConfig.rateLimitStatus && pathname !== '/user') {
        return finishJson(faultConfig.rateLimitStatus, {
          message: 'API rate limit exceeded',
        }, {
          'X-RateLimit-Remaining': '0',
          'Retry-After': String(faultConfig.rateLimitRetryAfter),
        });
      }

      // ---- Auth Extraction ----
      let authUser = null;
      const authHeader = req.headers.authorization || '';
      if (authHeader) {
        const m = authHeader.match(/^(?:Bearer|token)\s+(.+)$/i);
        const token = m ? m[1].trim() : '';
        authUser = usersByToken.get(token) || null;
        if (!authUser) {
          return finishJson(401, { message: 'Bad credentials' });
        }
      }

      // ---- Raw Blob Server: GET /raw/:owner/:repo/:refOrSha/* ----
      const rawMatch = pathname.match(/^\/raw\/([^/]+)\/([^/]+)\/([^/]+)\/(.+)$/);
      if ((method === 'GET' || method === 'HEAD') && rawMatch) {
        const owner = decodeURIComponent(rawMatch[1]);
        const repoName = decodeURIComponent(rawMatch[2]);
        const refOrSha = decodeURIComponent(rawMatch[3]);
        const filePath = normalizePath(rawMatch[4].split('/').map(decodeURIComponent).join('/'));
        const repo = getRepoRecord(owner, repoName);
        if (!repo || !canReadRepo(repo, authUser)) {
          return finishJson(404, { message: 'Not Found' });
        }
        const treeInfo = resolveTreeFromRefOrSha(repo, refOrSha);
        if (!treeInfo) return finishJson(404, { message: 'Not Found' });
        const blobSha = treeInfo.entries.get(filePath);
        if (!blobSha) return finishJson(404, { message: 'Not Found' });
        const blob = repo.blobs.get(blobSha);
        if (!blob) return finishJson(404, { message: 'Not Found' });
        const etag = `"${blobSha}"`;
        if (checkEtag(req, res, origin, etag)) {
          reqRecord.status = 304;
          return;
        }
        const buf = Buffer.from(blob.content, 'utf8');
        res.writeHead(200, {
          ...corsHeaders(origin),
          'Content-Type': 'text/plain; charset=utf-8',
          'Content-Length': String(buf.length),
          'ETag': etag,
          'Cache-Control': 'public, max-age=300',
        });
        res.end(method === 'HEAD' ? Buffer.alloc(0) : buf);
        reqRecord.status = 200;
        return;
      }

      // ---- Authenticated User Endpoints ----
      if (method === 'GET' && pathname === '/user') {
        if (!authUser) return finishJson(401, { message: 'Requires authentication' });
        return finishJson(200, serializeUser(authUser), {
          'X-OAuth-Scopes': authUser.scopes || 'repo',
        });
      }

      if (method === 'GET' && pathname === '/user/repos') {
        if (!authUser) return finishJson(401, { message: 'Requires authentication' });
        const list = [];
        for (const repo of repos.values()) {
          if (resolvePermissions(repo, authUser)?.pull &&
              (repo.owner.toLowerCase() === authUser.login.toLowerCase() || repo.collaborators.has(authUser.login.toLowerCase()))) {
            list.push(serializeRepo(repo, authUser));
          }
        }
        return finishJson(200, list);
      }

      if (method === 'POST' && pathname === '/user/repos') {
        if (!authUser) return finishJson(401, { message: 'Requires authentication' });
        const name = String(parsedBody?.name || '').trim();
        if (!name) {
          return finishJson(422, { message: 'Repository creation failed.', errors: [{ field: 'name', message: 'cannot be blank' }] });
        }
        if (getRepoRecord(authUser.login, name)) {
          return finishJson(422, {
            message: 'Repository creation failed.',
            errors: [{ resource: 'Repository', code: 'custom', field: 'name', message: 'name already exists on this account' }],
          });
        }
        const repo = createRepoInternal({
          owner: authUser.login,
          name,
          isPrivate: parsedBody?.private !== undefined ? Boolean(parsedBody.private) : true,
          description: String(parsedBody?.description || ''),
          autoInit: parsedBody?.auto_init !== undefined ? Boolean(parsedBody.auto_init) : true,
        });
        return finishJson(201, serializeRepo(repo, authUser));
      }

      if (method === 'GET' && pathname === '/user/repository_invitations') {
        if (!authUser) return finishJson(401, { message: 'Requires authentication' });
        const out = [];
        for (const repo of repos.values()) {
          for (const inv of repo.invitations.values()) {
            if (inv.invitee.login.toLowerCase() === authUser.login.toLowerCase()) {
              out.push(serializeInvitation(inv, repo));
            }
          }
        }
        return finishJson(200, out);
      }

      const userInvMatch = pathname.match(/^\/user\/repository_invitations\/(\d+)$/);
      if (userInvMatch && (method === 'PATCH' || method === 'DELETE')) {
        if (!authUser) return finishJson(401, { message: 'Requires authentication' });
        const invId = Number(userInvMatch[1]);
        for (const repo of repos.values()) {
          const inv = repo.invitations.get(invId);
          if (inv) {
            if (inv.invitee.login.toLowerCase() !== authUser.login.toLowerCase()) {
              return finishJson(403, { message: 'Forbidden' });
            }
            repo.invitations.delete(invId);
            if (method === 'PATCH') {
              repo.collaborators.set(authUser.login.toLowerCase(), {
                user: authUser,
                permissions: { admin: false, maintain: false, push: true, pull: true },
              });
            }
            return finishJson(204, null);
          }
        }
        return finishJson(404, { message: 'Not Found' });
      }

      // ---- Public User Lookup & Search Endpoints (UX-3) ----
      const publicUserMatch = pathname.match(/^\/users\/([^/]+)$/);
      if (method === 'GET' && publicUserMatch) {
        const loginRaw = decodeURIComponent(publicUserMatch[1]);
        const user = usersByLogin.get(loginRaw.toLowerCase()) || null;
        if (!user) return finishJson(404, { message: 'Not Found' });
        return finishJson(200, serializeUser(user));
      }

      if (method === 'GET' && pathname === '/search/users') {
        const rawQ = String(reqUrl.searchParams.get('q') || '').trim();
        if (!rawQ) {
          return finishJson(422, {
            message: 'Validation Failed',
            errors: [{ resource: 'Search', field: 'q', code: 'missing' }],
          });
        }
        const tokens = rawQ.split(/\s+/).filter(Boolean);
        let inEmail = false;
        let inLogin = false;
        const terms = [];
        for (const tok of tokens) {
          const lower = tok.toLowerCase();
          const inMatch = lower.match(/^in:(.+)$/);
          if (inMatch) {
            const fields = inMatch[1].split(',');
            if (fields.includes('email')) inEmail = true;
            if (fields.includes('login')) inLogin = true;
            continue;
          }
          if (/^(type|repos|followers|created):/.test(lower)) continue;
          terms.push(lower);
        }
        const queryTerm = terms.join(' ').trim();
        const perPage = Math.max(1, Math.min(100, Number(reqUrl.searchParams.get('per_page') || 30)));
        const items = [];
        if (queryTerm) {
          for (const u of usersByLogin.values()) {
            const emailLc = String(u.email || '').toLowerCase();
            const loginLc = String(u.login || '').toLowerCase();
            const nameLc = String(u.name || '').toLowerCase();
            let matched = false;
            if (inEmail && !inLogin) {
              matched = emailLc === queryTerm;
            } else if (inLogin && !inEmail) {
              matched = loginLc === queryTerm || loginLc.includes(queryTerm);
            } else {
              matched = loginLc === queryTerm || loginLc.includes(queryTerm) || emailLc === queryTerm || nameLc.includes(queryTerm);
            }
            if (matched) items.push(serializeUser(u));
          }
        }
        return finishJson(200, {
          total_count: items.length,
          incomplete_results: false,
          items: items.slice(0, perPage),
        });
      }

      // ---- Repo-scoped Endpoints: /repos/:owner/:repo... ----
      const repoPrefixMatch = pathname.match(/^\/repos\/([^/]+)\/([^/]+)(\/.*)?$/);
      if (repoPrefixMatch) {
        const owner = decodeURIComponent(repoPrefixMatch[1]);
        const repoName = decodeURIComponent(repoPrefixMatch[2]);
        const rest = repoPrefixMatch[3] || '';
        const repo = getRepoRecord(owner, repoName);

        if (!repo || !canReadRepo(repo, authUser)) {
          return finishJson(404, { message: 'Not Found' });
        }

        // GET /repos/:o/:r
        if (method === 'GET' && rest === '') {
          const headSha = repo.refs.get(`heads/${repo.defaultBranch}`) || 'empty';
          const etag = `"repo:${repo.id}:${repo.private}:${headSha}:${repo.topics.join(',')}"`;
          if (checkEtag(req, res, origin, etag)) {
            reqRecord.status = 304;
            return;
          }
          return finishJson(200, serializeRepo(repo, authUser), { ETag: etag });
        }

        // PATCH /repos/:o/:r
        if (method === 'PATCH' && rest === '') {
          if (!canAdminRepo(repo, authUser)) return finishJson(403, { message: 'Forbidden' });
          if (typeof parsedBody?.private === 'boolean') repo.private = parsedBody.private;
          if (typeof parsedBody?.description === 'string') repo.description = parsedBody.description;
          repo.updatedAt = new Date().toISOString();
          return finishJson(200, serializeRepo(repo, authUser));
        }

        // GET / PUT /repos/:o/:r/topics
        if (rest === '/topics') {
          if (method === 'GET') {
            return finishJson(200, { names: [...repo.topics] });
          }
          if (method === 'PUT') {
            if (!canAdminRepo(repo, authUser)) return finishJson(403, { message: 'Forbidden' });
            repo.topics = Array.isArray(parsedBody?.names) ? parsedBody.names.map(String) : [];
            return finishJson(200, { names: [...repo.topics] });
          }
        }

        // ---- Git Data API: Refs ----
        const getRefMatch = rest.match(/^\/git\/refs?\/heads\/(.+)$/);
        if (method === 'GET' && getRefMatch) {
          if (repo.notReadyChecksRemaining > 0) {
            repo.notReadyChecksRemaining -= 1;
            return finishJson(404, { message: 'Not Found' });
          }
          const branch = decodeURIComponent(getRefMatch[1]);
          const sha = repo.refs.get(`heads/${branch}`);
          if (!sha) return finishJson(404, { message: 'Not Found' });
          const etag = `"ref:${branch}:${sha}"`;
          if (checkEtag(req, res, origin, etag)) {
            reqRecord.status = 304;
            return;
          }
          return finishJson(200, {
            ref: `refs/heads/${branch}`,
            object: { type: 'commit', sha },
          }, { ETag: etag });
        }

        // POST /repos/:o/:r/git/refs
        if (method === 'POST' && rest === '/git/refs') {
          if (!canPushRepo(repo, authUser)) return finishJson(403, { message: 'Forbidden' });
          if (repo.notReadyChecksRemaining > 0) {
            repo.notReadyChecksRemaining -= 1;
            return finishJson(409, { message: 'Git Repository is empty.' });
          }
          const ref = String(parsedBody?.ref || '');
          const sha = String(parsedBody?.sha || '');
          if (!ref.startsWith('refs/')) return finishJson(422, { message: 'Invalid ref' });
          const key = ref.slice('refs/'.length);
          if (repo.refs.has(key)) {
            return finishJson(422, { message: 'Reference already exists' });
          }
          if (!repo.commits.has(sha)) {
            return finishJson(422, { message: 'Object does not exist' });
          }
          repo.refs.set(key, sha);
          return finishJson(201, { ref, object: { type: 'commit', sha } });
        }

        // PATCH /repos/:o/:r/git/refs/heads/*
        const patchRefMatch = rest.match(/^\/git\/refs\/heads\/(.+)$/);
        if (method === 'PATCH' && patchRefMatch) {
          if (!canPushRepo(repo, authUser)) return finishJson(403, { message: 'Forbidden' });
          const branch = decodeURIComponent(patchRefMatch[1]);
          const branchKey = `heads/${branch}`;
          const key = repoKey(owner, repoName);

          // Run any queued conflict-injection hook right before evaluating fast-forward
          const hooks = nextPatchHooks.get(key);
          if (hooks && hooks.length > 0) {
            const hook = hooks.shift();
            if (typeof hook === 'function') {
              hook(repo);
            }
          }

          const targetSha = String(parsedBody?.sha || '');
          const force = Boolean(parsedBody?.force);
          if (!repo.commits.has(targetSha)) {
            return finishJson(422, { message: 'Object does not exist' });
          }
          const currentSha = repo.refs.get(branchKey);
          if (currentSha && !force && !isAncestor(repo, currentSha, targetSha)) {
            return finishJson(422, { message: 'Update is not a fast forward' });
          }
          repo.refs.set(branchKey, targetSha);
          return finishJson(200, {
            ref: `refs/heads/${branch}`,
            object: { type: 'commit', sha: targetSha },
          });
        }

        // ---- Git Data API: Trees ----
        const getTreeMatch = rest.match(/^\/git\/trees\/([^/]+)$/);
        if (method === 'GET' && getTreeMatch) {
          const shaOrRef = decodeURIComponent(getTreeMatch[1]);
          const resolved = resolveTreeFromRefOrSha(repo, shaOrRef);
          if (!resolved) return finishJson(404, { message: 'Not Found' });
          const recursive = reqUrl.searchParams.get('recursive') === '1' || reqUrl.searchParams.get('recursive') === 'true';
          const etag = `"tree:${resolved.treeSha}:${recursive ? 'r' : 'f'}"`;
          if (checkEtag(req, res, origin, etag)) {
            reqRecord.status = 304;
            return;
          }
          return finishJson(200, buildTreePayload(repo, resolved.treeSha, recursive), { ETag: etag });
        }

        if (method === 'POST' && rest === '/git/trees') {
          if (!canPushRepo(repo, authUser)) return finishJson(403, { message: 'Forbidden' });
          const baseTreeRef = parsedBody?.base_tree;
          const entries = baseTreeRef
            ? new Map(resolveTreeFromRefOrSha(repo, baseTreeRef)?.entries || [])
            : new Map();
          const items = Array.isArray(parsedBody?.tree) ? parsedBody.tree : [];
          for (const item of items) {
            const p = normalizePath(item?.path);
            if (!p) continue;
            if (item.sha === null) {
              entries.delete(p);
            } else if (typeof item.content === 'string') {
              const bSha = storeBlob(repo, item.content);
              entries.set(p, bSha);
            } else if (typeof item.sha === 'string') {
              entries.set(p, item.sha);
            }
          }
          const newTreeSha = computeTreeSha(entries);
          repo.trees.set(newTreeSha, entries);
          return finishJson(201, buildTreePayload(repo, newTreeSha, true));
        }

        // ---- Git Data API: Blobs ----
        const getBlobMatch = rest.match(/^\/git\/blobs\/([^/]+)$/);
        if (method === 'GET' && getBlobMatch) {
          const sha = decodeURIComponent(getBlobMatch[1]);
          const blob = repo.blobs.get(sha);
          if (!blob) return finishJson(404, { message: 'Not Found' });
          const etag = `"blob:${sha}"`;
          if (checkEtag(req, res, origin, etag)) {
            reqRecord.status = 304;
            return;
          }
          return finishJson(200, {
            sha: blob.sha,
            size: blob.size,
            encoding: 'base64',
            content: Buffer.from(blob.content, 'utf8').toString('base64'),
          }, { ETag: etag });
        }

        if (method === 'POST' && rest === '/git/blobs') {
          if (!canPushRepo(repo, authUser)) return finishJson(403, { message: 'Forbidden' });
          const encoding = parsedBody?.encoding || 'utf-8';
          const content = encoding === 'base64'
            ? Buffer.from(String(parsedBody?.content || ''), 'base64').toString('utf8')
            : String(parsedBody?.content ?? '');
          const sha = storeBlob(repo, content);
          return finishJson(201, { sha });
        }

        // ---- Git Data API: Commits ----
        const getGitCommitMatch = rest.match(/^\/git\/commits\/([^/]+)$/);
        if (method === 'GET' && getGitCommitMatch) {
          const sha = decodeURIComponent(getGitCommitMatch[1]);
          const c = repo.commits.get(sha);
          if (!c) return finishJson(404, { message: 'Not Found' });
          return finishJson(200, serializeGitCommit(c));
        }

        if (method === 'POST' && rest === '/git/commits') {
          if (!canPushRepo(repo, authUser)) return finishJson(403, { message: 'Forbidden' });
          const treeSha = String(parsedBody?.tree || '');
          if (!repo.trees.has(treeSha)) {
            return finishJson(422, { message: 'Tree does not exist' });
          }
          const parents = Array.isArray(parsedBody?.parents) ? parsedBody.parents.map(String) : [];
          const message = String(parsedBody?.message || 'Update notes');
          const commitDate = new Date(Date.now() + commitSeq * 1000).toISOString();
          const author = parsedBody?.author || {
            name: authUser.name || authUser.login,
            email: authUser.email || `${authUser.login}@example.com`,
            date: commitDate,
          };
          const sha = computeCommitSha({ treeSha, parents, message, author, seq: commitSeq++ });
          const rec = {
            sha,
            treeSha,
            parents,
            message,
            author,
            committer: author,
            authorLogin: authUser.login,
          };
          repo.commits.set(sha, rec);
          return finishJson(201, serializeGitCommit(rec));
        }

        // ---- REST Commits History: GET /repos/:o/:r/commits ----
        if (method === 'GET' && rest === '/commits') {
          const startRef = reqUrl.searchParams.get('sha') || repo.defaultBranch;
          const filterPath = reqUrl.searchParams.get('path') ? normalizePath(reqUrl.searchParams.get('path')) : null;
          const perPage = Number.parseInt(reqUrl.searchParams.get('per_page') || '30', 10) || 30;
          const startSha = resolveCommitSha(repo, startRef);
          if (!startSha) return finishJson(404, { message: 'Not Found' });

          const etag = `"commits:${startSha}:${filterPath || '*'}"`;
          if (checkEtag(req, res, origin, etag)) {
            reqRecord.status = 304;
            return;
          }

          const out = [];
          const visited = new Set();
          let curSha = startSha;
          while (curSha && !visited.has(curSha) && out.length < perPage) {
            visited.add(curSha);
            const c = repo.commits.get(curSha);
            if (!c) break;
            if (!filterPath) {
              out.push(serializeRestCommit(c));
            } else {
              const curTree = repo.trees.get(c.treeSha) || new Map();
              const parentSha = c.parents[0] || null;
              const parentTree = parentSha ? (repo.trees.get(repo.commits.get(parentSha)?.treeSha) || new Map()) : new Map();
              if (curTree.get(filterPath) !== parentTree.get(filterPath)) {
                out.push(serializeRestCommit(c));
              }
            }
            curSha = c.parents[0] || null;
          }
          return finishJson(200, out, { ETag: etag });
        }

        const getRestCommitMatch = rest.match(/^\/commits\/([^/]+)$/);
        if (method === 'GET' && getRestCommitMatch) {
          const refOrSha = decodeURIComponent(getRestCommitMatch[1]);
          const sha = resolveCommitSha(repo, refOrSha);
          if (!sha) return finishJson(404, { message: 'Not Found' });
          const c = repo.commits.get(sha);
          const curTree = repo.trees.get(c.treeSha) || new Map();
          const parentSha = c.parents[0] || null;
          const parentTree = parentSha ? (repo.trees.get(repo.commits.get(parentSha)?.treeSha) || new Map()) : new Map();
          const allPaths = new Set([...curTree.keys(), ...parentTree.keys()]);
          const files = [];
          for (const p of allPaths) {
            const curBlob = curTree.get(p) || null;
            const prevBlob = parentTree.get(p) || null;
            if (curBlob !== prevBlob) {
              files.push({
                filename: p,
                status: !prevBlob ? 'added' : !curBlob ? 'removed' : 'modified',
                sha: curBlob || prevBlob,
              });
            }
          }
          return finishJson(200, { ...serializeRestCommit(c), files });
        }

        // ---- REST Contents: GET /repos/:o/:r/contents/* ----
        const contentsMatch = rest.match(/^\/contents\/(.+)$/);
        if (method === 'GET' && contentsMatch) {
          const filePath = normalizePath(contentsMatch[1].split('/').map(decodeURIComponent).join('/'));
          const ref = reqUrl.searchParams.get('ref') || repo.defaultBranch;
          const treeInfo = resolveTreeFromRefOrSha(repo, ref);
          if (!treeInfo) return finishJson(404, { message: 'Not Found' });
          const blobSha = treeInfo.entries.get(filePath);
          if (!blobSha) return finishJson(404, { message: 'Not Found' });
          const blob = repo.blobs.get(blobSha);
          if (!blob) return finishJson(404, { message: 'Not Found' });
          const etag = `"contents:${blobSha}"`;
          if (checkEtag(req, res, origin, etag)) {
            reqRecord.status = 304;
            return;
          }
          return finishJson(200, {
            type: 'file',
            encoding: 'base64',
            size: blob.size,
            name: filePath.split('/').pop(),
            path: filePath,
            sha: blob.sha,
            content: Buffer.from(blob.content, 'utf8').toString('base64'),
          }, { ETag: etag });
        }

        // ---- Collaborators & Invitations ----
        if (method === 'GET' && rest === '/collaborators') {
          if (!canPushRepo(repo, authUser)) return finishJson(403, { message: 'Forbidden' });
          const ownerUser = getUserByLogin(repo.owner) || registerUser({ login: repo.owner });
          const list = [
            {
              ...serializeUser(ownerUser),
              permissions: { admin: true, maintain: true, push: true, pull: true },
              role_name: 'admin',
            },
          ];
          for (const entry of repo.collaborators.values()) {
            list.push({
              ...serializeUser(entry.user),
              permissions: { ...entry.permissions },
              role_name: entry.permissions.push ? 'write' : 'read',
            });
          }
          return finishJson(200, list);
        }

        const collabPermMatch = rest.match(/^\/collaborators\/([^/]+)\/permission$/);
        if (method === 'GET' && collabPermMatch) {
          const targetLogin = decodeURIComponent(collabPermMatch[1]);
          const targetUser = getUserByLogin(targetLogin);
          const perms = resolvePermissions(repo, targetUser);
          const permName = perms?.admin ? 'admin' : perms?.push ? 'write' : perms?.pull ? 'read' : 'none';
          return finishJson(200, {
            permission: permName,
            role_name: permName,
            user: targetUser ? serializeUser(targetUser) : null,
          });
        }

        const collabMatch = rest.match(/^\/collaborators\/([^/]+)$/);
        if (collabMatch) {
          const targetLoginRaw = decodeURIComponent(collabMatch[1]);
          const matchedUser = getUserByLogin(targetLoginRaw);
          const targetLogin = matchedUser ? matchedUser.login : targetLoginRaw;
          const targetLc = targetLogin.toLowerCase();
          if (method === 'GET') {
            const isCollab = targetLc === repo.owner.toLowerCase() || repo.collaborators.has(targetLc);
            return finishJson(isCollab ? 204 : 404, null);
          }
          if (method === 'PUT') {
            if (!canAdminRepo(repo, authUser)) return finishJson(403, { message: 'Forbidden' });
            if (repo.inviteLimitRemaining !== null) {
              if (repo.inviteLimitRemaining <= 0) {
                return finishJson(422, {
                  message: 'Validation Failed',
                  errors: [{ message: 'You have exceeded the limit of 50 repository invitations per 24 hours' }],
                });
              }
              repo.inviteLimitRemaining -= 1;
            }
            if (targetLc === repo.owner.toLowerCase() || repo.collaborators.has(targetLc)) {
              return finishJson(204, null);
            }
            for (const existing of repo.invitations.values()) {
              if (existing.invitee.login.toLowerCase() === targetLc) {
                return finishJson(201, serializeInvitation(existing, repo));
              }
            }
            const invitee = getUserByLogin(targetLogin) || registerUser({ login: targetLogin });
            const invId = ++nextId;
            const inv = {
              id: invId,
              invitee,
              inviter: authUser,
              permissions: parsedBody?.permission || 'write',
              created_at: new Date().toISOString(),
            };
            repo.invitations.set(invId, inv);
            return finishJson(201, serializeInvitation(inv, repo));
          }
          if (method === 'DELETE') {
            const isSelf = Boolean(authUser && authUser.login.toLowerCase() === targetLc && targetLc !== repo.owner.toLowerCase());
            if (!canAdminRepo(repo, authUser) && !isSelf) return finishJson(403, { message: 'Forbidden' });
            repo.collaborators.delete(targetLc);
            return finishJson(204, null);
          }
        }

        if (method === 'GET' && rest === '/invitations') {
          if (!canAdminRepo(repo, authUser)) return finishJson(403, { message: 'Forbidden' });
          const list = Array.from(repo.invitations.values()).map(inv => serializeInvitation(inv, repo));
          return finishJson(200, list);
        }

        const repoInvDelMatch = rest.match(/^\/invitations\/(\d+)$/);
        if (method === 'DELETE' && repoInvDelMatch) {
          if (!canAdminRepo(repo, authUser)) return finishJson(403, { message: 'Forbidden' });
          const invId = Number(repoInvDelMatch[1]);
          if (!repo.invitations.has(invId)) return finishJson(404, { message: 'Not Found' });
          repo.invitations.delete(invId);
          return finishJson(204, null);
        }

        // ---- Forks ----
        if (method === 'POST' && rest === '/forks') {
          if (!authUser) return finishJson(401, { message: 'Requires authentication' });
          const existing = getRepoRecord(authUser.login, repo.name);
          if (existing) {
            return finishJson(202, serializeRepo(existing, authUser));
          }
          const forkRepo = createRepoInternal({
            owner: authUser.login,
            name: repo.name,
            isPrivate: repo.private,
            description: repo.description,
            defaultBranch: repo.defaultBranch,
            autoInit: false,
            topics: [...repo.topics],
            fork: true,
            parent: `${repo.owner}/${repo.name}`,
          });
          // Clone git object database & default branch ref
          for (const [k, v] of repo.blobs.entries()) forkRepo.blobs.set(k, { ...v });
          for (const [k, v] of repo.trees.entries()) forkRepo.trees.set(k, new Map(v));
          for (const [k, v] of repo.commits.entries()) forkRepo.commits.set(k, { ...v, parents: [...v.parents] });
          const mainSha = repo.refs.get(`heads/${repo.defaultBranch}`);
          if (mainSha) forkRepo.refs.set(`heads/${repo.defaultBranch}`, mainSha);
          forkRepo.notReadyChecksRemaining = faultConfig.asyncForkChecks;
          return finishJson(202, serializeRepo(forkRepo, authUser));
        }

        // ---- Pull Requests (Suggestions) ----
        if (rest === '/pulls') {
          if (method === 'GET') {
            const stateFilter = reqUrl.searchParams.get('state') || 'open';
            const list = [];
            for (const pr of repo.pulls.values()) {
              if (stateFilter === 'all' || pr.state === stateFilter) {
                list.push(serializePull(repo, pr));
              }
            }
            const etag = `"pulls:${repo.id}:${list.map(p => `${p.number}:${p.state}:${p.head.sha}`).join(',')}"`;
            if (checkEtag(req, res, origin, etag)) {
              reqRecord.status = 304;
              return;
            }
            return finishJson(200, list, { ETag: etag });
          }
          if (method === 'POST') {
            if (!authUser) return finishJson(401, { message: 'Requires authentication' });
            const title = String(parsedBody?.title || 'Suggestion');
            const body = String(parsedBody?.body || '');
            const baseBranch = String(parsedBody?.base || repo.defaultBranch);
            const rawHead = String(parsedBody?.head || '');
            let headOwner = repo.owner;
            let headBranch = rawHead;
            if (rawHead.includes(':')) {
              const idx = rawHead.indexOf(':');
              headOwner = rawHead.slice(0, idx);
              headBranch = rawHead.slice(idx + 1);
            }
            const headRepo = getRepoRecord(headOwner, repo.name);
            if (!headRepo) {
              return finishJson(422, { message: 'Validation Failed', errors: [{ field: 'head', message: 'invalid head repository' }] });
            }
            const headSha = headRepo.refs.get(`heads/${headBranch}`);
            if (!headSha) {
              return finishJson(422, { message: 'Validation Failed', errors: [{ field: 'head', message: 'invalid head branch' }] });
            }
            const baseSha = repo.refs.get(`heads/${baseBranch}`);
            if (!baseSha) {
              return finishJson(422, { message: 'Validation Failed', errors: [{ field: 'base', message: 'invalid base branch' }] });
            }
            const now = new Date().toISOString();
            const prNum = repo.nextPullNumber++;
            const pr = {
              id: ++nextId,
              number: prNum,
              state: 'open',
              merged: false,
              forceConflict: false,
              title,
              body,
              user: authUser,
              created_at: now,
              updated_at: now,
              head: {
                owner: headOwner,
                repoName: headRepo.name,
                ref: headBranch,
                sha: headSha,
              },
              base: {
                ref: baseBranch,
                sha: baseSha,
              },
            };
            repo.pulls.set(prNum, pr);
            // Mirror PR head objects into base repo object store (matching GitHub's shared repo network)
            if (headRepo !== repo) {
              const headCommit = headRepo.commits.get(headSha);
              if (headCommit) {
                repo.commits.set(headSha, { ...headCommit, parents: [...headCommit.parents] });
                const headTree = headRepo.trees.get(headCommit.treeSha);
                if (headTree) {
                  repo.trees.set(headCommit.treeSha, new Map(headTree));
                  for (const bSha of headTree.values()) {
                    const blob = headRepo.blobs.get(bSha);
                    if (blob && !repo.blobs.has(bSha)) repo.blobs.set(bSha, { ...blob });
                  }
                }
              }
            }
            return finishJson(201, serializePull(repo, pr));
          }
        }

        const prItemMatch = rest.match(/^\/pulls\/(\d+)(\/files|\/merge)?$/);
        if (prItemMatch) {
          const prNum = Number(prItemMatch[1]);
          const sub = prItemMatch[2] || '';
          const pr = repo.pulls.get(prNum);
          if (!pr) return finishJson(404, { message: 'Not Found' });

          if (sub === '') {
            if (method === 'GET') {
              return finishJson(200, serializePull(repo, pr));
            }
            if (method === 'PATCH') {
              if (!canPushRepo(repo, authUser) && authUser?.login !== pr.user.login) {
                return finishJson(403, { message: 'Forbidden' });
              }
              if (parsedBody?.state === 'closed' || parsedBody?.state === 'open') {
                pr.state = parsedBody.state;
              }
              if (typeof parsedBody?.title === 'string') pr.title = parsedBody.title;
              if (typeof parsedBody?.body === 'string') pr.body = parsedBody.body;
              pr.updated_at = new Date().toISOString();
              return finishJson(200, serializePull(repo, pr));
            }
          }

          if (sub === '/files' && method === 'GET') {
            const headRepo = getRepoRecord(pr.head.owner, pr.head.repoName);
            const baseTree = resolveTreeFromRefOrSha(repo, pr.base.sha)?.entries || new Map();
            const headTree = headRepo ? (resolveTreeFromRefOrSha(headRepo, pr.head.sha)?.entries || new Map()) : new Map();
            const allPaths = new Set([...baseTree.keys(), ...headTree.keys()]);
            const files = [];
            for (const p of allPaths) {
              const bSha = baseTree.get(p) || null;
              const hSha = headTree.get(p) || null;
              if (bSha === hSha) continue;
              const oldText = bSha ? (repo.blobs.get(bSha)?.content || '') : '';
              const newText = hSha && headRepo ? (headRepo.blobs.get(hSha)?.content || '') : '';
              const status = !bSha ? 'added' : !hSha ? 'removed' : 'modified';
              files.push({
                sha: hSha || bSha,
                filename: p,
                status,
                additions: newText ? newText.split('\n').length : 0,
                deletions: oldText ? oldText.split('\n').length : 0,
                changes: (newText ? newText.split('\n').length : 0) + (oldText ? oldText.split('\n').length : 0),
                blob_url: `${baseUrl}/repos/${pr.head.owner}/${pr.head.repoName}/git/blobs/${hSha || bSha}`,
                raw_url: `${baseUrl}/raw/${pr.head.owner}/${pr.head.repoName}/${pr.head.sha}/${p}`,
                patch: buildUnifiedPatch(oldText, newText),
              });
            }
            return finishJson(200, files);
          }

          if (sub === '/merge' && method === 'PUT') {
            if (!canPushRepo(repo, authUser)) return finishJson(403, { message: 'Forbidden' });
            if (pr.state !== 'open') {
              return finishJson(405, { message: 'Pull Request is not mergeable' });
            }
            const headRepo = getRepoRecord(pr.head.owner, pr.head.repoName);
            if (!headRepo) return finishJson(405, { message: 'Pull Request is not mergeable' });
            if (!computePullMergeable(repo, pr)) {
              return finishJson(409, { message: 'Merge conflict: Pull Request is not mergeable' });
            }

            // Copy changed blobs & apply tree changes cleanly on current base head
            const originTree = resolveTreeFromRefOrSha(repo, pr.base.sha)?.entries || new Map();
            const headTree = resolveTreeFromRefOrSha(headRepo, pr.head.sha)?.entries || new Map();
            const baseHeadSha = repo.refs.get(`heads/${pr.base.ref}`);
            const currentTree = new Map(resolveTreeFromRefOrSha(repo, baseHeadSha)?.entries || []);

            const allPaths = new Set([...originTree.keys(), ...headTree.keys()]);
            for (const p of allPaths) {
              const o = originTree.get(p) || null;
              const h = headTree.get(p) || null;
              if (h === o) continue;
              if (!h) {
                currentTree.delete(p);
              } else {
                const blob = headRepo.blobs.get(h);
                if (blob) repo.blobs.set(h, { ...blob });
                currentTree.set(p, h);
              }
            }

            const mergedTreeSha = computeTreeSha(currentTree);
            repo.trees.set(mergedTreeSha, currentTree);
            const commitDate = new Date(Date.now() + commitSeq * 1000).toISOString();
            const message = parsedBody?.commit_title || `Accept suggestion: ${pr.title}`;
            const author = {
              name: authUser.name || authUser.login,
              email: authUser.email || `${authUser.login}@example.com`,
              date: commitDate,
            };
            const mergedSha = computeCommitSha({
              treeSha: mergedTreeSha,
              parents: [baseHeadSha],
              message,
              author,
              seq: commitSeq++,
            });
            repo.commits.set(mergedSha, {
              sha: mergedSha,
              treeSha: mergedTreeSha,
              parents: [baseHeadSha],
              message,
              author,
              committer: author,
              authorLogin: authUser.login,
            });
            repo.refs.set(`heads/${pr.base.ref}`, mergedSha);
            pr.state = 'closed';
            pr.merged = true;
            pr.updated_at = commitDate;

            return finishJson(200, {
              sha: mergedSha,
              merged: true,
              message: 'Pull Request successfully merged',
            });
          }
        }
      }

      return finishJson(404, { message: `Fake GitHub route not found: ${method} ${pathname}` });
    } catch (err) {
      return finishJson(500, { message: `Fake GitHub internal error: ${err?.message || err}` });
    }
  });

  await new Promise((resolve, reject) => {
    server.once('error', reject);
    server.listen(0, '127.0.0.1', () => {
      server.removeListener('error', reject);
      resolve();
    });
  });

  const addr = server.address();
  const port = typeof addr === 'object' && addr ? addr.port : 0;
  baseUrl = `http://127.0.0.1:${port}`;

  return {
    server,
    port,
    baseUrl,
    apiBaseUrl: baseUrl,
    relayUrl: baseUrl,
    rawBaseUrl: `${baseUrl}/raw`,

    // ---- Test Setup & Inspection Helpers ----
    registerUser,
    getUser: getUserByLogin,
    configureDeviceFlow(patch = {}) {
      const normalized = { ...patch };
      if (normalized.defaultDeviceLogin !== undefined && normalized.login === undefined) {
        normalized.login = normalized.defaultDeviceLogin;
      }
      if (normalized.defaultUserCode !== undefined && normalized.userCode === undefined) {
        normalized.userCode = normalized.defaultUserCode;
      }
      if (normalized.devicePollInterval !== undefined && normalized.interval === undefined) {
        normalized.interval = normalized.devicePollInterval;
      }
      Object.assign(deviceFlowConfig, normalized);
    },
    approveAllDeviceSessions() {
      for (const s of deviceSessions.values()) s.approved = true;
    },
    seedRepo({
      owner = 'alice',
      name,
      isPrivate = true,
      description = '',
      defaultBranch = 'main',
      topics = ['claritypad-space'],
      files = {},
      collaborators = [],
      invitations = [],
    }) {
      return createRepoInternal({
        owner,
        name,
        isPrivate,
        description,
        defaultBranch,
        autoInit: Object.keys(files).length === 0,
        topics,
        files,
        collaborators,
        invitations,
      });
    },
    commitFiles(owner, name, { files = {}, deletes = [], message = 'Remote update', authorLogin = null, branch = null, date = null } = {}) {
      const repo = getRepoRecord(owner, name);
      if (!repo) throw new Error(`Repo ${owner}/${name} not found in fake GitHub server`);
      return createCommitOnRepo(repo, {
        files,
        deletes,
        message,
        authorLogin: authorLogin || owner,
        branch: branch || repo.defaultBranch,
        date,
      });
    },
    getRepo(owner, name) {
      return getRepoRecord(owner, name);
    },
    getRepoFiles(owner, name, branch = null) {
      const repo = getRepoRecord(owner, name);
      if (!repo) return null;
      const targetBranch = branch || repo.defaultBranch;
      const treeInfo = resolveTreeFromRefOrSha(repo, targetBranch);
      if (!treeInfo) return {};
      const out = {};
      for (const [p, sha] of treeInfo.entries.entries()) {
        out[p] = repo.blobs.get(sha)?.content ?? '';
      }
      return out;
    },
    getRepoCommits(owner, name, branch = null) {
      const repo = getRepoRecord(owner, name);
      if (!repo) return [];
      const startSha = resolveCommitSha(repo, branch || repo.defaultBranch);
      const out = [];
      const visited = new Set();
      let cur = startSha;
      while (cur && !visited.has(cur)) {
        visited.add(cur);
        const c = repo.commits.get(cur);
        if (!c) break;
        out.push(c);
        cur = c.parents[0] || null;
      }
      return out;
    },
    getPulls(owner, name) {
      const repo = getRepoRecord(owner, name);
      if (!repo) return [];
      return Array.from(repo.pulls.values()).map(pr => serializePull(repo, pr));
    },
    markPullConflict(owner, name, prNumber, conflict = true) {
      const repo = getRepoRecord(owner, name);
      const pr = repo?.pulls.get(prNumber);
      if (!pr) throw new Error(`PR #${prNumber} not found in ${owner}/${name}`);
      pr.forceConflict = Boolean(conflict);
    },
    setInviteLimit(owner, name, remaining) {
      const repo = getRepoRecord(owner, name);
      if (!repo) throw new Error(`Repo ${owner}/${name} not found`);
      repo.inviteLimitRemaining = remaining;
    },
    setAsyncForkChecks(count) {
      faultConfig.asyncForkChecks = Math.max(0, Number(count) || 0);
    },
    setRateLimitError(status, retryAfter = 1) {
      faultConfig.rateLimitStatus = status;
      faultConfig.rateLimitRetryAfter = retryAfter;
    },
    setCustomHandler(fn) {
      faultConfig.customHandler = fn;
    },
    queueNextPatchConflict(owner, name, commitSpec) {
      const key = repoKey(owner, name);
      if (!nextPatchHooks.has(key)) nextPatchHooks.set(key, []);
      nextPatchHooks.get(key).push((repo) => {
        createCommitOnRepo(repo, {
          files: commitSpec.files || {},
          deletes: commitSpec.deletes || [],
          message: commitSpec.message || 'Concurrent remote edit',
          authorLogin: commitSpec.authorLogin || 'bob',
          branch: commitSpec.branch || repo.defaultBranch,
        });
      });
    },
    getRequests(filterFn = null) {
      return filterFn ? requests.filter(filterFn) : [...requests];
    },
    getRequestCount() {
      return requests.length;
    },
    clearRequests() {
      requests.length = 0;
    },
    async close() {
      if (typeof server.closeAllConnections === 'function') {
        server.closeAllConnections();
      }
      await new Promise(resolve => server.close(() => resolve()));
    },
  };
}
