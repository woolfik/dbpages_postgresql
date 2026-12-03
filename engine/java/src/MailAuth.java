

import java.util.Date;
import java.util.Enumeration;
import java.util.Hashtable;
import java.util.Properties;
import java.util.StringTokenizer;
import java.util.Vector;

import javax.activation.DataHandler;
import javax.activation.DataSource;
import javax.activation.FileDataSource;
import javax.mail.Message;
import javax.mail.MessagingException;
import javax.mail.Multipart;
import javax.mail.Session;
import javax.mail.Transport;
import javax.mail.internet.InternetAddress;
import javax.mail.internet.MimeBodyPart;
import javax.mail.internet.MimeMessage;
import javax.mail.internet.MimeMultipart;
/**
 * Klas do wysyłania e-maili.
 * Przykład użycia:<br>
 * <code>
	try
	{
		KamMail mail = new KamMail();
		mail.setSubject("Witaj");
		mail.setHost("ks4.kamsoft.com.pl");
		mail.setFrom("mkrzesiak@kamsoft.com.pl");
		mail.addTO("mkrzesiak@kamsoft.com.pl"); 
		mail.setText("test");
		mail.setContentType(KamMail.TEXT_HTML);
		mail.setCharset(KamMail.ISO88592);
		mail.addAttach(BinaryStream, "name.ext");
		mail.setDescription("To jest opis odpowiadającu polu Content-Description");
		mail.setXMailer("Nazwa programu wysylajacego");
		mail.addHeader("X-Zmienna1", "Wartosc 1");
		mail.addHeader("X-Zmienna2", "Wartosc 2");
		mail.send();
	}
	catch (Exception e)
	{
		e.printStackTrace();
		throw e;
	}
 * </code>
 * Data utworzenia: (01-12-08 09:04:38)
 * Data ostatniej modyfikacji: (01-12-08 12:40:00)
 * @author: Piotr Różnicki
 */
public class MailAuth
{

  /**
   * Komputer przez który wysyłany jest list.
   * 
   * @uml.property name="strHost" 
   */
  private String strHost;

  /**
   * Nadawca listu.
   * 
   * @uml.property name="strFrom" 
   */
  private String strFrom;

  /**
   * Adres administratora.
   * 
   * @uml.property name="strAdmin" 
   */
  private String strAdmin;

  /**
   * Lista adresatów TO.
   * 
   * @uml.property name="vecTO"
   * @uml.associationEnd multiplicity="(0 -1)" elementType="java.lang.String"
   */
  private Vector vecTO;

  /**
   * Lista adresatów CC.
   * 
   * @uml.property name="vecCC"
   * @uml.associationEnd multiplicity="(0 -1)" elementType="java.lang.String"
   */
  private Vector vecCC;

  /**
   * Lista adresatów BCC.
   * 
   * @uml.property name="vecBCC"
   * @uml.associationEnd multiplicity="(0 -1)" elementType="java.lang.String"
   */
  private Vector vecBCC;

  /**
   * Temat listu.
   * 
   * @uml.property name="strSubject" 
   */
  private String strSubject;

  /**
   * Typ zawartości
   * 
   * @uml.property name="strContentType" 
   */
  private String strContentType;

  /**
   * String kodowa
   * 
   * @uml.property name="strCharset" 
   */
  private String strCharset;

  /**
   * Treść listu.
   * 
   * @uml.property name="strText" 
   */
  private String strText;

  /**
   * Lista ścieżek załączników.
   * 
   * @uml.property name="vecAttachDataSource"
   * @uml.associationEnd multiplicity="(0 -1)" elementType="pl.kamsoft.internet.StreamDataSource"
   */
  private Vector vecAttachDataSource;

  /**
   * Lista nazw załączników. Jeżeli pusta to przyjmuje się domyślną.
   * 
   * @uml.property name="vecAttachNames"
   * @uml.associationEnd multiplicity="(0 -1)" elementType="java.lang.String"
   */
  private Vector vecAttachNames;

  /**
   * Opis wiadomości
   * 
   * @uml.property name="strDescription" 
   */
  private String strDescription;

