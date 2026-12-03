# DBPages Login Guard

Brute-force protection for DBPages sites: after a number of failed login
attempts from one IP address, further attempts from that address are refused
for a while, and the administrator gets an e-mail about it.

Defaults: **5 failed attempts → 5 minutes lockout**, alert per lockout.

The idea follows WordPress' *Limit Login Attempts*, adapted to how DBPages
works: the whole module is PL/pgSQL living next to the engine in the `dbpages`
schema. The servlet does not change.

## How it works

`DBPagesHttpServlet` already stores the client address of every request
through `dbpages.setssid()`, and `dbpages.get_cgi_env('REMOTE_ADDR')` returns
it inside the database. The guard keys failed attempts and lockouts on
`(realm, ip)`:

- **realm** – a name for one login entry point (`panel`, `login`, `api`…).
  A lockout in one realm does not affect the others, and the public pages keep
  working for a locked-out address.
- A lockout **consumes** the failures that caused it – when it expires the
  address starts from zero, instead of being locked again by the next typo.
- A **successful** login clears the failures of that address.
- Failures older than `failure_window_minutes` are forgotten.
- Optional **escalation**: the Nth lockout within a time window can last much
  longer (e.g. 24 h).

## Installation

Run as the owner of the `dbpages` schema (usually `postgres`), once per
database:

```bash
psql -d <database> -v ON_ERROR_STOP=1 -f sql/login_guard.sql
```

The script is idempotent: running it again upgrades the functions and keeps
configuration and data.

## Configuration

One row in `dbpages.login_guard_config`:

| column | default | meaning |
|---|---|---|
| `enabled` | `true` | master switch |
| `site_name` | `DBPages site` | used in alert e-mails |
| `max_failures` | `5` | failed attempts that trigger a lockout |
| `lockout_minutes` | `5` | lockout length |
| `failure_window_minutes` | `60` | older failures are forgotten |
| `long_lockout_after` | `0` (off) | the Nth lockout within the window below becomes long |
| `long_lockout_minutes` | `1440` | length of a long lockout |
| `long_lockout_window_hours` | `24` | window for counting lockouts |
| `alert_email` | `NULL` | recipient(s), comma separated; `NULL` = no e-mail |
| `alert_lang` | `en` | `en` or `pl` |
| `alert_via_engine` | `false` | `true`: send via `dbpages.send_mail`; `false`: queue for the external mailer |
| `max_alerts_per_hour` | `30` | cap across all addresses, `0` = no cap |

```sql
UPDATE dbpages.login_guard_config
   SET site_name = 'example.com', alert_email = 'admin@example.com'
 WHERE id = 1;
```

Addresses that must never be locked out:

```sql
INSERT INTO dbpages.login_guard_whitelist (network, note)
VALUES ('203.0.113.0/24', 'office');
```

## Integrating with a login function

The API, all taking an optional realm (default `'login'`):

| function | returns |
|---|---|
| `dbpages.login_guard_seconds_left(realm)` | seconds until the client may try again, `0` = not locked |
| `dbpages.login_guard_fail(login, realm)` | records a failure; lockout length in seconds if this attempt locked the client, else `0` |
| `dbpages.login_guard_success(realm)` | clears the client's failures |
| `dbpages.login_guard_attempts_left(realm)` | failures left before a lockout |
| `dbpages.login_guard_message(seconds, lang)` | ready-made text for the page |

```sql
CREATE OR REPLACE FUNCTION public.admin_login(alogin varchar DEFAULT NULL,
                                              apass  varchar DEFAULT NULL) RETURNS boolean
    LANGUAGE plpgsql AS $$
DECLARE
  v      boolean;
  v_lock integer;
  v_msg  text;
BEGIN
  v_lock := dbpages.login_guard_seconds_left('panel');

  IF v_lock > 0 THEN
    v_msg := dbpages.login_guard_message(v_lock);          -- password not checked at all
  ELSIF alogin IS NOT NULL AND apass IS NOT NULL THEN
    IF public.check_password(alogin, apass) THEN
      v := (SELECT dbpages.login_guard_success('panel'));
      -- create the session, redirect ...
      RETURN true;
    END IF;
    v_lock := dbpages.login_guard_fail(alogin, 'panel');
    v_msg := CASE WHEN v_lock > 0 THEN dbpages.login_guard_message(v_lock)
                  ELSE 'Invalid login or password.' END;
  END IF;

  -- render the form with v_msg (HTML-escaped) ...
  RETURN true;
END $$;
```

Two rules matter:

1. **Check the lockout before verifying the password.** Otherwise an attacker
   keeps testing passwords during the lockout – they just don't see the
   result, but a correct guess still logs them in.
2. **Put the guard where the password is actually verified.** DBPages runs
   any function named in the URL (see below). If the check lives in a helper
   such as `sessions_add(login, pass_hash)` that a page function calls, an
   attacker can call the helper directly and skip the page function – and
   the guard with it.

Token-protected endpoints work the same way; use a separate realm and answer
with JSON:

```sql
v_lock := dbpages.login_guard_seconds_left('api');
IF v_lock > 0 THEN
  v := (SELECT dbpages.set_content_type('application/json'));
  v := (SELECT dbpages.p(format('{"status":"error","error":"too_many_attempts","retry_after":%s}', v_lock)));
  RETURN true;
END IF;
```

