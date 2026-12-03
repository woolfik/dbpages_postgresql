--
-- Privileges for the application role (the user in META-INF/context.xml).
--
--   sudo -u postgres psql -q -d mysite -v ON_ERROR_STOP=1 -v role=mysite_app -f 04_grants.sql
--
-- Migrations run as postgres, so postgres owns every object and the
-- application role needs explicit grants; without them every request is a 500.
-- ALTER DEFAULT PRIVILEGES covers objects created by later migrations.
--
-- RUN 05_lockdown.sql RIGHT AFTER THIS FILE (and after every re-run of it):
-- "GRANT EXECUTE ON ALL FUNCTIONS IN SCHEMA dbpages" hands the engine's
-- dangerous admin functions to the application role.
-- If the login guard is installed, re-run login-guard/sql/login_guard.sql too.
--

GRANT USAGE ON SCHEMA public  TO :"role";
GRANT USAGE ON SCHEMA dbpages TO :"role";

GRANT ALL PRIVILEGES ON ALL TABLES    IN SCHEMA public  TO :"role";
GRANT ALL PRIVILEGES ON ALL SEQUENCES IN SCHEMA public  TO :"role";
GRANT EXECUTE        ON ALL FUNCTIONS IN SCHEMA public  TO :"role";

-- the engine's functions are SECURITY INVOKER and read/write their work tables
-- (http_content, http_ssid, http_docs, http_mail) as the application role,
-- so it needs DML on them — but not TRUNCATE, REFERENCES or TRIGGER
GRANT SELECT, INSERT, UPDATE, DELETE ON ALL TABLES    IN SCHEMA dbpages TO :"role";
GRANT USAGE, SELECT, UPDATE           ON ALL SEQUENCES IN SCHEMA dbpages TO :"role";
GRANT EXECUTE        ON ALL FUNCTIONS IN SCHEMA dbpages TO :"role";

ALTER DEFAULT PRIVILEGES IN SCHEMA public  GRANT ALL PRIVILEGES ON TABLES    TO :"role";
ALTER DEFAULT PRIVILEGES IN SCHEMA public  GRANT ALL PRIVILEGES ON SEQUENCES TO :"role";
ALTER DEFAULT PRIVILEGES IN SCHEMA public  GRANT EXECUTE        ON FUNCTIONS TO :"role";
ALTER DEFAULT PRIVILEGES IN SCHEMA dbpages GRANT SELECT, INSERT, UPDATE, DELETE ON TABLES    TO :"role";
ALTER DEFAULT PRIVILEGES IN SCHEMA dbpages GRANT USAGE, SELECT, UPDATE           ON SEQUENCES TO :"role";
ALTER DEFAULT PRIVILEGES IN SCHEMA dbpages GRANT EXECUTE        ON FUNCTIONS TO :"role";
