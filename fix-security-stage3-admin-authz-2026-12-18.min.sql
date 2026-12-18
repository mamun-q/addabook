create or replace function public.pin_profile_privileged() returns trigger language plpgsql as $$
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
create trigger trg_pin_profile_privileged before update on public.profiles for each row execute function public.pin_profile_privileged();
create or replace function public.pin_profile_insert() returns trigger language plpgsql as $$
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
create trigger trg_pin_profile_insert before insert on public.profiles for each row execute function public.pin_profile_insert();
create or replace function public.pin_post_privileged() returns trigger language plpgsql as $$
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
create trigger trg_pin_post_privileged before insert or update on public.posts for each row execute function public.pin_post_privileged();
drop policy if exists notif_insert on public.notifications;
create policy notif_insert on public.notifications for insert to authenticated with check ( actor_id = auth.uid() and ( exists (select 1 from public.profiles p where p.id = auth.uid() and p.is_admin) or ( type not in ('announcement', 'support') and coalesce(body, '') = '' ) ) );
create or replace function public.pin_report_insert() returns trigger language plpgsql as $$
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
create trigger trg_pin_report_insert before insert on public.reports for each row execute function public.pin_report_insert();
drop policy if exists profiles_update_admin on public.profiles;
create policy profiles_update_admin on public.profiles for update to authenticated using (exists (select 1 from public.profiles p where p.id = auth.uid() and p.is_admin)) with check (exists (select 1 from public.profiles p where p.id = auth.uid() and p.is_admin));
drop policy if exists reports_read_admin on public.reports;
create policy reports_read_admin on public.reports for select to authenticated using (exists (select 1 from public.profiles p where p.id = auth.uid() and p.is_admin));
drop policy if exists reports_update_admin on public.reports;
create policy reports_update_admin on public.reports for update to authenticated using (exists (select 1 from public.profiles p where p.id = auth.uid() and p.is_admin)) with check (exists (select 1 from public.profiles p where p.id = auth.uid() and p.is_admin));
drop policy if exists txns_insert_admin on public.token_txns;
create policy txns_insert_admin on public.token_txns for insert to authenticated with check (exists (select 1 from public.profiles p where p.id = auth.uid() and p.is_admin));
drop policy if exists txns_read_admin on public.token_txns;
create policy txns_read_admin on public.token_txns for select to authenticated using (exists (select 1 from public.profiles p where p.id = auth.uid() and p.is_admin));
select 'stage3-ok' as result;
select tgname, relname as table_name from pg_trigger t join pg_class c on c.oid = t.tgrelid where tgname in ('trg_pin_profile_privileged', 'trg_pin_profile_insert', 'trg_pin_post_privileged', 'trg_pin_report_insert') order by tgname;
select tablename, policyname, cmd, with_check from pg_policies where schemaname = 'public' and policyname in ('notif_insert', 'profiles_update_admin', 'reports_read_admin', 'reports_update_admin', 'txns_insert_admin', 'txns_read_admin') order by tablename, policyname;
