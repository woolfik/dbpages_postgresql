--
-- dbpages-mcp — OAuth 2.1 dla serwera MCP (specyfikacja MCP "Authorization", 2025-06-18)
--
-- Instalacja (PO mcp_core.sql, idempotentnie):
--   sudo -u postgres psql -1 -q -d <baza> -v ON_ERROR_STOP=1 -v role=<rola_webappki> -f mcp_oauth.sql
-- Wlaczenie w serwisie: mcp.ustawienia adres = 'https://serwis.pl', logowanie = 'T', zgoda_url = '/strona_zgody'
-- + strona zgody w serwisie (DBPages), ktora woła mcp.oauth_zadanie() i mcp.oauth_decyzja().
--
-- Przeplyw (klient = np. claude.ai):
--   1. POST /mcp bez tokenu -> 401 + WWW-Authenticate: Bearer resource_metadata=".../.well-known/oauth-protected-resource"
--   2. GET  /.well-known/oauth-protected-resource   -> serwer autoryzacji = ten sam serwis
--      GET  /.well-known/oauth-authorization-server -> adresy endpointow
--   3. POST /oauth/register (Dynamic Client Registration, RFC 7591) -> client_id
--   4. GET  /oauth/authorize?...&code_challenge=...   -> 302 na strone zgody serwisu (?aid=...)
--      Strona zgody: uzytkownik loguje sie swoim kontem i klika "Zezwol" -> mcp.oauth_decyzja() -> powrot
--      do klienta z ?code=...&state=...
--   5. POST /oauth/token (authorization_code + PKCE S256) -> access_token (1 h) + refresh_token (90 dni, rotowany)
--   6. POST /mcp z Authorization: Bearer <access_token> -> mcp.oauth_uzytkownik() -> narzedzia z logowaniem
--
-- Bezpieczenstwo:
--   * tylko PKCE S256 (bez "plain"), kod jednorazowy i wazny 10 min, redirect_uri porownywany dokladnie
--   * w bazie wylacznie skroty SHA-256 kodow, tokenow i sekretow klientow
--   * refresh token rotowany przy kazdym uzyciu; uzycie starego = odrzucone
--   * uzytkownik odbiera dostep na stronie konta (mcp.oauth_odlacz) — tokeny znikaja natychmiast
--   * opcjonalnie mcp.ustawienia.uzytkownik_aktywny: funkcja serwisu sprawdzajaca przy kazdym
--     zapytaniu, czy konto z tokenu nadal istnieje i jest aktywne
--

CREATE EXTENSION IF NOT EXISTS pgcrypto;   -- gen_random_bytes

