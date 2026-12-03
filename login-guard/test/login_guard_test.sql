--
-- DBPages Login Guard - automated test
--
-- Runs against a scratch database that already contains the dbpages engine
-- schema. Every check raises an exception on failure, so with ON_ERROR_STOP
-- the first broken expectation stops the run.
--
--   createdb lg_test
--   psql -d lg_test -f ../engine/sql/02_dbpages_schema.sql
--   psql -d lg_test -v ON_ERROR_STOP=1 -f test/login_guard_test.sql
--
-- The script creates two roles (lg_site_app, lg_mailer) to test privileges
-- the way a real installation sees them. Drop them afterwards.
--

\set ON_ERROR_STOP on
\pset pager off
SET client_min_messages = notice;

-- ---------------------------------------------------------------------------
-- Environment that mirrors a typical DBPages installation
-- ---------------------------------------------------------------------------
DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'lg_site_app') THEN
    CREATE ROLE lg_site_app LOGIN;
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'lg_mailer') THEN
    CREATE ROLE lg_mailer LOGIN;
  END IF;
END $$;

-- what grant scripts of real sites do (e.g. engine/sql/04_grants.sql)
GRANT USAGE ON SCHEMA dbpages TO lg_site_app;
GRANT ALL PRIVILEGES ON ALL TABLES    IN SCHEMA dbpages TO lg_site_app;
GRANT ALL PRIVILEGES ON ALL SEQUENCES IN SCHEMA dbpages TO lg_site_app;
GRANT EXECUTE        ON ALL FUNCTIONS IN SCHEMA dbpages TO lg_site_app;
ALTER DEFAULT PRIVILEGES IN SCHEMA dbpages GRANT ALL PRIVILEGES ON TABLES    TO lg_site_app;
ALTER DEFAULT PRIVILEGES IN SCHEMA dbpages GRANT ALL PRIVILEGES ON SEQUENCES TO lg_site_app;
ALTER DEFAULT PRIVILEGES IN SCHEMA dbpages GRANT EXECUTE        ON FUNCTIONS TO lg_site_app;

\ir ../sql/login_guard.sql

-- installing twice must be harmless
\ir ../sql/login_guard.sql

GRANT USAGE ON SCHEMA dbpages TO lg_mailer;
GRANT EXECUTE ON FUNCTION dbpages.login_guard_mail_pending() TO lg_mailer;
GRANT EXECUTE ON FUNCTION dbpages.login_guard_mail_sent(bigint) TO lg_mailer;

-- ---------------------------------------------------------------------------
-- Test helpers
-- ---------------------------------------------------------------------------
DROP SCHEMA IF EXISTS lgt CASCADE;
CREATE SCHEMA lgt;
GRANT USAGE ON SCHEMA lgt TO PUBLIC;

CREATE FUNCTION lgt.check(acond boolean, amsg text) RETURNS void
    LANGUAGE plpgsql AS $$
BEGIN
  IF acond IS NOT TRUE THEN
    RAISE EXCEPTION 'FAILED: %', amsg;
  END IF;
  RAISE NOTICE 'ok  %', amsg;
END $$;

-- one HTTP request from the given address, the way the servlet starts it
CREATE FUNCTION lgt.request(aip varchar, aua varchar DEFAULT 'test-agent/1.0') RETURNS void
    LANGUAGE plpgsql AS $$
BEGIN
  PERFORM dbpages.setssid('sess-' || coalesce(aip, 'none'), aip, NULL, 'test.local', '443',
                          '/', '/admin_login', NULL, aua, 'UTF-8');
END $$;

-- stand-in for a site's login function
--   0   not locked (successful login, or a failure below the limit)
--   >0  this failed attempt triggered the lockout (seconds)
--   <0  already locked - the password was never looked at
CREATE FUNCTION lgt.site_login(aok boolean, alogin varchar DEFAULT 'admin', arealm varchar DEFAULT 'panel')
    RETURNS integer
    LANGUAGE plpgsql AS $$