  /**
   * Lista nagłówków dołączanych do wiadomości
   * 
   * @uml.property name="hstHeaders"
   * @uml.associationEnd multiplicity="(0 1)" qualifier="strNazwa:java.lang.String java.lang.String"
   */
  private Hashtable hstHeaders;


  /** Stała - wiadomość w postaci zwykłego tekst */
  public static final String TEXT_PLAIN = "text/plain";
  /** Stała - wiadomość w postaci HTML */
  public static final String TEXT_HTML = "text/html";

  /** Stała - kodowanie ISO-8859-2 */
  public static final String ISO88592 = "iso-8859-2";
  /** Stała - kodowanie CP-1250 */
  public static final String WIN1250 = "windows-1250";

  /**
   * Czy wymagana autoryzacja do servera
   * 
   * @uml.property name="needAuth" 
   */
  private boolean needAuth;

  /**
   * User wymagany przy logowaniu
   * 
   * @uml.property name="userName" 
   */
  private String userName;

  /**
   * Haslo wymagane przy logowaniu
   * 
   * @uml.property name="password" 
   */
  private String password;


  /**
   * Konstruktor. Tutaj następuje inicjacja zmiennych.
   */
  public MailAuth()
  {
    super();
    strHost = "bsd.kamsoft.pl";
    strFrom = "";
    strAdmin = "proznicki@kamsoft.pl";
    strSubject = "";
    strContentType = "text/plain;charset=\"iso-8859-2\"";
    strCharset = null;
    strText = "";
    vecTO = new Vector();
    vecCC = new Vector();
    vecBCC = new Vector();
    vecAttachDataSource = new Vector();
    vecAttachNames = new Vector();
    strDescription = "";
    hstHeaders = new Hashtable();
    setXMailer("KamMail ver. 22-10-2008 09:54");
    needAuth = false;
    userName = "";
    password = "";
  }
  /**
   * Dodanie pliku załącznika do listu.
   * Data utworzenia: (01-01-05 09:32:06)
   * @param strFile pełna ścieżka do pliku załącznika 
   */
  public void addAttach(String strFile)
  {
    vecAttachDataSource.add(strFile);
    vecAttachNames.add("");
  }
  /**
   * Dodanie załącznika do listu.
   * Data utworzenia: (01-01-05 09:32:06)
   * @param strFile pełna ścieżka do pliku załącznika 
   * @param strName nazwa, pod którą zostanie przesłany załącznik
   */
  public void addAttach(String strFile, String strName)
  {
    vecAttachDataSource.add(new FileDataSource(strFile));
    vecAttachNames.add(strName);
  }
  /**
   * Dodanie użytkownika/ów do listy BCC.
   * Data utworzenia: (01-01-05 09:14:25)
   * @param strBCC nazwa użytkownika lub lista rozdzielona przecinkami
   */
  public void addBCC(String strBCC)
  {
    StringTokenizer tokenizer = new StringTokenizer(strBCC, ",");
    while (tokenizer.hasMoreTokens())
      vecBCC.add(tokenizer.nextToken().trim());
  }
  /**
   * Dodanie użytkownika/ów do listy CC.
   * Data utworzenia: (01-01-05 09:14:25)
   * @param strCC nazwa użytkownika lub lista rozdzielona przecinkami
   */
  public void addCC(String strCC)
  {
    StringTokenizer tokenizer = new StringTokenizer(strCC, ",");
    while (tokenizer.hasMoreTokens())
      vecCC.add(tokenizer.nextToken().trim());
  }
  /**
   * Wstaw tutaj opis metody.<br>
   * 
   * Data utworzenia: (01-07-28 11:23:31)
   * @param strNazwa java.lang.String
   * @param strWartosc java.lang.String
   */
  public void addHeader(String strNazwa, String strWartosc)
  {
    hstHeaders.put(strNazwa, strWartosc);
  }

  /**
   * Dodanie wiersza tekstu do treści listu.
   * Na końcu dodawany jest znak końca wiersza.
   * Data utworzenia: (01-01-05 09:51:26)
   * @param strLine dodawany wiersz tekstu
   * 
   * @uml.property name="strText"
   */
  public void addLine(String strLine)
  {
    strText = strText + strLine + "\n";
  }

