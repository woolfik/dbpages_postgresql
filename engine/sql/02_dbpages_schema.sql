--
-- DBPages core engine schema (PostgreSQL port of the DBPages engine schema)
-- Contains only schema "dbpages": tables + functions. No application (public) code.
--

SET statement_timeout = 0;
SET lock_timeout = 0;
SET idle_in_transaction_session_timeout = 0;
SET transaction_timeout = 0;
SET client_encoding = 'UTF8';
SET standard_conforming_strings = on;
SELECT pg_catalog.set_config('search_path', '', false);
SET check_function_bodies = false;
SET xmloption = content;
SET client_min_messages = warning;
SET row_security = off;

--
-- Name: dbpages; Type: SCHEMA; Schema: -; Owner: -
--

CREATE SCHEMA dbpages;


--
-- Name: SCHEMA dbpages; Type: COMMENT; Schema: -; Owner: -
--

COMMENT ON SCHEMA dbpages IS 'standard public schema';



--
-- Name: http_content; Type: TABLE; Schema: dbpages; Owner: -
--

CREATE TABLE dbpages.http_content (
    spid integer DEFAULT 0 NOT NULL,
    sequence integer DEFAULT 0 NOT NULL,
    content character varying(8000) DEFAULT NULL::character varying
);
ALTER TABLE ONLY dbpages.http_content ALTER COLUMN spid SET STATISTICS 0;
ALTER TABLE ONLY dbpages.http_content ALTER COLUMN sequence SET STATISTICS 0;
ALTER TABLE ONLY dbpages.http_content ALTER COLUMN content SET STATISTICS 0;


--
-- Name: http_docs; Type: TABLE; Schema: dbpages; Owner: -
--

CREATE TABLE dbpages.http_docs (
    name character varying(250) NOT NULL,
    mime_type character varying(128) NOT NULL,
    doc_size double precision NOT NULL,
    last_updated timestamp(6) without time zone NOT NULL,
    content oid
);
ALTER TABLE ONLY dbpages.http_docs ALTER COLUMN name SET STATISTICS 0;
ALTER TABLE ONLY dbpages.http_docs ALTER COLUMN mime_type SET STATISTICS 0;
ALTER TABLE ONLY dbpages.http_docs ALTER COLUMN doc_size SET STATISTICS 0;
ALTER TABLE ONLY dbpages.http_docs ALTER COLUMN last_updated SET STATISTICS 0;
ALTER TABLE ONLY dbpages.http_docs ALTER COLUMN content SET STATISTICS 0;


--
-- Name: http_mail; Type: TABLE; Schema: dbpages; Owner: -
--

CREATE TABLE dbpages.http_mail (
    nmal integer NOT NULL,
    recipient character varying(4000) NOT NULL,
    message text,
    subject character varying(1000) DEFAULT NULL::character varying,
    created timestamp(6) without time zone DEFAULT NULL::timestamp without time zone,
    updated timestamp(6) without time zone DEFAULT NULL::timestamp without time zone,
    state character(1) DEFAULT 'N'::bpchar
);
ALTER TABLE ONLY dbpages.http_mail ALTER COLUMN nmal SET STATISTICS 0;
ALTER TABLE ONLY dbpages.http_mail ALTER COLUMN recipient SET STATISTICS 0;
ALTER TABLE ONLY dbpages.http_mail ALTER COLUMN message SET STATISTICS 0;
ALTER TABLE ONLY dbpages.http_mail ALTER COLUMN subject SET STATISTICS 0;
ALTER TABLE ONLY dbpages.http_mail ALTER COLUMN created SET STATISTICS 0;
ALTER TABLE ONLY dbpages.http_mail ALTER COLUMN updated SET STATISTICS 0;
ALTER TABLE ONLY dbpages.http_mail ALTER COLUMN state SET STATISTICS 0;


--
-- Name: http_ssid; Type: TABLE; Schema: dbpages; Owner: -
--

