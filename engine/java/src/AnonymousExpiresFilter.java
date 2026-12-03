import java.io.IOException;

import javax.servlet.FilterChain;
import javax.servlet.FilterConfig;
import javax.servlet.ServletException;
import javax.servlet.ServletRequest;
import javax.servlet.ServletResponse;
import javax.servlet.http.HttpServletResponse;

public class AnonymousExpiresFilter implements javax.servlet.Filter {

  private long _cacheTime = 900;

  public void destroy() {

  }

  public void doFilter(ServletRequest request, ServletResponse response,
      FilterChain nextFilter) throws IOException, ServletException {
    if (_cacheTime > 0) {
      HttpServletResponse res = (HttpServletResponse) response;

      res.addHeader("Cache-Control", "s-maxage=" + _cacheTime);
    }

    nextFilter.doFilter(request, response);
  }

  public void init(FilterConfig config) throws ServletException {
    String time = config.getInitParameter("cache-time");

    if (time != null) {
      try {
        _cacheTime = Long.parseLong(time);
      } catch (Exception e) {
        throw new ServletException(e);
      }
    }
  }

}
