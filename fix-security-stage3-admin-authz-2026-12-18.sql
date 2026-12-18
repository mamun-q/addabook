-- ============================================================================
-- AddaBook security fix — STAGE 3: admin authorization (2026-12-18)
-- Project: eowrjgdvdntnpgyamuxl   Live: https://mamun-q.github.io/addabook/
-- Prepared by admin-authorization audit 2026-12-18. NOT APPLIED by the audit;
-- run in the Supabase SQL Editor after review. Idempotent: safe to re-run.
--
-- Gaps closed (all are "hiding the admin button is not authorization" —
-- a signed-in NON-admin could do these with a direct REST call):
--   1. SELF-UNSUSPEND: pin_profile_privileged (schema-v5) pins
--      is_admin/verified/badge/tokens on UPDATE, but `suspended` was added
--      later and never pinned. profiles_update_own is row-level, so a
--      suspended user could PATCH their own row suspended=false.
--      -> pin suspended too. Same hole on INSERT (profiles_insert_own only
--      checks id = auth.uid()): a first insert could claim
--      is_admin/verified/badge/suspended=false/tokens=N. Normally
--      handle_new_user() creates the row first (PK conflict blocks this),
--      but pin it anyway; tokens capped at the 100 welcome amount the
--      client fallback insert uses.
--   2. SELF-PIN + FREE BOOST: posts_update_own / posts_insert_own are
--      row-level with no column pin, so any user could set feed_pinned=true
--      on their own post (admin-only UI action; feed orders by feed_pinned
--      first) and boost_until = far future (the 50-token paid boost).
--      -> BEFORE INSERT/UPDATE trigger pins both for non-admin
--      authenticated writes. rpc_spend (SECURITY DEFINER, runs as owner,
--      not 'authenticated') and real admins are unaffected.
--   3. FAKE ADMIN BROADCAST: notif_insert only checked actor_id = auth.uid(),
--      so any signed-in user could insert type='announcement' (or 'support')
--      notifications with arbitrary body text to EVERY user (profile ids are
--      readable by any signed-in user) — a fake admin announcement.
--      The notif list renders `body` for any type, so body text is also
--      admin-only now. Normal notify() types (like/comment/follow/...)
--      carry no body and keep working.
--   4. FAKE ADMIN REPLY: reports_insert only checked reporter = auth.uid(),
--      so a report could be created already status='actioned' with a forged
--      admin_reply. -> pin status='open', admin_reply=null on non-admin
--      insert.
--
-- Intended-admin functionality that was FAIL-CLOSED in the repo SQL
-- (no policy in any schema file; if a live-only equivalent exists, these
-- duplicates carry the identical is_admin condition and are harmless):
--   5. profiles_update_admin — adminToggle/adminAdjustTokens update OTHER
--      users' profiles; with only profiles_update_own they silently hit
--      0 rows (the client checks only `error`, so it toasted success).
--   6. reports admin SELECT/UPDATE — dashboard report list, resolve and
--      reply (reports_read was reporter-only, no UPDATE policy at all).
--   7. token_txns admin INSERT/SELECT — adminAdjustTokens writes the
--      'admin' txn row for the target user; dashboard reads today's txns.
--
-- SAFETY:
--   - No app change required; current ?v=40 client behaviour is preserved
--     for admins and for normal users (normal flows never write the pinned
--     columns / announcement notifications).
--   - Known pre-existing quirk left untouched: sendAnon() inserts a
--     notification with actor_id = null, which notif_insert already
--     rejected before this file (anon-question notifications silently
--     fail). Not opened here — allowing actor_id null would let anyone
--     spam unattributed notifications.
--
-- ROLLBACK (re-opens the holes; only if something breaks):
--   -- restore schema-v5 pin_profile_privileged body (without suspended),
--   -- drop trigger trg_pin_profile_insert / trg_pin_post_privileged /
--   -- trg_pin_report_insert, restore notif_insert to
--   --   with check (actor_id = auth.uid()),
--   -- drop policies profiles_update_admin, reports_read_admin,
--   -- reports_update_admin, txns_insert_admin, txns_read_admin.
-- ============================================================================

-- ----------------------------------------------------------------------------
-- 1a. Profiles UPDATE pin: add `suspended` to the schema-v5 list.
-- ----------------------------------------------------------------------------
create or replace function public.pin_profile_privileged() returns trigger
language plpgsql as $$
begin
  if current_user = 'authenticated' then
    if not exists (select 1 from public.profiles p where p.id = auth.uid() and p.is_admin) then
      new.is_admin  := old.is_admin;
      new.verified  := old.verified;
      new.badge     := old.badge;
      new.tokens    := old.tokens;
      new.suspended := old.suspended;
    end if;
  end if;
  return new;
end $$;
drop trigger if exists trg_pin_profile_privileged on public.profiles;
create trigger trg_pin_profile_privileged before update on public.profiles
  for each row execute function public.pin_profile_privileged();