DECLARE
  vlock integer;
BEGIN
  vlock := dbpages.login_guard_seconds_left(arealm);
  IF vlock > 0 THEN
    RETURN -vlock;
  END IF;
  IF aok THEN
    PERFORM dbpages.login_guard_success(arealm);
    RETURN 0;
  END IF;
  RETURN dbpages.login_guard_fail(alogin, arealm);
END $$;

CREATE FUNCTION lgt.failures(aip varchar, arealm varchar DEFAULT 'panel') RETURNS integer
    LANGUAGE sql AS $$
  SELECT count(*)::integer FROM dbpages.login_guard_failures WHERE ip = aip AND realm = arealm;
$$;

CREATE FUNCTION lgt.lockouts(aip varchar, arealm varchar DEFAULT 'panel') RETURNS integer
    LANGUAGE sql AS $$
  SELECT count(*)::integer FROM dbpages.login_guard_lockouts WHERE ip = aip AND realm = arealm;
$$;

-- move all guard history back in time, as if minutes had passed
CREATE FUNCTION lgt.travel(aminutes integer) RETURNS void
    LANGUAGE sql AS $$
  UPDATE dbpages.login_guard_failures SET created_at = created_at - make_interval(mins => aminutes);
  UPDATE dbpages.login_guard_lockouts SET locked_at    = locked_at    - make_interval(mins => aminutes),
                                          locked_until = locked_until - make_interval(mins => aminutes);
$$;

CREATE FUNCTION lgt.reset() RETURNS void
    LANGUAGE sql AS $$
  DELETE FROM dbpages.login_guard_failures;
  DELETE FROM dbpages.login_guard_lockouts;
  DELETE FROM dbpages.login_guard_whitelist;
  DELETE FROM dbpages.http_mail;
  UPDATE dbpages.login_guard_config
     SET enabled = true, site_name = 'test.local', max_failures = 5, lockout_minutes = 5,
         failure_window_minutes = 60, long_lockout_after = 0, long_lockout_minutes = 1440,
         long_lockout_window_hours = 24, alert_email = 'admin@example.com', alert_lang = 'pl',
         alert_via_engine = false, max_alerts_per_hour = 30;
$$;

GRANT EXECUTE ON ALL FUNCTIONS IN SCHEMA lgt TO PUBLIC;


-- ===========================================================================
\echo '--- 1. basic lockout: 5 failures -> 5 minutes'
-- ===========================================================================
SELECT lgt.reset();
SELECT lgt.request('203.0.113.10');

SELECT lgt.check(lgt.site_login(false) = 0, 'failure 1 does not lock');
SELECT lgt.check(lgt.site_login(false) = 0, 'failure 2 does not lock');
SELECT lgt.check(lgt.site_login(false) = 0, 'failure 3 does not lock');
SELECT lgt.check(lgt.site_login(false) = 0, 'failure 4 does not lock');
SELECT lgt.check(dbpages.login_guard_attempts_left('panel') = 1, 'one attempt left after 4 failures');
SELECT lgt.check(lgt.site_login(false) = 300, 'failure 5 locks for 300 s');
SELECT lgt.check(dbpages.login_guard_seconds_left('panel') BETWEEN 295 AND 300, 'seconds_left reports the lockout');
SELECT lgt.check(dbpages.login_guard_attempts_left('panel') = 0, 'no attempts left while locked');
SELECT lgt.check(lgt.lockouts('203.0.113.10') = 1, 'exactly one lockout recorded');
SELECT lgt.check((SELECT failures FROM dbpages.login_guard_lockouts WHERE ip = '203.0.113.10') = 5,
                 'lockout remembers 5 failures');
SELECT lgt.check((SELECT mail_state FROM dbpages.login_guard_lockouts WHERE ip = '203.0.113.10') = 'N',
                 'alert queued for the external mailer');

