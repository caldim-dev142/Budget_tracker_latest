-- READ-ONLY checks. Run in the Supabase SQL editor (or psql) connected the same
-- way the backend connects. Nothing here changes any data or setting.
-- Send the results back; do not edit anything based on them without approval.

-- 1. Which database role is this connection, and can it bypass row-level security?
select current_user as connected_as,
       session_user,
       r.rolsuper,
       r.rolbypassrls
from pg_roles r
where r.rolname = current_user;

-- 2. Who owns each public table, and is RLS on? (A table owner bypasses RLS
--    unless FORCE ROW LEVEL SECURITY is set.)
select c.relname as table_name,
       pg_get_userbyid(c.relowner) as owner,
       c.relrowsecurity as rls_enabled,
       c.relforcerowsecurity as rls_forced
from pg_class c
join pg_namespace n on n.oid = c.relnamespace
where n.nspname = 'public' and c.relkind = 'r'
order by c.relname;

-- 3. Any policies at all? (The earlier migration enabled RLS with no policies,
--    which blocks the Supabase Data API but not an owner/bypass role.)
select schemaname, tablename, policyname, roles, cmd
from pg_policies
where schemaname = 'public'
order by tablename, policyname;

-- 4. Roles that can bypass RLS.
select rolname, rolsuper, rolbypassrls, rolcanlogin
from pg_roles
where rolbypassrls or rolsuper
order by rolname;
