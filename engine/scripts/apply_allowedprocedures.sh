#!/usr/bin/env bash
# =============================================================================
# DBPages: generate the allowedProcedures allowlist for one webapp.
#
# DBPages runs whatever function the URL names, with the application role's
# privileges. The engine has a built-in allowlist, `allowedProcedures` in
# WEB-INF/classes/config.properties (default "*" = everything). It is enforced
# in Java before any SQL runs, and ONLY for the top-level function named in the
# URL, not for nested calls.
#
# This script allows every public.* function EXCEPT:
#   * functions that belong to extensions (pgcrypto, tablefunc, ...),
#   * a blacklist you pass: helpers called only nested or from cron
#     (e.g. "pp h mail_send"), which keep working for their real callers.
# Everything outside schema public (dbpages.*, mcp.*, ...) stays closed.
#
# Each name is listed bare ("home") and qualified ("public.home"): friendly URLs
# arrive bare, urlrewrite forwards often arrive qualified. A bare name is
# resolved through search_path, so pin the application role's search_path to
# public (engine/sql/01_create_role_db.sql does that).
#
# Usage (as a user with sudo):
#   apply_allowedprocedures.sh <config.properties> <database> "<blacklist>" "<extra,tokens>"
# Example:
#   apply_allowedprocedures.sh /var/lib/tomcat9/webapps/ROOT/WEB-INF/classes/config.properties \
#       mysite "pp h" "robots.txt,sitemap.xml"
#
# Re-run after adding a new page function, then restart Tomcat. A page that is
# missing from the list answers with an empty 200 or a 500 and does not run.
# The previous file is kept as config.properties.bak_<timestamp>.
# =============================================================================
set -euo pipefail

if [ $# -lt 2 ]; then
  sed -n '2,30p' "$0"; exit 1
fi

cfg="$1"; db="$2"; excl="${3:-}"; extra="${4:-}"
# extra tokens go into a properties line through sed: no spaces, newlines,
# '&', '\' or '|' allowed
[[ -z "$extra" || "$extra" =~ ^[A-Za-z0-9_.,/-]+$ ]] || { echo "Bad extra tokens: $extra"; exit 1; }

sudo test -f "$cfg" || { echo "No such file: $cfg"; exit 1; }
[[ "$db" =~ ^[A-Za-z0-9_]+$ ]] || { echo "Bad database name: $db"; exit 1; }

arr="ARRAY[]::text[]"; q=""
for t in $excl; do
  [[ "$t" =~ ^[A-Za-z0-9_]+$ ]] || { echo "Bad blacklist entry: $t"; exit 1; }
  q="$q,'$t'"
done
[ -n "$q" ] && arr="ARRAY[${q#,}]::text[]"

list=$(sudo -u postgres psql -d "$db" -Atc "
  SELECT string_agg(DISTINCT proname, ',' ORDER BY proname)
       ||','||'public.'||string_agg(DISTINCT proname, ',public.' ORDER BY proname)
    FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
   WHERE n.nspname = 'public'
     AND proname ~ '^[A-Za-z0-9_]+\$'
     AND NOT (proname = ANY($arr))
     AND NOT EXISTS (SELECT 1 FROM pg_depend d
                      WHERE d.classid = 'pg_proc'::regclass
                        AND d.objid = p.oid AND d.deptype = 'e');")
[ -n "$list" ] || { echo "No public functions found in $db"; exit 1; }
[ -n "$extra" ] && list="$list,$extra"

own=$(sudo stat -c '%U:%G' "$cfg")
mode=$(sudo stat -c '%a' "$cfg")
sudo cp -a "$cfg" "$cfg.bak_$(date +%Y%m%d_%H%M%S)"
if sudo grep -q '^allowedProcedures *=' "$cfg"; then
  sudo sed -i "s|^allowedProcedures *=.*|allowedProcedures = $list|" "$cfg"
else
  echo "allowedProcedures = $list" | sudo tee -a "$cfg" > /dev/null
fi
sudo chown "$own" "$cfg"; sudo chmod "$mode" "$cfg"

echo "== $db ($cfg) =="
sudo grep '^allowedProcedures' "$cfg" | cut -c1-200; echo "  [...]"
echo "Check the line above, then restart Tomcat."
