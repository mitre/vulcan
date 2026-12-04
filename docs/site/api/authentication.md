# API Authentication

Vulcan supports two authentication methods: session-based (browser) and Personal Access Tokens (programmatic). All API endpoints require authentication.

## Session Authentication (Browser)

When logged in through the web interface, your session cookie authenticates API requests automatically. This is how the Vue frontend communicates with the Rails backend — no extra configuration needed.

CSRF protection is active for session-based requests. `ApplicationController` declares `protect_from_forgery with: :exception`, so a session-authenticated POST, PUT, PATCH or DELETE must send the session's authenticity token in the `X-CSRF-Token` header. Pages rendered by the Rails layout read it from the `csrf-token` meta tag, and the Vue frontend's API client sends it on every request. A same-origin frontend that Rails does not render the layout for — one served by a dev server that proxies to Rails, for example — fetches it from `GET /api/auth/csrf`, which needs no authentication and returns `{ "csrf_token": "..." }` with `Cache-Control: no-store`. Same-origin is a requirement, not a recommendation: the session cookie is `SameSite=Lax`, so the browser does not send it on a cross-site POST, and Rails' forgery-protection origin check refuses any request whose `Origin` differs from Vulcan's own base URL however valid the token is. A frontend on a different origin cannot authenticate by session at all — it must use a [Personal Access Token](#personal-access-tokens-programmatic).

- `POST /api/auth/login` resets the token and `DELETE /api/auth/logout` resets the whole session, so fetch a new token after either.
- A missing or stale token is refused with 422 and the [`invalid_authenticity_token`](./errors#invalid_authenticity_token) problem. Fetch a fresh token and retry once.

The same applies to this reference's "Try it out" playground when the documentation is
served inside a running instance: **reads** are authenticated by your session
automatically, while **writes** require a Personal Access Token — CSRF protection
rejects session-authenticated writes that arrive without a CSRF token, and the
playground cannot supply one. On the published documentation site the reference shows
only token authentication, since a session cookie is meaningless outside a running
instance.

## Personal Access Tokens (Programmatic)

For scripts, CI/CD pipelines, and external tools, use Personal Access Tokens (PATs).

### Creating a Token

1. Sign in to Vulcan
2. Navigate to **User Settings > API Tokens**
3. Click **Create Token**
4. Enter a name, select scopes, set an expiration date
5. Enter your current password to confirm
6. **Copy the token immediately** — it is shown only once

### Using a Token

Include the token in the `Authorization` header with the `Token` scheme:

```bash
curl -H "Authorization: Token vulcan_abc123..." \
     -H "Accept: application/json" \
     https://vulcan.example.com/srgs
```

### Token Scopes

| Scope | Grants |
|-------|--------|
| `read` | GET requests to all endpoints |
| `write` | POST, PUT, PATCH, DELETE requests |
| `admin` | All operations (includes read + write) |

### IP Allowlist

Tokens can optionally restrict access by IP address or CIDR range. If configured, requests from non-allowed IPs receive `403 Forbidden`. An empty allowlist permits all IPs.

### Token Lifecycle

- **Maximum lifetime**: 365 days
- **Maximum per user**: 20 tokens
- **Idle revocation**: `rake api_tokens:revoke_idle` revokes tokens that have gone unused past the configured idle period (90 days by default). A token that has never been used is not idle-revoked — only one with a recorded last-used date.
- **Expired revocation**: tokens past expiry are cleaned up via `rake api_tokens:revoke_expired`
- **Prefix**: all tokens start with `vulcan_` for secret-scanner detection

### CSRF Bypass

Token-authenticated requests bypass CSRF verification. Session-authenticated requests remain CSRF-protected.

## Authentication Errors

Every authentication and authorization failure is an [RFC 9457](https://www.rfc-editor.org/rfc/rfc9457)
problem details document served as `application/problem+json`. See
[API Errors](./errors) for the full catalogue.

### 401 Unauthorized

Missing, invalid, expired, or revoked token:

```json
{
  "type": "/docs/api/errors#invalid_token",
  "title": "Invalid or expired API token",
  "status": 401,
  "detail": "The Authorization header carried a token that does not match any active personal access token. It may be revoked, expired, or mistyped.",
  "how_to_authenticate": { "session": "...", "token": "..." }
}
```

### 403 Forbidden

Valid token but insufficient scope, or an IP outside the allowlist:

```json
{
  "type": "/docs/api/errors#insufficient_token_scope",
  "title": "Insufficient token scope",
  "status": 403,
  "detail": "This request requires the write scope, and the token does not grant it."
}
```

```json
{
  "type": "/docs/api/errors#ip_not_allowed",
  "title": "IP address not allowed",
  "status": 403,
  "detail": "The request came from an IP address outside this token's allowlist."
}
```

## Token Management Endpoints

Token management requires **session authentication** — you cannot manage tokens using a token.

### List your tokens

```
GET /personal_access_tokens
Accept: application/json
```

### Create a token

```
POST /personal_access_tokens
Content-Type: application/json

{
  "personal_access_token": {
    "name": "CI/CD Token",
    "scopes": ["read", "write"],
    "expires_at": "2027-01-01",
    "allowed_ips": ["10.0.0.0/8"],
    "current_password": "your_password"
  }
}
```

Returns the raw token in the response body (show-once):

```json
{
  "token": "vulcan_abc123...",
  "personal_access_token": {
    "id": 1,
    "name": "CI/CD Token",
    "token_prefix": "vulcan_a",
    "scopes": ["read", "write"],
    "expires_at": "2027-01-01",
    "last_used_at": null,
    "revoked_at": null,
    "allowed_ips": ["10.0.0.0/8"],
    "created_at": "2026-01-01T00:00:00.000Z"
  }
}
```

### Revoke a token

```
DELETE /personal_access_tokens/:id
```

### Admin: revoke any user's token

```
DELETE /personal_access_tokens/:id/admin_revoke
Content-Type: application/json

{
  "audit_comment": "Compromised credentials"
}
```

## Feature Toggle

PAT authentication can be disabled via `VULCAN_API_TOKENS_ENABLED=false`. When disabled, all PAT management endpoints return `404` and token headers are ignored (falls back to session auth).

## Best Practices

1. **Use the minimum scope needed** — `read` for monitoring, `write` for automation
2. **Set expiration dates** — avoid tokens that never expire
3. **Use IP allowlists** for production CI/CD runners with static IPs
4. **Rotate tokens regularly** — revoke and recreate periodically
5. **Never commit tokens** — use environment variables or secrets managers
6. **HTTPS only in production** — tokens are transmitted in headers
