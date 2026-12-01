// ClarityPad Shared Spaces — Stateless GitHub Device-Flow CORS Relay (Cloudflare Worker)
// Forwards ONLY GitHub OAuth Device Flow POST endpoints, with zero logging and zero secrets.

const DEFAULT_ALLOWED_CLIENT_ID = 'Ov23li6YBCBkquBUgdR1';
const MAX_BODY_BYTES = 4096;
const DEVICE_GRANT_TYPE = 'urn:ietf:params:oauth:grant-type:device_code';

const ALLOWED_PATHS = new Set([
  '/login/device/code',
  '/login/oauth/access_token',
]);

const ALLOWED_KEYS_BY_PATH = {
  '/login/device/code': new Set(['client_id', 'scope']),
  '/login/oauth/access_token': new Set(['client_id', 'device_code', 'grant_type']),
};

function isAllowedOrigin(origin) {
  if (!origin) return true; // Non-browser clients (curl/native)
  if (origin === 'https://akifulutas.github.io' || origin === 'null') return true;
  return /^http:\/\/(127\.0\.0\.1|localhost)(:\d+)?$/.test(origin);
}

function corsHeaders(origin) {
  return {
    'Access-Control-Allow-Origin': origin || 'https://akifulutas.github.io',
    'Access-Control-Allow-Methods': 'POST, OPTIONS',
    'Access-Control-Allow-Headers': 'Content-Type, Accept',
    'Access-Control-Max-Age': '86400',
    'Vary': 'Origin',
  };
}

function jsonResponse(payload, status, origin) {
  const headers = new Headers(corsHeaders(origin));
  headers.set('Content-Type', 'application/json; charset=utf-8');
  headers.set('Cache-Control', 'no-store');
  return new Response(JSON.stringify(payload), { status, headers });
}

async function readBoundedBytes(request, maxBytes) {
  const contentLengthHeader = request.headers.get('Content-Length');
  if (contentLengthHeader !== null) {
    const declared = Number(contentLengthHeader);
    if (Number.isFinite(declared) && declared > maxBytes) {
      return { tooLarge: true, bytes: null };
    }
  }

  if (request.body && typeof request.body.getReader === 'function') {
    const reader = request.body.getReader();
    const chunks = [];
    let total = 0;
    try {
      while (true) {
        const { done, value } = await reader.read();
        if (done) break;
        if (!value) continue;
        total += value.byteLength;
        if (total > maxBytes) {
          try { await reader.cancel(); } catch (_) { /* ignore */ }
          return { tooLarge: true, bytes: null };
        }
        chunks.push(value);
      }
    } finally {
      try { reader.releaseLock(); } catch (_) { /* ignore */ }
    }
    const merged = new Uint8Array(total);
    let offset = 0;
    for (const chunk of chunks) {
      merged.set(chunk, offset);
      offset += chunk.byteLength;
    }
    return { tooLarge: false, bytes: merged };
  }

  const buf = await request.arrayBuffer();
  if (buf.byteLength > maxBytes) {
    return { tooLarge: true, bytes: null };
  }
  return { tooLarge: false, bytes: new Uint8Array(buf) };
}

