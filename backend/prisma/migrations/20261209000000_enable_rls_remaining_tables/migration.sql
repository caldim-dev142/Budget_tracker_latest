-- Migration: 20261209000000_enable_rls_remaining_tables
-- Security (audit 2026-12-09): Supabase exposes every table in the "public"
-- schema through its auto-generated Data API. Tables without Row Level
-- Security can be read by anyone holding the project's public anon key.
--
-- Enable RLS (with NO policies) on the tables that were still unrestricted.
-- The NestJS backend connects as the table owner, which bypasses RLS, so the
-- app keeps working; the public Data API gets no access. Safe to run twice.
ALTER TABLE IF EXISTS "households"        ENABLE ROW LEVEL SECURITY;
ALTER TABLE IF EXISTS "household_invites" ENABLE ROW LEVEL SECURITY;
ALTER TABLE IF EXISTS "refresh_tokens"    ENABLE ROW LEVEL SECURITY;
ALTER TABLE IF EXISTS "recurring_rules"   ENABLE ROW LEVEL SECURITY;
ALTER TABLE IF EXISTS "category_rules"    ENABLE ROW LEVEL SECURITY;
ALTER TABLE IF EXISTS "loans"             ENABLE ROW LEVEL SECURITY;
ALTER TABLE IF EXISTS "sync_tombstones"   ENABLE ROW LEVEL SECURITY;
ALTER TABLE IF EXISTS "_prisma_migrations" ENABLE ROW LEVEL SECURITY;
