-- Migration: 20261207000000_entries_household_date_index
-- Performance audit (7 Dec 2026). Index only: no data or column changes.
-- Month/range reports, the engine and month close filter entries by
-- household_id AND entry_date; this lets Postgres read just that month instead
-- of every entry the household ever recorded.
-- Note: plain CREATE INDEX briefly blocks writes to "entries" while it builds;
-- at the current table size that is well under a second. For a very large
-- table, build it manually with CREATE INDEX CONCURRENTLY before deploying.
CREATE INDEX IF NOT EXISTS "entries_household_id_entry_date_idx" ON "entries"("household_id", "entry_date");
