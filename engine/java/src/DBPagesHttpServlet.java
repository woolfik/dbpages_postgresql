import java.io.File;
import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStreamWriter;
import java.io.PrintWriter;
import java.io.Serializable;
import java.io.UnsupportedEncodingException;
import java.sql.Blob;
import java.sql.CallableStatement;
import java.sql.Connection;
import java.sql.PreparedStatement;
import java.sql.ResultSet;
import java.sql.SQLException;
import java.sql.Types;
import java.text.DateFormat;
import java.util.Date;
import java.util.Enumeration;
import java.util.Iterator;
import java.util.List;
import java.util.StringTokenizer;
import java.util.regex.Pattern;
import java.util.zip.GZIPOutputStream;

import javax.servlet.ServletConfig;
import javax.servlet.ServletException;
import javax.servlet.ServletOutputStream;
import javax.servlet.http.HttpServletRequest;
import javax.servlet.http.HttpServletResponse;

import org.apache.commons.fileupload.FileItem;
import org.apache.commons.fileupload.FileItemFactory;
import org.apache.commons.fileupload.disk.DiskFileItemFactory;
import org.apache.commons.fileupload.servlet.ServletFileUpload;

/**
 * Klasa podstawowa do servletów. Data utworzenia: (08-11-26 21:33:01) <BR>
 * 
 * @author: Piotr Różnicki
 * @author: Andrzej Kałuża
 */
