--
-- dbpages-mcp — rdzen serwera MCP (Model Context Protocol) dla webappek DBPages
--
-- Instalacja (raz na baze, potem przy kazdej zmianie tego pliku — skrypt jest idempotentny):
--   sudo -u postgres psql -1 -q -d <baza> -v ON_ERROR_STOP=1 -v role=<rola_webappki> -f mcp_core.sql
--   np. -d mojserwis -v role=mojserwis_app
--
-- Jak to dziala:
--   klient MCP --POST /mcp (JSON-RPC)--> servlet pl.woolflan.dbpages.HttpBridge
--     --> mcp.http(metoda, sciezka, query, naglowki, tresc, ip) --> odpowiedz (status, naglowki, tresc)
--   Servlet nie zna MCP — caly protokol jest tutaj, a narzedzia dokladaja serwisy.
--
-- Serwis dokłada:
--   1. wiersze w mcp.narzedzia — nazwa, opis, JSON Schema argumentow, funkcja PL/pgSQL:
--        funkcja(aargs jsonb, auzytkownik text) RETURNS jsonb
--      Komunikat dla uzytkownika/agenta: RAISE EXCEPTION 'tekst' (SQLSTATE P0001) — trafi do agenta
--      jako blad narzedzia. Kazdy inny blad = "Wewnetrzny blad narzedzia" (szczegoly tylko w mcp.log).
--      Narzedzie dziala w podtransakcji: blad cofa wszystko, co zdazylo zapisac.
--   2. ustawienia w mcp.ustawienia (nazwa serwera, instrukcje dla agenta, dozwolone Origin).
--   3. logowanie (opcjonalnie): mcp_oauth.sql + strona zgody serwisu, ustawienia adres/logowanie/zgoda_url.
--      logowanie = 'T': /mcp wymaga tokenu OAuth (401 -> klient sam przeprowadza logowanie),
--                       /mcp/public dziala anonimowo i pokazuje tylko narzedzia bez logowania.
--      logowanie = 'N': /mcp dziala anonimowo (serwis bez kont).
--
-- Bezpieczenstwo:
--   * schemat mcp NIE jest w schemacie public, wiec allowlista DBPages (allowedProcedures)
--     nie wpuszcza go z adresu URL — jedyne wejscie to servlet.
--   * funkcje sa SECURITY INVOKER: dzialaja z prawami roli webappki, jak strony DBPages.
--   * limit zapytan na IP (mcp.ustawienia: limit_na_minute), limit rozmiaru tresci w servlecie.
--   * Origin: zadanie z przegladarki (naglowek Origin) tylko z listy dozwolonych — ochrona przed
--     DNS rebinding wymagana przez specyfikacje MCP. Klienci serwerowi (claude.ai) Origin nie wysylaja.
--

CREATE SCHEMA IF NOT EXISTS mcp;

-- ---------------------------------------------------------------------------
-- TABELE
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS mcp.ustawienia (
    klucz    character varying(60) PRIMARY KEY,
    wartosc  text NOT NULL
);

INSERT INTO mcp.ustawienia (klucz, wartosc) VALUES
  ('nazwa', 'dbpages-mcp'),
  ('tytul', 'DBPages MCP'),
  ('wersja', '1.0.0'),
  ('instrukcje', ''),
  ('originy', 'https://claude.ai https://claude.com'),   -- spacja = separator
  ('limit_na_minute', '120'),
  ('adres', ''),                     -- np. https://example.com (bez / na koncu) — wymagane przy OAuth
  ('logowanie', 'N'),                -- T = /mcp tylko z tokenem OAuth (patrz mcp_oauth.sql)
  ('zgoda_url', '/oauth_zgoda'),     -- strona zgody serwisu (DBPages), dostaje ?aid=...
  ('uzytkownik_aktywny', '')         -- opcjonalnie schemat.funkcja(text) RETURNS boolean: czy konto z tokenu nadal aktywne
ON CONFLICT (klucz) DO NOTHING;