CREATE TABLE dbpages.http_ssid (
    spid integer DEFAULT 0 NOT NULL,
    ssid character varying(255) DEFAULT NULL::character varying,
    remote_addr character varying(255) DEFAULT NULL::character varying,
    remote_user character varying(255) DEFAULT NULL::character varying,
    server_name character varying(255) DEFAULT NULL::character varying,
    server_port character varying(255) DEFAULT NULL::character varying,
    script_name character varying(255) DEFAULT NULL::character varying,
    path_info character varying(255) DEFAULT NULL::character varying,
    query_string character varying(4000) DEFAULT NULL::character varying,
    http_user_agent character varying(1000) DEFAULT NULL::character varying,
    request_iana_charset character varying(255) DEFAULT NULL::character varying,
    redirect_url character varying(8000) DEFAULT NULL::character varying,
    nmal integer,
    content_type character varying(100) DEFAULT NULL::character varying
);
ALTER TABLE ONLY dbpages.http_ssid ALTER COLUMN spid SET STATISTICS 0;
ALTER TABLE ONLY dbpages.http_ssid ALTER COLUMN ssid SET STATISTICS 0;
ALTER TABLE ONLY dbpages.http_ssid ALTER COLUMN remote_addr SET STATISTICS 0;
ALTER TABLE ONLY dbpages.http_ssid ALTER COLUMN remote_user SET STATISTICS 0;
ALTER TABLE ONLY dbpages.http_ssid ALTER COLUMN server_name SET STATISTICS 0;
ALTER TABLE ONLY dbpages.http_ssid ALTER COLUMN server_port SET STATISTICS 0;
ALTER TABLE ONLY dbpages.http_ssid ALTER COLUMN script_name SET STATISTICS 0;
ALTER TABLE ONLY dbpages.http_ssid ALTER COLUMN path_info SET STATISTICS 0;
ALTER TABLE ONLY dbpages.http_ssid ALTER COLUMN query_string SET STATISTICS 0;
ALTER TABLE ONLY dbpages.http_ssid ALTER COLUMN http_user_agent SET STATISTICS 0;
ALTER TABLE ONLY dbpages.http_ssid ALTER COLUMN request_iana_charset SET STATISTICS 0;
ALTER TABLE ONLY dbpages.http_ssid ALTER COLUMN redirect_url SET STATISTICS 0;
ALTER TABLE ONLY dbpages.http_ssid ALTER COLUMN nmal SET STATISTICS 0;


--
-- Name: http_mail_state_i; Type: INDEX; Schema: dbpages; Owner: -
--

CREATE INDEX http_mail_state_i ON dbpages.http_mail USING btree (state);


-- Name: clear(); Type: FUNCTION; Schema: dbpages; Owner: -
--

CREATE FUNCTION dbpages.clear() RETURNS boolean
    LANGUAGE plpgsql
    AS $$
begin
  delete from dbpages.http_content where spid = (SELECT pg_backend_pid());
  RETURN TRUE;
end
$$;


--
-- Name: delete_file(character varying); Type: FUNCTION; Schema: dbpages; Owner: -
--

CREATE FUNCTION dbpages.delete_file(pname character varying) RETURNS boolean
    LANGUAGE plpgsql
    AS $$
declare
wynik BOOLEAN;
begin
  delete from dbpages.http_docs where name = pname;
  wynik = dbpages.redirect_url('dbpages.home#http_docs');
  return true;
end;
$$;


--
-- Name: f_anchor(character varying, character varying, character varying, character varying); Type: FUNCTION; Schema: dbpages; Owner: -
--

CREATE FUNCTION dbpages.f_anchor(curl character varying, ctext character varying, cname character varying, cattributes character varying) RETURNS character varying
    LANGUAGE plpgsql
    AS $$
BEGIN
  RETURN
    '<a' ||
      case when upper(substring(cname, 1, 3)) = 'ID=' then ' ' || cname when cname is not null then ' NAME="' || cname || '"' else '' end ||
      case when cattributes is not null then ' ' || cattributes else '' end ||
      case when curl is not null then ' href="' || replace(curl, '&', '&amp;') || '"' else '' end || '>' ||
      coalesce(ctext, '') || '</a>';
END;
$$;


--
-- Name: f_bodyclose(); Type: FUNCTION; Schema: dbpages; Owner: -
--

CREATE FUNCTION dbpages.f_bodyclose() RETURNS character varying
    LANGUAGE plpgsql
    AS $$
BEGIN
  RETURN '</body>';
END;
$$;


--
-- Name: f_bodyopen(character varying, character varying); Type: FUNCTION; Schema: dbpages; Owner: -
--

CREATE FUNCTION dbpages.f_bodyopen(background character varying, value character varying) RETURNS character varying
    LANGUAGE plpgsql
    AS $$
BEGIN
  RETURN
    '<body' ||
      case when background is null then '' else ' background="' || background || '"' end ||
      case when value is null then '' else ' ' || value end ||
    '>';
END;
$$;


--
-- Name: f_formSelectOpen(character varying, character varying, character varying, character varying); Type: FUNCTION; Schema: dbpages; Owner: -
--

CREATE FUNCTION dbpages."f_formSelectOpen"(cname character varying, cprompt character varying, nsize character varying, cattributes character varying) RETURNS character varying
    LANGUAGE plpgsql
    AS $$
BEGIN
  RETURN 
    CONCAT(
      coalesce(cprompt, '<select'),
      case when upper(substring(cname, 1, 3)) = 'ID=' then concat(' ',cname) when cname is not null then concat(' NAME="', cname, '"') else '' end,
      case when nsize is not null then concat(' size="', nsize, '"') else '' end,
      case when cattributes is not null then concat(' ', cattributes) else '' end,
      '>'
    );
