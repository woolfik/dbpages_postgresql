--
-- Indexes and autovacuum settings for the engine's work tables.
--
--   sudo -u postgres psql -q -d mysite -v ON_ERROR_STOP=1 -f 03_engine_indexes.sql
--
-- dbpages.http_content and dbpages.http_ssid have no index in the original
-- schema, yet the engine filters them by `spid` on every dbpages.p() call.
-- They also have a very high row turnover. Without this, long pages do full
-- scans of a bloated table (measured: ~150x slower rendering).
--

CREATE INDEX IF NOT EXISTS http_content_spid_seq_i
    ON dbpages.http_content USING btree (spid, sequence);

CREATE INDEX IF NOT EXISTS http_ssid_spid_i
    ON dbpages.http_ssid USING btree (spid);

ALTER TABLE dbpages.http_content SET (
    autovacuum_vacuum_scale_factor = 0.02,
    autovacuum_vacuum_threshold = 100,
    autovacuum_analyze_scale_factor = 0.05
);

ALTER TABLE dbpages.http_ssid SET (
    autovacuum_vacuum_scale_factor = 0.02,
    autovacuum_vacuum_threshold = 50
);

ANALYZE dbpages.http_content;
ANALYZE dbpages.http_ssid;

SELECT tablename, indexname FROM pg_indexes
 WHERE schemaname = 'dbpages' ORDER BY tablename, indexname;
