--
-- Create the application role and database for one DBPages site.
-- Run as a superuser:
--
--   sudo -u postgres psql -v ON_ERROR_STOP=1 -v db=mysite -v role=mysite_app -f 01_create_role_db.sql
--
-- The password is NOT set here, so it never ends up in a file or shell history.
-- Set it interactively right afterwards:
--
--   sudo -u postgres psql -c "\password mysite_app"
--
-- The application role is deliberately NOT the owner of the database: run all
-- migrations as postgres and give the role only what it needs (04_grants.sql).
-- A role that owns the dbpages schema, or is a superuser, cannot be restricted
-- by 05_lockdown.sql or the login guard.
--

CREATE ROLE :"role" WITH LOGIN;

CREATE DATABASE :"db"
    WITH ENCODING = 'UTF8'
    LC_COLLATE = 'C'
    LC_CTYPE = 'C'
    TEMPLATE = template0;

-- only the application role (and superusers) may connect; grant CONNECT to
-- other roles you add later (e.g. a mailer role)
REVOKE CONNECT ON DATABASE :"db" FROM PUBLIC;
GRANT CONNECT ON DATABASE :"db" TO :"role";

-- DBPages calls the page function by the bare name from the URL, resolved by
-- search_path. Pin it to public, so "/home" can never resolve to a function in
-- another schema (for example a schema named like the role, "$user").
ALTER ROLE :"role" IN DATABASE :"db" SET search_path = public;

-- Pick your time zone. JDBC connections take the zone from the JVM
-- (-Duser.timezone=... for Tomcat), so set it there too.
ALTER DATABASE :"db" SET timezone TO 'UTC';
