public class Utils {

  public static boolean isEmpty(String formField) {
    try {
      if (!formField.trim().equalsIgnoreCase("")) {
        return false;
      }
      return true;
    } catch (Exception ex) {
      return true;
    }
  }

  private static final boolean stringToBool(String value) {
    return value.equalsIgnoreCase("T") || value.equalsIgnoreCase("Y")
        || value.equalsIgnoreCase("YES") || value.equalsIgnoreCase("TAK")
        || value.equalsIgnoreCase("TRUE") || value.equalsIgnoreCase("ON")
        || value.equalsIgnoreCase("1");
  }

  public static final boolean stringToBoolean(String value) {
    try {
      return stringToBool(value);
    } catch (Exception ex) {
      return false;
    }
  }

  public static final boolean stringToBooleanDef(String value, boolean defBool) {
    boolean logic = false;
    try {
      return stringToBool(value);
    } catch (Exception ex) {
      logic = defBool;
    }
    return logic;
  }

}
