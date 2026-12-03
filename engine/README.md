# engine — DBPages schema for PostgreSQL

| file | run as | what it does |
|---|---|---|
| `java/src/*.java` | — | the servlet (DBPages 1.0.5-10 + PostgreSQL, see `java/CHANGES.md`) |
| `build.sh` | — | compiles the servlet into `build/classes` (jars for compiling go to `lib/`, see the script header) |
| `sql/01_create_role_db.sql` | superuser | application role + database (`-v db=... -v role=...`) |
| `sql/02_dbpages_schema.sql` | postgres | schema `dbpages`: the engine's tables and functions (`p`, `f_*` form helpers, `get_cgi_env`, `redirect_url`, `set_content_type`, request environment, file uploads/downloads, mail queue) |
| `sql/03_engine_indexes.sql` | postgres | indexes and autovacuum for `http_content` / `http_ssid` — big speed-up for long pages |
| `sql/04_grants.sql` | postgres | privileges for the application role (`-v role=...`) |
| `sql/05_lockdown.sql` | postgres | revokes the engine's admin/relay functions from every non-owner role |
| `sql/06_helpers.sql` | postgres | optional: `pp()` (safe output in chunks), `h()` (HTML escaping), sample `home` page |
| `scripts/apply_allowedprocedures.sh` | sudo user | writes the `allowedProcedures` allowlist into a webapp's `config.properties` |
| `tomcat/context.xml.example` | — | JNDI data source `db` for the servlet |
| `tomcat/web.xml.example` | — | minimal `WEB-INF/web.xml`: servlet on `/`, static files, error pages |
| `tomcat/config.properties.example` | — | servlet settings for PostgreSQL (`packageName`, `namedParams`, allowlist, `debug = false`) |

## Order

`01` → `02` → `03` → (your pages) → `04` → `05`, then the allowlist and a
Tomcat restart. Re-run `04` + `05` whenever you add objects that need grants,
and the allowlist script whenever you add a page function.

## Writing a page

```sql
CREATE OR REPLACE FUNCTION public.hello(aname varchar DEFAULT NULL) RETURNS boolean
    LANGUAGE plpgsql AS $$
DECLARE v boolean;
BEGIN
  v := public.pp('<p>Hello, ' || public.h(coalesce(aname, 'stranger')) || '</p>');
  RETURN true;
END $$;
```

`https://your-host/hello?aname=Ann` → `Hello, Ann`.

- Parameters bind to arguments **by name**; give every argument a `DEFAULT`, so
  a missing parameter does not turn into a 500.
- Prefix argument names (e.g. `a…`) so they never collide with column names.
- Print through `pp()`: `dbpages.p()` takes at most 4000 characters per call and
  cuts anywhere.
- Escape every user value with `h()`.
- `dbpages.set_content_type('application/json')` for non-HTML responses,
  `dbpages.redirect_url(url)` for redirects.

## Pitfalls learned in production

- `debug = true` in `config.properties` logs every request parameter with its
  value — including passwords — to `catalina.out`. Keep it `false`.

- **Do not revoke** `dbpages.setssid`, `reset`, `process_upload`,
  `process_download` or `clear` — the servlet calls them on every request.
  `05_lockdown.sql` documents which functions are safe to take away.
- The application role must **not** own the `dbpages` schema or be a superuser,
  otherwise neither the lockdown nor the login guard can restrict it.
- `GRANT ... ON ALL FUNCTIONS IN SCHEMA dbpages` re-opens what the lockdown
  closed — always run `05_lockdown.sql` (and `login_guard.sql`) after it.
- A page missing from `allowedProcedures` answers with an empty 200 or a 500 —
  if a new page "does nothing", regenerate the allowlist and restart Tomcat.
- JDBC connections take the time zone from the JVM, not from
  `ALTER DATABASE ... SET timezone`; set `-Duser.timezone` for Tomcat.
- urlrewrite `type="forward"` rules are filtered again when `web.xml` maps the
  rewrite filter with `<dispatcher>FORWARD</dispatcher>`; forward to a target
  that cannot match the rule again (e.g. `/public.page` instead of `/page`),
  or you get an endless loop.