END;
$$;


--
-- Name: f_formcheckbox(character varying, character varying, character varying, character varying); Type: FUNCTION; Schema: dbpages; Owner: -
--

CREATE FUNCTION dbpages.f_formcheckbox(cname character varying, cvalue character varying, cchecked character varying, cattributes character varying) RETURNS character varying
    LANGUAGE plpgsql
    AS $$
BEGIN
  RETURN 
    CONCAT(
      '<input type="checkbox"',
      case when upper(substring(cname, 1, 3)) = 'ID=' then concat(' ', cname) when cname is not null then concat(' NAME="', cname, '"') else '' end,
      case when cchecked is not null then ' checked="checked"' else '' end,
      concat(' value="', cvalue, '" '),
      case when cattributes is not null then concat(' ', cattributes) else '' end +'>'
    );
END;
$$;


--
-- Name: f_formclose(); Type: FUNCTION; Schema: dbpages; Owner: -
--

CREATE FUNCTION dbpages.f_formclose() RETURNS character varying
    LANGUAGE plpgsql
    AS $$
BEGIN
  RETURN '</form>';  
END;
$$;


--
-- Name: f_formfile(character varying, character varying, character varying); Type: FUNCTION; Schema: dbpages; Owner: -
--

CREATE FUNCTION dbpages.f_formfile(cname character varying, accept character varying, cattributes character varying) RETURNS character varying
    LANGUAGE plpgsql
    AS $$
BEGIN
  RETURN 
     '<input type="file"' ||
      case when upper(substring(cname, 1, 3)) = 'ID=' then ' ' || cname  when cname is not null then ' NAME="' || cname  || '"'  else '' end ||
      case when cattributes is not null then ' ' || cattributes else '' end || '>';
END;
$$;


--
-- Name: f_formhidden(character varying, character varying); Type: FUNCTION; Schema: dbpages; Owner: -
--

CREATE FUNCTION dbpages.f_formhidden(cname character varying, cvalue character varying) RETURNS character varying
    LANGUAGE plpgsql
    AS $$
BEGIN
  RETURN 
    '<INPUT TYPE="hidden" ' ||
      case when upper(substring(cname, 1, 3)) = 'ID=' then ' ' || cname when cname is not null then ' NAME="' || cname || '"' end ||
      case when cvalue is not null then ' VALUE="' || cvalue || '"' else '' end ||
    '>';
END;
$$;


--
-- Name: f_formopen(character varying, character varying, character varying, character varying, character varying); Type: FUNCTION; Schema: dbpages; Owner: -
--

CREATE FUNCTION dbpages.f_formopen(caction character varying, cmethod character varying, ctarget character varying, cenctype character varying, cattributes character varying) RETURNS character varying
    LANGUAGE plpgsql
    AS $$
BEGIN
  RETURN 
     '<form action="' || caction || '" method="' || cmethod || '"' ||
      case when ctarget is not null then ' target="' || ctarget || '"' else '' end ||
      case when cenctype is not null then ' enctype="' || cenctype || '"' else '' end ||
      case when cattributes is not null then ' ' || cattributes else '' end || '>';
END;
$$;


--
-- Name: f_formpassword(character varying, character varying, character varying, character varying, character varying); Type: FUNCTION; Schema: dbpages; Owner: -
--

CREATE FUNCTION dbpages.f_formpassword(cname character varying, csize character varying, cmaxlength character varying, cvalue character varying, cattributes character varying) RETURNS character varying
    LANGUAGE plpgsql
    AS $$
BEGIN
  RETURN 
    CONCAT(
      '<INPUT TYPE="password" ',
      case when upper(substring(cname, 1, 3)) = 'ID=' then concat(' ', cname) when cname is not null then concat(' NAME="', cname, '"') end,
      case when csize is not null then concat(' SIZE="', csize, '"') else '' end,
      case when cmaxlength is not null then concat(' MAXLENGTH="', cmaxlength, '"') else '' end,
      case when cvalue is not null then concat(' VALUE="', cvalue, '"') else '' end,
      case when cattributes is not null then concat(' ', cattributes) else '' end,
      '>'
    );
END;
$$;


--
-- Name: f_formradio(character varying, character varying, character varying, character varying); Type: FUNCTION; Schema: dbpages; Owner: -
--

CREATE FUNCTION dbpages.f_formradio(cname character varying, cvalue character varying, cchecked character varying, cattributes character varying) RETURNS character varying
    LANGUAGE plpgsql
    AS $$
