--
-- DBPages Login Guard
-- Brute-force protection for login forms and token-protected endpoints.
--
-- After N failed attempts from one IP address the address is locked out for
-- M minutes (defaults: 5 attempts, 5 minutes). Every lockout is recorded and
-- can trigger an e-mail alert to the site administrator.
--
-- Pure PL/pgSQL, lives next to the engine in the `dbpages` schema and needs
-- nothing from the servlet beyond what DBPages already provides: the client
-- address that DBPagesHttpServlet stores through dbpages.setssid() and that
-- dbpages.get_cgi_env('REMOTE_ADDR') returns.
--
-- The script is idempotent - run it again to upgrade, configuration and
-- collected data are kept.
--
-- Install (as the owner of the dbpages schema, usually postgres):
--   psql -d <database> -v ON_ERROR_STOP=1 -f login_guard.sql
--
-- Site integration, in the site's own login function:
--
--   v_lock := dbpages.login_guard_seconds_left('panel');
--   IF v_lock > 0 THEN
--     -- show dbpages.login_guard_message(v_lock), do NOT check the password
--   ELSIF <credentials are correct> THEN
--     v := (SELECT dbpages.login_guard_success('panel'));
--     -- log the user in
--   ELSE
--     v_lock := dbpages.login_guard_fail(alogin, 'panel');
--     -- v_lock > 0: this attempt triggered the lockout
--   END IF;
--
-- See README.md for configuration, e-mail delivery and security notes.
--

-- ---------------------------------------------------------------------------
-- Configuration (single row)
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS dbpages.login_guard_config (
    id                         smallint     PRIMARY KEY DEFAULT 1 CHECK (id = 1),
    enabled                    boolean      NOT NULL DEFAULT true,
    site_name                  varchar(255) NOT NULL DEFAULT 'DBPages site',
    -- failed attempts that trigger a lockout
    max_failures               integer      NOT NULL DEFAULT 5  CHECK (max_failures >= 1),
    lockout_minutes            integer      NOT NULL DEFAULT 5  CHECK (lockout_minutes >= 1),
    -- failures older than this are forgotten
    failure_window_minutes     integer      NOT NULL DEFAULT 60 CHECK (failure_window_minutes >= 1),
    -- escalation: the Nth lockout within the window becomes a long one (0 = off)
    long_lockout_after         integer      NOT NULL DEFAULT 0  CHECK (long_lockout_after >= 0),
    long_lockout_minutes       integer      NOT NULL DEFAULT 1440 CHECK (long_lockout_minutes >= 1),
    long_lockout_window_hours  integer      NOT NULL DEFAULT 24 CHECK (long_lockout_window_hours >= 1),
    -- alerts; NULL or empty address = no e-mail
    alert_email                varchar(1000),
    alert_lang                 varchar(2)   NOT NULL DEFAULT 'en' CHECK (alert_lang IN ('en', 'pl')),
    -- true: send through the engine (dbpages.send_mail, SMTP from config.properties)
    -- false: leave the alert queued for an external mailer (mailer/login_guard_mailer.py)
    alert_via_engine           boolean      NOT NULL DEFAULT false,
    -- a botnet rotating addresses would otherwise flood the mailbox (0 = no limit)
    max_alerts_per_hour        integer      NOT NULL DEFAULT 30 CHECK (max_alerts_per_hour >= 0)
);

INSERT INTO dbpages.login_guard_config (id) VALUES (1) ON CONFLICT (id) DO NOTHING;