\echo '--- 2. while locked: correct password is not even checked, nothing is recorded'
SELECT lgt.check(lgt.site_login(true) < 0, 'correct password rejected during lockout');
SELECT lgt.check(lgt.site_login(false) < 0, 'wrong password rejected during lockout');
SELECT lgt.check(lgt.failures('203.0.113.10') = 5, 'no new failures recorded during lockout');
SELECT lgt.check(dbpages.login_guard_fail('admin', 'panel') > 0, 'direct fail during lockout returns remaining time');
SELECT lgt.check(lgt.failures('203.0.113.10') = 5, 'direct fail during lockout does not add failures');
SELECT lgt.check(lgt.lockouts('203.0.113.10') = 1, 'no second lockout stacked on the first');

\echo '--- 3. other addresses and other realms are not affected'
SELECT lgt.request('203.0.113.11');
SELECT lgt.check(dbpages.login_guard_seconds_left('panel') = 0, 'another IP is not locked');
SELECT lgt.check(lgt.site_login(true) = 0, 'another IP logs in');
SELECT lgt.request('203.0.113.10');
SELECT lgt.check(dbpages.login_guard_seconds_left('api') = 0, 'same IP, other realm is not locked');
SELECT lgt.check(dbpages.login_guard_seconds_left(' PANEL ') > 0, 'realm name is normalised (trim, lower case)');

\echo '--- 4. after the lockout expires the counter starts from zero'
SELECT lgt.travel(6);
SELECT lgt.check(dbpages.login_guard_seconds_left('panel') = 0, 'lockout expired after 6 minutes');
SELECT lgt.check(dbpages.login_guard_attempts_left('panel') = 5, 'full 5 attempts available again');
SELECT lgt.check(lgt.site_login(false) = 0, 'first failure after expiry does not relock');
SELECT lgt.check(lgt.lockouts('203.0.113.10') = 1, 'still a single lockout');

\echo '--- 5. successful login forgets failures'
SELECT lgt.reset();
SELECT lgt.request('203.0.113.20');
SELECT lgt.site_login(false);
SELECT lgt.site_login(false);
SELECT lgt.site_login(false);
SELECT lgt.check(lgt.failures('203.0.113.20') = 3, '3 failures recorded');
SELECT lgt.check(lgt.site_login(true) = 0, 'correct password accepted');
SELECT lgt.check(lgt.failures('203.0.113.20') = 0, 'failures cleared by the successful login');

\echo '--- 6. success called straight from a URL must not reset the counter'
SELECT lgt.site_login(false);
SELECT lgt.site_login(false);
SELECT lgt.site_login(false);
-- this statement names the function itself, exactly like GET /dbpages.login_guard_success
SELECT lgt.check(dbpages.login_guard_success('panel') = false, 'direct call reports it did nothing');
SELECT lgt.check(lgt.failures('203.0.113.20') = 3, 'direct call left the 3 failures in place');

\echo '--- 7. putting the guard name into the login field does not dodge the count'
SELECT lgt.site_login(false, 'login_guard_success');
SELECT lgt.check(lgt.failures('203.0.113.20') = 4, 'failure with "login_guard_success" as login still counted');
SELECT lgt.check(lgt.site_login(false, 'login_guard') = 300, 'and the 5th such failure still locks');

\echo '--- 8. failures outside the window are forgotten'
SELECT lgt.reset();
SELECT lgt.request('203.0.113.30');
SELECT lgt.site_login(false);
SELECT lgt.site_login(false);
SELECT lgt.site_login(false);
SELECT lgt.site_login(false);
SELECT lgt.travel(61);
SELECT lgt.check(dbpages.login_guard_attempts_left('panel') = 5, 'failures older than 60 min no longer count');
SELECT lgt.check(lgt.site_login(false) = 0, 'next failure does not lock');