BEGIN
  RETURN 
    CONCAT(
      '<input type="radio"',
      case when upper(substring(cname, 1, 3)) = 'ID=' then concat(' ', cname) when cname is not null then concat(' NAME="', cname, '"') else '' end,
      case when cchecked is not null then ' checked="checked"' else '' end,
      concat(' value="', cvalue, '" '),
      case when cattributes is not null then concat(' ', cattributes) else '' end,
      '>'
    );
END;
$$;


--
-- Name: f_formreset(character varying, character varying, character varying); Type: FUNCTION; Schema: dbpages; Owner: -
--

CREATE FUNCTION dbpages.f_formreset(cname character varying, value character varying, cattributes character varying) RETURNS character varying
    LANGUAGE plpgsql
    AS $$
BEGIN
  RETURN 
    CONCAT(
      '<input type="reset"',
      case when upper(substring(cname, 1, 3)) = 'ID=' then concat(' ', cname) when cname is not null then concat(' NAME="', cname, '"') else '' end,
      case when value is not null then concat(' value="', value, '"') else '' end,
      case when cattributes is not null then concat(' ', cattributes) else '' end,
      '>'
    );
END;
$$;


--
-- Name: f_formselectclose(); Type: FUNCTION; Schema: dbpages; Owner: -
--

CREATE FUNCTION dbpages.f_formselectclose() RETURNS character varying
    LANGUAGE plpgsql
    AS $$
BEGIN
  RETURN '</select>';
END;
$$;


--
-- Name: f_formselectoption(character varying, character varying, character varying); Type: FUNCTION; Schema: dbpages; Owner: -
--

CREATE FUNCTION dbpages.f_formselectoption(cvalue character varying, cselected character varying, cattributes character varying) RETURNS character varying
    LANGUAGE plpgsql
    AS $$
BEGIN
  RETURN 
    CONCAT(
      '<option',
      case when cselected is not null then concat(' ', cselected) else '' end,
      case when cattributes is not null then concat(' ', cattributes) else '' end,
      '>',
      cvalue, 
      '</option>'
    );
END;
$$;


--
-- Name: f_formsubmit(character varying, character varying, character varying); Type: FUNCTION; Schema: dbpages; Owner: -
--

CREATE FUNCTION dbpages.f_formsubmit(cname character varying, value character varying, cattributes character varying) RETURNS character varying
    LANGUAGE plpgsql
    AS $$
BEGIN
  RETURN 
     '<input type="submit"' ||
      case when upper(substring(cname, 1, 3)) = 'ID=' then  ' ' ||  cname when cname is not null then ' id="' || cname || '"' else '' end ||
      case when value is not null then ' value="' || value || '"' else '' end ||
      case when cattributes is not null then ' ' || cattributes else '' end ||
      '>';
END;
$$;


--
-- Name: f_formtext(character varying, character varying, character varying, character varying, character varying); Type: FUNCTION; Schema: dbpages; Owner: -
--

CREATE FUNCTION dbpages.f_formtext(cname character varying, csize character varying, cmaxlength character varying, cvalue character varying, cattributes character varying) RETURNS character varying
    LANGUAGE plpgsql
    AS $$
BEGIN
  RETURN 
      '<INPUT TYPE="text"' ||
      case when upper(substring(cname, 1, 3)) = 'ID=' then ' ' || cname when cname is not null then ' NAME="' || cname || '"' else '' end ||
      case when csize is not null then ' SIZE="' || csize || '"' else '' end ||
      case when cmaxlength is not null then ' MAXLENGTH="' || cmaxlength || '"' else '' end ||
      case when cvalue is not null then ' VALUE="' || cvalue || '"' else '' end ||
      case when cattributes is not null then ' ' || cattributes else '' end ||
      '>';
END;
$$;


--
-- Name: f_formtextareaclose(); Type: FUNCTION; Schema: dbpages; Owner: -
--

CREATE FUNCTION dbpages.f_formtextareaclose() RETURNS character varying
    LANGUAGE plpgsql
    AS $$
BEGIN
  RETURN '</TEXTAREA>';
END;
$$;


--
-- Name: f_formtextareaopen(character varying, character varying, character varying, character varying, character varying); Type: FUNCTION; Schema: dbpages; Owner: -
--

CREATE FUNCTION dbpages.f_formtextareaopen(cname character varying, nrows character varying, ncolumns character varying, calign character varying, cattributes character varying) RETURNS character varying
    LANGUAGE plpgsql
    AS $$
BEGIN
  RETURN 
    CONCAT(
      '<TEXTAREA',
      case when upper(substring(cname, 1, 3)) = 'ID=' then concat(' ', cname) when cname is not null then concat(' NAME="', cname, '"') else '' end,
      concat(' ROWS=', nrows),
      concat(' COLS=', ncolumns),
      case when calign is not null then concat(' ALIGN="', calign, '"') else '' end,
      case when cattributes is not null then concat(' ', cattributes) else '' end,
    '>'
    );