CREATE TABLE IF NOT EXISTS mcp.narzedzia (
    nazwa        character varying(64) PRIMARY KEY CHECK (nazwa ~ '^[a-z][a-z0-9_]{1,63}$'),
    tytul        character varying(120) NOT NULL,
    opis         text NOT NULL,
    schemat      jsonb NOT NULL DEFAULT '{"type":"object","properties":{}}'
                 CHECK (jsonb_typeof(schemat) = 'object' AND schemat->>'type' = 'object'),
    funkcja      regprocedure NOT NULL,       -- f(jsonb, text) RETURNS jsonb
    logowanie    boolean NOT NULL DEFAULT false,
    tylko_odczyt boolean NOT NULL DEFAULT true,
    kolejnosc    integer NOT NULL DEFAULT 100,
    aktywne      boolean NOT NULL DEFAULT true
);

CREATE TABLE IF NOT EXISTS mcp.log (
    id          bigserial PRIMARY KEY,
    czas        timestamp with time zone NOT NULL DEFAULT now(),
    ip          character varying(64),
    metoda      character varying(60),
    narzedzie   character varying(64),
    uzytkownik  character varying(64),
    wynik       character varying(20) NOT NULL,     -- ok, blad, odmowa, limit, rpc_blad
    szczegoly   text,
    ms          integer
);
CREATE INDEX IF NOT EXISTS log_ip_czas_i ON mcp.log (ip, czas);
CREATE INDEX IF NOT EXISTS log_czas_i ON mcp.log (czas);

DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_type t JOIN pg_namespace n ON n.oid = t.typnamespace
                  WHERE n.nspname = 'mcp' AND t.typname = 'odpowiedz') THEN
    CREATE TYPE mcp.odpowiedz AS (
        status         integer,
        content_type   text,
        header_names   text[],
        header_values  text[],
        body           text
    );
  END IF;
END $$;

-- ---------------------------------------------------------------------------
-- POMOCNICZE
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION mcp.ustawienie(aklucz text, adomyslna text DEFAULT '') RETURNS text
    LANGUAGE sql STABLE AS $fn$
  SELECT coalesce((SELECT wartosc FROM mcp.ustawienia WHERE klucz = aklucz), adomyslna);
$fn$;

CREATE OR REPLACE FUNCTION mcp.json(astatus integer, abody jsonb,
                                    anames text[] DEFAULT '{}', avalues text[] DEFAULT '{}')
RETURNS mcp.odpowiedz
    LANGUAGE sql IMMUTABLE AS $fn$
  SELECT ROW(astatus, 'application/json; charset=UTF-8',
             array_append(anames, 'Cache-Control'), array_append(avalues, 'no-store'),
             abody::text)::mcp.odpowiedz;
$fn$;

CREATE OR REPLACE FUNCTION mcp.pusta(astatus integer, anames text[] DEFAULT '{}', avalues text[] DEFAULT '{}')
RETURNS mcp.odpowiedz
    LANGUAGE sql IMMUTABLE AS $fn$
  SELECT ROW(astatus, NULL, anames, avalues, NULL)::mcp.odpowiedz;
$fn$;

CREATE OR REPLACE FUNCTION mcp.rpc_wynik(aid jsonb, aresult jsonb) RETURNS jsonb
    LANGUAGE sql IMMUTABLE AS $fn$
  SELECT jsonb_build_object('jsonrpc', '2.0', 'id', aid, 'result', aresult);
$fn$;

CREATE OR REPLACE FUNCTION mcp.rpc_blad(aid jsonb, akod integer, akomunikat text) RETURNS jsonb
    LANGUAGE sql IMMUTABLE AS $fn$
  SELECT jsonb_build_object('jsonrpc', '2.0', 'id', coalesce(aid, 'null'::jsonb),
                            'error', jsonb_build_object('code', akod, 'message', akomunikat));
$fn$;

CREATE OR REPLACE FUNCTION mcp.loguj(aip text, ametoda text, anarzedzie text, auzytkownik text,
                                     awynik text, aszczegoly text, astart timestamptz) RETURNS void
    LANGUAGE plpgsql AS $fn$
BEGIN
  INSERT INTO mcp.log (ip, metoda, narzedzie, uzytkownik, wynik, szczegoly, ms)
  VALUES (left(aip, 64), left(ametoda, 60), left(anarzedzie, 64), left(auzytkownik, 64), awynik,
          left(aszczegoly, 2000), (extract(epoch from clock_timestamp() - astart) * 1000)::integer);
  -- sprzatanie bez crona: mniej wiecej co 200. zapytanie usuwa wpisy starsze niz 30 dni
  IF random() < 0.005 THEN
    DELETE FROM mcp.log WHERE czas < now() - interval '30 days';
  END IF;
