#!/usr/bin/env python3
"""
DBPages Login Guard - alert mailer.

Delivers lockout alerts that dbpages.login_guard_fail() queued in one or more
DBPages databases. Meant to run from cron every minute; when nothing is
pending it only opens the database connections and exits.

Why a separate mailer instead of the engine's own dbpages.send_mail():
the servlet sends mail with SMTP settings from config.properties, which on
many long-running installations are years old and no longer work. The alert
must not depend on that. (Set alert_via_engine = true in
dbpages.login_guard_config to use the engine instead.)

    login_guard_mailer.py [--config PATH] [--dry-run]

Configuration: login_guard_mailer.cfg next to this script, see
login_guard_mailer.cfg.example. Keep it chmod 600 - it holds passwords.
"""
import argparse
import configparser
import logging
import os
import smtplib
import sys
from email.message import EmailMessage
from email.policy import SMTP as SMTP_POLICY
from email.utils import formatdate, make_msgid

import psycopg2

SCRIPT_DIR = os.path.dirname(os.path.abspath(__file__))
DEFAULT_CONFIG = os.path.join(SCRIPT_DIR, "login_guard_mailer.cfg")
LOG_PATH = os.path.join(SCRIPT_DIR, "login_guard_mailer.log")

# The mailer functions in the database refuse any other application_name,
# so that the site's own connection cannot call them from a URL.
APPLICATION_NAME = "dbpages_login_guard_mailer"

log = logging.getLogger("login_guard_mailer")


def load_config(path):
    cfg = configparser.ConfigParser(interpolation=None)
    if not cfg.read(path, encoding="utf-8"):
        raise SystemExit(f"Config file not found or unreadable: {path}")
    if "smtp" not in cfg:
        raise SystemExit(f"Missing [smtp] section in {path}")
    databases = [s for s in cfg.sections() if s.startswith("database ")]
    if not databases:
        raise SystemExit(f"No [database <name>] section in {path}")
    return cfg, databases


class Smtp:
    """One SMTP connection per run, opened only when there is something to send."""

    def __init__(self, section, dry_run):
        self.section = section
        self.dry_run = dry_run
        self.server = None

    def _connect(self):
        host = self.section["host"]
        port = self.section.getint("port", 587)
        if self.section.getboolean("ssl", False):
            server = smtplib.SMTP_SSL(host, port, timeout=30)
        else:
            server = smtplib.SMTP(host, port, timeout=30)
            # off only for a local relay on port 25 that does not offer TLS
            if self.section.getboolean("starttls", True):
                server.starttls()
        user = self.section.get("user", "")
        if user:
            server.login(user, self.section["password"])
        return server

    def send(self, recipient, subject, body):
        msg = EmailMessage(policy=SMTP_POLICY)
        msg["From"] = self.section["from"]
        # alert_email may list several addresses separated by commas
        recipients = [r.strip() for r in recipient.split(",") if r.strip()]
        msg["To"] = ", ".join(recipients)
        # EmailMessage refuses CR/LF in header values - a second line of
        # defence behind the database-side cleaning of attacker input.
        msg["Subject"] = subject
        msg["Date"] = formatdate(localtime=True)
        msg["Message-ID"] = make_msgid(domain="login-guard.dbpages")
        msg["Auto-Submitted"] = "auto-generated"
        msg.set_content(body)

        if self.dry_run:
            log.info("DRY RUN - would send to %s: %s", msg["To"], subject)
            print(msg.as_string())
            return

        if self.server is None:
            self.server = self._connect()
        self.server.send_message(msg, from_addr=self.section["from"], to_addrs=recipients)

    def close(self):
        if self.server is not None:
            try:
                self.server.quit()
            except smtplib.SMTPException:
                pass
            self.server = None


def process_database(name, section, smtp):
    """Deliver pending alerts of one database. Returns (sent, failed)."""
    sent = failed = 0
    conn = psycopg2.connect(
        host=section.get("host", "127.0.0.1"),
        port=section.getint("port", 5432),
        dbname=section["name"],
        user=section["user"],
        password=section.get("password", ""),
        application_name=APPLICATION_NAME,
        connect_timeout=15,
    )
    try:
        # every alert is marked in its own transaction: a crash halfway
        # through never re-sends what already went out
        conn.autocommit = True
        with conn.cursor() as cur:
            cur.execute("SELECT alert_id, recipient, subject, body FROM dbpages.login_guard_mail_pending()")
            rows = cur.fetchall()

            for alert_id, recipient, subject, body in rows:
                try:
                    smtp.send(recipient, subject, body)
                except Exception:
                    failed += 1
                    log.exception("[%s] alert id=%s could not be sent, will retry next run", name, alert_id)
                    # a broken connection would fail every following message too
                    smtp.close()
                    continue

                if smtp.dry_run:
                    continue
                cur.execute("SELECT dbpages.login_guard_mail_sent(%s)", (alert_id,))
                sent += 1
                log.info("[%s] alert id=%s sent to %s", name, alert_id, recipient)
    finally:
        conn.close()
    return sent, failed


def main():
    parser = argparse.ArgumentParser(description=__doc__.strip().splitlines()[0])
    parser.add_argument("--config", default=DEFAULT_CONFIG)
    parser.add_argument("--dry-run", action="store_true",
                        help="print the messages instead of sending; nothing is marked as sent")
    parser.add_argument("--log-file", default=LOG_PATH,
                        help="log file (default: login_guard_mailer.log next to the script)")
    args = parser.parse_args()

    log_format = "%(asctime)s %(levelname)s %(message)s"
    log_file = None if args.dry_run else args.log_file
    try:
        logging.basicConfig(filename=log_file, level=logging.INFO, format=log_format)
    except OSError as exc:
        # unwritable directory: keep running and log to stderr (cron captures it)
        logging.basicConfig(level=logging.INFO, format=log_format)
        log.warning("cannot open log file %s (%s), logging to stderr", log_file, exc)

    cfg, databases = load_config(args.config)
    smtp = Smtp(cfg["smtp"], args.dry_run)
    errors = 0
    try:
        for section_name in databases:
            name = section_name.split(" ", 1)[1].strip()
            try:
                sent, failed = process_database(name, cfg[section_name], smtp)
                errors += failed
            except Exception:
                # one unreachable database must not block alerts of the others
                errors += 1
                log.exception("[%s] database could not be processed", name)
    finally:
        smtp.close()

    return 1 if errors else 0


if __name__ == "__main__":
    sys.exit(main())