-- ----------------------------------------------------------------------------
-- 1b. Profiles INSERT pin (defence in depth behind handle_new_user).
-- ----------------------------------------------------------------------------
create or replace function public.pin_profile_insert() returns trigger
language plpgsql as $$
begin
  if current_user = 'authenticated' then
    if not exists (select 1 from public.profiles p where p.id = auth.uid() and p.is_admin) then
      new.is_admin  := false;
      new.verified  := false;
      new.badge     := false;
      new.suspended := false;
      new.tokens    := least(coalesce(new.tokens, 0), 100);
    end if;
  end if;
  return new;
end $$;
drop trigger if exists trg_pin_profile_insert on public.profiles;
create trigger trg_pin_profile_insert before insert on public.profiles
  for each row execute function public.pin_profile_insert();

-- ----------------------------------------------------------------------------
-- 2. Posts pin: feed_pinned (admin) + boost_until (paid rpc_spend).
-- ----------------------------------------------------------------------------
create or replace function public.pin_post_privileged() returns trigger
language plpgsql as $$
begin
  if current_user = 'authenticated' then
    if not exists (select 1 from public.profiles p where p.id = auth.uid() and p.is_admin) then
      if tg_op = 'INSERT' then
        new.feed_pinned := false;
        new.boost_until := null;
      else
        new.feed_pinned := old.feed_pinned;
        new.boost_until := old.boost_until;
      end if;
    end if;
  end if;
  return new;
end $$;
drop trigger if exists trg_pin_post_privileged on public.posts;
create trigger trg_pin_post_privileged before insert or update on public.posts
  for each row execute function public.pin_post_privileged();

-- ----------------------------------------------------------------------------
-- 3. Notifications: announcement/support types and free-text body are
--    admin-only. actor_id must still be the caller.
-- ----------------------------------------------------------------------------
drop policy if exists notif_insert on public.notifications;
create policy notif_insert on public.notifications for insert to authenticated
  with check (
    actor_id = auth.uid()
    and (
      exists (select 1 from public.profiles p where p.id = auth.uid() and p.is_admin)
      or (
        type not in ('announcement', 'support')
        and coalesce(body, '') = ''
      )
    )
  );

-- ----------------------------------------------------------------------------
-- 4. Reports INSERT pin: no pre-actioned status / forged admin_reply.
-- ----------------------------------------------------------------------------
create or replace function public.pin_report_insert() returns trigger
language plpgsql as $$
begin
  if current_user = 'authenticated' then
    if not exists (select 1 from public.profiles p where p.id = auth.uid() and p.is_admin) then
      new.status      := 'open';
      new.admin_reply := null;
    end if;
  end if;
  return new;
end $$;
drop trigger if exists trg_pin_report_insert on public.reports;
create trigger trg_pin_report_insert before insert on public.reports
  for each row execute function public.pin_report_insert();

-- ----------------------------------------------------------------------------
-- 5–7. Intended admin policies (identical is_admin condition as v14/v18).
-- ----------------------------------------------------------------------------
drop policy if exists profiles_update_admin on public.profiles;
create policy profiles_update_admin on public.profiles for update to authenticated
  using (exists (select 1 from public.profiles p where p.id = auth.uid() and p.is_admin))
  with check (exists (select 1 from public.profiles p where p.id = auth.uid() and p.is_admin));

drop policy if exists reports_read_admin on public.reports;
create policy reports_read_admin on public.reports for select to authenticated
  using (exists (select 1 from public.profiles p where p.id = auth.uid() and p.is_admin));

drop policy if exists reports_update_admin on public.reports;
create policy reports_update_admin on public.reports for update to authenticated
  using (exists (select 1 from public.profiles p where p.id = auth.uid() and p.is_admin))
  with check (exists (select 1 from public.profiles p where p.id = auth.uid() and p.is_admin));

drop policy if exists txns_insert_admin on public.token_txns;
create policy txns_insert_admin on public.token_txns for insert to authenticated
  with check (exists (select 1 from public.profiles p where p.id = auth.uid() and p.is_admin));

drop policy if exists txns_read_admin on public.token_txns;
create policy txns_read_admin on public.token_txns for select to authenticated
  using (exists (select 1 from public.profiles p where p.id = auth.uid() and p.is_admin));

-- ----------------------------------------------------------------------------
-- Verification (read-only). Expect: 4 pin triggers listed, notif_insert
-- with the announcement/support restriction, 5 admin policies listed.
-- ----------------------------------------------------------------------------
select 'stage3-ok' as result;

select tgname, relname as table_name
from pg_trigger t join pg_class c on c.oid = t.tgrelid
where tgname in ('trg_pin_profile_privileged', 'trg_pin_profile_insert',
                 'trg_pin_post_privileged', 'trg_pin_report_insert')
order by tgname;

select tablename, policyname, cmd, with_check
from pg_policies
where schemaname = 'public'
  and policyname in ('notif_insert', 'profiles_update_admin',
                     'reports_read_admin', 'reports_update_admin',
                     'txns_insert_admin', 'txns_read_admin')
order by tablename, policyname;
