-- AddaBook security fix STAGE 5 (2026-12-22) *** NOT APPLIED ***
-- Apply after stage 4, via Supabase SQL editor / apply-sql workflow.
-- 1. Fake friendship: insert could set status='accepted' directly and
--    update let either party accept/rewrite parties, unlocking
--    friends-only posts/profile/messaging (can_view_post trusts status).
-- 2. Same pattern in family_links.
-- 3. Page impersonation / non-member group posts: posts page_id/group_id
--    were unchecked. Admins exempt (official page posts).
-- Rollback: restore policies from schema.sql:268-269,284-285 and
-- schema-v8.sql fam_insert/fam_update; drop the two pin triggers.

drop policy if exists friends_insert on public.friendships;
create policy friends_insert on public.friendships for insert to authenticated
  with check (requester = auth.uid() and status = 'pending' and addressee <> auth.uid());
drop policy if exists friends_update on public.friendships;
create policy friends_update on public.friendships for update to authenticated
  using (addressee = auth.uid())
  with check (addressee = auth.uid() and status in ('pending','accepted'));

create or replace function public.pin_friendship_parties()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  new.requester := old.requester;
  new.addressee := old.addressee;
  return new;
end $$;
revoke execute on function public.pin_friendship_parties() from public, anon, authenticated;
drop trigger if exists trg_pin_friendship on public.friendships;
create trigger trg_pin_friendship before update on public.friendships
  for each row execute function public.pin_friendship_parties();

drop policy if exists fam_insert on public.family_links;
create policy fam_insert on public.family_links for insert to authenticated
  with check (from_id = auth.uid() and status = 'pending' and to_id <> auth.uid());
drop policy if exists fam_update on public.family_links;
create policy fam_update on public.family_links for update to authenticated
  using (to_id = auth.uid())
  with check (to_id = auth.uid() and status in ('pending','accepted'));

create or replace function public.pin_family_parties()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  new.from_id := old.from_id;
  new.to_id := old.to_id;
  return new;
end $$;
revoke execute on function public.pin_family_parties() from public, anon, authenticated;
drop trigger if exists trg_pin_family on public.family_links;
create trigger trg_pin_family before update on public.family_links
  for each row execute function public.pin_family_parties();

-- Page/group ownership on post insert+update (admins exempt).
-- NOTE: verify public.pages.created_by and posts.page_id exist live
-- (both are live-only in repo files) before applying this section.
drop policy if exists posts_insert_own on public.posts;
create policy posts_insert_own on public.posts for insert to authenticated
  with check (
    user_id = auth.uid()
    and (
      exists (select 1 from public.profiles p where p.id = auth.uid() and p.is_admin)
      or (
        (page_id is null or exists (select 1 from public.pages pg where pg.id = page_id and pg.created_by = auth.uid()))
        and (group_id is null or exists (select 1 from public.group_members gm where gm.group_id = group_id and gm.user_id = auth.uid()))
      )
    )
  );
drop policy if exists posts_update_own on public.posts;
create policy posts_update_own on public.posts for update to authenticated
  using (user_id = auth.uid())
  with check (
    user_id = auth.uid()
    and (
      exists (select 1 from public.profiles p where p.id = auth.uid() and p.is_admin)
      or (
        (page_id is null or exists (select 1 from public.pages pg where pg.id = page_id and pg.created_by = auth.uid()))
        and (group_id is null or exists (select 1 from public.group_members gm where gm.group_id = group_id and gm.user_id = auth.uid()))
      )
    )
  );