function parseAndValidatePayload(pathname, rawText, rawContentType, allowedClientId) {
  const baseType = (rawContentType || 'application/x-www-form-urlencoded').split(';')[0].trim().toLowerCase();
  const isJson = baseType === 'application/json';
  const isForm = baseType === 'application/x-www-form-urlencoded' || baseType === '';

  if (!isJson && !isForm) {
    return { ok: false, error: 'unsupported_media_type', status: 415 };
  }

  const allowedKeys = ALLOWED_KEYS_BY_PATH[pathname];
  const sanitized = Object.create(null);

  if (isJson) {
    let parsed;
    try {
      parsed = JSON.parse(rawText);
    } catch (_) {
      return { ok: false, error: 'invalid_json', status: 400 };
    }
    if (!parsed || typeof parsed !== 'object' || Array.isArray(parsed)) {
      return { ok: false, error: 'invalid_payload', status: 400 };
    }
    for (const key of Object.keys(parsed)) {
      if (!allowedKeys.has(key)) {
        return { ok: false, error: 'disallowed_parameter', status: 400 };
      }
      const val = parsed[key];
      if (typeof val !== 'string') {
        return { ok: false, error: 'invalid_parameter_type', status: 400 };
      }
      sanitized[key] = val;
    }
  } else {
    const params = new URLSearchParams(rawText);
    const seen = new Set();
    for (const [key, val] of params.entries()) {
      if (!allowedKeys.has(key) || seen.has(key)) {
        return { ok: false, error: 'disallowed_parameter', status: 400 };
      }
      seen.add(key);
      sanitized[key] = val;
    }
  }

  if (!sanitized.client_id || sanitized.client_id !== allowedClientId) {
    return { ok: false, error: 'invalid_client_id', status: 400 };
  }

  if (pathname === '/login/oauth/access_token') {
    if (sanitized.grant_type !== DEVICE_GRANT_TYPE) {
      return { ok: false, error: 'unsupported_grant_type', status: 400 };
    }
    if (!sanitized.device_code || sanitized.device_code.trim() === '') {
      return { ok: false, error: 'missing_device_code', status: 400 };
    }
  } else if (sanitized.grant_type !== undefined && sanitized.grant_type !== DEVICE_GRANT_TYPE) {
    return { ok: false, error: 'unsupported_grant_type', status: 400 };
  }

  const forwardedBody = isJson
    ? JSON.stringify(sanitized)
    : new URLSearchParams(Object.entries(sanitized)).toString();
  const forwardedContentType = isJson
    ? 'application/json; charset=utf-8'
    : 'application/x-www-form-urlencoded';

  return { ok: true, forwardedBody, forwardedContentType };
}

export default {
  async fetch(request, env) {
    const url = new URL(request.url);
    const origin = request.headers.get('Origin');

    if (origin !== null && !isAllowedOrigin(origin)) {
      return new Response('Forbidden origin', { status: 403 });
    }

    if (request.method === 'OPTIONS') {
      return new Response(null, { status: 204, headers: corsHeaders(origin) });
    }

    if (request.method !== 'POST') {
      return new Response('Method Not Allowed', { status: 405, headers: corsHeaders(origin) });
    }

    if (!ALLOWED_PATHS.has(url.pathname)) {
      return new Response('Not Found', { status: 404, headers: corsHeaders(origin) });
    }

    const { tooLarge, bytes } = await readBoundedBytes(request, MAX_BODY_BYTES);
    if (tooLarge) {
      return jsonResponse({ error: 'payload_too_large' }, 413, origin);
    }

    const allowedClientId = (env && typeof env.ALLOWED_CLIENT_ID === 'string' && env.ALLOWED_CLIENT_ID.trim())
      ? env.ALLOWED_CLIENT_ID.trim()
      : DEFAULT_ALLOWED_CLIENT_ID;
    const rawText = new TextDecoder().decode(bytes);
    const contentType = request.headers.get('Content-Type') || 'application/x-www-form-urlencoded';
    const validated = parseAndValidatePayload(url.pathname, rawText, contentType, allowedClientId);
    if (!validated.ok) {
      return jsonResponse({ error: validated.error }, validated.status, origin);
    }

    let upstream;
    try {
      upstream = await fetch(`https://github.com${url.pathname}`, {
        method: 'POST',
        headers: {
          'Accept': 'application/json',
          'Content-Type': validated.forwardedContentType,
          'User-Agent': 'ClarityPad-Auth-Relay/1.0',
        },
        body: validated.forwardedBody,
      });
    } catch (_) {
      return jsonResponse({ error: 'upstream_unavailable' }, 502, origin);
    }

    const headers = new Headers(corsHeaders(origin));
    headers.set('Content-Type', upstream.headers.get('Content-Type') || 'application/json; charset=utf-8');
    headers.set('Cache-Control', 'no-store');
    return new Response(upstream.body, { status: upstream.status, headers });
  },
};