  /**
   * Dodanie tekstu do treści listu.
   * Data utworzenia: (01-01-05 09:51:26)
   * @param strText dodany tekst
   */
  public void addText(String strText)
  {
    this.strText = this.strText + strText;
  }
  /**
   * Dodanie użytkownika/ów do listy TO.
   * Data utworzenia: (01-01-05 09:14:25)
   * @param strTO nazwa użytkownika lub lista rozdzielona przecinkami
   */
  public void addTO(String strTO)
  {
    StringTokenizer tokenizer = new StringTokenizer(strTO, ",");
    while (tokenizer.hasMoreTokens())
      vecTO.add(tokenizer.nextToken().trim());
  }
  /**
   * Wyczyszczenie listy załączników
   * Data utworzenia: (01-01-05 09:36:31)
   */
  public void clrAttachs()
  {
    vecAttachDataSource.clear();
    vecAttachNames.clear();
  }
  /**
   * Wyczyszczenie listy BCC.
   * Data utworzenia: (01-01-05 09:14:25)
   */
  public void clrBCC()
  {
    vecCC.clear();
  }
  /**
   * Wyczyszczenie listy CC.
   * Data utworzenia: (01-01-05 09:14:25)
   */
  public void clrCC()
  {
    vecCC.clear();
  }
  /**
   * Wyczyszczenie listy TO.
   * Data utworzenia: (01-01-05 09:14:25)
   */
  public void clrTO()
  {
    vecTO.clear();
  }

  /**
   * Pobranie adresu administratora.
   * Data utworzenia: (01-01-05 09:25:36)
   * @return adres administratora
   * 
   * @uml.property name="strAdmin"
   */
  public String getAdmin()
  {
    return strAdmin;
  }

  /**
   * Pobranie wektora z listą użytkowników BCC.
   * Data utworzenia: (01-01-05 09:19:16)
   * @return wektor zawierający listę łańcuchów (String)
   * 
   * @uml.property name="vecBCC"
   */
  public Vector getBCC()
  {
    return vecBCC;
  }

  /**
   * Pobranie wektora z listą użytkowników CC.
   * Data utworzenia: (01-01-05 09:19:16)
   * @return wektor zawierający listę łańcuchów (String)
   * 
   * @uml.property name="vecCC"
   */
  public Vector getCC()
  {
    return vecCC;
  }

  /**
   * Wstaw tutaj opis metody.<br>
   * 
   * Data utworzenia: (01-05-30 12:33:21)
   * @return java.lang.String
   * 
   * @uml.property name="strCharset"
   */
  public String getCharset()
  {
    return strCharset;
  }

  /**
   * Wstaw tutaj opis metody.<br>
   * 
   * Data utworzenia: (01-05-30 12:12:02)
   * @return java.lang.String
   * 
   * @uml.property name="strContentType"
   */
  public String getContentType()
  {
    return strContentType;
  }

  /**
   * Wstaw tutaj opis metody.<br>
   * 
   * Data utworzenia: (01-07-28 11:26:54)
   * @return java.lang.String
   * 
   * @uml.property name="strDescription"
   */
  public String getDescription()
  {
    return strDescription;
  }

  /**
   * Pobranie adresu użytkownika, który wysyła list.
   * Data utworzenia: (01-01-05 09:12:30)
   * @return adres użytkownika wysyłającego list
   * 
   * @uml.property name="strFrom"
   */
  public String getFrom()
  {
    return strFrom;
  }

  /**
   * Pobranie adresu serwera pocztowego.
   * Data utworzenia: (01-01-05 09:09:03)
   * @return adres serwera pocztowego
   * 
   * @uml.property name="strHost"
   */
  public String getHost()
  {
    return strHost;
  }

  /**
   * Pobranie tematu listu.
   * Data utworzenia: (01-01-05 09:28:16)
   * @return temat listu
   * 
   * @uml.property name="strSubject"
   */
  public String getSubject()
  {
    return strSubject;
  }