END;
$$;


--
-- Name: f_headclose(); Type: FUNCTION; Schema: dbpages; Owner: -
--

CREATE FUNCTION dbpages.f_headclose() RETURNS character varying
    LANGUAGE plpgsql
    AS $$
BEGIN
  RETURN '</head>'; 
END;
$$;


--
-- Name: f_headopen(); Type: FUNCTION; Schema: dbpages; Owner: -
--

CREATE FUNCTION dbpages.f_headopen() RETURNS character varying
    LANGUAGE plpgsql
    AS $$
BEGIN
  RETURN '<head>'; 
END;
$$;


--
-- Name: f_htmlclose(); Type: FUNCTION; Schema: dbpages; Owner: -
--

CREATE FUNCTION dbpages.f_htmlclose() RETURNS character varying
    LANGUAGE plpgsql
    AS $$
BEGIN
  RETURN '</html>';
END;
$$;


--
-- Name: f_htmlopen(character varying); Type: FUNCTION; Schema: dbpages; Owner: -
--

CREATE FUNCTION dbpages.f_htmlopen(cattribute character varying) RETURNS character varying
    LANGUAGE plpgsql
    AS $$
BEGIN
  RETURN '<html' ||  
    case when cattribute is not null then ' ' || cattribute else '' end || '>';
END;
$$;


--
-- Name: f_link(character varying, character varying, character varying); Type: FUNCTION; Schema: dbpages; Owner: -
--

CREATE FUNCTION dbpages.f_link(crel character varying, ctype character varying, chref character varying) RETURNS character varying
    LANGUAGE plpgsql
    AS $$
BEGIN
  RETURN 
    CONCAT(
      '<link',
      case when crel is not null then concat(' rel="', crel, '"') else '' end,
      case when ctype is not null then concat(' type="', ctype, '"') else '' end,
      concat(' href="', chref, '"'), 
      '>'
    );
END;
$$;


--
-- Name: f_meta(character varying, character varying, character varying); Type: FUNCTION; Schema: dbpages; Owner: -
--

CREATE FUNCTION dbpages.f_meta(chttp_equiv character varying, cname character varying, ccontent character varying) RETURNS character varying
    LANGUAGE plpgsql
    AS $$
BEGIN
  RETURN 
      '<meta' ||
      case when chttp_equiv is not null then ' http-equiv="' || chttp_equiv || '"' else '' end ||
      case when cname is not null then ' name="' || cname || '"' else '' end ||
      ' content="' || ccontent || 
      '">';
END;
$$;


--
-- Name: f_title(character varying); Type: FUNCTION; Schema: dbpages; Owner: -
--

CREATE FUNCTION dbpages.f_title(title character varying) RETURNS character varying
    LANGUAGE plpgsql
    AS $$
BEGIN
  RETURN '<title>' || title || '</title>';
END;
$$;


--
-- Name: formemail(character varying, character varying, character varying, character varying, character varying); Type: FUNCTION; Schema: dbpages; Owner: -
--

CREATE FUNCTION dbpages.formemail(cname character varying, csize character varying, cmaxlength character varying, cvalue character varying, cattributes character varying) RETURNS character varying
    LANGUAGE plpgsql
    AS $$
BEGIN
  return
    concat(
    '<input type="email"',
      case when upper(substr(cname, 1, 3)) = 'id=' then concat(' ',cname) when cname is not null then concat(' name="',cname,'"') end,
      case when csize is not null then concat(' size="',csize,'"') end,
      case when cmaxlength is not null then concat(' maxlength="',cmaxlength,'"') end,
      case when cvalue is not null then concat(' value="',cvalue,'"') end,
      case when cattributes is not null then concat(' ',cattributes) end,
    '>');
END;
$$;


--
-- Name: get_cgi_env(character varying); Type: FUNCTION; Schema: dbpages; Owner: -
--

CREATE FUNCTION dbpages.get_cgi_env(name character varying) RETURNS character varying
    LANGUAGE plpgsql
    AS $$
DECLARE
  val VARCHAR(4000);
  aname VARCHAR;
BEGIN
  --
    aname = upper(name);
  SELECT
    case aname
         when 'REMOTE_ADDR' then REMOTE_ADDR
         when 'REMOTE_USER' then REMOTE_USER
         when 'SERVER_NAME' then SERVER_NAME
         when 'SERVER_PORT' then SERVER_PORT
         when 'SCRIPT_NAME' then SCRIPT_NAME
         when 'PATH_INFO' then PATH_INFO
         when 'QUERY_STRING' then QUERY_STRING
         when 'HTTP_USER_AGENT' then HTTP_USER_AGENT
         when 'REQUEST_IANA_CHARSET' then REQUEST_IANA_CHARSET
         when 'SESSION_ID' then ssid
         when 'DBPAGES' then '1.0.4-07'
         else ''
     end into val
    from dbpages.http_ssid
   where spid = pg_backend_pid();
  --
  return val;
