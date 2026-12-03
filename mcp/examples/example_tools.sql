--
-- dbpages-mcp — example tools. Install after sql/mcp_core.sql:
--
--   sudo -u postgres psql -1 -q -d mysite -v ON_ERROR_STOP=1 -v role=mysite_app -f examples/example_tools.sql
--
-- Tools live in their own schema (here: app), not in public. The DBPages
-- allowlist only opens public.*, so a tool can never be called as a page
-- straight from a URL — the only way in is the MCP servlet.
--
-- Tool contract:  f(aargs jsonb, auzytkownik text) RETURNS jsonb
--   aargs        arguments sent by the agent (already checked for required keys)
--   auzytkownik  user id from the OAuth token, NULL on anonymous calls
--   return       a JSON object (-> structuredContent + text) or a JSON string (-> text)
--   RAISE EXCEPTION 'message'  -> the agent sees "message" as a tool error;
--                                 any other error -> generic message, details in mcp.log
--

CREATE SCHEMA IF NOT EXISTS app;
GRANT USAGE ON SCHEMA app TO :"role";
ALTER DEFAULT PRIVILEGES IN SCHEMA app GRANT EXECUTE ON FUNCTIONS TO :"role";

-- server settings shown to the agent
UPDATE mcp.ustawienia SET wartosc = 'example-site'            WHERE klucz = 'nazwa';
UPDATE mcp.ustawienia SET wartosc = 'Example DBPages site'    WHERE klucz = 'tytul';
UPDATE mcp.ustawienia SET wartosc = 'Tools of an example DBPages site. Times are in the server time zone.'
 WHERE klucz = 'instrukcje';

-- 1. read-only, no login: current server time, optionally in another zone
CREATE OR REPLACE FUNCTION app.mcp_server_time(aargs jsonb, auzytkownik text) RETURNS jsonb
    LANGUAGE plpgsql STABLE AS $fn$
DECLARE
  tz text := coalesce(nullif(aargs->>'time_zone', ''), current_setting('TimeZone'));
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_timezone_names WHERE name = tz) THEN
    RAISE EXCEPTION 'Unknown time zone "%". Use an IANA name such as Europe/Warsaw.', tz;
  END IF;
  RETURN jsonb_build_object(
    'time_zone', tz,
    'now', to_char(now() AT TIME ZONE tz, 'YYYY-MM-DD"T"HH24:MI:SS'));
END;
$fn$;

-- 2. needs login (OAuth, see sql/mcp_oauth.sql): who am I
CREATE OR REPLACE FUNCTION app.mcp_whoami(aargs jsonb, auzytkownik text) RETURNS jsonb
    LANGUAGE plpgsql STABLE AS $fn$
BEGIN
  -- look the user up in your own accounts table here
  RETURN jsonb_build_object('user_id', auzytkownik);
END;
$fn$;

INSERT INTO mcp.narzedzia (nazwa, tytul, opis, schemat, funkcja, logowanie, tylko_odczyt, kolejnosc) VALUES
('server_time', 'Server time',
 'Returns the current date and time on the server, optionally converted to the given IANA time zone.',
 '{"type":"object","properties":{"time_zone":{"type":"string","description":"IANA time zone, e.g. Europe/Warsaw"}},"additionalProperties":false}',
 'app.mcp_server_time(jsonb,text)', false, true, 10),
('whoami', 'Who am I',
 'Returns the id of the account this connector is signed in as.',
 '{"type":"object","properties":{},"additionalProperties":false}',
 'app.mcp_whoami(jsonb,text)', true, true, 20)
ON CONFLICT (nazwa) DO UPDATE SET tytul = EXCLUDED.tytul, opis = EXCLUDED.opis, schemat = EXCLUDED.schemat,
  funkcja = EXCLUDED.funkcja, logowanie = EXCLUDED.logowanie, tylko_odczyt = EXCLUDED.tylko_odczyt,
  kolejnosc = EXCLUDED.kolejnosc, aktywne = true;

GRANT EXECUTE ON FUNCTION app.mcp_server_time(jsonb, text), app.mcp_whoami(jsonb, text) TO :"role";

SELECT nazwa, logowanie, tylko_odczyt FROM mcp.narzedzia ORDER BY kolejnosc;
