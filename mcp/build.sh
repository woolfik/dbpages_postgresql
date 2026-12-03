#!/usr/bin/env bash
# Builds dist/dbpages-mcp.jar (Java 8 bytecode, javax.servlet — Tomcat 8.5 / 9).
# Needs JDK 9+ (for --release) and lib/servlet-api.jar for compiling only.
# Copy it from your Tomcat, e.g.:
#   cp /usr/share/tomcat9/lib/servlet-api.jar lib/
# Do not deploy servlet-api.jar with the webapp — Tomcat already has it.
set -euo pipefail
cd "$(dirname "$0")"
test -f lib/servlet-api.jar || { echo "Missing lib/servlet-api.jar (see header)"; exit 1; }
rm -rf build && mkdir -p build dist
javac --release 8 -Xlint:all,-options -Werror -encoding UTF-8 -cp lib/servlet-api.jar -d build \
  java/src/pl/woolflan/dbpages/HttpBridge.java
jar --create --file dist/dbpages-mcp.jar -C build .
echo "OK: dist/dbpages-mcp.jar ($(wc -c < dist/dbpages-mcp.jar) B)"