END;
$$;


--
-- Name: getpage(); Type: FUNCTION; Schema: dbpages; Owner: -
--

CREATE FUNCTION dbpages.getpage(OUT anmal integer, OUT aredirect_url character varying, OUT apage text, OUT acontent_type character varying) RETURNS record
    LANGUAGE plpgsql
    AS $$
declare
  l_content varchar(4000);
  no_more_rows boolean = false;
  cur record;
  --continue handler for not found set no_more_rows = true;
begin
  select s.redirect_url, s.nmal, s.content_type 
    into aredirect_url, anmal, acontent_type
    from dbpages.http_ssid s
   where s.spid = pg_backend_pid();
--
  apage = '';
  for cur in (select s.content 
                from dbpages.http_content s
               where s.spid = pg_backend_pid() 
               order by s.sequence) loop
     apage = apage || coalesce(cur.content, '');
  end loop;
end;
$$;


--
-- Name: home(); Type: FUNCTION; Schema: dbpages; Owner: -
--

CREATE FUNCTION dbpages.home() RETURNS boolean
    LANGUAGE plpgsql
    AS $$
declare 
  cur_files record;
  c_routines information_schema.routines%rowtype;
  v BOOLEAN;
begin
  --
  v = (SELECT dbpages.p(dbpages.f_htmlopen(null) || dbpages.f_headopen()));
  v = (SELECT dbpages.p(dbpages.f_meta('content-type', null, 'text/html; charset=' || dbpages.get_cgi_env('REQUEST_IANA_CHARSET'))));
  v = (SELECT dbpages.p(dbpages.f_title('DB PAGES SYSTEM, Environment')));
  v = (SELECT dbpages.p(dbpages.f_headclose()));
  v = (SELECT dbpages.p(dbpages.f_bodyopen(null, null)));
  --
  v = (SELECT dbpages.p('<h1>DbPages version ' || dbpages.get_cgi_env('DBPAGES') || '</h1>'));
  v = (SELECT dbpages.p('<b>Page generated by DBPages System on PostgreSQL</b><br><br>'));
  v = (SELECT dbpages.p('Authors: <b>Piotr Różnicki, Andrzej Kałuża, Norbert Przybyła (PostgreSQL)</b>'));
  v = (SELECT dbpages.p('<h2>Short instruction</h2>'));
  v = (SELECT dbpages.p('Into Apache Tomcat 6.x lib folder put below jars:<br>'));
  v = (SELECT dbpages.p('- mysql-connector-java-5.1.7-bin.jar (or compatible)<br>'));
  v = (SELECT dbpages.p('- activation.jar<br>'));
  v = (SELECT dbpages.p('- commons-fileupload-1.2.1.jar<br>'));
  v = (SELECT dbpages.p('- commons-io-1.4.jar<br>'));
  v = (SELECT dbpages.p('- mail.jar<br>'));
  v = (SELECT dbpages.p('Call POSTGRE.SQL script.<br>'));
  v = (SELECT dbpages.p('Into Apache Tomcat 7.x webapps/%project%/WEB-INF/classes folder put all classes from dbpages.zip/build/classes<br>'));
  v = (SELECT dbpages.p('Configure files config.properties, context.xml and web.xml.'));
  --
  v = (SELECT dbpages.p('<h2>SYSTEM VARIABLES:</h2>'));
  v = (SELECT dbpages.print_cgi_env());
  --
  v = (SELECT dbpages.p(dbpages.f_anchor(null, null, 'http_docs', null)));
  v = (SELECT dbpages.p('<h2>Upload file to HTTP_DOCS table</h2>'));
  v = (SELECT dbpages.p(
    dbpages.f_formopen('public.process_upload', 'post', '', 'multipart/form-data', 'upload') ||
    dbpages.f_formfile('aname', null, null) ||
    dbpages.f_formsubmit('Send', 'Submit', null) ||
    dbpages.f_formclose()));
  v = (SELECT dbpages.p('<h2>Download files from HTTP_DOCS table</h2>'));
  v = (SELECT dbpages.p('<table border="1"><tr><th>Name</th><th>Mime type</th><th>Size</th><th>Updated</th><th>Action</th><th>Update name</th></tr>'));
  FOR cur_files IN select name, mime_type, doc_size, last_updated, content 
            from dbpages.http_docs 
                   order by name LOOP
    v = (SELECT dbpages.p(
      '<tr><td>' || dbpages.f_anchor('public.process_download?pname=' || cur_files.name, cur_files.name, null, null) || '</td><td>' || cur_files.mime_type ||
      '</td><td>'|| cur_files.doc_size || '</td><td>' || cur_files.last_updated || '</td><td>' ||
      dbpages.f_anchor('public.delete_file?pname=' || cur_files.name, 'Delete', null, null) || '</td>' ||
      dbpages.f_formopen('public.http_docs_update', 'post', null, null, null) || 
      '<td>'||
        dbpages.f_formhidden('aname', cur_files.name) ||
        dbpages.f_formtext('anewname', '50', '1000', cur_files.name, null) ||
        dbpages.f_formsubmit('Ok', 'Submit', null)||
      '</td>'||
      dbpages.f_formclose()||
      '</tr>'));
  end loop;
  v = (SELECT dbpages.p('</table>'));
  --
  v = (SELECT dbpages.p('<h2>HTTP Schema</h2>'));
  v = (SELECT dbpages.p('<table border="1"><tr><th>Type</th><th>Name</th></tr>'));
  FOR c_routines IN select routine_name, routine_type, routine_schema 
                  from information_schema.routines
                     where routine_schema = 'http' order by routine_name loop
    v = (SELECT dbpages.p('<tr><td>' || c_routines.routine_name || 
           '</td><td>' || c_routines.routine_schema || 
                 '.' || c_routines.routine_name || '</td></tr>'));
  END LOOP; 
  v = (SELECT dbpages.p('</table>'));
  v = (SELECT dbpages.p('<h2>Charset Test</h2>Polish chars: ąęćłńóżźĄĘĆŁŃÓŻŹ'));
  v = (SELECT dbpages.p(dbpages.f_bodyclose() || dbpages.f_htmlclose()));
  return true;