END;
$fn$;

-- ---------------------------------------------------------------------------
-- NARZEDZIA: lista i wywolanie
-- ---------------------------------------------------------------------------
DROP FUNCTION IF EXISTS mcp.lista_narzedzi();
CREATE OR REPLACE FUNCTION mcp.lista_narzedzi(apubliczne boolean DEFAULT false) RETURNS jsonb
    LANGUAGE sql STABLE AS $fn$
  SELECT jsonb_build_object('tools', coalesce(jsonb_agg(
           jsonb_build_object(
             'name', n.nazwa,
             'title', n.tytul,
             'description', n.opis,
             'inputSchema', n.schemat,
             'annotations', jsonb_build_object(
               'title', n.tytul,
               'readOnlyHint', n.tylko_odczyt,
               'destructiveHint', NOT n.tylko_odczyt,
               'idempotentHint', n.tylko_odczyt,
               'openWorldHint', false))
           ORDER BY n.kolejnosc, n.nazwa), '[]'::jsonb))
    FROM mcp.narzedzia n
   WHERE n.aktywne AND NOT (apubliczne AND n.logowanie);
$fn$;

-- wynik narzedzia -> CallToolResult
CREATE OR REPLACE FUNCTION mcp.wynik_narzedzia(awynik jsonb) RETURNS jsonb
    LANGUAGE sql IMMUTABLE AS $fn$
  SELECT CASE
    WHEN jsonb_typeof(awynik) = 'string' THEN
      jsonb_build_object('content', jsonb_build_array(jsonb_build_object('type', 'text', 'text', awynik #>> '{}')))
    WHEN jsonb_typeof(awynik) = 'object' THEN
      jsonb_build_object('content', jsonb_build_array(jsonb_build_object('type', 'text', 'text', jsonb_pretty(awynik))),
                         'structuredContent', awynik)
    ELSE
      jsonb_build_object('content', jsonb_build_array(jsonb_build_object('type', 'text', 'text', coalesce(jsonb_pretty(awynik), 'null'))))
  END;
$fn$;

CREATE OR REPLACE FUNCTION mcp.blad_narzedzia(atekst text) RETURNS jsonb
    LANGUAGE sql IMMUTABLE AS $fn$
  SELECT jsonb_build_object('content', jsonb_build_array(jsonb_build_object('type', 'text', 'text', atekst)),
                            'isError', true);
$fn$;

-- tools/call. auzytkownik = identyfikator uzytkownika serwisu albo NULL (niezalogowany).
-- Zwraca CallToolResult; wynik do logu przez OUT.
CREATE OR REPLACE FUNCTION mcp.wywolaj(anazwa text, aargs jsonb, auzytkownik text,
                                       OUT wynik jsonb, OUT status text, OUT szczegoly text)
    LANGUAGE plpgsql AS $fn$
DECLARE
  n mcp.narzedzia%ROWTYPE;
  fn text;
  dane jsonb;
  brak text;
BEGIN
  SELECT * INTO n FROM mcp.narzedzia WHERE nazwa = anazwa AND aktywne;
  IF n.nazwa IS NULL THEN
    wynik := NULL; status := 'nieznane'; szczegoly := anazwa;
    RETURN;
  END IF;

  IF n.logowanie AND auzytkownik IS NULL THEN
    wynik := mcp.blad_narzedzia('To narzędzie wymaga zalogowania. Dodaj konektor z adresem '
                                || coalesce(nullif(mcp.ustawienie('adres'), ''), '') || '/mcp i połącz konto.');
    status := 'odmowa';
    RETURN;
  END IF;

  -- wymagane argumenty z JSON Schema (pelna walidacja typow zostaje w narzedziu)
  SELECT string_agg(r, ', ') INTO brak
    FROM jsonb_array_elements_text(coalesce(n.schemat->'required', '[]'::jsonb)) r
   WHERE NOT aargs ? r OR jsonb_typeof(aargs->r) = 'null';
  IF brak IS NOT NULL THEN
    wynik := mcp.blad_narzedzia('Brak wymaganych argumentów: ' || brak || '.');
    status := 'blad'; szczegoly := 'brak: ' || brak;
    RETURN;
  END IF;

  SELECT format('%I.%I', ns.nspname, p.proname) INTO fn
    FROM pg_proc p JOIN pg_namespace ns ON ns.oid = p.pronamespace
   WHERE p.oid = n.funkcja;

  BEGIN
    EXECUTE format('SELECT %s($1, $2)', fn) INTO dane USING aargs, auzytkownik;
    wynik := mcp.wynik_narzedzia(dane);
    status := 'ok';
  EXCEPTION
    WHEN raise_exception THEN
      wynik := mcp.blad_narzedzia(SQLERRM);
      status := 'blad'; szczegoly := SQLERRM;
    WHEN query_canceled THEN
      RAISE;                                  -- statement_timeout: niech servlet zwroci 500
    WHEN others THEN
      wynik := mcp.blad_narzedzia('Wewnętrzny błąd narzędzia. Spróbuj ponownie później.');
      status := 'blad'; szczegoly := SQLSTATE || ' ' || SQLERRM;
  END;
END;
$fn$;

-- ---------------------------------------------------------------------------
-- JSON-RPC (POST /mcp)
-- ---------------------------------------------------------------------------
DROP FUNCTION IF EXISTS mcp.rpc(text, text, text);
CREATE OR REPLACE FUNCTION mcp.rpc(abody text, aip text, auzytkownik text, apubliczne boolean DEFAULT false)
RETURNS mcp.odpowiedz
    LANGUAGE plpgsql AS $fn$
DECLARE
  start timestamptz := clock_timestamp();
  m jsonb;
  id jsonb;
  metoda text;
  wersje text[] := ARRAY['2025-11-25', '2025-06-18', '2025-03-26', '2024-11-05'];
  wersja text;
  w record;
BEGIN
  BEGIN
    m := abody::jsonb;
  EXCEPTION WHEN others THEN
    PERFORM mcp.loguj(aip, NULL, NULL, auzytkownik, 'rpc_blad', 'parse error', start);
    RETURN mcp.json(400, mcp.rpc_blad(NULL, -32700, 'Parse error'));
  END;

  IF jsonb_typeof(m) <> 'object' OR m->>'jsonrpc' IS DISTINCT FROM '2.0' THEN
    -- tablice (batch) usuniete ze specyfikacji 2025-06-18
    RETURN mcp.json(400, mcp.rpc_blad(NULL, -32600, 'Invalid Request'));
  END IF;

  id := m->'id';
  metoda := m->>'method';

  -- powiadomienie (bez id) albo odpowiedz klienta: przyjete, bez tresci
  IF id IS NULL OR metoda IS NULL THEN
    RETURN mcp.pusta(202);
  END IF;
  IF jsonb_typeof(id) NOT IN ('string', 'number') THEN
    RETURN mcp.json(400, mcp.rpc_blad(NULL, -32600, 'Invalid Request: id'));
  END IF;

  IF metoda = 'initialize' THEN
    wersja := m #>> '{params,protocolVersion}';
    IF wersja IS NULL OR NOT wersja = ANY(wersje) THEN wersja := wersje[1]; END IF;
    PERFORM mcp.loguj(aip, metoda, NULL, auzytkownik, 'ok', m #>> '{params,clientInfo,name}', start);
    RETURN mcp.json(200, mcp.rpc_wynik(id, jsonb_strip_nulls(jsonb_build_object(
      'protocolVersion', wersja,
      'capabilities', jsonb_build_object('tools', jsonb_build_object('listChanged', false)),
      'serverInfo', jsonb_build_object('name', mcp.ustawienie('nazwa'),
                                       'title', mcp.ustawienie('tytul'),
                                       'version', mcp.ustawienie('wersja')),
      'instructions', nullif(mcp.ustawienie('instrukcje'), '')))));

  ELSIF metoda = 'ping' THEN
    RETURN mcp.json(200, mcp.rpc_wynik(id, '{}'::jsonb));

  ELSIF metoda = 'tools/list' THEN
    PERFORM mcp.loguj(aip, metoda, NULL, auzytkownik, 'ok', NULL, start);
    RETURN mcp.json(200, mcp.rpc_wynik(id, mcp.lista_narzedzi(apubliczne)));

  ELSIF metoda = 'tools/call' THEN
    IF jsonb_typeof(m #> '{params,name}') IS DISTINCT FROM 'string'
       OR coalesce(jsonb_typeof(m #> '{params,arguments}'), 'object') <> 'object' THEN
      RETURN mcp.json(200, mcp.rpc_blad(id, -32602, 'Invalid params'));
    END IF;
    SELECT * INTO w FROM mcp.wywolaj(m #>> '{params,name}', coalesce(m #> '{params,arguments}', '{}'::jsonb), auzytkownik);
    PERFORM mcp.loguj(aip, metoda, m #>> '{params,name}', auzytkownik, w.status, w.szczegoly, start);
    IF w.status = 'nieznane' THEN
      RETURN mcp.json(200, mcp.rpc_blad(id, -32602, 'Unknown tool: ' || (m #>> '{params,name}')));
    END IF;
    RETURN mcp.json(200, mcp.rpc_wynik(id, w.wynik));

  ELSIF metoda IN ('resources/list', 'prompts/list') THEN
    -- nie oglaszamy tych mozliwosci, ale grzecznie odpowiadamy pustą listą
    RETURN mcp.json(200, mcp.rpc_wynik(id, jsonb_build_object(split_part(metoda, '/', 1), '[]'::jsonb)));

  ELSE
    PERFORM mcp.loguj(aip, metoda, NULL, auzytkownik, 'rpc_blad', 'method not found', start);
    RETURN mcp.json(200, mcp.rpc_blad(id, -32601, 'Method not found'));
  END IF;
END;
$fn$;

-- ---------------------------------------------------------------------------
-- WEJSCIE Z SERVLETU (HttpBridge)
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION mcp.http(
    amethod         text,
    apath           text,
    aquery          text,
    aheader_names   text[],
    aheader_values  text[],
    abody           text,
    aip             text
) RETURNS SETOF mcp.odpowiedz
    LANGUAGE plpgsql AS $fn$
DECLARE
  h jsonb;
  origin text;
  uzytkownik text;
  oauth boolean := mcp.ustawienie('logowanie', 'N') = 'T';
  r mcp.odpowiedz;
BEGIN
  SELECT coalesce(jsonb_object_agg(lower(n), v), '{}'::jsonb) INTO h
    FROM unnest(aheader_names, aheader_values) AS x(n, v);

  -- limit zapytan na IP (wszystkie sciezki, liczone z mcp.log)
  IF (SELECT count(*) FROM mcp.log WHERE ip = aip AND czas > now() - interval '1 minute')
     >= mcp.ustawienie('limit_na_minute', '120')::integer THEN
    RETURN NEXT mcp.json(429, mcp.rpc_blad(NULL, -32000, 'Too many requests'), ARRAY['Retry-After'], ARRAY['60']);
    RETURN;
  END IF;

  -- logowanie = T bez adresu serwisu: metadane i WWW-Authenticate bylyby bledne — glosno odmawiamy
  IF oauth AND coalesce(mcp.ustawienie('adres'), '') !~ '^https?://[^/]+$' THEN
    PERFORM mcp.loguj(aip, amethod, NULL, NULL, 'blad', 'logowanie=T, a mcp.ustawienia.adres pusty/bledny', clock_timestamp());
    RETURN NEXT mcp.json(500, jsonb_build_object('error', 'server_error',
      'error_description', 'MCP misconfigured: set mcp.ustawienia.adres (e.g. https://example.com)'));
    RETURN;
  END IF;

  -- OAuth: metadane, rejestracja klienta, autoryzacja, tokeny (mcp_oauth.sql)
  IF apath LIKE '/.well-known/%' OR apath LIKE '/oauth/%' THEN
    IF NOT oauth THEN
      RETURN NEXT mcp.json(404, jsonb_build_object('error', 'not_found'));
    ELSE
      RETURN NEXT mcp.oauth_http(amethod, apath, aquery, h, abody, aip);
    END IF;
    RETURN;
  END IF;

  IF apath NOT IN ('/mcp', '/mcp/', '/mcp/public') THEN
    RETURN NEXT mcp.json(404, jsonb_build_object('error', 'not_found'));
    RETURN;
  END IF;

  -- Origin (DNS rebinding): przegladarka tylko z listy dozwolonych
  origin := h->>'origin';
  IF origin IS NOT NULL AND NOT origin = ANY(string_to_array(mcp.ustawienie('originy'), ' ')) THEN
    PERFORM mcp.loguj(aip, amethod, NULL, NULL, 'odmowa', 'origin ' || origin, clock_timestamp());
    RETURN NEXT mcp.json(403, mcp.rpc_blad(NULL, -32000, 'Origin not allowed'));
    RETURN;
  END IF;

  IF amethod = 'OPTIONS' AND origin IS NOT NULL THEN
    RETURN NEXT mcp.pusta(204,
      ARRAY['Access-Control-Allow-Origin', 'Access-Control-Allow-Methods', 'Access-Control-Allow-Headers', 'Access-Control-Max-Age', 'Vary'],
      ARRAY[origin, 'POST, OPTIONS', 'Content-Type, Authorization, Mcp-Session-Id, Mcp-Protocol-Version', '600', 'Origin']);
    RETURN;
  END IF;
  IF amethod <> 'POST' THEN
    -- GET (strumien SSE) i DELETE (koniec sesji) nieobslugiwane: serwer jest bezstanowy
    RETURN NEXT mcp.pusta(405, ARRAY['Allow'], ARRAY['POST']);
    RETURN;
  END IF;

  -- /mcp przy logowaniu = T: tylko z waznym tokenem; 401 uruchamia u klienta logowanie OAuth
  IF oauth AND apath <> '/mcp/public' THEN
    uzytkownik := mcp.oauth_uzytkownik(h->>'authorization');
    IF uzytkownik IS NULL THEN
      PERFORM mcp.loguj(aip, 'POST /mcp', NULL, NULL, 'odmowa', CASE WHEN h ? 'authorization' THEN 'zly token' ELSE 'brak tokenu' END, clock_timestamp());
      r := mcp.json(401, mcp.rpc_blad(NULL, -32001, 'Unauthorized'),
        ARRAY['WWW-Authenticate'],
        ARRAY['Bearer resource_metadata="' || mcp.ustawienie('adres') || '/.well-known/oauth-protected-resource"'
              || CASE WHEN h ? 'authorization' THEN ', error="invalid_token"' ELSE '' END]);
      -- klient w przegladarce musi moc odczytac 401 i WWW-Authenticate, zeby zaczac logowanie
      IF origin IS NOT NULL THEN
        r.header_names := r.header_names || ARRAY['Access-Control-Allow-Origin', 'Access-Control-Expose-Headers', 'Vary'];
        r.header_values := r.header_values || ARRAY[origin, 'WWW-Authenticate', 'Origin'];
      END IF;
      RETURN NEXT r;
      RETURN;
    END IF;
  END IF;

  -- bez uzytkownika (anonimowo) lista pokazuje tylko narzedzia bez logowania
  r := mcp.rpc(abody, aip, uzytkownik, uzytkownik IS NULL);
  IF origin IS NOT NULL THEN
    r.header_names := r.header_names || ARRAY['Access-Control-Allow-Origin', 'Vary'];
    r.header_values := r.header_values || ARRAY[origin, 'Origin'];
  END IF;
  RETURN NEXT r;
END;
$fn$;

-- ---------------------------------------------------------------------------
-- UPRAWNIENIA dla roli webappki (servlet laczy sie ta sama pula co DBPages)
-- ---------------------------------------------------------------------------
GRANT USAGE ON SCHEMA mcp TO :"role";
GRANT SELECT ON mcp.ustawienia, mcp.narzedzia TO :"role";
GRANT SELECT, INSERT, DELETE ON mcp.log TO :"role";
GRANT USAGE ON SEQUENCE mcp.log_id_seq TO :"role";
GRANT EXECUTE ON ALL FUNCTIONS IN SCHEMA mcp TO :"role";

SELECT 'mcp_core: ' || count(*) || ' funkcji w schemacie mcp' AS kontrola
  FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace WHERE n.nspname = 'mcp';
