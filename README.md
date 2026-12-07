## API

### GET /api/health (Story #54)

Reports whether the server, the database (#12) and the card matcher (#53) are working. No login needed. Read-only.

```powershell
curl http://localhost:8080/api/health
```

| Situation | Status code | `status` |
|---|---|---|
| Every configured dependency is up | 200 | `"ok"` |
| A configured dependency is down, failing or slower than 2 s | 503 | `"degraded"` |

Example (everything up):

```json
{
  "status": "ok",
  "version": "1.0.0",
  "checks": {
    "database": "ok",
    "cardMatcher": "ok",
    "modelVersion": "card-matcher-v0.3.0"
  }
}
```

Each check is `"ok"`, `"down"` or `"not_configured"`:

- **`database`** is checked only when `DB_HOST` is set (runs `SELECT 1`). Without it: `"not_configured"`.
- **`cardMatcher`** is checked only when `CARD_MATCHER_URL` is set (calls the matcher's `GET /health`). Without it: `"not_configured"`.
- **`modelVersion`** comes from the card matcher while it is up, otherwise `null`.
- `"not_configured"` does not make the status `"degraded"`, so the endpoint works before MySQL or the matcher are set up.

Behaviour:

- Checks run at the same time, each limited to 2 seconds, so the whole request finishes in under 3 seconds even if a dependency hangs.
- Results are cached for 10 seconds, so the endpoint can't be used to hammer the database.
- The response never includes hostnames, ports, usernames, connection strings or error messages: only the words above.

Tests: `auth_server/test/health_test.dart` (fake checks), `auth_server/test/card_matcher_test.dart` (matcher check),
`auth_server/test/server_test.dart` (real server).