\echo '--- 9. whitelist'
SELECT lgt.reset();
INSERT INTO dbpages.login_guard_whitelist (network, note) VALUES ('198.51.100.0/24', 'office'), ('::1/128', 'localhost v6');
SELECT lgt.request('198.51.100.77');
SELECT lgt.site_login(false) FROM generate_series(1, 10);
SELECT lgt.check(dbpages.login_guard_seconds_left('panel') = 0, 'whitelisted IPv4 never locked');
SELECT lgt.check(lgt.failures('198.51.100.77') = 0, 'whitelisted IPv4 failures not even recorded');
SELECT lgt.request('::1');
SELECT lgt.site_login(false) FROM generate_series(1, 10);
SELECT lgt.check(dbpages.login_guard_seconds_left('panel') = 0, 'whitelisted IPv6 never locked');
SELECT lgt.request('2001:db8::5');
SELECT lgt.site_login(false) FROM generate_series(1, 5);
SELECT lgt.check(dbpages.login_guard_seconds_left('panel') > 0, 'non-whitelisted IPv6 is locked');

\echo '--- 10. address missing or not an address'
SELECT lgt.reset();
SELECT lgt.request('');
SELECT lgt.site_login(false) FROM generate_series(1, 5);
SELECT lgt.check(dbpages.login_guard_seconds_left('panel') > 0, 'empty REMOTE_ADDR falls into the "unknown" bucket and locks');
SELECT lgt.check(lgt.lockouts('unknown') = 1, 'recorded as "unknown"');

\echo '--- 11. escalation to a long lockout'
SELECT lgt.reset();
UPDATE dbpages.login_guard_config SET long_lockout_after = 2, long_lockout_minutes = 1440;
SELECT lgt.request('203.0.113.40');
SELECT lgt.site_login(false) FROM generate_series(1, 5);
SELECT lgt.check((SELECT is_long FROM dbpages.login_guard_lockouts WHERE ip = '203.0.113.40') = false,
                 'first lockout is short');
SELECT lgt.travel(6);
SELECT lgt.check(lgt.site_login(false) = 0, 'failure 1 after first lockout');
SELECT lgt.site_login(false) FROM generate_series(1, 3);
SELECT lgt.check(lgt.site_login(false) = 86400, 'second lockout within 24 h lasts 24 h');
SELECT lgt.check((SELECT count(*) FROM dbpages.login_guard_lockouts WHERE ip = '203.0.113.40' AND is_long) = 1,
                 'second lockout flagged as long');

\echo '--- 12. alert states'
SELECT lgt.reset();
UPDATE dbpages.login_guard_config SET alert_email = NULL;
SELECT lgt.request('203.0.113.50');
SELECT lgt.site_login(false) FROM generate_series(1, 5);
SELECT lgt.check((SELECT mail_state FROM dbpages.login_guard_lockouts WHERE ip = '203.0.113.50') = 'O',
                 'no alert_email -> O (alerts off)');

SELECT lgt.reset();
UPDATE dbpages.login_guard_config SET max_alerts_per_hour = 2;
SELECT lgt.request('203.0.113.51'); SELECT lgt.site_login(false) FROM generate_series(1, 5);
SELECT lgt.request('203.0.113.52'); SELECT lgt.site_login(false) FROM generate_series(1, 5);
SELECT lgt.request('203.0.113.53'); SELECT lgt.site_login(false) FROM generate_series(1, 5);
SELECT lgt.check((SELECT string_agg(mail_state, '' ORDER BY id) FROM dbpages.login_guard_lockouts) = 'NNX',
                 'third alert within an hour is suppressed (X)');
SELECT lgt.check(dbpages.login_guard_seconds_left('panel') > 0, 'suppressed alert still locks the address');

SELECT lgt.reset();
UPDATE dbpages.login_guard_config SET alert_via_engine = true;
SELECT lgt.request('203.0.113.54');
SELECT lgt.site_login(false) FROM generate_series(1, 5);
SELECT lgt.check((SELECT mail_state FROM dbpages.login_guard_lockouts WHERE ip = '203.0.113.54') = 'E',
                 'engine mode -> E');
SELECT lgt.check((SELECT count(*) FROM dbpages.http_mail WHERE recipient = 'admin@example.com') = 1,
                 'engine mode put the alert into dbpages.http_mail');
