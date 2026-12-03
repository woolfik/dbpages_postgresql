# dbpages_postgresql

[DBPages](https://sourceforge.net/projects/dbpages/) — a Java servlet that
turns stored procedures into web pages — ported to PostgreSQL, plus two modules
built on it and used in production. The upstream release supports Oracle,
MySQL and SQL Server only; this repository has the whole PostgreSQL version:
the servlet and the engine schema.

| directory | what it is |
|---|---|
| [`engine/`](engine/) | the servlet with PostgreSQL support (Java sources + build script) and the `dbpages` engine schema ported to PL/pgSQL: install scripts, indexes, privileges, a security lockdown and an allowlist generator |
| [`login-guard/`](login-guard/) | brute-force protection for DBPages logins: lockout per IP after N failures, e-mail alerts |
| [`mcp/`](mcp/) | an [MCP](https://modelcontextprotocol.io) server for DBPages sites, so AI agents (Claude and others) can use the site through tools, with OAuth 2.1 sign-in |

## How DBPages works

```
browser ── GET /home?aname=Ann ──▶ DBPagesHttpServlet (Tomcat)
                                      │  calls the function named in the URL,
                                      │  binding parameters to arguments by name
                                      ▼
                         public.home(aname varchar) RETURNS boolean
                                      │  writes HTML with dbpages.p(...)
                                      ▼
                              response = what the function printed
```

Pages, forms, sessions and redirects are all PL/pgSQL. The servlet is a thin,
generic layer; everything site-specific lives in the database.

**The servlet** is in [`engine/java/`](engine/java/): the DBPages 1.0.5-10
sources with PostgreSQL support (named parameters `aname := ?`) — see
[`engine/java/CHANGES.md`](engine/java/CHANGES.md). Build it with
[`engine/build.sh`](engine/build.sh) and copy `build/classes/*.class` into
`WEB-INF/classes`. It needs a JNDI data source named `db`
([`engine/tomcat/context.xml.example`](engine/tomcat/context.xml.example)) and
a `config.properties` with `packageName = dbpages` and `namedParams = true`
([`engine/tomcat/config.properties.example`](engine/tomcat/config.properties.example)).
The Oracle drivers shipped with upstream DBPages (`ojdbc6.jar`, `orai18n.jar`)
are not needed.

> **Set `debug = false`.** With `debug = true` the servlet prints every request
> parameter — passwords from login forms included — to `catalina.out`.

## Quick start

```bash
cd engine/sql
sudo -u postgres psql -v ON_ERROR_STOP=1 -v db=mysite -v role=mysite_app -f 01_create_role_db.sql
sudo -u postgres psql -c "\password mysite_app"
sudo -u postgres psql -q -d mysite -v ON_ERROR_STOP=1                   -f 02_dbpages_schema.sql
sudo -u postgres psql -q -d mysite -v ON_ERROR_STOP=1                   -f 03_engine_indexes.sql
sudo -u postgres psql -q -d mysite -v ON_ERROR_STOP=1                   -f 06_helpers.sql
sudo -u postgres psql -q -d mysite -v ON_ERROR_STOP=1 -v role=mysite_app -f 04_grants.sql
sudo -u postgres psql -q -d mysite -v ON_ERROR_STOP=1                   -f 05_lockdown.sql
```

Then build the servlet (`engine/build.sh`), deploy the webapp with your
`META-INF/context.xml` and `WEB-INF/web.xml`
([`engine/tomcat/web.xml.example`](engine/tomcat/web.xml.example)), generate the
allowlist ([`engine/scripts/apply_allowedprocedures.sh`](engine/scripts/apply_allowedprocedures.sh))
and open `https://your-host/home`.

Details: [engine/README.md](engine/README.md).

## Security model in one paragraph

DBPages executes **any** function named in the URL with the application role's
privileges. A stock installation therefore exposes the engine's own admin
functions (`/dbpages.print_cgi_env`, `/dbpages.send_mail`, …) and every helper
in `public`. This repository closes that in two layers: `05_lockdown.sql`
revokes the engine's admin functions from the application role, and the
`allowedProcedures` allowlist (checked in Java before any SQL runs) admits only
`public.*` page functions you have not blacklisted. Keep helpers, MCP tools and
anything not meant to be a page outside `public`, or on the blacklist.

## Requirements

- PostgreSQL 12+ (tested on 18), extension `pgcrypto` (used by `mcp/`)
- Apache Tomcat 8.5 or 9 (`javax.servlet`), Java 8+
- PostgreSQL JDBC driver in Tomcat's `lib/`; in `WEB-INF/lib`: JavaMail +
  JAF, Apache Commons FileUpload + Commons IO (see `engine/build.sh`)
- Python 3 + `psycopg2` for the optional login-guard mailer

## Language

Documentation is in English. Identifiers and comments in `mcp/sql` are in
Polish (the module was written for Polish sites): `ustawienia` = settings,
`narzedzia` = tools, `uzytkownik` = user, `logowanie` = login required,
`tylko_odczyt` = read only.

## License

GPL-2.0, the license of DBPages. See [LICENSE](LICENSE).
DBPages was created by Piotr Różnicki and Andrzej Kałuża
([SourceForge](https://sourceforge.net/projects/dbpages/)); this repository is
an independent PostgreSQL port and extension, not an official release. Changes
to their servlet are listed in [`engine/java/CHANGES.md`](engine/java/CHANGES.md).