end;
$$;


--
-- Name: http_docs_update(character varying, character varying); Type: FUNCTION; Schema: dbpages; Owner: -
--

CREATE FUNCTION dbpages.http_docs_update(anewname character varying, aname character varying) RETURNS boolean
    LANGUAGE plpgsql
    AS $$
declare
 wynik BOOLEAN;
begin
  update dbpages.http_docs
     set name = anewname,
         last_updated = now()
   where name = aname;
  wynik = (SELECT dbpages.redirect_url('dbpages.home#http_docs'));
  return true;
end
$$;


--
-- Name: p(text); Type: FUNCTION; Schema: dbpages; Owner: -
--

CREATE FUNCTION dbpages.p(atext text) RETURNS boolean
    LANGUAGE plpgsql
    AS $$
declare
  i INTEGER = 1;
    vtext VARCHAR;
    l_sequence INTEGER;
begin
  vtext = atext;
  select coalesce(max(sequence), 0) +1 into l_sequence from dbpages.http_content where spid = pg_backend_pid();
  --
  while length(vtext) > 0 loop
    --
    insert into dbpages.http_content (spid, sequence, content)
    values (pg_backend_pid(), l_sequence, substr(vtext, 1, least(4000, length(vtext))) || Chr(10));
    --
    vtext = substr(vtext, 4001);
    l_sequence = l_sequence +1;
    --
  end loop;
  return  true;
end;
$$;


--
-- Name: print_cgi_env(); Type: FUNCTION; Schema: dbpages; Owner: -
--

CREATE FUNCTION dbpages.print_cgi_env() RETURNS boolean
    LANGUAGE plpgsql
    AS $$
declare
 v boolean;
begin
  v = (SELECT dbpages.p('REMOTE_ADDR = ' || (SELECT dbpages.get_cgi_env('REMOTE_ADDR')) || '<br>'));
  v = (SELECT dbpages.p('REMOTE_USER = ' || (SELECT dbpages.get_cgi_env('REMOTE_USER')) || '<br>'));
  v = (SELECT dbpages.p('SERVER_NAME = ' || (SELECT dbpages.get_cgi_env('SERVER_NAME')) || '<br>'));
  v = (SELECT dbpages.p('SERVER_PORT = ' || (SELECT dbpages.get_cgi_env('SERVER_PORT')) || '<br>'));
  v = (SELECT dbpages.p('SCRIPT_NAME = ' || (SELECT dbpages.get_cgi_env('SCRIPT_NAME')) || '<br>'));
  v = (SELECT dbpages.p('PATH_INFO = ' || (SELECT dbpages.get_cgi_env('PATH_INFO')) || '<br>'));
  v = (SELECT dbpages.p('QUERY_STRING = ' || coalesce((SELECT dbpages.get_cgi_env('QUERY_STRING')), '') || '<br>'));
  v = (SELECT dbpages.p('HTTP_USER_AGENT = ' || (SELECT dbpages.get_cgi_env('HTTP_USER_AGENT')) || '<br>'));
  v = (SELECT dbpages.p('REQUEST_IANA_CHARSET = ' || (SELECT dbpages.get_cgi_env('REQUEST_IANA_CHARSET')) || '<br>'));
  v = (SELECT dbpages.p('SESSION_ID = ' || (SELECT dbpages.get_cgi_env('SESSION_ID')) || '<br>'));
  v = (SELECT dbpages.p('DBPAGES = ' || (SELECT dbpages.get_cgi_env('DBPAGES')) || '<br>'));
  return true;
