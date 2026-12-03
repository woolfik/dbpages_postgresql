

import java.sql.Connection;
import java.sql.ResultSet;
import java.sql.Statement;
import java.util.ResourceBundle;

import javax.mail.MessagingException;
import javax.mail.SendFailedException;
import javax.mail.Session;
import javax.naming.Context;
import javax.naming.InitialContext;
import javax.sql.DataSource;

public class Resources  {

	public Resources() {
	}

	public Session getSession() throws Exception {
		Session result = null;
		try {
			if (null == this.initialContext) {
				this.initialContext = new InitialContext();
				Context envCtxA = (Context) this.initialContext.lookup("java:comp/env");
				this.session = (Session) envCtxA.lookup("mail");
			} else {
				if (null == this.session) {
					Context envCtxA = (Context) this.initialContext.lookup("java:comp/env");
					this.session = (Session) envCtxA.lookup("mail");
				}
			}
			result = this.session;
		} catch (Exception e) {
			throw (new Exception("Brak polaczenia do serwera SMTP:" + e.getMessage()));
		}
		return result;		
	}
	
	public Connection getConnection(String connName) throws Exception {
		java.sql.Connection result = null;
		// tworzenie nowej puli połączeń
		try {
			if (null == this.initialContext) {
				// pobranie kontekstu początkowego
				this.initialContext = new InitialContext();
				// pobranie kontekstu dla połączeń JDBC
				Context envCtxA = (Context) this.initialContext.lookup("java:comp/env");
				// pobranie obiektu DataSource z kontekstu JNDI
				this.dataSource = (DataSource) envCtxA.lookup(connName);
			} else {
				if (null == this.dataSource) {
					// pobranie kontekstu dla połączeń JDBC
					Context envCtxA = (Context) this.initialContext.lookup("java:comp/env");
					// pobranie obiektu DataSource z kontekstu JNDI
					this.dataSource = (DataSource) envCtxA.lookup(connName);
				}
			}

			// pobranie nowego połączenia do bazy z puli połączeń
			result = this.dataSource.getConnection();
		} catch (Exception e) {
			throw (new Exception("Brak polaczenia do bazy danych:" + connName + e.getMessage()));
		}
		return result;

	}

	public static void closeSQLConnection(Connection conn) {
		if (conn != null) {
			try {
				conn.close();
			} catch (Exception err) {
			}
      conn = null;
		}
	}

	public static void closeSQLResultSet(ResultSet sqlResultSet) {
		if (sqlResultSet != null) {
			try {
				sqlResultSet.close();
			} catch (Exception err) {
			}
      sqlResultSet = null;
		}
	}

	public static void closeSQLStatement(Statement sqlStatement) {
		if (sqlStatement != null) {
			try {
				sqlStatement.close();
			} catch (Exception err) {
			}
      sqlStatement = null;
		}
	}

	public String getResourceStringDef(String Key, String DefValue) {
		try {
			propFile = ResourceBundle.getBundle("config");
			String localVal = propFile.getString(Key);
			if (localVal == null) {
				return DefValue;
			}
			return localVal.trim();
		} catch (Exception err) {
			return DefValue;
		}
	}
	
	public boolean getResourceBooleanDef(String Key, boolean logic)
  {
      String locVal = this.getResourceStringDef(Key, null);
      return Utils.stringToBooleanDef(locVal, logic);
  
  }
	
	public boolean sendMail(String smtpHost, String smtpUser, String smtpPasswd,
			String from,String to,String subject,String message) throws MessagingException {
	  
		MailAuth email = new MailAuth();
		email.setCharset(MailAuth.ISO88592);
		email.setSubject(subject);
		email.setHost(smtpHost);
		if (!Utils.isEmpty(smtpUser)) {
			email.setNeedAuth(true);
			email.setUserName(smtpUser);
			email.setPassword(smtpPasswd);
		}
		email.setFrom(from);
		email.addTO(to);
		email.setText(message);
		email.setContentType(MailAuth.TEXT_HTML);
		email.setXMailer("DBPAGES");
		email.addHeader("X-Zmienna1", "Wartosc 1");
		email.addHeader("X-Zmienna2", "Wartosc 2");
		if (smtpHost == null || smtpHost.trim().length() == 0)
			throw new IllegalArgumentException("Serwer SMTP nieokreślony.");
		if (to == null || to.trim().length() == 0)
			throw new IllegalArgumentException("Odiorca nieokreślony.");
		if (from == null || from.trim().length() == 0)
			throw new IllegalArgumentException("Wysyłający nieokreślony.");
		if (subject == null || subject.trim().length() == 0)
			throw new IllegalArgumentException("Temat nieokreślony.");
		if (message == null || message.trim().length() == 0)
			throw new IllegalArgumentException("Treść wiadomości nieokreślona.");
		try {
			email.send();
		} catch (SendFailedException e1) {
			if (e1.getNextException().getClass().getName().equals("javax.mail.AuthenticationFailedException"))
				System.out.println("Błąd autoryzacji serwera SMTP.\nPodano błędny login lub hasło autoryzacji.");
			else
				e1.printStackTrace();
			return false;
		}
		return true;
	}

	private java.util.ResourceBundle	propFile;
	private Context                   initialContext = null;
	private DataSource                dataSource = null;
	private Session                   session = null;
}