SELECT lgt.check((SELECT nmal FROM dbpages.http_ssid WHERE spid = pg_backend_pid()) IS NOT NULL,
                 'engine mode flagged the request so the servlet sends the mail');

\echo '--- 13. alert content (Polish)'
SELECT lgt.reset();
SELECT lgt.request('203.0.113.60', E'Evil\r\nBcc: victim@example.com');
SELECT lgt.site_login(false, E'root\r\nX-Injected: yes') FROM generate_series(1, 5);
SELECT lgt.check(t.recipient = 'admin@example.com', 'recipient taken from config')
  FROM dbpages.login_guard_lockouts l, dbpages.login_guard_alert_text(l.id) t WHERE l.ip = '203.0.113.60';
SELECT lgt.check(t.subject = '[test.local] Zablokowano dostęp z adresu IP 203.0.113.60 na 5 min',
                 'subject: ' || t.subject)
  FROM dbpages.login_guard_lockouts l, dbpages.login_guard_alert_text(l.id) t WHERE l.ip = '203.0.113.60';
SELECT lgt.check(position(E'\n' IN t.body) > 0 AND position('\n' IN t.body) = 0,
                 'body has real line breaks, no literal \n')
  FROM dbpages.login_guard_lockouts l, dbpages.login_guard_alert_text(l.id) t WHERE l.ip = '203.0.113.60';
SELECT lgt.check(t.body LIKE '%do strony test.local%' AND t.body LIKE '%5 nieudanych prób%',
                 'body names the site and the failure count')
  FROM dbpages.login_guard_lockouts l, dbpages.login_guard_alert_text(l.id) t WHERE l.ip = '203.0.113.60';
SELECT lgt.check(t.body NOT LIKE E'%\r%' AND t.body LIKE '%root??X-Injected: yes%' AND t.body LIKE '%Evil??Bcc%',
                 'CR/LF from login and user agent neutralised')
  FROM dbpages.login_guard_lockouts l, dbpages.login_guard_alert_text(l.id) t WHERE l.ip = '203.0.113.60';
SELECT lgt.check(position(E'\n' IN t.subject) = 0 AND position(E'\r' IN t.subject) = 0, 'subject is a single line')
  FROM dbpages.login_guard_lockouts l, dbpages.login_guard_alert_text(l.id) t WHERE l.ip = '203.0.113.60';

\echo '--- 14. messages for the page'
SELECT lgt.check(dbpages.login_guard_message(300) LIKE '%Spróbuj ponownie za 5 min.', 'pl message, 300 s -> 5 min');
SELECT lgt.check(dbpages.login_guard_message(61, 'en') LIKE '%Try again in 2 min.', 'en message rounds up');

\echo '--- 15. guard can be switched off'
SELECT lgt.reset();
UPDATE dbpages.login_guard_config SET enabled = false;
SELECT lgt.request('203.0.113.70');
SELECT lgt.site_login(false) FROM generate_series(1, 10);
SELECT lgt.check(dbpages.login_guard_seconds_left('panel') = 0, 'disabled guard never locks');
SELECT lgt.check(lgt.failures('203.0.113.70') = 0, 'disabled guard records nothing');