-- ---------------------------------------------------------------------------
-- TABELE
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS mcp.oauth_klienci (
    client_id        character varying(64) PRIMARY KEY,
    sekret_hash      character varying(64),            -- NULL = klient publiczny (token_endpoint_auth_method none)
    nazwa            character varying(200) NOT NULL,
    redirect_uris    text[] NOT NULL,
    ip               character varying(64),
    utworzono        timestamp with time zone NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS mcp.oauth_zadania (           -- /oauth/authorize czekajace na decyzje uzytkownika
    aid_hash      character varying(64) PRIMARY KEY,
    client_id     character varying(64) NOT NULL REFERENCES mcp.oauth_klienci(client_id) ON DELETE CASCADE,
    redirect_uri  text NOT NULL,
    challenge     character varying(128) NOT NULL,
    state         text,
    scope         text,
    wazne_do      timestamp with time zone NOT NULL
);

CREATE TABLE IF NOT EXISTS mcp.oauth_kody (
    kod_hash      character varying(64) PRIMARY KEY,
    client_id     character varying(64) NOT NULL REFERENCES mcp.oauth_klienci(client_id) ON DELETE CASCADE,
    redirect_uri  text NOT NULL,
    challenge     character varying(128) NOT NULL,
    uzytkownik    character varying(64) NOT NULL,
    scope         text,
    wazny_do      timestamp with time zone NOT NULL
);

CREATE TABLE IF NOT EXISTS mcp.oauth_tokeny (
    id               bigserial PRIMARY KEY,
    client_id        character varying(64) NOT NULL REFERENCES mcp.oauth_klienci(client_id) ON DELETE CASCADE,
    uzytkownik       character varying(64) NOT NULL,
    scope            text,
    access_hash      character varying(64) NOT NULL UNIQUE,
    access_do        timestamp with time zone NOT NULL,
    refresh_hash     character varying(64) NOT NULL UNIQUE,
    refresh_do       timestamp with time zone NOT NULL,
    utworzono        timestamp with time zone NOT NULL DEFAULT now(),
    ostatnie_uzycie  timestamp with time zone
);
CREATE INDEX IF NOT EXISTS oauth_tokeny_uzytkownik_i ON mcp.oauth_tokeny (uzytkownik);

-- ---------------------------------------------------------------------------
-- POMOCNICZE
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION mcp.losowy() RETURNS text
    LANGUAGE sql VOLATILE AS $fn$
  SELECT translate(rtrim(encode(gen_random_bytes(32), 'base64'), '='), '+/', '-_');
$fn$;

CREATE OR REPLACE FUNCTION mcp.skrot(atekst text) RETURNS text
    LANGUAGE sql IMMUTABLE AS $fn$
  SELECT encode(sha256(convert_to(coalesce(atekst, ''), 'UTF8')), 'hex');
$fn$;

-- PKCE S256: BASE64URL(SHA256(verifier)) bez "="
CREATE OR REPLACE FUNCTION mcp.pkce_s256(averifier text) RETURNS text
    LANGUAGE sql IMMUTABLE AS $fn$
  SELECT translate(rtrim(encode(sha256(convert_to(averifier, 'UTF8')), 'base64'), '='), '+/', '-_');
$fn$;

-- %XX i "+" -> tekst; niepoprawne kodowanie -> NULL
CREATE OR REPLACE FUNCTION mcp.url_dekoduj(atekst text) RETURNS text
    LANGUAGE plpgsql IMMUTABLE AS $fn$
DECLARE
  wynik bytea;
BEGIN
  IF atekst IS NULL OR atekst = '' THEN RETURN atekst; END IF;
  SELECT string_agg(CASE WHEN m[1] IS NOT NULL THEN decode(m[1], 'hex') ELSE convert_to(m[2], 'UTF8') END, ''::bytea ORDER BY o)
    INTO wynik
    FROM regexp_matches(replace(atekst, '+', ' '), '%([0-9A-Fa-f]{2})|([^%]+|%)', 'g') WITH ORDINALITY AS x(m, o);
  RETURN convert_from(wynik, 'UTF8');
EXCEPTION WHEN others THEN
  RETURN NULL;
END;
$fn$;

CREATE OR REPLACE FUNCTION mcp.url_koduj(atekst text) RETURNS text
    LANGUAGE sql IMMUTABLE AS $fn$
  SELECT coalesce(string_agg(CASE WHEN c ~ '^[A-Za-z0-9._~-]$' THEN c
                                  ELSE upper(regexp_replace(encode(convert_to(c, 'UTF8'), 'hex'), '(..)', '%\1', 'g')) END,
                             '' ORDER BY i), '')
    FROM regexp_split_to_table(coalesce(atekst, ''), '') WITH ORDINALITY AS x(c, i);
$fn$;

-- "a=1&b=x%20y" -> {"a":"1","b":"x y"} (powtorzony klucz: wygrywa ostatni)
CREATE OR REPLACE FUNCTION mcp.parametry(atekst text) RETURNS jsonb
    LANGUAGE sql IMMUTABLE AS $fn$
  SELECT coalesce(jsonb_object_agg(k, v), '{}'::jsonb)
    FROM (SELECT mcp.url_dekoduj(split_part(p, '=', 1)) AS k,
                 mcp.url_dekoduj(substr(p, length(split_part(p, '=', 1)) + 2)) AS v
            FROM unnest(string_to_array(coalesce(atekst, ''), '&')) WITH ORDINALITY AS x(p, o)
           WHERE p <> ''
           ORDER BY o) q
   WHERE k IS NOT NULL AND k <> '' AND v IS NOT NULL;
$fn$;

-- adres powrotu z doklejonymi parametrami (zachowuje istniejace ?...)
CREATE OR REPLACE FUNCTION mcp.z_parametrami(aurl text, aparam jsonb) RETURNS text
    LANGUAGE sql IMMUTABLE AS $fn$
  SELECT aurl || CASE WHEN position('?' in aurl) > 0 THEN '&' ELSE '?' END ||
         (SELECT string_agg(mcp.url_koduj(key) || '=' || mcp.url_koduj(value), '&')
            FROM jsonb_each_text(jsonb_strip_nulls(aparam)));
$fn$;

CREATE OR REPLACE FUNCTION mcp.oauth_blad(astatus integer, akod text, aopis text) RETURNS mcp.odpowiedz
    LANGUAGE sql IMMUTABLE AS $fn$
  SELECT mcp.json(astatus, jsonb_build_object('error', akod, 'error_description', aopis));
$fn$;

-- prosta strona bledu dla przegladarki (zly klient / zly adres powrotu — nie wolno przekierowac)
CREATE OR REPLACE FUNCTION mcp.oauth_strona_bledu(atekst text) RETURNS mcp.odpowiedz
    LANGUAGE sql IMMUTABLE AS $fn$
  SELECT ROW(400, 'text/html; charset=UTF-8', ARRAY['Cache-Control'], ARRAY['no-store'],
    '<!doctype html><html lang="pl"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width">'
    || '<title>Błąd autoryzacji</title></head><body style="font:16px/1.5 system-ui,sans-serif;max-width:520px;margin:60px auto;padding:0 16px">'
    || '<h1 style="font-size:22px">Nie można połączyć aplikacji</h1><p>'
    || replace(replace(replace(atekst, '&', '&amp;'), '<', '&lt;'), '>', '&gt;')
    || '</p><p>Spróbuj dodać konektor jeszcze raz.</p></body></html>')::mcp.odpowiedz;
$fn$;

-- ---------------------------------------------------------------------------
-- TOKEN -> UZYTKOWNIK (woła mcp.http przy kazdym POST /mcp)
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION mcp.oauth_uzytkownik(aautoryzacja text) RETURNS text
    LANGUAGE plpgsql AS $fn$
DECLARE
  tok text := substring(aautoryzacja from '^[Bb]earer\s+([A-Za-z0-9._~+/=-]{20,200})$');
  t mcp.oauth_tokeny%ROWTYPE;
  fn text := mcp.ustawienie('uzytkownik_aktywny');
  aktywny boolean := true;
BEGIN
  IF tok IS NULL THEN RETURN NULL; END IF;
  SELECT * INTO t FROM mcp.oauth_tokeny WHERE access_hash = mcp.skrot(tok) AND access_do > now();
  IF t.id IS NULL THEN RETURN NULL; END IF;

  IF fn ~ '^[a-z_][a-z0-9_]*\.[a-z_][a-z0-9_]*$' THEN
    EXECUTE format('SELECT %s($1)', fn) INTO aktywny USING t.uzytkownik;
    IF NOT coalesce(aktywny, false) THEN
      DELETE FROM mcp.oauth_tokeny WHERE uzytkownik = t.uzytkownik;   -- konto usuniete/zablokowane
      RETURN NULL;
    END IF;
  END IF;

  IF t.ostatnie_uzycie IS NULL OR t.ostatnie_uzycie < now() - interval '5 minutes' THEN
    UPDATE mcp.oauth_tokeny SET ostatnie_uzycie = now() WHERE id = t.id;
  END IF;
  RETURN t.uzytkownik;
END;
$fn$;

-- ---------------------------------------------------------------------------
-- API DLA STRONY ZGODY SERWISU
-- ---------------------------------------------------------------------------
-- dane do pokazania na stronie zgody; NULL = link wygasl albo nie istnieje
CREATE OR REPLACE FUNCTION mcp.oauth_zadanie(aaid text) RETURNS jsonb
    LANGUAGE sql STABLE AS $fn$
  SELECT jsonb_build_object(
           'aplikacja', k.nazwa,
           'adres_powrotu', z.redirect_uri,
           'host_powrotu', substring(z.redirect_uri from '^[a-z]+://([^/?#:]+)'))
    FROM mcp.oauth_zadania z JOIN mcp.oauth_klienci k ON k.client_id = z.client_id
   WHERE z.aid_hash = mcp.skrot(aaid) AND z.wazne_do > now();
$fn$;

-- decyzja uzytkownika -> adres powrotu do klienta (z code albo error); NULL = link wygasl
CREATE OR REPLACE FUNCTION mcp.oauth_decyzja(aaid text, auzytkownik text, azgoda boolean) RETURNS text
    LANGUAGE plpgsql AS $fn$
DECLARE
  z mcp.oauth_zadania%ROWTYPE;
  kod text;
BEGIN
  DELETE FROM mcp.oauth_zadania WHERE aid_hash = mcp.skrot(aaid) AND wazne_do > now() RETURNING * INTO z;
  IF z.aid_hash IS NULL THEN RETURN NULL; END IF;

  IF NOT azgoda OR auzytkownik IS NULL THEN
    RETURN mcp.z_parametrami(z.redirect_uri, jsonb_build_object(
      'error', 'access_denied', 'error_description', 'Użytkownik odmówił dostępu', 'state', z.state,
      'iss', mcp.ustawienie('adres')));
  END IF;

  kod := mcp.losowy();
  INSERT INTO mcp.oauth_kody (kod_hash, client_id, redirect_uri, challenge, uzytkownik, scope, wazny_do)
  VALUES (mcp.skrot(kod), z.client_id, z.redirect_uri, z.challenge, auzytkownik, z.scope, now() + interval '10 minutes');
  RETURN mcp.z_parametrami(z.redirect_uri, jsonb_build_object('code', kod, 'state', z.state, 'iss', mcp.ustawienie('adres')));
END;
$fn$;

-- polaczone aplikacje uzytkownika (strona konta)
CREATE OR REPLACE FUNCTION mcp.oauth_aplikacje(auzytkownik text)
RETURNS TABLE (client_id text, nazwa text, polaczono timestamptz, ostatnio timestamptz)
    LANGUAGE sql STABLE AS $fn$
  SELECT k.client_id::text, k.nazwa::text, min(t.utworzono), max(coalesce(t.ostatnie_uzycie, t.utworzono))
    FROM mcp.oauth_tokeny t JOIN mcp.oauth_klienci k ON k.client_id = t.client_id
   WHERE t.uzytkownik = auzytkownik AND t.refresh_do > now()
   GROUP BY k.client_id, k.nazwa
   ORDER BY 4 DESC;
$fn$;

-- odbiera dostep jednej aplikacji (aclient) albo wszystkim (NULL); zwraca liczbe usunietych tokenow
CREATE OR REPLACE FUNCTION mcp.oauth_odlacz(auzytkownik text, aclient text DEFAULT NULL) RETURNS integer
    LANGUAGE sql AS $fn$
  WITH d AS (DELETE FROM mcp.oauth_tokeny WHERE uzytkownik = auzytkownik
                AND (aclient IS NULL OR client_id = aclient) RETURNING 1)
  SELECT count(*)::integer FROM d;
$fn$;

-- ---------------------------------------------------------------------------
-- ENDPOINTY
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION mcp.oauth_metadane_zasobu() RETURNS jsonb
    LANGUAGE sql STABLE AS $fn$
  SELECT jsonb_build_object(
    'resource', mcp.ustawienie('adres') || '/mcp',
    'authorization_servers', jsonb_build_array(mcp.ustawienie('adres')),
    'bearer_methods_supported', jsonb_build_array('header'),
    'resource_name', mcp.ustawienie('tytul'));
$fn$;

CREATE OR REPLACE FUNCTION mcp.oauth_metadane_serwera() RETURNS jsonb
    LANGUAGE sql STABLE AS $fn$
  SELECT jsonb_build_object(
    'issuer', a,
    'authorization_endpoint', a || '/oauth/authorize',
    'token_endpoint', a || '/oauth/token',
    'registration_endpoint', a || '/oauth/register',
    'revocation_endpoint', a || '/oauth/revoke',
    'response_types_supported', jsonb_build_array('code'),
    'grant_types_supported', jsonb_build_array('authorization_code', 'refresh_token'),
    'code_challenge_methods_supported', jsonb_build_array('S256'),
    'token_endpoint_auth_methods_supported', jsonb_build_array('none', 'client_secret_post', 'client_secret_basic'),
    'revocation_endpoint_auth_methods_supported', jsonb_build_array('none', 'client_secret_post', 'client_secret_basic'),
    'authorization_response_iss_parameter_supported', true)
  FROM (SELECT mcp.ustawienie('adres') AS a) x;
$fn$;

-- POST /oauth/register (RFC 7591)
CREATE OR REPLACE FUNCTION mcp.oauth_rejestracja(abody text, aip text) RETURNS mcp.odpowiedz
    LANGUAGE plpgsql AS $fn$
DECLARE
  m jsonb;
  uris text[];
  u text;
  metoda text;
  cid text;
  sekret text;
  nazwa text;
BEGIN
  BEGIN
    m := abody::jsonb;
  EXCEPTION WHEN others THEN
    RETURN mcp.oauth_blad(400, 'invalid_client_metadata', 'Body must be JSON');
  END;
  IF jsonb_typeof(m) <> 'object' OR jsonb_typeof(m->'redirect_uris') IS DISTINCT FROM 'array' THEN
    RETURN mcp.oauth_blad(400, 'invalid_redirect_uri', 'redirect_uris required');
  END IF;

  SELECT array_agg(x) INTO uris FROM jsonb_array_elements_text(m->'redirect_uris') x;
  IF coalesce(array_length(uris, 1), 0) NOT BETWEEN 1 AND 10 THEN
    RETURN mcp.oauth_blad(400, 'invalid_redirect_uri', '1 to 10 redirect_uris required');
  END IF;
  FOREACH u IN ARRAY uris LOOP
    IF length(u) > 500 OR u ~ '[\s#]'
       OR NOT (u ~ '^https://[A-Za-z0-9.-]+(:\d+)?(/|$)' OR u ~ '^http://(localhost|127\.0\.0\.1|\[::1\])(:\d+)?(/|$)') THEN
      RETURN mcp.oauth_blad(400, 'invalid_redirect_uri', 'redirect_uri must be https (or http on localhost) without fragment');
    END IF;
  END LOOP;

  metoda := coalesce(m->>'token_endpoint_auth_method', 'none');
  IF metoda NOT IN ('none', 'client_secret_post', 'client_secret_basic') THEN
    RETURN mcp.oauth_blad(400, 'invalid_client_metadata', 'Unsupported token_endpoint_auth_method');
  END IF;

  IF (SELECT count(*) FROM mcp.oauth_klienci WHERE ip = aip AND utworzono > now() - interval '1 day') >= 30 THEN
    RETURN mcp.oauth_blad(429, 'too_many_requests', 'Too many registrations from this address');
  END IF;

  -- sprzatanie: klienci bez zadnego tokenu starsi niz 30 dni
  IF random() < 0.05 THEN
    DELETE FROM mcp.oauth_klienci k WHERE k.utworzono < now() - interval '30 days'
       AND NOT EXISTS (SELECT 1 FROM mcp.oauth_tokeny t WHERE t.client_id = k.client_id);
  END IF;

  nazwa := left(coalesce(nullif(trim(m->>'client_name'), ''), 'Aplikacja'), 200);
  cid := mcp.losowy();
  IF metoda <> 'none' THEN sekret := mcp.losowy(); END IF;
  INSERT INTO mcp.oauth_klienci (client_id, sekret_hash, nazwa, redirect_uris, ip)
  VALUES (cid, CASE WHEN sekret IS NOT NULL THEN mcp.skrot(sekret) END, nazwa, uris, aip);

  RETURN mcp.json(201, jsonb_strip_nulls(jsonb_build_object(
    'client_id', cid,
    'client_secret', sekret,
    'client_secret_expires_at', CASE WHEN sekret IS NOT NULL THEN 0 END,
    'client_id_issued_at', extract(epoch from now())::bigint,
    'client_name', nazwa,
    'redirect_uris', to_jsonb(uris),
    'grant_types', jsonb_build_array('authorization_code', 'refresh_token'),
    'response_types', jsonb_build_array('code'),
    'token_endpoint_auth_method', metoda)));
END;
$fn$;

-- GET /oauth/authorize
CREATE OR REPLACE FUNCTION mcp.oauth_autoryzuj(aquery text) RETURNS mcp.odpowiedz
    LANGUAGE plpgsql AS $fn$
DECLARE
  p jsonb := mcp.parametry(aquery);
  k mcp.oauth_klienci%ROWTYPE;
  powrot text := p->>'redirect_uri';
  aid text;
  blad text;
BEGIN
  SELECT * INTO k FROM mcp.oauth_klienci WHERE client_id = p->>'client_id';
  IF k.client_id IS NULL THEN
    RETURN mcp.oauth_strona_bledu('Nieznana aplikacja (client_id). Konektor mógł zostać zarejestrowany ponownie.');
  END IF;
  IF powrot IS NULL AND array_length(k.redirect_uris, 1) = 1 THEN powrot := k.redirect_uris[1]; END IF;
  IF powrot IS NULL OR NOT powrot = ANY(k.redirect_uris) THEN
    RETURN mcp.oauth_strona_bledu('Adres powrotu (redirect_uri) nie zgadza się z zarejestrowanym dla tej aplikacji.');
  END IF;

  -- od tego miejsca bledy wracaja do klienta przekierowaniem
  IF p->>'response_type' IS DISTINCT FROM 'code' THEN
    blad := 'unsupported_response_type';
  ELSIF p->>'code_challenge' IS NULL OR p->>'code_challenge' !~ '^[A-Za-z0-9_-]{43,128}$'
        OR p->>'code_challenge_method' IS DISTINCT FROM 'S256' THEN
    blad := 'invalid_request';
  ELSIF p ? 'resource' AND rtrim(p->>'resource', '/') <> mcp.ustawienie('adres') || '/mcp' THEN
    blad := 'invalid_target';
  END IF;
  IF blad IS NOT NULL THEN
    RETURN mcp.pusta(302, ARRAY['Location', 'Cache-Control'], ARRAY[
      mcp.z_parametrami(powrot, jsonb_build_object('error', blad, 'state', p->>'state', 'iss', mcp.ustawienie('adres'))), 'no-store']);
  END IF;

  DELETE FROM mcp.oauth_zadania WHERE wazne_do < now();
  aid := mcp.losowy();
  INSERT INTO mcp.oauth_zadania (aid_hash, client_id, redirect_uri, challenge, state, scope, wazne_do)
  VALUES (mcp.skrot(aid), k.client_id, powrot, p->>'code_challenge', left(p->>'state', 1000), left(p->>'scope', 200),
          now() + interval '30 minutes');
  RETURN mcp.pusta(302, ARRAY['Location', 'Cache-Control'],
                   ARRAY[mcp.ustawienie('adres') || mcp.ustawienie('zgoda_url', '/oauth_zgoda') || '?aid=' || aid, 'no-store']);
END;
$fn$;

-- POST /oauth/token
CREATE OR REPLACE FUNCTION mcp.oauth_token(ah jsonb, abody text) RETURNS mcp.odpowiedz
    LANGUAGE plpgsql AS $fn$
DECLARE
  p jsonb;
  cid text;
  sekret text;
  basic text;
  k mcp.oauth_klienci%ROWTYPE;
  c mcp.oauth_kody%ROWTYPE;
  t mcp.oauth_tokeny%ROWTYPE;
  dostep text := mcp.losowy();
  odswiez text := mcp.losowy();
BEGIN
  BEGIN
    -- specyfikacja wymaga formularza; JSON przyjmujemy dla tolerancji wobec klientow
    p := CASE WHEN ltrim(coalesce(abody, '')) LIKE '{%' THEN abody::jsonb ELSE mcp.parametry(abody) END;
  EXCEPTION WHEN others THEN
    RETURN mcp.oauth_blad(400, 'invalid_request', 'Malformed request body');
  END;
  IF jsonb_typeof(p) <> 'object' THEN
    RETURN mcp.oauth_blad(400, 'invalid_request', 'Malformed request body');
  END IF;
  cid := p->>'client_id';
  sekret := p->>'client_secret';
  -- client_secret_basic: Authorization: Basic base64(urlenc(id):urlenc(sekret))
  basic := substring(ah->>'authorization' from '^[Bb]asic\s+([A-Za-z0-9+/=]+)$');
  IF basic IS NOT NULL THEN
    BEGIN
      basic := convert_from(decode(basic, 'base64'), 'UTF8');
      cid := mcp.url_dekoduj(split_part(basic, ':', 1));
      sekret := mcp.url_dekoduj(substr(basic, position(':' in basic) + 1));
    EXCEPTION WHEN others THEN
      RETURN mcp.oauth_blad(401, 'invalid_client', 'Malformed Basic credentials');
    END;
  END IF;

  SELECT * INTO k FROM mcp.oauth_klienci WHERE client_id = cid;
  IF k.client_id IS NULL OR (k.sekret_hash IS NOT NULL AND k.sekret_hash IS DISTINCT FROM mcp.skrot(sekret)) THEN
    RETURN mcp.oauth_blad(401, 'invalid_client', 'Unknown client or bad credentials');
  END IF;

  DELETE FROM mcp.oauth_kody WHERE wazny_do < now();
  DELETE FROM mcp.oauth_tokeny WHERE refresh_do < now();

  IF p->>'grant_type' = 'authorization_code' THEN
    DELETE FROM mcp.oauth_kody WHERE kod_hash = mcp.skrot(p->>'code') RETURNING * INTO c;   -- jednorazowy
    IF c.kod_hash IS NULL OR c.client_id <> k.client_id THEN
      RETURN mcp.oauth_blad(400, 'invalid_grant', 'Invalid or expired code');
    END IF;
    IF p ? 'redirect_uri' AND p->>'redirect_uri' <> c.redirect_uri THEN
      RETURN mcp.oauth_blad(400, 'invalid_grant', 'redirect_uri mismatch');
    END IF;
    IF p->>'code_verifier' IS NULL OR p->>'code_verifier' !~ '^[A-Za-z0-9._~-]{43,128}$'
       OR mcp.pkce_s256(p->>'code_verifier') <> c.challenge THEN
      RETURN mcp.oauth_blad(400, 'invalid_grant', 'PKCE verification failed');
    END IF;
    INSERT INTO mcp.oauth_tokeny (client_id, uzytkownik, scope, access_hash, access_do, refresh_hash, refresh_do)
    VALUES (k.client_id, c.uzytkownik, c.scope, mcp.skrot(dostep), now() + interval '1 hour',
            mcp.skrot(odswiez), now() + interval '90 days')
    RETURNING * INTO t;

  ELSIF p->>'grant_type' = 'refresh_token' THEN
    UPDATE mcp.oauth_tokeny
       SET access_hash = mcp.skrot(dostep), access_do = now() + interval '1 hour',
           refresh_hash = mcp.skrot(odswiez), refresh_do = now() + interval '90 days'
     WHERE refresh_hash = mcp.skrot(p->>'refresh_token') AND client_id = k.client_id AND refresh_do > now()
    RETURNING * INTO t;
    IF t.id IS NULL THEN
      RETURN mcp.oauth_blad(400, 'invalid_grant', 'Invalid or expired refresh token');
    END IF;

  ELSE
    RETURN mcp.oauth_blad(400, 'unsupported_grant_type', 'Use authorization_code or refresh_token');
  END IF;

  RETURN mcp.json(200, jsonb_strip_nulls(jsonb_build_object(
    'access_token', dostep,
    'token_type', 'Bearer',
    'expires_in', 3600,
    'refresh_token', odswiez,
    'scope', t.scope)), ARRAY['Pragma'], ARRAY['no-cache']);
END;
$fn$;

-- POST /oauth/revoke (RFC 7009): zawsze 200
CREATE OR REPLACE FUNCTION mcp.oauth_uniewaznij(abody text) RETURNS mcp.odpowiedz
    LANGUAGE plpgsql AS $fn$
DECLARE
  p jsonb := mcp.parametry(abody);
  s text := mcp.skrot(p->>'token');
BEGIN
  IF p->>'token' IS NOT NULL THEN
    DELETE FROM mcp.oauth_tokeny WHERE access_hash = s OR refresh_hash = s;
  END IF;
  RETURN mcp.pusta(200, ARRAY['Cache-Control'], ARRAY['no-store']);
END;
$fn$;

-- rozdzielnik /.well-known/* i /oauth/* (woła mcp.http)
CREATE OR REPLACE FUNCTION mcp.oauth_http(amethod text, apath text, aquery text, ah jsonb, abody text, aip text)
RETURNS mcp.odpowiedz
    LANGUAGE plpgsql AS $fn$
DECLARE
  start timestamptz := clock_timestamp();
  r mcp.odpowiedz;
  cors text[] := ARRAY['Access-Control-Allow-Origin', 'Access-Control-Allow-Headers'];
  cors_w text[] := ARRAY['*', 'Content-Type, Authorization, Mcp-Protocol-Version'];
BEGIN
  IF mcp.ustawienie('adres') = '' THEN
    RETURN mcp.oauth_blad(500, 'server_error', 'mcp.ustawienia.adres is not set');
  END IF;

  IF amethod = 'OPTIONS' THEN
    RETURN mcp.pusta(204, cors || ARRAY['Access-Control-Allow-Methods', 'Access-Control-Max-Age'],
                          cors_w || ARRAY['GET, POST, OPTIONS', '600']);
  END IF;

  IF amethod = 'GET' AND apath LIKE '/.well-known/oauth-protected-resource%' THEN
    r := mcp.json(200, mcp.oauth_metadane_zasobu(), cors, cors_w);
  ELSIF amethod = 'GET' AND (apath LIKE '/.well-known/oauth-authorization-server%' OR apath LIKE '/.well-known/openid-configuration%') THEN
    r := mcp.json(200, mcp.oauth_metadane_serwera(), cors, cors_w);
  ELSIF amethod = 'POST' AND apath = '/oauth/register' THEN
    r := mcp.oauth_rejestracja(abody, aip);
    r.header_names := r.header_names || cors; r.header_values := r.header_values || cors_w;
  ELSIF amethod = 'GET' AND apath = '/oauth/authorize' THEN
    r := mcp.oauth_autoryzuj(aquery);
  ELSIF amethod = 'POST' AND apath = '/oauth/token' THEN
    r := mcp.oauth_token(ah, abody);
    r.header_names := r.header_names || cors; r.header_values := r.header_values || cors_w;
  ELSIF amethod = 'POST' AND apath = '/oauth/revoke' THEN
    r := mcp.oauth_uniewaznij(abody);
  ELSE
    r := mcp.json(404, jsonb_build_object('error', 'not_found'));
  END IF;

  PERFORM mcp.loguj(aip, amethod || ' ' || left(apath, 50), NULL, NULL,
                    CASE WHEN r.status < 400 THEN 'ok' ELSE 'blad' END,
                    CASE WHEN r.status >= 400 THEN left(r.body, 300) END, start);
  RETURN r;
END;
$fn$;

-- ---------------------------------------------------------------------------
-- UPRAWNIENIA
-- ---------------------------------------------------------------------------
GRANT SELECT, INSERT, UPDATE, DELETE ON mcp.oauth_klienci, mcp.oauth_zadania, mcp.oauth_kody, mcp.oauth_tokeny TO :"role";
GRANT USAGE ON SEQUENCE mcp.oauth_tokeny_id_seq TO :"role";
GRANT EXECUTE ON ALL FUNCTIONS IN SCHEMA mcp TO :"role";

-- kontrola PKCE na wektorze z RFC 7636 (dodatek B)
SELECT 'mcp_oauth: PKCE ' || CASE WHEN mcp.pkce_s256('dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk')
                                      = 'E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM' THEN 'OK' ELSE 'BLAD' END
       || ', url: ' || CASE WHEN mcp.parametry('a=1&b=x%20y+z&c=%C5%BC')::text = '{"a": "1", "b": "x y z", "c": "ż"}' THEN 'OK' ELSE 'BLAD' END
       AS kontrola;
