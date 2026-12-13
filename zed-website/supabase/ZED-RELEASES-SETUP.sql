-- ZED releases setup. Run this ONCE in Supabase > SQL Editor > New query > Run.
-- It is safe to run again. It needs setup.sql and upgrade-tiers-v12.sql to have been run before.
-- It adds: release plans (General / Pro / Pro Max), the file storage for uploaded installers,
-- download tracking, and the Download / Update button logic for customers.

-- 1. Extra columns on releases
alter table public.releases add column if not exists channel text not null default 'general';
do $$ begin
  if not exists (select 1 from pg_constraint where conname = 'releases_channel_check') then
    alter table public.releases add constraint releases_channel_check check (channel in ('general','pro','pro_max'));
  end if;
end $$;
alter table public.releases add column if not exists kind text not null default 'installer';
alter table public.releases add column if not exists file_name text;
alter table public.releases add column if not exists size_bytes bigint;
alter table public.releases add column if not exists source text not null default 'link';
alter table public.releases add column if not exists storage_path text;

-- 2. What each customer has downloaded (one row per customer per plan)
create table if not exists public.user_downloads(
  user_id uuid not null references public.profiles on delete cascade,
  channel text not null,
  version text not null,
  downloaded_at timestamptz default now(),
  primary key (user_id, channel));
alter table public.user_downloads enable row level security;
drop policy if exists ud_sel on public.user_downloads;
create policy ud_sel on public.user_downloads for select using (user_id = auth.uid() or public.is_admin());

-- 3. What this customer should see: Download, Update, or already up to date
drop function if exists public.my_release();
create function public.my_release()
returns table(rel_id bigint, rel_version text, rel_url text, rel_notes text, rel_file text, rel_size bigint, state text)
language plpgsql stable security definer set search_path = public as $$
declare ch text; r public.releases%rowtype; dv text;
begin
  if auth.uid() is null then return; end if;
  if not (public.is_admin() or exists(select 1 from public.profiles p where p.id = auth.uid() and p.access_status = 'active')) then return; end if;
  select coalesce(p.tier, 'general') into ch from public.profiles p where p.id = auth.uid();
  select * into r from public.releases x where x.active and x.kind = 'installer' and x.channel = coalesce(ch, 'general') order by x.id desc limit 1;
  if not found then return; end if;
  select d.version into dv from public.user_downloads d where d.user_id = auth.uid() and d.channel = coalesce(ch, 'general');
  return query select r.id, r.version, r.url, r.notes, r.file_name, r.size_bytes,
    case when dv is null then 'download' when dv = r.version then 'current' else 'update' end;
end $$;
grant execute on function public.my_release() to authenticated;

-- 4. Called when the customer presses Download or Update: remembers the version and returns the link
create or replace function public.record_download(p_release bigint) returns text
language plpgsql security definer set search_path = public as $$
declare ch text; r public.releases%rowtype;
begin
  if auth.uid() is null then raise exception 'Sign in first'; end if;
  if not (public.is_admin() or exists(select 1 from public.profiles p where p.id = auth.uid() and p.access_status = 'active')) then
    raise exception 'Downloads unlock when your access is active';
  end if;
  select coalesce(p.tier, 'general') into ch from public.profiles p where p.id = auth.uid();
  select * into r from public.releases x where x.id = p_release;
  if not found or not r.active or r.channel <> coalesce(ch, 'general') then raise exception 'This release is not available for your plan'; end if;
  insert into public.user_downloads(user_id, channel, version, downloaded_at) values (auth.uid(), coalesce(ch, 'general'), r.version, now())
    on conflict (user_id, channel) do update set version = excluded.version, downloaded_at = excluded.downloaded_at;
  return r.url;
end $$;
grant execute on function public.record_download(bigint) to authenticated;

-- 5. Storage for installers you upload from the admin page (public downloads, admin-only uploads)
insert into storage.buckets (id, name, public) values ('releases', 'releases', true)
  on conflict (id) do update set public = true;
drop policy if exists releases_admin_insert on storage.objects;
drop policy if exists releases_admin_update on storage.objects;
drop policy if exists releases_admin_delete on storage.objects;
create policy releases_admin_insert on storage.objects for insert to authenticated with check (bucket_id = 'releases' and public.is_admin());
create policy releases_admin_update on storage.objects for update to authenticated using (bucket_id = 'releases' and public.is_admin());
create policy releases_admin_delete on storage.objects for delete to authenticated using (bucket_id = 'releases' and public.is_admin());
