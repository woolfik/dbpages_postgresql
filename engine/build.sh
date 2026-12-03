#!/usr/bin/env bash
# Builds the DBPages servlet (Java 8 bytecode, javax.servlet — Tomcat 8.5 / 9).
# Needs JDK 9+ (for --release) and, for compiling only, these jars in lib/:
#   servlet-api.jar               from your Tomcat (do not deploy it with the webapp)
#   mail.jar, activation.jar      JavaMail 1.4+ / JAF 1.1
#   commons-fileupload-*.jar      Apache Commons FileUpload 1.x
#   commons-io-*.jar              Apache Commons IO (required by FileUpload)
# Output: build/classes/*.class — copy them into WEB-INF/classes of the webapp.
# The last four jars (and the PostgreSQL JDBC driver, in Tomcat's lib/) must
# also be in WEB-INF/lib at runtime.
set -euo pipefail
cd "$(dirname "$0")"
sep=":"; case "$(uname -s)" in MINGW*|MSYS*|CYGWIN*) sep=";" ;; esac   # Windows javac
cp=""
for j in servlet-api mail activation commons-fileupload commons-io; do
  f=$(ls lib/${j}*.jar 2>/dev/null | head -1 || true)
  test -n "$f" || { echo "Missing lib/${j}*.jar (see header)"; exit 1; }
  cp="${cp:+$cp$sep}$f"
done
rm -rf build && mkdir -p build/classes
javac --release 8 -nowarn -encoding UTF-8 -cp "$cp" -d build/classes java/src/*.java
echo "OK: build/classes ($(ls build/classes | wc -l) classes)"
