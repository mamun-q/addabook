-- ============================================================================
-- AddaBook security fix — STAGE 4 (2026-12-22)  *** NOT APPLIED ***
-- Project: eowrjgdvdntnpgyamuxl   Live: https://mamun-q.github.io/addabook/
-- Prepared by security audit 2026-12-22. Run in the Supabase SQL Editor
-- after review. Idempotent: safe to re-run. No app change required
-- (client ?v=41 already enforces the same upload rules; this makes them
-- server-side so a direct Storage API call cannot bypass them).
--
-- Gaps closed:
--   1. FILE UPLOAD (server-side): the public 'media' bucket had no mime/size
--      restriction in any repo file, so a signed-in user calling the Storage
--      API directly could upload e.g. text/html or image/svg+xml into their
--      own folder and share the public URL (stored XSS on the storage
--      origin / phishing page). Bucket now allows only image/video/audio
--      (no svg) + common document types for chat file sharing, max 50 MB.
--      NOTE: chat "send file" accepts arbitrary files in the UI; types not
--      listed here (zip/apk/...) will start failing server-side. Add a mime
--      type to the list below if a legitimate one is missed.
--   2. app_settings anon read: settings_read let ANON read every key,
--      including 'badwords' (the banned-word list — helps evasion) and
--      'economy'. Pre-login the app only needs features/announcement/system.
--      Anon now sees only those three keys; authenticated still sees all.
--   3. SERVER-SIDE RATE LIMIT: posts/comments/messages had only a client
--      8-second post guard (localStorage — trivially bypassed via REST).
--      Generous per-user caps via BEFORE INSERT triggers (admins exempt):
--      posts 20/hour, comments 120/hour, messages 600/hour. Normal use is
--      far below these; only scripted spam hits them.
--
-- ROLLBACK:
--   update storage.buckets set allowed_mime_types = null,
--     file_size_limit = null where id = 'media';
--   drop policy if exists settings_read_anon on public.app_settings;
--   drop policy if exists settings_read_auth on public.app_settings;
--   create policy settings_read on public.app_settings
--     for select to anon, authenticated using (true);
--   drop trigger if exists trg_rate_posts on public.posts;
--   drop trigger if exists trg_rate_comments on public.comments;
--   drop trigger if exists trg_rate_messages on public.messages;
-- ============================================================================

-- 1. Storage bucket mime + size limits ---------------------------------------
update storage.buckets
set file_size_limit = 52428800,  -- 50 MB
    allowed_mime_types = array[
      'image/jpeg','image/png','image/webp','image/gif','image/bmp',
      'image/avif','image/heic','image/heif',
      'video/mp4','video/webm','video/quicktime','video/3gpp',
      'audio/mpeg','audio/mp4','audio/ogg','audio/wav','audio/webm',
      'audio/aac','audio/3gpp','audio/x-m4a',
      'application/pdf','text/plain',
      'application/msword',
      'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
      'application/vnd.ms-excel',
      'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
      'application/zip','application/x-zip-compressed'
    ]
where id = 'media';

-- 2. app_settings: anon sees only pre-login keys -----------------------------
drop policy if exists settings_read on public.app_settings;
drop policy if exists settings_read_anon on public.app_settings;
drop policy if exists settings_read_auth on public.app_settings;
create policy settings_read_anon on public.app_settings
  for select to anon
  using (key in ('features','announcement','system'));
create policy settings_read_auth on public.app_settings
  for select to authenticated
  using (true);

-- 3. Server-side rate limits --------------------------------------------------
create or replace function public.rate_limit_guard()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_uid uuid := auth.uid();
  v_limit int := (tg_argv[0])::int;
  v_count int;
begin
  new.created_at := now();  -- pin: client-supplied backdating must not dodge the window
  if v_uid is null then return new; end if;
  if exists (select 1 from public.profiles p where p.id = v_uid and p.is_admin) then
    return new;
  end if;
  execute format(
    'select count(*) from public.%I where %I = $1 and created_at > now() - interval ''1 hour''',
    tg_table_name, tg_argv[1])
  into v_count using v_uid;
  if v_count >= v_limit then
    raise exception 'rate limit: too many % in the last hour', tg_table_name
      using errcode = 'P0001';
  end if;
  return new;
end;
$$;
revoke execute on function public.rate_limit_guard() from public, anon, authenticated;

drop trigger if exists trg_rate_posts on public.posts;
create trigger trg_rate_posts before insert on public.posts
  for each row execute function public.rate_limit_guard('20', 'user_id');

drop trigger if exists trg_rate_comments on public.comments;
create trigger trg_rate_comments before insert on public.comments
  for each row execute function public.rate_limit_guard('120', 'user_id');

drop trigger if exists trg_rate_messages on public.messages;
create trigger trg_rate_messages before insert on public.messages
  for each row execute function public.rate_limit_guard('600', 'sender_id');

-- Verification (expect: media row with limits; 2 settings_read_* policies;
-- 3 trg_rate_* triggers):
select id, file_size_limit, allowed_mime_types is not null as mime_restricted
from storage.buckets where id = 'media';
select policyname, roles from pg_policies
where schemaname = 'public' and tablename = 'app_settings';
select tgname from pg_trigger
where tgname like 'trg_rate_%' and not tgisinternal;

-- Indexes for the rate-limit count queries
create index if not exists idx_posts_user_created on public.posts (user_id, created_at);
create index if not exists idx_comments_user_created on public.comments (user_id, created_at);
create index if not exists idx_messages_sender_created on public.messages (sender_id, created_at);