\echo '--- 16. application role: API works, guard data and mailer functions do not'
SELECT lgt.reset();
SELECT lgt.request('203.0.113.80');
SET ROLE lg_site_app;
SELECT lgt.check(lgt.site_login(false) = 0, 'site role can record a failure');
SELECT lgt.check(dbpages.login_guard_seconds_left('panel') = 0, 'site role can check the lockout');
DO $$
BEGIN
  BEGIN
    PERFORM count(*) FROM dbpages.login_guard_failures;
    RAISE EXCEPTION 'FAILED: site role could read login_guard_failures';
  EXCEPTION WHEN insufficient_privilege THEN
    RAISE NOTICE 'ok  site role cannot read guard tables despite ALTER DEFAULT PRIVILEGES';
  END;
  BEGIN
    DELETE FROM dbpages.login_guard_lockouts;
    RAISE EXCEPTION 'FAILED: site role could delete lockouts';
  EXCEPTION WHEN insufficient_privilege THEN
    RAISE NOTICE 'ok  site role cannot delete lockouts';
  END;
  BEGIN
    UPDATE dbpages.login_guard_config SET enabled = false;
    RAISE EXCEPTION 'FAILED: site role could switch the guard off';
  EXCEPTION WHEN insufficient_privilege THEN
    RAISE NOTICE 'ok  site role cannot change the configuration';
  END;
  BEGIN
    PERFORM * FROM dbpages.login_guard_mail_pending();
    RAISE EXCEPTION 'FAILED: site role could call login_guard_mail_pending';
  EXCEPTION WHEN insufficient_privilege THEN
    RAISE NOTICE 'ok  site role cannot call the mailer functions';
  END;
  BEGIN
    PERFORM dbpages.login_guard_prune();
    RAISE EXCEPTION 'FAILED: site role could call an internal helper';
  EXCEPTION WHEN insufficient_privilege THEN
    RAISE NOTICE 'ok  site role cannot call internal helpers';
  END;
END $$;
RESET ROLE;

\echo '--- 17. mailer role'
SELECT lgt.reset();
SELECT lgt.request('203.0.113.90');
SELECT lgt.site_login(false) FROM generate_series(1, 5);
-- stale alert from two days ago
INSERT INTO dbpages.login_guard_lockouts (realm, ip, failures, locked_at, locked_until, mail_state)
VALUES ('panel', '203.0.113.91', 5, now() - interval '2 days', now() - interval '2 days' + interval '5 min', 'N');

SET ROLE lg_mailer;
DO $$
BEGIN
  BEGIN
    PERFORM * FROM dbpages.login_guard_mail_pending();
    RAISE EXCEPTION 'FAILED: mailer functions ran without the mailer application_name';
  EXCEPTION WHEN raise_exception THEN
    IF SQLERRM LIKE 'FAILED%' THEN RAISE; END IF;
    RAISE NOTICE 'ok  mailer functions refuse a foreign application_name';
  END;
END $$;
SET application_name = 'dbpages_login_guard_mailer';
SELECT lgt.check((SELECT count(*) FROM dbpages.login_guard_mail_pending()) = 1, 'one pending alert (the stale one expired)');
SELECT lgt.check((SELECT recipient FROM dbpages.login_guard_mail_pending()) = 'admin@example.com', 'mailer sees recipient');
SELECT lgt.check(dbpages.login_guard_mail_sent((SELECT alert_id FROM dbpages.login_guard_mail_pending())), 'mark as sent');
SELECT lgt.check((SELECT count(*) FROM dbpages.login_guard_mail_pending()) = 0, 'nothing pending after sending');
RESET application_name;
RESET ROLE;
SELECT lgt.check((SELECT mail_state FROM dbpages.login_guard_lockouts WHERE ip = '203.0.113.90') = 'S', 'state S after sending');
SELECT lgt.check((SELECT mail_state FROM dbpages.login_guard_lockouts WHERE ip = '203.0.113.91') = 'F', 'stale alert expired to F');

\echo '--- 18. a burst of attempts within one request cannot exceed the limit'
SELECT lgt.reset();
SELECT lgt.request('203.0.113.100');
-- 12 failures in one statement, all sharing one transaction timestamp
SELECT lgt.site_login(false) FROM generate_series(1, 12);
SELECT lgt.check(lgt.failures('203.0.113.100') = 5, 'only 5 failures recorded out of 12 attempts');
SELECT lgt.check(lgt.lockouts('203.0.113.100') = 1, 'exactly one lockout');

\echo ''
\echo '=== ALL LOGIN GUARD TESTS PASSED ==='

-- test helpers go; roles stay for a re-run (DROP OWNED BY ... ; DROP ROLE ... to remove)
DROP SCHEMA lgt CASCADE;
