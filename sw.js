// ClarityPad Offline App-Shell Service Worker (NEXT-2)
// Caches ONLY local app shell & pinned SRI CDN libraries.
// NEVER intercepts or caches GitHub API, OAuth, or user data endpoints.

const CACHE_NAME = 'claritypad-shell-v1';
const APP_SHELL_ASSETS = [
  './',
  './index.html',
  './manifest.webmanifest',
  './favicon.svg',
  './icons/icon-192.png',
  './icons/icon-512.png',
];

const BYPASS_HOSTS = new Set([
  'api.github.com',
  'github.com',
  'raw.githubusercontent.com',
  'avatars.githubusercontent.com',
]);

const CACHEABLE_CDN_HOSTS = new Set([
  'cdn.jsdelivr.net',
]);

self.addEventListener('install', (event) => {
  event.waitUntil(
    caches.open(CACHE_NAME)
      .then((cache) => cache.addAll(APP_SHELL_ASSETS).catch(() => {}))
      .then(() => self.skipWaiting())
  );
});

self.addEventListener('activate', (event) => {
  event.waitUntil(
    caches.keys()
      .then((keys) => Promise.all(keys.filter((k) => k !== CACHE_NAME).map((k) => caches.delete(k))))
      .then(() => self.clients.claim())
  );
});

self.addEventListener('fetch', (event) => {
  if (event.request.method !== 'GET') return;

  let url;
  try {
    url = new URL(event.request.url);
  } catch (_) {
    return;
  }

  // Hard bypass: never intercept GitHub API, OAuth, or non-HTTP(S) requests
  if (url.protocol !== 'https:' && url.protocol !== 'http:') return;
  if (BYPASS_HOSTS.has(url.hostname)) return;
  if (url.pathname.includes('/login/device') || url.pathname.includes('/login/oauth')) return;

  const isSameOrigin = url.origin === self.location.origin;
  const isPinnedCdn = CACHEABLE_CDN_HOSTS.has(url.hostname);
  if (!isSameOrigin && !isPinnedCdn) return;

  event.respondWith(
    caches.open(CACHE_NAME).then(async (cache) => {
      const cached = await cache.match(event.request);
      const networkPromise = fetch(event.request)
        .then((response) => {
          if (response && response.ok && (response.type === 'basic' || response.type === 'cors')) {
            cache.put(event.request, response.clone()).catch(() => {});
          }
          return response;
        })
        .catch(() => null);

      if (cached) {
        event.waitUntil(networkPromise);
        return cached;
      }
      const fresh = await networkPromise;
      if (fresh) return fresh;
      return cache.match('./index.html') || Response.error();
    })
  );
});
