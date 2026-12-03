package pl.woolflan.dbpages;

import java.io.ByteArrayOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.nio.charset.StandardCharsets;
import java.sql.Array;
import java.sql.Connection;
import java.sql.PreparedStatement;
import java.sql.ResultSet;
import java.sql.SQLException;
import java.sql.Statement;
import java.util.ArrayList;
import java.util.Enumeration;
import java.util.List;
import java.util.Locale;

import javax.naming.InitialContext;
import javax.servlet.ServletException;
import javax.servlet.http.HttpServlet;
import javax.servlet.http.HttpServletRequest;
import javax.servlet.http.HttpServletResponse;
import javax.sql.DataSource;

/**
 * DBPages HTTP bridge: hands a raw HTTP request to one PL/pgSQL function and
 * writes back whatever it returns. Knows nothing about MCP, OAuth or the site:
 * every decision (routing, status, headers, body) is made in the database.
 *
 * DBPages itself can only bind query/form parameters to function arguments, so
 * it cannot serve JSON-RPC bodies, Bearer tokens or custom status codes. This
 * servlet fills exactly that gap and nothing more.
 *
 * Function contract (see sql/mcp_core.sql, mcp.http):
 *   fn(amethod text, apath text, aquery text,
 *      aheader_names text[], aheader_values text[], abody text, aip text)
 *   RETURNS TABLE(status int, content_type text,
 *                 header_names text[], header_values text[], body text)
 *
 * init-params (all optional):
 *   datasource  JNDI name of the pool          (default java:comp/env/db)
 *   function    schema.function to call        (default mcp.http)
 *   maxBody     request body limit, bytes      (default 1048576)
 *   timeoutMs   statement_timeout per request  (default 15000)
 *
 * Compiled with --release 8 against javax.servlet 3.x: runs on Tomcat 8.5/9
 * and any Java 8+. Tomcat 10+ (jakarta.servlet) needs a rebuild with renamed imports.
 */
public class HttpBridge extends HttpServlet {

    private static final long serialVersionUID = 1L;

    private transient DataSource dataSource;   // servlets are never serialized here
    private String callSql;
    private int maxBody;
    private int timeoutMs;

    @Override
    public void init() throws ServletException {
        String jndi = param("datasource", "java:comp/env/db");
        String function = param("function", "mcp.http");
        // the name is spliced into SQL text, so allow only a plain schema.function
        if (!function.matches("[a-z_][a-z0-9_]*\\.[a-z_][a-z0-9_]*")) {
            throw new ServletException("HttpBridge: invalid function name: " + function);
        }
        maxBody = Integer.parseInt(param("maxBody", "1048576"));
        timeoutMs = Integer.parseInt(param("timeoutMs", "15000"));
        callSql = "SELECT status, content_type, header_names, header_values, body FROM "
                + function + "(?, ?, ?, ?, ?, ?, ?)";
        try {
            dataSource = (DataSource) new InitialContext().lookup(jndi);
        } catch (Exception e) {
            throw new ServletException("HttpBridge: DataSource not found: " + jndi, e);
        }
    }

    private String param(String name, String def) {
        String v = getInitParameter(name);
        return v == null || v.trim().isEmpty() ? def : v.trim();
    }

    @Override
    protected void service(HttpServletRequest req, HttpServletResponse resp) throws IOException {
        byte[] raw = readBody(req.getInputStream());
        if (raw == null) {
            // reszta tresci nie zostala przeczytana: zamknij polaczenie zamiast zostawiac je w keep-alive
            resp.setHeader("Connection", "close");
            plain(resp, 413, "Request body too large");
            return;
        }

        List<String> names = new ArrayList<String>();
        List<String> values = new ArrayList<String>();
        for (Enumeration<String> en = req.getHeaderNames(); en.hasMoreElements();) {
            String name = en.nextElement().toLowerCase(Locale.ROOT);
            if (name.equals("cookie")) continue;   // never needed here, never forwarded
            for (Enumeration<String> ev = req.getHeaders(name); ev.hasMoreElements();) {
                names.add(name);
                values.add(ev.nextElement());
            }
        }

        String path = req.getRequestURI().substring(req.getContextPath().length());

        Connection c = null;
        try {
            c = dataSource.getConnection();
            c.setAutoCommit(false);
            try (Statement s = c.createStatement()) {
                s.execute("SET LOCAL statement_timeout = " + timeoutMs);
            }
            int status;
            String contentType;
            String[] outNames;
            String[] outValues;
            String body;
            try (PreparedStatement ps = c.prepareStatement(callSql)) {
                ps.setString(1, req.getMethod());
                ps.setString(2, path);
                ps.setString(3, req.getQueryString());
                ps.setArray(4, c.createArrayOf("text", names.toArray(new String[0])));
                ps.setArray(5, c.createArrayOf("text", values.toArray(new String[0])));
                ps.setString(6, new String(raw, StandardCharsets.UTF_8));
                ps.setString(7, req.getRemoteAddr());
                try (ResultSet rs = ps.executeQuery()) {
                    if (!rs.next()) throw new SQLException("bridge function returned no row");
                    status = rs.getInt(1);
                    contentType = rs.getString(2);
                    outNames = textArray(rs.getArray(3));
                    outValues = textArray(rs.getArray(4));
                    body = rs.getString(5);
                }
            }
            c.commit();

            resp.setStatus(status);
            for (int i = 0; i < outNames.length && i < outValues.length; i++) {
                if (outNames[i] != null && outValues[i] != null) resp.addHeader(outNames[i], outValues[i]);
            }
            if (body != null) {
                byte[] out = body.getBytes(StandardCharsets.UTF_8);
                resp.setContentType(contentType != null ? contentType : "application/json; charset=UTF-8");
                resp.setContentLength(out.length);
                resp.getOutputStream().write(out);
            }
        } catch (SQLException e) {
            if (c != null) {
                try { c.rollback(); } catch (SQLException ignore) { }
            }
            log("HttpBridge: " + req.getMethod() + " " + path + " failed", e);
            if (!resp.isCommitted()) {
                resp.reset();
                plain(resp, 500, "Internal error");
            }
        } finally {
            if (c != null) {
                // the pool is shared with DBPages: hand the connection back as we found it
                try { c.setAutoCommit(true); } catch (SQLException ignore) { }
                try { c.close(); } catch (SQLException ignore) { }
            }
        }
    }

    /** Reads the whole body, or returns null when it exceeds maxBody. */
    private byte[] readBody(InputStream in) throws IOException {
        ByteArrayOutputStream buf = new ByteArrayOutputStream();
        byte[] chunk = new byte[8192];
        int n;
        while ((n = in.read(chunk)) != -1) {
            if (buf.size() + n > maxBody) return null;
            buf.write(chunk, 0, n);
        }
        return buf.toByteArray();
    }

    private static String[] textArray(Array a) throws SQLException {
        if (a == null) return new String[0];
        Object[] o = (Object[]) a.getArray();
        String[] s = new String[o.length];
        for (int i = 0; i < o.length; i++) s[i] = o[i] == null ? null : o[i].toString();
        return s;
    }

    private static void plain(HttpServletResponse resp, int status, String text) throws IOException {
        byte[] out = text.getBytes(StandardCharsets.UTF_8);
        resp.setStatus(status);
        resp.setContentType("text/plain; charset=UTF-8");
        resp.setContentLength(out.length);
        resp.getOutputStream().write(out);
    }
}