## E-mail alerts

### External mailer (default)

`mailer/login_guard_mailer.py` delivers queued alerts from any number of
DBPages databases. It exists because the engine sends mail with the SMTP
settings from `config.properties`, which on long-running installations are
often stale – a security alert should not depend on them.

1. Create a role in each database:

   ```sql
   CREATE ROLE login_guard_mailer LOGIN PASSWORD '...';
   GRANT USAGE ON SCHEMA dbpages TO login_guard_mailer;
   GRANT EXECUTE ON FUNCTION dbpages.login_guard_mail_pending() TO login_guard_mailer;
   GRANT EXECUTE ON FUNCTION dbpages.login_guard_mail_sent(bigint) TO login_guard_mailer;
   ```

2. Copy `login_guard_mailer.cfg.example` to `login_guard_mailer.cfg`,
   fill in SMTP and the databases, `chmod 600` it.

3. Try it without sending: `python3 login_guard_mailer.py --dry-run`

   The log goes to `login_guard_mailer.log` next to the script; change it with
   `--log-file PATH`. If the file cannot be opened, the mailer logs to stderr.

4. Cron, every minute:

   ```
   * * * * * /usr/bin/python3 /path/to/login_guard_mailer.py >> /path/to/login_guard_mailer_cron.log 2>&1
   ```

Requires `psycopg2`. Alerts not delivered within a day expire (`mail_state = 'F'`).

### Engine

Set `alert_via_engine = true` and the alert goes through `dbpages.send_mail()`,
i.e. the servlet sends it at the end of the very request that caused the
lockout, using `config.properties`.

## Security notes

**Every function is reachable from a URL.** DBPages executes the function
named in the request path with the application role's privileges –
`https://example.com/dbpages.print_cgi_env` prints the request environment on
a stock installation. The module accounts for that:

- `login_guard_success()` ignores calls whose top-level statement names it.
  Without that, `GET /dbpages.login_guard_success` between guesses would reset
  the counter and defeat the guard. A legitimate call is always nested inside
  the site's login function.
- `login_guard_fail()` called directly can only lock out the caller's own
  address.
- Guard tables, internal helpers and the mailer functions are revoked from
  `PUBLIC` **and from every other role**, including roles that received them
  through `ALTER DEFAULT PRIVILEGES ... IN SCHEMA dbpages`.
- The mailer functions additionally require
  `application_name = 'dbpages_login_guard_mailer'`. This is defence in depth
  only — `application_name` is a user-settable parameter, and an installation
  without the `allowedProcedures` allowlist may let a URL reach
  `pg_catalog.set_config`. The real protection is that only the mailer role
  has `EXECUTE` on these functions; keep it that way.

**Re-run `login_guard.sql` after any `GRANT ... ON ALL TABLES / FUNCTIONS IN
SCHEMA dbpages`** – such a statement hands the guard objects back to the
application role.

**The application role must not be a superuser or own the guard objects** –
privileges do not restrict either.

**Reverse proxy.** Behind a proxy `REMOTE_ADDR` is the proxy, and every
visitor would share one bucket. Configure Tomcat's `RemoteIpValve` so that
`getRemoteAddr()` returns the real client; no change in the module is needed.

**Shared addresses.** Users behind one NAT share a counter. Whitelist such
networks if that matters.

**IPv6** is counted per address, not per /64 prefix.

## Operations

```sql
-- current and recent lockouts
SELECT ip, realm, failures, last_login, locked_at, locked_until, mail_state
  FROM dbpages.login_guard_lockouts
 ORDER BY id DESC LIMIT 20;

-- unlock an address now
UPDATE dbpages.login_guard_lockouts
   SET locked_until = now()
 WHERE ip = '203.0.113.7' AND locked_until > now();
```

Old rows are pruned automatically: failures after 2 days (or the failure
window, if longer), lockouts after 90 days.

## Tests

```bash
createdb lg_test
psql -d lg_test -f ../engine/sql/02_dbpages_schema.sql
psql -d lg_test -v ON_ERROR_STOP=1 -f test/login_guard_test.sql
```

The suite ends with `ALL LOGIN GUARD TESTS PASSED`. It covers lockout and
expiry, success reset, the URL-call bypass, whitelist (IPv4/IPv6), escalation,
alert states and content, header-injection cleaning, privileges of the
application and mailer roles.

## Uninstall

```sql
DROP FUNCTION IF EXISTS
  dbpages.login_guard_seconds_left(varchar), dbpages.login_guard_attempts_left(varchar),
  dbpages.login_guard_fail(varchar, varchar), dbpages.login_guard_success(varchar),
  dbpages.login_guard_message(integer, varchar), dbpages.login_guard_alert_text(bigint),
  dbpages.login_guard_mail_pending(), dbpages.login_guard_mail_sent(bigint),
  dbpages.login_guard_recent_failures(varchar, varchar, integer), dbpages.login_guard_prune(),
  dbpages.login_guard_whitelisted(varchar), dbpages.login_guard_client_ip(),
  dbpages.login_guard_realm(varchar), dbpages.login_guard_clean(text);
DROP TABLE IF EXISTS dbpages.login_guard_lockouts, dbpages.login_guard_failures,
  dbpages.login_guard_whitelist, dbpages.login_guard_config;
```

Remove the calls from the site's login functions first.
