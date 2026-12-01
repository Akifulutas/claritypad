# ClarityPad Auth Relay (Cloudflare Worker)

Stateless CORS relay for GitHub OAuth **Device Flow** in the Web edition of ClarityPad (`https://akifulutas.github.io/claritypad/` and standalone `file://` `ClarityPad.html`).

> The native macOS app calls `https://github.com/login/device/code` and `https://github.com/login/oauth/access_token` directly via `URLSession` and does **not** use this relay.

## Security Properties

- **Forwards ONLY two endpoints:**
  - `POST /login/device/code` -> `https://github.com/login/device/code`
  - `POST /login/oauth/access_token` -> `https://github.com/login/oauth/access_token`
- **No client secret:** GitHub Device Flow requires only the public `client_id`. No secret is configured or stored.
- **Zero logging & zero storage:** Request/response bodies are never logged or persisted. Responses set `Cache-Control: no-store`.
- **Strict CORS origin allow-list:**
  - `https://akifulutas.github.io`
  - `http://127.0.0.1` / `http://127.0.0.1:<port>`
  - `http://localhost` / `http://localhost:<port>`
  - `null` (for standalone `ClarityPad.html` opened over `file://`)

## Deploy to Cloudflare Workers (Free Tier)

1. Install or run Wrangler and sign in once:
   ```bash
   npx wrangler login
   ```
2. From the `relay/` directory, create a minimal `wrangler.toml` (or pass flags directly):
   ```toml
   name = "claritypad-auth-relay"
   main = "worker.js"
   compatibility_date = "2026-01-01"
   ```
3. Deploy:
   ```bash
   cd relay
   npx wrangler deploy worker.js --name claritypad-auth-relay --compatibility-date 2026-01-01
   ```
4. Wrangler prints your Worker URL, e.g.:
   ```text
   https://claritypad-auth-relay.<your-subdomain>.workers.dev
   ```
5. Paste that URL into `GITHUB_AUTH_RELAY_URL` in `index.html`, run `npm test`, and push to `origin/main`.

## Smoke Test After Deploy

```bash
curl -i -X OPTIONS \
  -H "Origin: https://akifulutas.github.io" \
  -H "Access-Control-Request-Method: POST" \
  https://claritypad-auth-relay.<your-subdomain>.workers.dev/login/device/code
```

Expect `HTTP/2 204` with `access-control-allow-origin: https://akifulutas.github.io`.

```bash
curl -s -X POST \
  -H "Origin: https://akifulutas.github.io" \
  -H "Content-Type: application/x-www-form-urlencoded" \
  -d "client_id=Ov23li6YBCBkquBUgdR1&scope=public_repo" \
  https://claritypad-auth-relay.<your-subdomain>.workers.dev/login/device/code
```

Expect JSON containing `device_code`, `user_code`, `verification_uri`, `expires_in`, and `interval`.

## Local Development

Run locally with Wrangler:
```bash
npx wrangler dev worker.js --port 8787
```
Or use the built-in Node relay harness in `tests/spike/phase0-spike.mjs` / `tests/e2e/helpers/fake-github-server.mjs`.