public class DBPagesHttpServlet extends javax.servlet.http.HttpServlet
    implements Serializable {
  private static final long serialVersionUID = 1L;

  public static final String DEFAULT_REQUEST_PATH_SEPARATOR = "/";
  // The procedure name (from the URL) and the parameter names (from the request)
  // become part of the call text: only plain identifiers are accepted,
  // the procedure optionally qualified with a schema name.
  private static final Pattern PROCEDURE_NAME =
      Pattern.compile("[A-Za-z_][A-Za-z0-9_]{0,62}(\\.[A-Za-z_][A-Za-z0-9_]{0,62})?");
  private static final Pattern PARAMETER_NAME =
      Pattern.compile("[A-Za-z_][A-Za-z0-9_]{0,62}");
  private boolean debug = false;
  private boolean namedParams = true;
  protected Resources resources;
  private String packageName;
  private String startup;
  private String beforeSession;
  private String beforePage;
  private String afterPage;
  private String afterSession;
  private String uploadProcs;
  private String downloadProcs;
  private String connection;
  private String allowedProcedures;
  private String charset;
  private String host;
  private String user;
  private String passwd;
  private String from;

  public DBPagesHttpServlet() {
    super();
    debug("DBPagesHttpServlet - <init> servlet:" + this.getClass().getName());
  }

  /**
   * Metoda zwraca obiekt typu PrintWriter z zadaną stroną kodową. Dodatkowo,
   * gdy pozwala na to przeglądarka i specjalna zmienna konfiguracyjna, ciąg
   * wyjściowy jest komoresowany algorytmem GZIP (przyspiesza to przesyłanie
   * danych od serwera do przeglądarki po lączach modemowych).
   * <hr>
   * 
   * @return java.io.PrintWriter
   * @param servInfo
   * @throws UnsupportedEncodingException
   * @throws IOException
   */
  protected PrintWriter getWriter(HttpServletRequest request,
      HttpServletResponse response, boolean useGZIPCompress, String charset,
      String contentType) throws UnsupportedEncodingException, IOException {
    // klasa pośrednicząca pomiędzy serwletem a serwerem
    PrintWriter out = null;
    // odczyt naglówka odpowiedzialnego za zezwolenie kompresji danych
    String encodings = request.getHeader("Accept-Encoding");
    response.setContentType(contentType);
    // sprawdzenie warunków dostępności kompresji GZIP
    if ((null != encodings) && (encodings.indexOf("gzip") != -1) && (useGZIPCompress)) {
      out = new PrintWriter(new OutputStreamWriter(new GZIPOutputStream(response.getOutputStream()), charset));
      response.setHeader("Content-Encoding", "gzip");
    } else {
      out = new PrintWriter(new OutputStreamWriter(response.getOutputStream(), charset));
    }
    return out;
  }

  public void log(String tekst) {
    System.out.println(tekst);
  }

  public void debug(String text) {
    if (debug) {
      log("DEBUG:" + DateFormat.getDateTimeInstance().format(new Date()) + ":" + text);
    }
  }

  public String getReplyFilePath(String replyFilePath, String FileName) {
    return getServletContext().getRealPath(replyFilePath) + File.separator + FileName;
  }

  private boolean allowCallProcedure(String allowedProcs, String requestProcedure) {
    StringTokenizer st = new StringTokenizer(allowedProcs, ",;");
    while (st.hasMoreTokens()) {
      final String token = st.nextToken().trim();
      if (token.equals(requestProcedure) || requestProcedure.startsWith(token)) {
        return true;
      }
    }
    return false;
  }
  
  private final void serviceSetSession(Connection conn, HttpServletRequest request) throws Exception {
    debug("before:setssid");
    debug("request:ContextPath:" +request.getContextPath());
    debug("request:ServletPath:" +request.getServletPath());
    debug("request:QueryString:" +request.getQueryString());
    CallableStatement cstm = conn.prepareCall("{call "
        + (Utils.isEmpty(packageName) ? "" : packageName + ".")
        + "setssid(?,?,?,?,?,?,?,?,?,?)}");
    try {
      cstm.setString(1, request.getSession().getId());
      cstm.setString(2, request.getRemoteAddr());
      cstm.setString(3, request.getRemoteUser());
      cstm.setString(4, request.getServerName());
      cstm.setString(5, String.valueOf(request.getServerPort()));
      cstm.setString(6, request.getContextPath());
      cstm.setString(7, request.getServletPath());
      cstm.setString(8, request.getQueryString());
      cstm.setString(9, request.getHeader("User-Agent"));
      cstm.setString(10, charset);
      cstm.execute();
    }
    finally {
      cstm = null;
    }
    debug("after:setssid:");
  }

  private final void serviceUniversalCall(Connection conn, String procedure, String description) throws Exception {
    if (!Utils.isEmpty(procedure)) {
      debug("before:" +description +":" + procedure);
      CallableStatement cstm = conn.prepareCall("{call " + procedure + "()}");
      try {
        cstm.execute();
      }
      finally {
        cstm = null;
      }
      debug("after:" +description +":" + procedure);
    }
  }

  protected final void service(HttpServletRequest request, HttpServletResponse response) throws ServletException, IOException {
    debug("before:service");
    boolean hasParams = false;
    Connection conn = null;
    String error = "";
    PrintWriter out = null;
    try {
      String contentType = null;
      
      conn = resources.getConnection(connection);
      CallableStatement cstm = null;
      try {
        serviceUniversalCall(conn, beforeSession, "beforeSession");
        serviceSetSession(conn, request);
        serviceUniversalCall(conn, beforePage, "beforePage");
        
        String procedure = request.getServletPath().substring(1);
        if (Utils.isEmpty(procedure)) {
          procedure = startup;
        }
        debug("request-method:" + request.getMethod());
        debug("request-encoding:" + request.getCharacterEncoding());
        debug("procedure:" + procedure);
        StringBuffer proc = new StringBuffer("{call " + procedure + "(");
        if (procedure == null || !PROCEDURE_NAME.matcher(procedure).matches()) {
          error += "Invalid procedure name.";
        } else if (allowedProcedures.equals("*") || allowCallProcedure(allowedProcedures, procedure)) {
          if (allowCallProcedure(downloadProcs, procedure)) {
            debug("before:downloadProcs:" + proc.toString());
            try {
              proc.append("?, ?, ?)}");
              cstm = conn.prepareCall(proc.toString());
              cstm.setString(1, request.getParameter("pname"));
              cstm.registerOutParameter(2, Types.VARCHAR);
              cstm.registerOutParameter(3, Types.BLOB);
              cstm.executeUpdate();
              String mimeType = cstm.getString(2);
              response.setContentType(mimeType);
              response.setHeader("Content-disposition", "inline; filename=\"" + request.getParameter("pname") + "\"");
              Blob blob = cstm.getBlob(3);
              if (!cstm.wasNull()) {
                InputStream is = blob.getBinaryStream();
                ServletOutputStream os = response.getOutputStream();
                int c;
                while ((c = is.read()) != -1) {
                  os.write(c);
                }
                is.close();
                os.close();
              }
            } catch (Exception e) {
              e.printStackTrace();
              error += e.getMessage();
            }
            debug("after:downloadProcs:" + proc.toString());
          } else {
            if (allowCallProcedure(uploadProcs, procedure)) {
              debug("before:uploadProcs:" + proc.toString());
              boolean isMultipart = ServletFileUpload.isMultipartContent(request);
              if (isMultipart) {
                try {
                  FileItemFactory factory = new DiskFileItemFactory();
                  ServletFileUpload upload = new ServletFileUpload(factory);
                  List items = upload.parseRequest(request);
                  Iterator iter = items.iterator();
                  proc.append("?, ?, ?, ?)}");
                  debug("before-send:uploadProcs:" + proc.toString());
                  cstm = conn.prepareCall(proc.toString());
                  while (iter.hasNext()) {
                    FileItem item = (FileItem) iter.next();
                    if (!item.isFormField()) {
                      debug("uploadProcs:name" + item.getName());
                      debug("uploadProcs:content-type" + item.getContentType());
                      debug("uploadProcs:size" + item.getSize());
                      cstm.setString(1, item.getName());
                      cstm.setString(2, item.getContentType());
                      cstm.setLong(3, item.getSize());
                      cstm.setBinaryStream(4, item.getInputStream(), (int)item.getSize());
                      cstm.executeUpdate();
                    }
                  }
                } catch (Exception e) {
                  e.printStackTrace();
                  error += e.getMessage();
                }
              }
              debug("after:uploadProcs:" + proc.toString());
            } else {
              debug("before:userFunction:" + proc.toString());
              Enumeration names = request.getParameterNames();
              while (names.hasMoreElements()) {
                hasParams = true;
                String name = (String) names.nextElement();
                if (namedParams) {
                  if (!PARAMETER_NAME.matcher(name).matches()) {
                    throw new SQLException("Invalid parameter name.");
                  }
                  if ("Microsoft SQL Server".equals(conn.getMetaData().getDatabaseProductName())) 
                    proc.append("@" +name + " = ?" + ",");
                  else if ("PostgreSQL".equals(conn.getMetaData().getDatabaseProductName()))
                    proc.append(name + ":= ?" + ",");
                  else
                    proc.append(name + "=> ?" + ",");
                }
                else {
                  proc.append("?" + ",");
                }
              }
              if (hasParams)
                proc.setLength(proc.length() - 1);
              proc.append(")}");
              debug("before:userFunction:full-call:" + proc.toString());
              cstm = conn.prepareCall(proc.toString());
              names = request.getParameterNames();
              int i = 0;
              while (names.hasMoreElements()) {
                i++;
                String name = (String)names.nextElement();
                String[] values = request.getParameterValues(name);
                String value = null;
                if (values != null) {
                  for (String s : values) {
                    if (value != null) {
                      value = value +"," +s;
                    }
                    else
                      value = s;
                  }
                }
                else {
                  value = "";
                }
                debug("after:userFunction:before-codding:value:" + name + "=" + value);
                if (request.getCharacterEncoding() == null)
                  cstm.setString(i, new String(value.getBytes(response.getCharacterEncoding()), charset));
                else
                  cstm.setString(i, value);
                debug("after:userFunction:after-coddingvalue:" + name + "=" + value);
              }
              cstm.executeUpdate();
              debug("after:userFunction:" + proc.toString());
            }
            debug("before:getpage");
            cstm = conn.prepareCall("{call "
                + (Utils.isEmpty(packageName) ? "" : packageName + ".")
                + "getpage(?,?,?,?)}");
            cstm.registerOutParameter(1, Types.INTEGER);
            cstm.registerOutParameter(2, Types.VARCHAR);
            if ("PostgreSQL".equalsIgnoreCase(conn.getMetaData().getDatabaseProductName()))
              cstm.registerOutParameter(3, Types.VARCHAR);
            else
              cstm.registerOutParameter(3, Types.CLOB);
            cstm.registerOutParameter(4, Types.VARCHAR);
            cstm.executeUpdate();
            debug("after:getpage");
            int nmal = cstm.getInt(1);
            debug("nmal:" + nmal);
            String redirectUrl = cstm.getString(2);
            debug("redirect_url:\"" + redirectUrl + "\"");
            String content = null;
            content = cstm.getString(3);
            debug("content");
            String pageContentType = cstm.getString(4);
            debug("content_type:\"" + pageContentType + "\"");
            if (nmal != 0) {
              debug("before:sendMail");
              PreparedStatement pstm = null;
              ResultSet rs = null;
              if (nmal > 0) {
                pstm = conn.prepareStatement("SELECT NMAL, RECIPIENT, SUBJECT, MESSAGE FROM HTTP_MAIL WHERE NMAL >= ?");
                pstm.setInt(1, nmal);
              } else {
                pstm = conn.prepareStatement("SELECT NMAL, RECIPIENT, SUBJECT, MESSAGE FROM HTTP_MAIL WHERE STATE = ?");
                pstm.setString(1, "N");
              }
              rs = pstm.executeQuery();
              if (rs.next()) {
                PreparedStatement state = conn.prepareCall("UPDATE HTTP_MAIL SET STATE = ? WHERE NMAL = ?");
                while (!rs.isAfterLast()) {
                  state.setInt(2, rs.getInt("NMAL"));
                  if (resources.sendMail(host, user, passwd, from, 
                      rs.getString("RECIPIENT"), 
                      rs.getString("SUBJECT"), 
                      rs.getString("MESSAGE"))) {
                    state.setString(1, "S");
                  } else {
                    state.setString(1, "E");
                  }
                  state.execute();
                  rs.next();
                }
              }
              debug("after:sendMail");
            }
            debug("before:response");
            if (!Utils.isEmpty(redirectUrl))
              response.sendRedirect(redirectUrl);
            else {
              String result = content;
              contentType = pageContentType;
              debug("response:contentType:" +contentType);
              if (result != null && result.startsWith("<?xml")) {
                contentType = "text/xml";
              }
              debug("response:contentType:result:" +contentType);
              out = getWriter(request, response, false, charset, contentType);
              out.print(result);
            }
            debug("after:response");
          }
          
          serviceUniversalCall(conn, afterPage, "afterPage");
          serviceUniversalCall(conn, afterSession, "afterSession");
        } else {
          error += "Procedure " + procedure + " not allowed.";
        }
      } catch (SQLException err) {
        error += err.getClass().getName() +":" +err.getMessage();
      } finally {
        Resources.closeSQLStatement(cstm);
      }
    } catch (Exception e) {
      error += e.getClass().getName() +":" +e.getMessage();
    } finally {
      Resources.closeSQLConnection(conn);
      if (!Utils.isEmpty(error)) {
        debug(error);
        response.sendError(500, "DBPAGES SYSTEM ERROR:" + error.replaceAll("\n", " "));
        System.out.println("DBPAGES SYSTEM ERROR:" + error);
      }
      if (out != null)
        out.flush();
    }
    debug("after:service");
  }

  public void init(ServletConfig cfg) throws ServletException {
    super.init(cfg);
    resources = new Resources();
    connection = resources.getResourceStringDef("connection", "db");
    startup = resources.getResourceStringDef("startup", "");
    packageName = resources.getResourceStringDef("packageName", "");
    beforeSession = resources.getResourceStringDef("beforeSession", "");
    beforePage = resources.getResourceStringDef("beforePage", "");
    afterPage = resources.getResourceStringDef("afterPage", "");
    afterSession = resources.getResourceStringDef("afterSession", "");
    namedParams = resources.getResourceBooleanDef("namedParams", true);
    uploadProcs = resources.getResourceStringDef("uploadProcs", "http.process_upload");
    downloadProcs = resources.getResourceStringDef("downloadProcs", "http.process_download");
    allowedProcedures = resources.getResourceStringDef("allowedProcedures", "*");
    charset = resources.getResourceStringDef("charset", "utf-8");
    host = resources.getResourceStringDef("smtpHost", "poczta.o2.pl");
    user = resources.getResourceStringDef("smtpUser", "");
    passwd = resources.getResourceStringDef("smtpPasswd", "");
    from = resources.getResourceStringDef("smtpFrom", "proznicki@kamsoft.pl");
    debug = resources.getResourceBooleanDef("debug", debug);
    debug("Init");
  }
}