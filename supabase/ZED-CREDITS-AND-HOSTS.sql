-- ZED: credit windows (reset every N hours), action costs, admin reset, and download hosts with fallback.
-- Run ONCE in Supabase > SQL Editor > New query > Run. Safe to run again.
-- Needs setup.sql, upgrade-tiers-v12.sql and ZED-RELEASES-SETUP.sql to have been run first.

-- 1. Settings with defaults (you can change them in Admin > Settings)
insert into public.settings(key,value) values
  ('credit_reset_hours', '3'::jsonb),
  ('action_costs', '{"chat":1,"imagine_build":5,"voice_to_model":2,"research":3,"describe_photo":3}'::jsonb),
  ('download_host', '"github"'::jsonb)
on conflict (key) do nothing;

-- 2. Hours in one credit window, and which window we are in right now
create or replace function public.credit_hours() returns numeric language sql stable as $$
  select greatest(coalesce((select (value #>> '{}')::numeric from public.settings where key = 'credit_reset_hours'), 3), 0.25)
$$;
create or replace function public.credit_window() returns bigint language sql stable as $$
  select floor(extract(epoch from now()) / (public.credit_hours() * 3600))::bigint
$$;

-- 3. Credits used per customer per window (replaces the midnight-only daily count)
create table if not exists public.credit_usage(
  user_id uuid not null references public.profiles on delete cascade,
  win bigint not null,
  used int not null default 0,
  primary key (user_id, win));
alter table public.credit_usage enable row level security;
drop policy if exists cu_sel on public.credit_usage;
create policy cu_sel on public.credit_usage for select using (user_id = auth.uid() or public.is_admin());

-- 4. Spend credits (same rules as before, now per window)
create or replace function public.ai_gate(uid uuid, cost int) returns jsonb language plpgsql security definer set search_path = public as $$
declare p public.profiles; etier text; lim int; u int; own text; w bigint := public.credit_window(); adm boolean; hrs numeric := public.credit_hours(); at timestamptz;
begin
  select * into p from public.profiles where id = uid;
  if not found then raise exception 'No account'; end if;
  adm := exists(select 1 from public.admins where user_id = uid);
  if p.access_status = 'suspended' then raise exception 'Your account is suspended'; end if;
  if not adm and (select value from public.settings where key = 'maintenance') = 'true'::jsonb then raise exception 'ZED is under maintenance'; end if;
  etier := case when p.tier <> 'general' and p.access_status = 'active' and (p.access_until is null or p.access_until > now()) then p.tier else 'general' end;
  if etier <> 'general' then
    select key into own from public.user_keys where user_id = uid;
    if own is not null then return jsonb_build_object('pool', 'own', 'key', own, 'remaining', null); end if;
  end if;
  lim := coalesce((select (value->>etier)::int from public.settings where key = 'tier_limits'), 100);
  insert into public.credit_usage(user_id, win, used) values (uid, w, 0) on conflict do nothing;
  update public.credit_usage set used = used + cost where user_id = uid and win = w and used + cost <= lim returning used into u;
  if u is null then
    at := to_timestamp((w + 1) * hrs * 3600);
    raise exception 'Your credits for now are finished. They refresh at % (Lagos time).', to_char(at at time zone 'Africa/Lagos', 'HH24:MI');
  end if;
  return jsonb_build_object('pool', case when etier = 'general' then 'basic' else 'pro' end, 'remaining', lim - u);
end $$;

-- 5. Give credits back if the AI call failed
drop function if exists public.ai_refund(uuid, int);
create function public.ai_refund(uid uuid, cost int) returns void language sql security definer set search_path = public as $$
  update public.credit_usage set used = greatest(used - cost, 0) where user_id = uid and win = public.credit_window()
$$;
grant execute on function public.ai_refund(uuid, int) to service_role;

-- 6. What the customer sees: credits left and when they refresh
create or replace function public.my_ai_status() returns jsonb language plpgsql security definer set search_path = public as $$
declare p public.profiles; etier text; lim int; u int; w bigint := public.credit_window(); hrs numeric := public.credit_hours();
begin
  select * into p from public.profiles where id = auth.uid();
  if not found then return '{}'::jsonb; end if;
  etier := case when p.tier <> 'general' and p.access_status = 'active' and (p.access_until is null or p.access_until > now()) then p.tier else 'general' end;
  lim := coalesce((select (value->>etier)::int from public.settings where key = 'tier_limits'), 100);
  select used into u from public.credit_usage where user_id = auth.uid() and win = w;
  u := coalesce(u, 0);
  return jsonb_build_object('tier', etier, 'limit', lim, 'used', u, 'remaining', greatest(lim - u, 0),
    'own_key', etier <> 'general' and exists(select 1 from public.user_keys where user_id = auth.uid()),
    'hours', hrs,
    'resets_at', to_char(to_timestamp((w + 1) * hrs * 3600) at time zone 'Africa/Lagos', 'HH24:MI'));
end $$;

-- 7. Admin reset: everyone (uid null) or one customer
create or replace function public.admin_reset_credits(uid uuid default null) returns int language plpgsql security definer set search_path = public as $$
declare n int;
begin
  if not public.is_admin() then raise exception 'Admins only'; end if;
  if uid is null then delete from public.credit_usage; else delete from public.credit_usage where user_id = uid; end if;
  get diagnostics n = row_count;
  return n;
end $$;
grant execute on function public.admin_reset_credits(uuid) to authenticated;

-- 8. Download hosts: each release can have several places the file is stored
alter table public.releases add column if not exists mirrors jsonb not null default '{}'::jsonb;

-- Picks the live host (set in Settings). If this release has no copy there, it uses the next one that exists.
create or replace function public.pick_link(r public.releases) returns text language sql stable as $$
  select coalesce(
    nullif(r.mirrors->>(select value #>> '{}' from public.settings where key = 'download_host'), ''),
    nullif(r.mirrors->>'r2', ''),
    nullif(r.mirrors->>'b2', ''),
    nullif(r.mirrors->>'github', ''),
    nullif(r.mirrors->>'supabase', ''),
    nullif(r.mirrors->>'other', ''),
    r.url)
$$;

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
  return query select r.id, r.version, public.pick_link(r), r.notes, r.file_name, r.size_bytes,
    case when dv is null then 'download' when dv = r.version then 'current' else 'update' end;
end $$;
grant execute on function public.my_release() to authenticated;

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
  return public.pick_link(r);
end $$;
grant execute on function public.record_download(bigint) to authenticated;
