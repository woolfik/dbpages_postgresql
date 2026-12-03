# Changes to the DBPages servlet

The sources in `src/` are DBPages 1.0.5-10 from SourceForge
(<https://sourceforge.net/projects/dbpages/files/DBPages/1.0.5-10/>, `dbpages.zip`,
SHA-256 `2f0e7379e74980207ce32b3d24575a3f644ca766099b5c1f7c416752c059f73d`),
authors Piotr Różnicki and Andrzej Kałuża, licensed GPL-2.0. Converted from
CP1250 to UTF-8 and from CRLF to LF. Only `DBPagesHttpServlet.java` was modified;
the other five files are unchanged.

## PostgreSQL support (port in production use since before this repository)

The 1.0.5-10 release supports Oracle, MySQL and Microsoft SQL Server only.
This version was recovered from the compiled class running in production and
checked against it (same calls, constants and fields in every method):

- named parameters: `name := ?` when the database reports `PostgreSQL`
  (Oracle/MySQL keep `name => ?`, SQL Server `@name = ?`);
- `getpage` output 3 (page content) is registered as `VARCHAR` on PostgreSQL
  instead of `CLOB`;
- the output parameters of `getpage` are read once, right after the call;
- parameter values are re-encoded (`response encoding → charset`) only when the
  request has no character encoding; otherwise they are passed as received;
- more `debug` output (request method and encoding, upload details, every
  parameter value — which is why `debug` must stay `false` in production).

## Known limits (unchanged from upstream)

- `allowedProcedures` matches by prefix (`home` also admits `home_admin`):
  generate the list with `engine/scripts/apply_allowedprocedures.sh` and keep
  non-page functions out of `public` or on its blacklist.
- Built and tested with commons-fileupload 1.2.1 / commons-io 1.4, as shipped
  with DBPages. These versions have published CVEs (DoS; `DiskFileItem`
  deserialization). commons-fileupload 1.5 with commons-io 2.x should be a
  drop-in upgrade (same API), but it has not been tested here yet.