  /**
   * Pobranie treści listu.
   * Data utworzenia: (01-01-05 09:51:26)
   * @return treść listu
   * 
   * @uml.property name="strText"
   */
  public String getText()
  {
    return strText;
  }

  /**
   * Pobranie wektora z listą użytkowników TO.
   * Data utworzenia: (01-01-05 09:19:16)
   * @return wektor zawierający listę łańcuchów (String)
   * 
   * @uml.property name="vecTO"
   */
  public Vector getTO()
  {
    return vecTO;
  }

  /**
   * Wysłanie listu.
   * Jeżeli wcześniej nie podano żadnego użytkownika docelowego to
   * list wysyłany jets do administratora.
   * Data utworzenia: (01-01-05 09:07:11)
   */
  public void send() throws MessagingException
  {
    // HOST
    Properties props = System.getProperties();
    props.put("mail.smtp.host", strHost);

    SmtpAuth auth = null;
    if (needAuth)
    {
      // Authorization needed for this mail server
      auth = new SmtpAuth(userName, password);
      props.put("mail.smtp.auth", "true");
      props.put("mail.user", auth.getUsername());
      //props.put("mail.from", msg.getFrom());
      //props.put("mail.to", msg.getTo());
    }
    else
    {
      // No authorization needed for this mail server
      props.put("mail.smtp.auth", "false");
    }

    Session session = Session.getInstance(props, auth);
    session.setDebug(false);

    // utworzenie wiadomości
    MimeMessage msg = new MimeMessage(session);

    // FROM
    msg.setFrom(new InternetAddress(strFrom));

    // TO
    if (vecTO.size() > 0)
    {
      InternetAddress[] adrsTO = new InternetAddress[vecTO.size()];
      for (int i = 0; i < vecTO.size(); i++)
        adrsTO[i] = new InternetAddress((String) vecTO.elementAt(i));
      msg.setRecipients(Message.RecipientType.TO, adrsTO);
    }
    else
      msg.setRecipients(Message.RecipientType.TO, getAdmin());

    // CC
    if (vecCC.size() > 0)
    {
      InternetAddress[] adrsCC = new InternetAddress[vecCC.size()];
      for (int i = 0; i < vecCC.size(); i++)
        adrsCC[i] = new InternetAddress((String) vecCC.elementAt(i));
      msg.setRecipients(Message.RecipientType.CC, adrsCC);
    }
    else
      msg.setRecipients(Message.RecipientType.CC, "");

    // BCC
    if (vecBCC.size() > 0)
    {
      InternetAddress[] adrsBCC = new InternetAddress[vecBCC.size()];
      for (int i = 0; i < vecBCC.size(); i++)
        adrsBCC[i] = new InternetAddress((String) vecBCC.elementAt(i));
      msg.setRecipients(Message.RecipientType.BCC, adrsBCC);
    }
    else
      msg.setRecipients(Message.RecipientType.BCC, "");

    // SUBJECT
    msg.setSubject(strSubject,strCharset);

    // Description
    msg.setDescription(strDescription, strCharset);

    // Headers
    for (Enumeration enHeaders = hstHeaders.keys(); enHeaders.hasMoreElements();)
    {
      String strNazwa = (String) enHeaders.nextElement();
      String strWartosc = (String) hstHeaders.get(strNazwa);
      msg.setHeader(strNazwa, strWartosc);
    }

    // wiadomość składa się z wielu części
    Multipart mpart = new MimeMultipart();

    // create and fill the first message part
    MimeBodyPart bodyText = new MimeBodyPart();

    // TEXT
    String strTyp = strContentType;
    if (strCharset != null)
      strTyp = strTyp + ";\r\n\tcharset=\"" + strCharset + "\"";
    bodyText.setContent(strText, strTyp);
    //bodyText.setText(strText);
    mpart.addBodyPart(bodyText);

    // ATTACHMENTS
    for (int i = 0; i < vecAttachDataSource.size(); i++)
    {
      MimeBodyPart bodyAttach = new MimeBodyPart();
      DataSource ds = (DataSource) vecAttachDataSource.elementAt(i);
      bodyAttach.setDataHandler(new DataHandler(ds));
      if (((String) vecAttachNames.elementAt(i)).length() > 0)
        bodyAttach.setFileName((String) vecAttachNames.elementAt(i));
      else
        bodyAttach.setFileName(ds.getName());
      mpart.addBodyPart(bodyAttach);
    }

    // dodaj Multipart do wiadomości
    msg.setContent(mpart);

    // DATE
    msg.setSentDate(new Date());

    // SEND
    Transport.send(msg);
  }

