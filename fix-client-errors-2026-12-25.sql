-- Production checklist 2026-12-25: client error tracking (#13) +
-- missing database indexes (#2). Apply via Supabase SQL editor /
-- management route. All statements idempotent.
--
-- client_errors: insert-only (any visitor may report, nobody reads
-- back through the API; admin reads via dashboard/service role).
create table if not exists public.client_errors (
  id bigint generated always as identity primary key,
  message text not null check (char_length(message) <= 300),
  source text not null default 'error' check (char_length(source) <= 40),
  page text not null default '' check (char_length(page) <= 200),
  ua text not null default '' check (char_length(ua) <= 200),
  created_at timestamptz not null default now()
);
alter table public.client_errors enable row level security;
drop policy if exists client_errors_insert on public.client_errors;
create policy client_errors_insert on public.client_errors
  for insert to anon, authenticated with check (true);
create index if not exists idx_client_errors_created
  on public.client_errors (created_at desc);

-- Indexes for the hot query paths (feed, comments, chat, notifications).
-- idx_posts_user_created / idx_comments_user_created /
-- idx_messages_sender_created already added in stage4 (2026-12-22).
create index if not exists idx_posts_created
  on public.posts (created_at desc);
create index if not exists idx_posts_group_created
  on public.posts (group_id, created_at desc);
create index if not exists idx_comments_post_created
  on public.comments (post_id, created_at);
create index if not exists idx_messages_conv_created
  on public.messages (conversation_id, created_at);
create index if not exists idx_notifications_user_created
  on public.notifications (user_id, created_at desc);
create index if not exists idx_conversation_members_user
  on public.conversation_members (user_id);
create index if not exists idx_likes_user
  on public.likes (user_id);
