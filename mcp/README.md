# mcp — Model Context Protocol server for DBPages

Lets AI agents (Claude, ChatGPT and other MCP clients) use a DBPages site
through tools: *"find the first free slot with my trainer and book it"*.
Runs in production on a booking site with Claude as the client.

```
MCP client ──POST /mcp (JSON-RPC)──▶ HttpBridge (servlet, ~150 lines, no logic)
                                       │  method, path, query, headers, body, IP
                                       ▼
                                  mcp.http()   ← sql/mcp_core.sql: protocol, limits, log
                                       │         sql/mcp_oauth.sql: OAuth 2.1
                                       ▼
                     your tools (PL/pgSQL), registered in mcp.narzedzia
```

DBPages binds only URL and form parameters to function arguments, so it cannot
read a JSON-RPC body, a `Bearer` token or answer with its own status codes.
**HttpBridge** fills exactly that gap: it passes the raw request to one SQL
function and sends back what it returns. The Java side knows nothing about
JSON, MCP or your site — it is reusable as-is on any DBPages webapp.

## Features

- MCP Streamable HTTP, stateless, JSON responses; protocol versions
  2025-11-25, 2025-06-18, 2025-03-26, 2024-11-05
- `initialize`, `ping`, `tools/list`, `tools/call`; empty `resources/list` and `prompts/list`
- per-IP rate limit, `Origin` check (DNS rebinding protection), body size limit, statement timeout
- every tool runs in a subtransaction — an error rolls back its writes
- call log `mcp.log` (30 days)
- optional **OAuth 2.1**: protected resource + authorization server metadata,
  dynamic client registration (RFC 7591), PKCE S256 only, single-use codes,
  rotating refresh tokens, only SHA-256 hashes stored; the consent page is a
  normal page of your site, so users sign in with their existing accounts
- `/mcp` (with login) and `/mcp/public` (anonymous, only tools that need no login)

## Files

| file | what it is |
|---|---|
| `java/src/pl/woolflan/dbpages/HttpBridge.java` | the servlet (init-params `datasource`, `function`, `maxBody`, `timeoutMs`) |
| `build.sh` | builds `dist/dbpages-mcp.jar` (Java 8 bytecode, `javax.servlet`) |
| `sql/mcp_core.sql` | schema `mcp`: JSON-RPC, tools, limits, Origin, log |
| `sql/mcp_oauth.sql` | OAuth 2.1 (optional) |
| `examples/example_tools.sql` | two sample tools: anonymous and with login |

## Installation

1. Build: put Tomcat's `servlet-api.jar` in `lib/` (compile only), run `./build.sh`,
   copy `dist/dbpages-mcp.jar` to `WEB-INF/lib/`.
2. `web.xml`:
   ```xml
   <servlet>
     <servlet-name>mcp</servlet-name>
     <servlet-class>pl.woolflan.dbpages.HttpBridge</servlet-class>
     <init-param><param-name>datasource</param-name><param-value>java:comp/env/db</param-value></init-param>
     <init-param><param-name>function</param-name><param-value>mcp.http</param-value></init-param>
     <load-on-startup>2</load-on-startup>
   </servlet>
   <servlet-mapping><servlet-name>mcp</servlet-name><url-pattern>/mcp</url-pattern></servlet-mapping>
   <servlet-mapping><servlet-name>mcp</servlet-name><url-pattern>/mcp/*</url-pattern></servlet-mapping>
   <!-- with OAuth: -->
   <servlet-mapping><servlet-name>mcp</servlet-name><url-pattern>/oauth/*</url-pattern></servlet-mapping>
   <servlet-mapping><servlet-name>mcp</servlet-name><url-pattern>/.well-known/*</url-pattern></servlet-mapping>
   ```
3. `urlrewrite.xml`: make sure `/mcp`, `/oauth/*` and `/.well-known/*` are not
   caught by rewrite rules (catch-all slugs, rules that strip unknown parameters).
4. Database:
   ```bash
   sudo -u postgres psql -1 -q -d mysite -v ON_ERROR_STOP=1 -v role=mysite_app -f sql/mcp_core.sql
   sudo -u postgres psql -1 -q -d mysite -v ON_ERROR_STOP=1 -v role=mysite_app -f sql/mcp_oauth.sql   # optional
   sudo -u postgres psql -1 -q -d mysite -v ON_ERROR_STOP=1 -v role=mysite_app -f examples/example_tools.sql
   ```
