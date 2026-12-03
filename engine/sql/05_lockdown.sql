-- ===========================================================================
-- DBPages engine lockdown
--
-- DBPages runs whatever function the URL names, as the application DB role.
-- The site grant scripts (e.g. engine/sql/04_grants.sql) give that role EXECUTE on ALL
-- functions in schema dbpages plus ALTER DEFAULT PRIVILEGES, so the engine's
-- own admin/relay functions become callable straight from a URL:
--
--   /dbpages.send_mail?...        -> open mail relay via http_mail
--   /dbpages.delete_file?pname=   -> delete any row in http_docs
--   /dbpages.http_docs_update?... -> rename any http_docs row
--   /dbpages.home                 -> file-management UI + request env dump
--   /dbpages.print_cgi_env        -> request environment disclosure
--   /dbpages.send_mail_unsended   -> flush the mail queue
--
-- These six are admin/relay functions that NO page and NO servlet path calls
-- during normal request handling, so EXECUTE can be stripped from the
-- application role without breaking any page.
--
-- DELIBERATELY NOT REVOKED — the servlet itself calls these as the app role on
-- EVERY request, so revoking them takes the whole site down (learned the hard
-- way: sites returned 500 until EXECUTE was re-granted):
--   dbpages.setssid            -> written at the start of every request
--   dbpages.reset              -> afterSession, run at the end of every request
--   dbpages.process_upload     -> uploadProcs, file upload path
--   dbpages.process_download   -> downloadProcs, file download path
--   dbpages.clear              -> redirect_url() calls it nested
-- Their URL exposure (/dbpages.setssid?... etc.) is closed at the Java layer by
-- the allowedProcedures allowlist in each webapp's config.properties (Layer 2),
-- NOT by ACLs — which is also the only thing that helps where the app role
-- owns the dbpages schema or is a superuser, since REVOKE has no effect there.
-- The rendering helpers pages call nested (p, f_*, get_cgi_env, redirect_url,
-- set_content_type, getpage) are likewise left untouched.
--
-- login_guard_* is intentionally NOT touched here — the login-guard script
-- owns its own privilege policy (its public API stays granted, its internals
-- stay revoked). Run this lockdown and login_guard.sql in either order.
--
-- Idempotent. Run as the owner of schema dbpages (usually postgres),
-- once per database:
--   sudo -u postgres psql -d <db> -v ON_ERROR_STOP=1 -f engine/sql/05_lockdown.sql
--
-- Re-run after any "GRANT ... ON ALL FUNCTIONS IN SCHEMA dbpages" — such a
-- statement hands these functions back to the application role.
-- ===========================================================================

DO $lock$
DECLARE
  -- engine-admin / internal functions to take away from every non-owner role.
  -- Matched by proname; every overload of each name is revoked.
  deny text[] := ARRAY[
    'send_mail', 'send_mail_unsended',
    'delete_file', 'http_docs_update',
    'home', 'print_cgi_env'
  ];
  r        record;
  vgrantee text;
  vcount   int := 0;
BEGIN
  FOR r IN
    SELECT p.oid::regprocedure::text AS obj, p.proacl, p.proowner
      FROM pg_proc p
      JOIN pg_namespace n ON n.oid = p.pronamespace
     WHERE n.nspname = 'dbpages'
       AND p.proname = ANY (deny)
  LOOP
    -- take it away from PUBLIC ...
    EXECUTE format('REVOKE ALL ON FUNCTION %s FROM PUBLIC', r.obj);
    -- ... and from every role that holds a grant, except the owner
    FOR vgrantee IN
      SELECT DISTINCT a.grantee::regrole::text
        FROM aclexplode(r.proacl) a
       WHERE a.grantee <> 0
         AND a.grantee <> r.proowner
    LOOP
      EXECUTE format('REVOKE ALL ON FUNCTION %s FROM %s', r.obj, vgrantee);
    END LOOP;
    vcount := vcount + 1;
  END LOOP;

  RAISE NOTICE 'dbpages lockdown: EXECUTE revoked on % engine-admin function(s).', vcount;
END;
$lock$;

-- Control: these must come back EMPTY (no non-owner role may execute them).
-- (\gexec-free plain check — prints any leftover grantee.)
SELECT p.oid::regprocedure::text AS still_granted_function,
       a.grantee::regrole::text  AS grantee
  FROM pg_proc p
  JOIN pg_namespace n ON n.oid = p.pronamespace
  CROSS JOIN LATERAL aclexplode(p.proacl) a
 WHERE n.nspname = 'dbpages'
   AND p.proname IN ('send_mail','send_mail_unsended','delete_file',
                     'http_docs_update','home','print_cgi_env')
   AND a.grantee <> 0
   AND a.grantee <> p.proowner
   AND a.privilege_type = 'EXECUTE';