  /**
   * Ustalenie adresu administratora.
   * Data utworzenia: (01-01-05 09:25:36)
   * @param strAdmin adres administratora
   * 
   * @uml.property name="strAdmin"
   */
  public void setAdmin(String strAdmin)
  {
    this.strAdmin = strAdmin;
  }

  /**
   * Wstaw tutaj opis metody.<br>
   * 
   * Data utworzenia: (01-05-30 12:33:21)
   * @param newCharset java.lang.String
   * 
   * @uml.property name="strCharset"
   */
  public void setCharset(String newCharset)
  {
    strCharset = newCharset;
  }

  /**
   * Wstaw tutaj opis metody.<br>
   * 
   * Data utworzenia: (01-05-30 12:11:20)
   * @param strType java.lang.String
   * 
   * @uml.property name="strContentType"
   */
  public void setContentType(String strType)
  {
    strContentType = strType;
  }

  /**
   * Wstaw tutaj opis metody.<br>
   * 
   * Data utworzenia: (01-07-28 11:26:54)
   * @param newDescription java.lang.String
   * 
   * @uml.property name="strDescription"
   */
  public void setDescription(String strDescription)
  {
    this.strDescription = strDescription;
  }

  /**
   * Ustalenie nazwy użytkownika, który wysyła przesyłkę.
   * Data utworzenia: (01-01-05 09:12:30)
   * @param strFrom nazwa użytkownika wysyłającego
   * 
   * @uml.property name="strFrom"
   */
  public void setFrom(String strFrom)
  {
    this.strFrom = strFrom;
  }

  /**
   * Ustalenie adresu komputera - serwera pocztowego.
   * Data utworzenia: (01-01-05 09:09:03)
   * @param strHost adres komputera - serwera pocztowego
   * 
   * @uml.property name="strHost"
   */
  public void setHost(String strHost)
  {
    this.strHost = strHost;
  }

  /**
   * Ustalenie tameatu listu.
   * Data utworzenia: (01-01-05 09:28:16)
   * @param strSubject nowy temat listu
   * 
   * @uml.property name="strSubject"
   */
  public void setSubject(String strSubject)
  {
    this.strSubject = strSubject;
  }

  /**
   * Ustalenie treści listu.
   * <bold>Kasuje starą treść listu!</bold>
   * Data utworzenia: (01-01-05 09:51:26)
   * @param strText nowa treść listu
   */
  public void setText(String strText)
  {
    this.strText = strText;
  }
  /**
   * Wstaw tutaj opis metody.<br>
   * 
   * Data utworzenia: (01-07-28 11:35:29)
   * @param strXMailer java.lang.String
   */
  public void setXMailer(String strXMailer)
  {
    hstHeaders.put("X-Mailer", strXMailer);
  }

  /**
   * @return
   * 
   * @uml.property name="needAuth"
   */
  public boolean isNeedAuth()
  {
    return needAuth;
  }

  /**
   * @return
   * 
   * @uml.property name="password"
   */
  public String getPassword()
  {
    return password;
  }

  /**
   * @return
   * 
   * @uml.property name="userName"
   */
  public String getUserName()
  {
    return userName;
  }

  /**
   * @param b
   * 
   * @uml.property name="needAuth"
   */
  public void setNeedAuth(boolean b)
  {
    needAuth = b;
  }

  /**
   * @param string
   * 
   * @uml.property name="password"
   */
  public void setPassword(String string)
  {
    password = string;
  }

  /**
   * @param string
   * 
   * @uml.property name="userName"
   */
  public void setUserName(String string)
  {
    userName = string;
  }

}

