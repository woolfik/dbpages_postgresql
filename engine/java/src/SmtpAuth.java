
import javax.mail.*;

// TODO: Auto-generated Javadoc
/**
 * The Class SmtpAuth.
 * 
 * @author Piotr Różnicki
 * 
 * To change the template for this generated type comment go to Window>Preferences>Java>Code Generation>Code and
 * Comments
 */

class SmtpAuth extends Authenticator {

	/** The username. */
	public String	username	= null;

	/** The password. */
	public String	password	= null;

	/**
	 * Instantiates a new smtp auth.
	 * 
	 * @param username the username
	 * @param password the password
	 */
	public SmtpAuth(String username, String password) {
		this.username = username;
		this.password = password;
	}

	/* (non-Javadoc)
	 * @see javax.mail.Authenticator#getPasswordAuthentication()
	 */
	protected PasswordAuthentication getPasswordAuthentication() {
		return new PasswordAuthentication(username, password);
	}

	/**
	 * Gets the password.
	 * 
	 * @return the password
	 * 
	 * @uml.property name="password"
	 */
	public String getPassword() {
		return password;
	}

	/**
	 * Gets the username.
	 * 
	 * @return the username
	 * 
	 * @uml.property name="username"
	 */
	public String getUsername() {
		return username;
	}

	/**
	 * Sets the password.
	 * 
	 * @param string the string
	 * 
	 * @uml.property name="password"
	 */
	public void setPassword(String string) {
		password = string;
	}

	/**
	 * Sets the username.
	 * 
	 * @param string the string
	 * 
	 * @uml.property name="username"
	 */
	public void setUsername(String string) {
		username = string;
	}

}