5. Restart Tomcat. Test:
   ```bash
   curl -s https://your-host/mcp -H 'Content-Type: application/json' \
        -d '{"jsonrpc":"2.0","id":1,"method":"tools/list"}'
   ```
6. In Claude: Settings → Connectors → Add custom connector → `https://your-host/mcp`.

Schema `mcp` is outside `public`, so the DBPages allowlist never exposes it as
pages — the servlet is the only way in. Keep your tool functions outside
`public` too (the example uses schema `app`).

## Writing a tool

```sql
CREATE FUNCTION app.mcp_something(aargs jsonb, auzytkownik text) RETURNS jsonb ...

INSERT INTO mcp.narzedzia (nazwa, tytul, opis, schemat, funkcja, logowanie, tylko_odczyt)
VALUES ('something', 'Title', 'Description for the agent',
        '{"type":"object","properties":{...},"required":[...]}',
        'app.mcp_something(jsonb,text)', false, true);
```

| column | meaning |
|---|---|
| `nazwa` | tool name (`^[a-z][a-z0-9_]{1,63}$`) |
| `tytul` / `opis` | title / description — the agent decides from these when to call the tool |
| `schemat` | JSON Schema of the arguments; `required` keys are checked before the call |
| `funkcja` | `f(jsonb, text) RETURNS jsonb` |
| `logowanie` | `true` = needs a signed-in user (OAuth); `auzytkownik` is then the user id |
| `tylko_odczyt` | read-only hint for the client; `false` makes clients ask before calling |
| `kolejnosc` / `aktywne` | order in `tools/list` / switch off without deleting |

- return a JSON object → `structuredContent` + pretty text; a JSON string → text
- `RAISE EXCEPTION 'message'` (SQLSTATE P0001) → tool error with that message,
  shown to the agent; any other error → generic message, details in `mcp.log`

## Settings (`mcp.ustawienia`)

| key | default | meaning |
|---|---|---|
| `nazwa`, `tytul`, `wersja` | | server name, title, version in `initialize` |
| `instrukcje` | empty | instructions for the agent |
| `originy` | `https://claude.ai https://claude.com` | allowed browser `Origin`s, space separated |
| `limit_na_minute` | `120` | requests per minute per IP |
| `adres` | empty | public base URL, e.g. `https://example.com` (required for OAuth) |
| `logowanie` | `N` | `T` = `/mcp` requires an OAuth token |
| `zgoda_url` | `/oauth_zgoda` | your consent page, receives `?aid=...` |
| `uzytkownik_aktywny` | empty | optional `schema.function(text) RETURNS boolean`: is the token's account still active (checked on every request) |

## OAuth: the consent page

`/oauth/authorize` redirects the user to `adres || zgoda_url || '?aid=...'` —
a normal DBPages page of your site. Note that DBPages binds parameters by
name, so the page's argument must be called `aid`. It should:

1. require a signed-in user (send them to your login page and back otherwise);
2. `mcp.oauth_zadanie(aid)` → `{aplikacja, adres_powrotu, host_powrotu}`, or
   `NULL` if the link expired — show *"&lt;aplikacja&gt; wants access to your account"*;
3. on Allow / Deny (POST with your CSRF token):
   `mcp.oauth_decyzja(aid, user_id::text, allowed)` → URL to send the user back to.
   Redirect with `location.replace()` / meta refresh instead of a 302 if your CSP
   has `form-action 'self'` — browsers block a cross-origin redirect after a POST.

Account page helpers: `mcp.oauth_aplikacje(user)` lists connected apps,
`mcp.oauth_odlacz(user, client_id)` revokes one (or all with `NULL`) — call it
also on password change and account deletion.

## Changing tools

The server announces `listChanged: false`. **claude.ai caches the tool list per
account** — a new chat is not enough. After adding or changing tools,
disconnect and reconnect the connector, and bump `mcp.ustawienia.wersja`.

## Diagnostics

```sql
SELECT czas, ip, metoda, narzedzie, wynik, szczegoly, ms FROM mcp.log ORDER BY id DESC LIMIT 30;
```
