--
-- Optional helpers for writing pages.
--
--   sudo -u postgres psql -q -d mysite -v ON_ERROR_STOP=1 -f 06_helpers.sql
--
-- Both are meant to be called nested, from your page functions. Keep them OUT
-- of the allowedProcedures allowlist (engine/scripts/apply_allowedprocedures.sh):
-- /pp?atext=<script>... would print any text an attacker puts in the URL.
--

-- pp() — send all output through this, never straight through dbpages.p().
-- dbpages.p() takes at most 4000 characters and cuts the text anywhere (also
-- inside a tag or a multi-byte sequence), so pp() splits at line boundaries
-- into chunks under 3400 characters (a longer single line is cut into pieces,
-- so keep generated lines shorter than that if a cut inside a tag matters).
CREATE OR REPLACE FUNCTION public.pp(atext text) RETURNS boolean
    LANGUAGE plpgsql
    AS $fn$
DECLARE
  v    boolean;
  buf  text := '';
  ln   text;
  i    integer;
BEGIN
  IF atext IS NULL THEN RETURN true; END IF;
  FOREACH ln IN ARRAY string_to_array(atext, E'\n') LOOP
    IF length(ln) >= 3400 THEN
      -- a single very long line: flush the buffer, then send the line in pieces
      IF length(buf) > 0 THEN v := (SELECT dbpages.p(buf)); buf := ''; END IF;
      i := 1;
      WHILE i <= length(ln) LOOP
        v := (SELECT dbpages.p(substr(ln, i, 3400)));
        i := i + 3400;
      END LOOP;
      buf := E'\n';   -- keep the line break that ended the long line
    ELSIF length(buf) + length(ln) + 1 >= 3400 THEN
      v := (SELECT dbpages.p(buf));
      buf := ln || E'\n';
    ELSE
      buf := buf || ln || E'\n';
    END IF;
  END LOOP;
  IF length(buf) > 0 THEN v := (SELECT dbpages.p(buf)); END IF;
  RETURN true;
END;
$fn$;

-- h() — HTML escaping. Every value that came from a user goes through h()
-- before it is printed.
CREATE OR REPLACE FUNCTION public.h(atext character varying) RETURNS character varying
    LANGUAGE plpgsql IMMUTABLE
    AS $fn$
BEGIN
  RETURN replace(replace(replace(replace(replace(coalesce(atext,''),
    '&','&amp;'),'<','&lt;'),'>','&gt;'),'"','&quot;'),'''','&#39;');
END;
$fn$;

-- Example page: https://example.com/home
CREATE OR REPLACE FUNCTION public.home() RETURNS boolean
    LANGUAGE plpgsql
    AS $fn$
DECLARE
  v boolean;
BEGIN
  v := public.pp('<!DOCTYPE html>
<html lang="en"><head><meta charset="utf-8"><title>DBPages on PostgreSQL</title></head>
<body><h1>It works</h1>
<p>Database time: ' || public.h(to_char(now(), 'YYYY-MM-DD HH24:MI:SS TZ')) || '</p>
</body></html>');
  RETURN true;
END;
$fn$;