-- ---------------------------------------------------------------------------
-- Addresses that are never locked out (e.g. the administrator's office)
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS dbpages.login_guard_whitelist (
    network  cidr         PRIMARY KEY,
    note     varchar(255)
);

-- ---------------------------------------------------------------------------
-- Failed attempts
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS dbpages.login_guard_failures (
    id          bigserial     PRIMARY KEY,
    realm       varchar(64)   NOT NULL,
    ip          varchar(255)  NOT NULL,
    login       varchar(255),
    user_agent  varchar(1000),
    created_at  timestamptz   NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS login_guard_failures_lookup_i
    ON dbpages.login_guard_failures (realm, ip, created_at);

-- ---------------------------------------------------------------------------
-- Lockouts - also the alert queue and the audit log
--
-- mail_state:
--   N  waiting for the external mailer
--   S  sent by the external mailer
--   E  handed over to the engine (dbpages.send_mail)
--   X  suppressed - max_alerts_per_hour reached
--   O  alerts off - no alert_email configured
--   F  expired - nobody delivered it within a day
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS dbpages.login_guard_lockouts (
    id            bigserial     PRIMARY KEY,
    realm         varchar(64)   NOT NULL,
    ip            varchar(255)  NOT NULL,
    failures      integer       NOT NULL,
    last_login    varchar(255),
    user_agent    varchar(1000),
    locked_at     timestamptz   NOT NULL DEFAULT now(),
    locked_until  timestamptz   NOT NULL,
    is_long       boolean       NOT NULL DEFAULT false,
    mail_state    char(1)       NOT NULL DEFAULT 'N' CHECK (mail_state IN ('N', 'S', 'E', 'X', 'O', 'F')),
    mailed_at     timestamptz
);

CREATE INDEX IF NOT EXISTS login_guard_lockouts_lookup_i
    ON dbpages.login_guard_lockouts (realm, ip, locked_until);

-- escalation count and the "last 24 h" figure in alerts filter by locked_at
CREATE INDEX IF NOT EXISTS login_guard_lockouts_hist_i
    ON dbpages.login_guard_lockouts (realm, ip, locked_at);

CREATE INDEX IF NOT EXISTS login_guard_lockouts_pending_i
    ON dbpages.login_guard_lockouts (id) WHERE mail_state = 'N';


-- ===========================================================================
-- Internal helpers
--
-- All functions run as SECURITY DEFINER with a pinned search_path: the site's
-- application role gets to use the guard only through the public API below and
-- cannot read or rewrite the guard tables itself.
-- ===========================================================================

CREATE OR REPLACE FUNCTION dbpages.login_guard_clean(atext text) RETURNS text
    LANGUAGE sql IMMUTABLE
    SET search_path = pg_catalog, pg_temp
    AS $fn$
  -- Attempted logins come from the attacker. Control characters would break
  -- the alert text and, in the worst case, mail headers built from it.
  SELECT regexp_replace(coalesce(atext, ''), '[[:cntrl:]]', '?', 'g');
$fn$;


CREATE OR REPLACE FUNCTION dbpages.login_guard_realm(arealm varchar) RETURNS varchar
    LANGUAGE sql IMMUTABLE
    SET search_path = pg_catalog, pg_temp
    AS $fn$
  SELECT left(lower(coalesce(nullif(trim(arealm), ''), 'login')), 64);
$fn$;


CREATE OR REPLACE FUNCTION dbpages.login_guard_client_ip() RETURNS varchar
    LANGUAGE plpgsql
    SECURITY DEFINER
    SET search_path = pg_catalog, dbpages, pg_temp
    AS $fn$
DECLARE
  vip varchar;
BEGIN
  -- Filled by DBPagesHttpServlet (dbpages.setssid) from request.getRemoteAddr().
  -- Behind a reverse proxy this is the proxy's address - configure Tomcat's
  -- RemoteIpValve so that getRemoteAddr() returns the real client instead.
  vip := dbpages.get_cgi_env('REMOTE_ADDR');
  RETURN left(coalesce(nullif(trim(vip), ''), 'unknown'), 255);
END;
$fn$;


CREATE OR REPLACE FUNCTION dbpages.login_guard_whitelisted(aip varchar) RETURNS boolean
    LANGUAGE plpgsql
    SECURITY DEFINER
    SET search_path = pg_catalog, dbpages, pg_temp
    AS $fn$
BEGIN
  RETURN EXISTS (SELECT 1
                   FROM dbpages.login_guard_whitelist w
                  WHERE w.network >>= aip::inet);
EXCEPTION
  WHEN invalid_text_representation THEN
    -- 'unknown' or anything else that is not an address
    RETURN false;
END;
$fn$;


CREATE OR REPLACE FUNCTION dbpages.login_guard_recent_failures(arealm varchar, aip varchar, awindow_minutes integer)
    RETURNS integer
    LANGUAGE plpgsql
    SECURITY DEFINER
    SET search_path = pg_catalog, dbpages, pg_temp
    AS $fn$
DECLARE
  vsince timestamptz;
  vcount integer;
BEGIN
  -- A lockout consumes the failures that caused it: once it expires the
  -- address starts from zero instead of being locked again on the next typo.
  SELECT greatest(now() - make_interval(mins => awindow_minutes),
                  coalesce(max(l.locked_at), '-infinity'::timestamptz))
    INTO vsince
    FROM dbpages.login_guard_lockouts l
   WHERE l.realm = arealm
     AND l.ip = aip;

  SELECT count(*)
    INTO vcount
    FROM dbpages.login_guard_failures f
   WHERE f.realm = arealm
     AND f.ip = aip
     AND f.created_at > vsince;

  RETURN vcount;
END;
$fn$;


CREATE OR REPLACE FUNCTION dbpages.login_guard_prune() RETURNS boolean
    LANGUAGE plpgsql
    SECURITY DEFINER
    SET search_path = pg_catalog, dbpages, pg_temp
    AS $fn$
DECLARE
  vwindow integer;
BEGIN
  SELECT failure_window_minutes INTO vwindow FROM dbpages.login_guard_config WHERE id = 1;

  DELETE FROM dbpages.login_guard_failures
   WHERE created_at < now() - greatest(interval '2 days', make_interval(mins => coalesce(vwindow, 60)));

  DELETE FROM dbpages.login_guard_lockouts
   WHERE locked_at < now() - interval '90 days';

  RETURN true;
END;
$fn$;


-- ===========================================================================
-- Public API - called from the site's login functions
-- ===========================================================================

--
-- Seconds until the current client may try again in the given realm.
-- 0 = not locked. Check this BEFORE verifying the password.
--
CREATE OR REPLACE FUNCTION dbpages.login_guard_seconds_left(arealm varchar DEFAULT 'login') RETURNS integer
    LANGUAGE plpgsql
    SECURITY DEFINER
    SET search_path = pg_catalog, dbpages, pg_temp
    AS $fn$
DECLARE
  c       dbpages.login_guard_config%ROWTYPE;
  vip     varchar;
  vuntil  timestamptz;
BEGIN
  SELECT * INTO c FROM dbpages.login_guard_config WHERE id = 1;
  IF NOT FOUND OR NOT c.enabled THEN
    RETURN 0;
  END IF;

  vip := dbpages.login_guard_client_ip();
  IF dbpages.login_guard_whitelisted(vip) THEN
    RETURN 0;
  END IF;

  SELECT max(l.locked_until)
    INTO vuntil
    FROM dbpages.login_guard_lockouts l
   WHERE l.realm = dbpages.login_guard_realm(arealm)
     AND l.ip = vip
     AND l.locked_until > now();

  IF vuntil IS NULL THEN
    RETURN 0;
  END IF;

  RETURN greatest(1, ceil(extract(epoch FROM vuntil - now())))::integer;
END;
$fn$;


--
-- Failed attempts the current client still has before a lockout.
--
CREATE OR REPLACE FUNCTION dbpages.login_guard_attempts_left(arealm varchar DEFAULT 'login') RETURNS integer
    LANGUAGE plpgsql
    SECURITY DEFINER
    SET search_path = pg_catalog, dbpages, pg_temp
    AS $fn$
DECLARE
  c       dbpages.login_guard_config%ROWTYPE;
  vrealm  varchar;
  vip     varchar;
BEGIN
  SELECT * INTO c FROM dbpages.login_guard_config WHERE id = 1;
  IF NOT FOUND OR NOT c.enabled THEN
    RETURN coalesce(c.max_failures, 5);
  END IF;

  IF dbpages.login_guard_seconds_left(arealm) > 0 THEN
    RETURN 0;
  END IF;

  vrealm := dbpages.login_guard_realm(arealm);
  vip := dbpages.login_guard_client_ip();

  RETURN greatest(0, c.max_failures
                     - dbpages.login_guard_recent_failures(vrealm, vip, c.failure_window_minutes));
END;
$fn$;


--
-- Record a failed attempt of the current client.
-- Returns the lockout length in seconds when the client is (now) locked out,
-- 0 otherwise.
--
CREATE OR REPLACE FUNCTION dbpages.login_guard_fail(alogin varchar DEFAULT NULL, arealm varchar DEFAULT 'login')
    RETURNS integer
    LANGUAGE plpgsql
    SECURITY DEFINER
    SET search_path = pg_catalog, dbpages, pg_temp
    AS $fn$
DECLARE
  c              dbpages.login_guard_config%ROWTYPE;
  vrealm         varchar;
  vip            varchar;
  vua            varchar;
  vlogin         varchar;
  vleft          integer;
  vcount         integer;
  vprevious      integer;
  vlock_minutes  integer;
  vlong          boolean := false;
  vstate         char(1);
  vid            bigint;
  vmail          record;
BEGIN
  SELECT * INTO c FROM dbpages.login_guard_config WHERE id = 1;
  IF NOT FOUND OR NOT c.enabled THEN
    RETURN 0;
  END IF;

  vrealm := dbpages.login_guard_realm(arealm);
  vip := dbpages.login_guard_client_ip();
  IF dbpages.login_guard_whitelisted(vip) THEN
    RETURN 0;
  END IF;

  -- Parallel requests from one address must not slip past the limit
  -- between counting and inserting the lockout.
  PERFORM pg_advisory_xact_lock(hashtext('dbpages.login_guard'), hashtext(vrealm || '|' || vip));

  -- Already locked: the site should not have verified the password at all.
  -- Nothing to record - the lockout stands as it is.
  vleft := dbpages.login_guard_seconds_left(vrealm);
  IF vleft > 0 THEN
    RETURN vleft;
  END IF;

  vua := left(dbpages.login_guard_clean(dbpages.get_cgi_env('HTTP_USER_AGENT')), 1000);
  vlogin := left(dbpages.login_guard_clean(alogin), 255);

  INSERT INTO dbpages.login_guard_failures (realm, ip, login, user_agent)
  VALUES (vrealm, vip, vlogin, vua);

  IF random() < 0.05 THEN
    PERFORM dbpages.login_guard_prune();
  END IF;

  vcount := dbpages.login_guard_recent_failures(vrealm, vip, c.failure_window_minutes);
  IF vcount < c.max_failures THEN
    RETURN 0;
  END IF;

  vlock_minutes := c.lockout_minutes;
  IF c.long_lockout_after > 0 THEN
    SELECT count(*)
      INTO vprevious
      FROM dbpages.login_guard_lockouts l
     WHERE l.realm = vrealm
       AND l.ip = vip
       AND l.locked_at > now() - make_interval(hours => c.long_lockout_window_hours);
    IF vprevious + 1 >= c.long_lockout_after THEN
      vlock_minutes := c.long_lockout_minutes;
      vlong := true;
    END IF;
  END IF;

  IF coalesce(trim(c.alert_email), '') = '' THEN
    vstate := 'O';
  ELSIF c.max_alerts_per_hour > 0
        AND (SELECT count(*)
               FROM dbpages.login_guard_lockouts l
              WHERE l.mail_state IN ('N', 'S', 'E')
                AND l.locked_at > now() - interval '1 hour') >= c.max_alerts_per_hour THEN
    vstate := 'X';
  ELSIF c.alert_via_engine THEN
    vstate := 'E';
  ELSE
    vstate := 'N';
  END IF;

  INSERT INTO dbpages.login_guard_lockouts
         (realm, ip, failures, last_login, user_agent, locked_until, is_long, mail_state)
  VALUES (vrealm, vip, vcount, vlogin, vua, now() + make_interval(mins => vlock_minutes), vlong, vstate)
  RETURNING id INTO vid;

  IF vstate = 'E' THEN
    SELECT * INTO vmail FROM dbpages.login_guard_alert_text(vid);
    PERFORM dbpages.send_mail(vmail.recipient, vmail.subject, vmail.body);
  END IF;

  RETURN vlock_minutes * 60;
END;
$fn$;


--
-- Successful login of the current client - forget its failed attempts.
--
CREATE OR REPLACE FUNCTION dbpages.login_guard_success(arealm varchar DEFAULT 'login') RETURNS boolean
    LANGUAGE plpgsql
    SECURITY DEFINER
    SET search_path = pg_catalog, dbpages, pg_temp
    AS $fn$
BEGIN
  -- DBPages runs any function named in the URL, so without this check anyone
  -- could open /dbpages.login_guard_success between guesses and wipe their own
  -- failure count, making the whole guard useless. A legitimate call is always
  -- nested inside the site's login function, which means the statement the
  -- servlet sent names that function, not this one.
  --
  -- Getting this check wrong in the other direction is harmless: if the name
  -- appears anywhere in the statement (e.g. typed into the login field) the
  -- reset is merely skipped and the failures stay counted.
  IF position('login_guard_success' IN lower(coalesce(current_query(), ''))) > 0 THEN
    RETURN false;
  END IF;

  DELETE FROM dbpages.login_guard_failures
   WHERE realm = dbpages.login_guard_realm(arealm)
     AND ip = dbpages.login_guard_client_ip();

  RETURN true;
END;
$fn$;


--
-- Ready-made message for a locked-out client.
--
CREATE OR REPLACE FUNCTION dbpages.login_guard_message(aseconds integer, alang varchar DEFAULT NULL) RETURNS text
    LANGUAGE plpgsql
    SECURITY DEFINER
    SET search_path = pg_catalog, dbpages, pg_temp
    AS $fn$
DECLARE
  vlang     varchar;
  vminutes  integer;
BEGIN
  vminutes := greatest(1, ceil(coalesce(aseconds, 60) / 60.0))::integer;
  vlang := coalesce(alang, (SELECT alert_lang FROM dbpages.login_guard_config WHERE id = 1), 'en');

  IF vlang = 'pl' THEN
    RETURN format('Zbyt wiele nieudanych prób logowania. Dostęp z Twojego adresu IP został '
                  'zablokowany. Spróbuj ponownie za %s min.', vminutes);
  END IF;

  RETURN format('Too many failed login attempts. Access from your IP address has been blocked. '
                'Try again in %s min.', vminutes);
END;
$fn$;


-- ===========================================================================
-- Alerts
-- ===========================================================================

CREATE OR REPLACE FUNCTION dbpages.login_guard_alert_text(aid bigint,
                                                          OUT recipient varchar,
                                                          OUT subject text,
                                                          OUT body text)
    RETURNS record
    LANGUAGE plpgsql
    SECURITY DEFINER
    SET search_path = pg_catalog, dbpages, pg_temp
    AS $fn$
DECLARE
  c          dbpages.login_guard_config%ROWTYPE;
  l          dbpages.login_guard_lockouts%ROWTYPE;
  vminutes   integer;
  vduration  text;
  vsite      text;
  vip        text;
  vcount24   integer;
BEGIN
  SELECT * INTO c FROM dbpages.login_guard_config WHERE id = 1;
  SELECT * INTO l FROM dbpages.login_guard_lockouts WHERE id = aid;
  IF NOT FOUND THEN
    RETURN;
  END IF;

  recipient := c.alert_email;
  vsite := dbpages.login_guard_clean(c.site_name);
  vip := dbpages.login_guard_clean(l.ip);

  vminutes := greatest(1, round(extract(epoch FROM l.locked_until - l.locked_at) / 60))::integer;
  vduration := CASE WHEN vminutes >= 60 AND vminutes % 60 = 0
                    THEN (vminutes / 60) || ' h'
                    ELSE vminutes || ' min' END;

  SELECT count(*)
    INTO vcount24
    FROM dbpages.login_guard_lockouts x
   WHERE x.ip = l.ip
     AND x.locked_at >  l.locked_at - interval '24 hours'
     AND x.locked_at <= l.locked_at;

  IF c.alert_lang = 'pl' THEN
    subject := format('[%s] Zablokowano dostęp z adresu IP %s na %s', vsite, vip, vduration);
    body := format(
      E'Zablokowano dostęp z adresu IP %s na %s do strony %s.\n\n'
      'Powód:            %s nieudanych prób logowania\n'
      'Obszar logowania: %s\n'
      'Blokada:          %s - %s\n'
      'Ostatni login:    %s\n'
      'Przeglądarka:     %s\n'
      'Blokad tego adresu w ciągu 24 h: %s%s\n\n'
      'Sprawdź adres: https://www.abuseipdb.com/check/%s\n\n'
      '-- \nWiadomość wysłana automatycznie przez DBPages Login Guard.\n',
      vip, vduration, vsite,
      l.failures,
      l.realm,
      to_char(l.locked_at, 'YYYY-MM-DD HH24:MI:SS'), to_char(l.locked_until, 'YYYY-MM-DD HH24:MI:SS TZ'),
      coalesce(nullif(l.last_login, ''), '(pusty)'),
      coalesce(nullif(l.user_agent, ''), '(brak)'),
      vcount24, CASE WHEN l.is_long THEN ' (blokada wydłużona)' ELSE '' END,
      vip);
  ELSE
    subject := format('[%s] Access from IP %s blocked for %s', vsite, vip, vduration);
    body := format(
      E'Access from IP address %s has been blocked for %s on %s.\n\n'
      'Reason:        %s failed login attempts\n'
      'Login realm:   %s\n'
      'Lockout:       %s - %s\n'
      'Last login:    %s\n'
      'User agent:    %s\n'
      'Lockouts of this address in 24 h: %s%s\n\n'
      'Look up the address: https://www.abuseipdb.com/check/%s\n\n'
      '-- \nSent automatically by DBPages Login Guard.\n',
      vip, vduration, vsite,
      l.failures,
      l.realm,
      to_char(l.locked_at, 'YYYY-MM-DD HH24:MI:SS'), to_char(l.locked_until, 'YYYY-MM-DD HH24:MI:SS TZ'),
      coalesce(nullif(l.last_login, ''), '(empty)'),
      coalesce(nullif(l.user_agent, ''), '(none)'),
      vcount24, CASE WHEN l.is_long THEN ' (extended lockout)' ELSE '' END,
      vip);
  END IF;
END;
$fn$;


--
-- External mailer: alerts waiting for delivery.
--
-- Protected first of all by privileges: EXECUTE is revoked from every role
-- except the one you grant it to (the mailer role), and re-revoked on every
-- run of this script. If a grant script later hands EXECUTE on the whole
-- dbpages schema to the site's application role, these functions become
-- reachable from a URL - and marking alerts as sent would let an attacker
-- silence the notifications. The application_name check is an extra layer
-- for that window, not a replacement: application_name is a user-settable
-- parameter, so on an installation without the allowedProcedures allowlist a
-- request to pg_catalog.set_config could change it on a pooled connection.
--
CREATE OR REPLACE FUNCTION dbpages.login_guard_mail_pending()
    RETURNS TABLE (alert_id bigint, recipient varchar, subject text, body text)
    LANGUAGE plpgsql
    SECURITY DEFINER
    SET search_path = pg_catalog, dbpages, pg_temp
    AS $fn$
BEGIN
  IF coalesce(current_setting('application_name', true), '') <> 'dbpages_login_guard_mailer' THEN
    RAISE EXCEPTION 'login_guard_mail_pending: only for the login guard mailer';
  END IF;

  -- An alert that could not be delivered for a day is no longer news.
  UPDATE dbpages.login_guard_lockouts
     SET mail_state = 'F'
   WHERE mail_state = 'N'
     AND locked_at < now() - interval '1 day';

  RETURN QUERY
    SELECT l.id, t.recipient, t.subject, t.body
      FROM dbpages.login_guard_lockouts l
     CROSS JOIN LATERAL dbpages.login_guard_alert_text(l.id) t
     WHERE l.mail_state = 'N'
       AND coalesce(trim(t.recipient), '') <> ''
     ORDER BY l.id
     LIMIT 50;
END;
$fn$;


CREATE OR REPLACE FUNCTION dbpages.login_guard_mail_sent(aid bigint) RETURNS boolean
    LANGUAGE plpgsql
    SECURITY DEFINER
    SET search_path = pg_catalog, dbpages, pg_temp
    AS $fn$
BEGIN
  IF coalesce(current_setting('application_name', true), '') <> 'dbpages_login_guard_mailer' THEN
    RAISE EXCEPTION 'login_guard_mail_sent: only for the login guard mailer';
  END IF;

  UPDATE dbpages.login_guard_lockouts
     SET mail_state = 'S',
         mailed_at = now()
   WHERE id = aid
     AND mail_state = 'N';

  RETURN FOUND;
END;
$fn$;


-- ===========================================================================
-- Privileges
--
-- DBPages executes whatever function the URL names, as the application role.
-- Many installations also run ALTER DEFAULT PRIVILEGES ... IN SCHEMA dbpages
-- GRANT ALL/EXECUTE TO <app role>, which silently hands every new guard table
-- and function to that role. Strip everything first, then give back only the
-- public API.
--
-- Re-run this script after any "GRANT ... ON ALL TABLES/FUNCTIONS IN SCHEMA
-- dbpages" - such a script would re-open the guard objects.
-- ===========================================================================
DO $grants$
DECLARE
  r        record;
  vgrantee text;
BEGIN
  -- tables and sequences
  FOR r IN
    SELECT c.oid::regclass::text AS obj,
           CASE c.relkind WHEN 'S' THEN 'SEQUENCE' ELSE 'TABLE' END AS kind,
           c.relacl
      FROM pg_class c
      JOIN pg_namespace n ON n.oid = c.relnamespace
     WHERE n.nspname = 'dbpages'
       AND c.relname LIKE 'login\_guard\_%'
       AND c.relkind IN ('r', 'S')
  LOOP
    EXECUTE format('REVOKE ALL ON %s %s FROM PUBLIC', r.kind, r.obj);
    FOR vgrantee IN
      SELECT DISTINCT a.grantee::regrole::text
        FROM aclexplode(r.relacl) a
       WHERE a.grantee <> 0
         AND a.grantee <> (SELECT relowner FROM pg_class WHERE oid = r.obj::regclass)
    LOOP
      EXECUTE format('REVOKE ALL ON %s %s FROM %s', r.kind, r.obj, vgrantee);
    END LOOP;
  END LOOP;

  -- functions
  FOR r IN
    SELECT p.oid::regprocedure::text AS obj, p.proacl, p.proowner
      FROM pg_proc p
      JOIN pg_namespace n ON n.oid = p.pronamespace
     WHERE n.nspname = 'dbpages'
       AND p.proname LIKE 'login\_guard\_%'
  LOOP
    EXECUTE format('REVOKE ALL ON FUNCTION %s FROM PUBLIC', r.obj);
    FOR vgrantee IN
      SELECT DISTINCT a.grantee::regrole::text
        FROM aclexplode(r.proacl) a
       WHERE a.grantee <> 0
         AND a.grantee <> r.proowner
    LOOP
      EXECUTE format('REVOKE ALL ON FUNCTION %s FROM %s', r.obj, vgrantee);
    END LOOP;
  END LOOP;
END;
$grants$;

-- the public API - what the site's login functions call
GRANT EXECUTE ON FUNCTION dbpages.login_guard_seconds_left(varchar)          TO PUBLIC;
GRANT EXECUTE ON FUNCTION dbpages.login_guard_attempts_left(varchar)         TO PUBLIC;
GRANT EXECUTE ON FUNCTION dbpages.login_guard_fail(varchar, varchar)         TO PUBLIC;
GRANT EXECUTE ON FUNCTION dbpages.login_guard_success(varchar)               TO PUBLIC;
GRANT EXECUTE ON FUNCTION dbpages.login_guard_message(integer, varchar)      TO PUBLIC;

-- For the external mailer, create a dedicated role and grant it:
--   GRANT USAGE ON SCHEMA dbpages TO login_guard_mailer;
--   GRANT EXECUTE ON FUNCTION dbpages.login_guard_mail_pending() TO login_guard_mailer;
--   GRANT EXECUTE ON FUNCTION dbpages.login_guard_mail_sent(bigint) TO login_guard_mailer;