end;
$$;


--
-- Name: process_download(character varying); Type: FUNCTION; Schema: dbpages; Owner: -
--

CREATE FUNCTION dbpages.process_download(pname character varying, OUT pmime_type character varying, OUT pcontent oid) RETURNS record
    LANGUAGE plpgsql
    AS $$
begin
  select mime_type, content into pmime_type, pcontent 
   from dbpages.http_docs 
  where name = pname;
end;
$$;


--
-- Name: process_upload(character varying, character varying, numeric, oid); Type: FUNCTION; Schema: dbpages; Owner: -
--

CREATE FUNCTION dbpages.process_upload(pname character varying, pmime_type character varying, psize numeric, pcontent oid) RETURNS boolean
    LANGUAGE plpgsql
    AS $$
declare
wynik boolean;
begin
  insert into dbpages.http_docs(name, mime_type, doc_size, last_updated, content)
  values(pname, pmime_type, psize, now(), pcontent);
  --
  wynik = (SELECT dbpages.redirect_url('http.home#http_docs'));
  return true;
end;
$$;


--
-- Name: redirect_url(character varying); Type: FUNCTION; Schema: dbpages; Owner: -
--

CREATE FUNCTION dbpages.redirect_url(url character varying) RETURNS boolean
    LANGUAGE plpgsql
    AS $$
DECLARE
wynik BOOLEAN;
begin
  wynik = (SELECT dbpages.clear());
  update dbpages.http_ssid set redirect_url = url where spid = pg_backend_pid();
  return true;
end;
$$;


--
-- Name: reset(); Type: FUNCTION; Schema: dbpages; Owner: -
--

CREATE FUNCTION dbpages.reset() RETURNS boolean
    LANGUAGE plpgsql
    AS $$
begin
  RETURN TRUE;
end;
$$;


--
-- Name: send_mail(text, text, text); Type: FUNCTION; Schema: dbpages; Owner: -
--

CREATE FUNCTION dbpages.send_mail(vrecipient text, vsubject text, cmessage text) RETURNS boolean
    LANGUAGE plpgsql
    AS $$
declare
  l_nmal numeric;
begin
  select COALESCE(max(nmal), 0) +1 into l_nmal from dbpages.http_mail;
  --
  insert into dbpages.http_mail(nmal, recipient, subject, message, updated)
  values(l_nmal, vrecipient, vsubject, cmessage, current_date);
  --
  update dbpages.http_ssid set nmal = l_nmal where spid = pg_backend_pid();
  return true;
end;
$$;


--
-- Name: send_mail_unsended(); Type: FUNCTION; Schema: dbpages; Owner: -
--

CREATE FUNCTION dbpages.send_mail_unsended() RETURNS boolean
    LANGUAGE plpgsql
    AS $$
begin
  update dbpages.http_ssid set nmal = -1 where spid = pg_backend_pid();
  return true;
end;
$$;


--
-- Name: set_content_type(character varying); Type: FUNCTION; Schema: dbpages; Owner: -
--

CREATE FUNCTION dbpages.set_content_type(pcontent_type character varying) RETURNS boolean
    LANGUAGE plpgsql
    AS $$
begin
  update dbpages.http_ssid set content_type = pcontent_type where spid = pg_backend_pid();
  return true;
end;
$$;


--
-- Name: setssid(character varying, character varying, character varying, character varying, character varying, character varying, character varying, character varying, character varying, character varying); Type: FUNCTION; Schema: dbpages; Owner: -
--

CREATE FUNCTION dbpages.setssid(assid character varying, aremote_addr character varying, aremote_user character varying, aserver_name character varying, aserver_port character varying, ascript_name character varying, apath_info character varying, aquery_string character varying, ahttp_user_agent character varying, acharset character varying) RETURNS boolean
    LANGUAGE plpgsql
    AS $$
begin
  delete from dbpages.http_ssid where spid = pg_backend_pid();
  delete from dbpages.http_content where spid = pg_backend_pid();
  insert into dbpages.http_ssid (spid, ssid, remote_addr, remote_user, server_name, server_port, script_name, path_info, query_string, http_user_agent, request_iana_charset, content_type)
  values (pg_backend_pid(), assid, aremote_addr, aremote_user, aserver_name, aserver_port, ascript_name, apath_info, aquery_string, ahttp_user_agent, acharset, 'text/html');
  return true;
end;
$$;


