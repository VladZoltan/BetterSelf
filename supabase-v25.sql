-- Better Self V2.5: Stufen (Abo), Testphase, Statistik, öffentliches Profil, KI-Limit
-- In Supabase: SQL Editor -> New query -> alles einfügen -> Run. Einmal ausführen reicht.
-- Bestehende Tabellen (bs_data, bs_shared) und Daten werden NICHT verändert.

-- 1) Stufe pro Nutzer: free / plus / premium / universe + Ablaufdatum + Testphase
create table if not exists public.bs_plans (
  user_id uuid primary key references auth.users(id) on delete cascade,
  plan text not null default 'free' check (plan in ('free','plus','premium','universe')),
  expires_at timestamptz,
  trial_until timestamptz,
  trial_used boolean not null default false,
  stripe_customer text,
  stripe_sub text,
  updated_at timestamptz not null default now()
);
alter table public.bs_plans enable row level security;
drop policy if exists "plans_read_own" on public.bs_plans;
create policy "plans_read_own" on public.bs_plans for select to authenticated using (user_id = auth.uid());
-- Absichtlich KEINE Regel zum Schreiben: Nutzer können ihre Stufe nicht selbst ändern.
-- Schreiben dürfen nur die Funktion bs_start_trial (unten) und später der Stripe-Webhook (Service-Key).

-- 2) Admins (nur du). Liest niemand über die App.
create table if not exists public.bs_admins (user_id uuid primary key references auth.users(id) on delete cascade);
alter table public.bs_admins enable row level security;

create or replace function public.bs_is_admin() returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.bs_admins where user_id = auth.uid());
$$;
revoke all on function public.bs_is_admin() from public, anon;
grant execute on function public.bs_is_admin() to authenticated;

-- 3) 7 Tage Premium gratis testen (nur einmal pro Konto)
create or replace function public.bs_start_trial() returns void
language plpgsql security definer set search_path = public as $$
begin
  if auth.uid() is null then raise exception 'not signed in'; end if;
  insert into public.bs_plans (user_id, trial_until, trial_used)
  values (auth.uid(), now() + interval '7 days', true)
  on conflict (user_id) do update
    set trial_until = now() + interval '7 days', trial_used = true, updated_at = now()
    where public.bs_plans.trial_used = false;
end;
$$;
revoke all on function public.bs_start_trial() from public, anon;
grant execute on function public.bs_start_trial() to authenticated;

-- 4) Datenschutzfreundliche Statistik: nur Ereignisnamen, keine Inhalte, keine IP, keine externen Dienste
create table if not exists public.bs_events (
  id bigserial primary key,
  uid uuid references auth.users(id) on delete set null,
  did text check (did is null or char_length(did) <= 40),
  day date not null default current_date,
  ev text not null check (char_length(ev) <= 40),
  meta text check (meta is null or char_length(meta) <= 80),
  created_at timestamptz not null default now()
);
create index if not exists bs_events_day on public.bs_events (day);
create index if not exists bs_events_ev on public.bs_events (ev, day);
alter table public.bs_events enable row level security;
drop policy if exists "events_insert" on public.bs_events;
create policy "events_insert" on public.bs_events for insert to anon, authenticated
  with check (uid is null or uid = auth.uid());
-- Lesen nur über bs_admin_stats (unten).

create or replace function public.bs_admin_stats() returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare r jsonb;
begin
  if not exists (select 1 from public.bs_admins where user_id = auth.uid()) then
    raise exception 'not allowed';
  end if;
  with who as (
    select coalesce(did, uid::text) as k, day, ev from public.bs_events where coalesce(did, uid::text) is not null
  ), first as (
    select k, min(day) as d0 from who group by k
  ), d1 as (
    select count(*) filter (where f.d0 <= current_date - 1) as base,
           count(*) filter (where f.d0 <= current_date - 1 and exists (select 1 from who w where w.k = f.k and w.day = f.d0 + 1)) as ok
    from first f
  ), d7 as (
    select count(*) filter (where f.d0 <= current_date - 7) as base,
           count(*) filter (where f.d0 <= current_date - 7 and exists (select 1 from who w where w.k = f.k and w.day >= f.d0 + 7)) as ok
    from first f
  ), act7 as (
    select count(distinct k) as n from who where day > current_date - 7
  ), mis7 as (
    select count(*) as n, count(distinct k) as u from who where ev = 'mis' and day > current_date - 7
  ), paid as (
    select plan, count(*) as n from public.bs_plans
    where plan <> 'free' and (expires_at is null or expires_at > now()) group by plan
  )
  select jsonb_build_object(
    'users', (select count(*) from first),
    'active7', (select n from act7),
    'd1', case when (select base from d1) > 0 then (select ok::float / base from d1) end,
    'd7', case when (select base from d7) > 0 then (select ok::float / base from d7) end,
    'mis7', (select n from mis7),
    'mis_rate', case when (select n from act7) > 0 then (select u from mis7)::float / (select n from act7) end,
    'pw7', (select count(*) from who where ev = 'pw_view' and day > current_date - 7),
    'trials', (select count(*) from public.bs_plans where trial_used),
    'plans', jsonb_build_object(
      'free', (select count(*) from auth.users) - coalesce((select sum(n) from paid), 0),
      'plus', coalesce((select n from paid where plan = 'plus'), 0),
      'premium', coalesce((select n from paid where plan = 'premium'), 0),
      'universe', coalesce((select n from paid where plan = 'universe'), 0))
  ) into r;
  return r;
end;
$$;
revoke all on function public.bs_admin_stats() from public, anon;
grant execute on function public.bs_admin_stats() to authenticated;

-- 5) Öffentliches Universe-Profil (nur Stufe Universe, nur wenn der Nutzer es einschaltet)
create table if not exists public.bs_public (
  id uuid primary key references auth.users(id) on delete cascade,
  slug text unique not null check (slug ~ '^[a-z0-9]{6,16}$'),
  data jsonb not null check (octet_length(data::text) < 20000),
  updated_at timestamptz not null default now()
);
alter table public.bs_public enable row level security;
drop policy if exists "pub_read" on public.bs_public;
drop policy if exists "pub_insert_own" on public.bs_public;
drop policy if exists "pub_update_own" on public.bs_public;
drop policy if exists "pub_delete_own" on public.bs_public;
create policy "pub_read" on public.bs_public for select to anon, authenticated using (true);
create policy "pub_insert_own" on public.bs_public for insert to authenticated with check (id = auth.uid());
create policy "pub_update_own" on public.bs_public for update to authenticated using (id = auth.uid()) with check (id = auth.uid());
create policy "pub_delete_own" on public.bs_public for delete to authenticated using (id = auth.uid());

-- 6) Zähler für den KI-Coach (nur die Edge Function "coach" schreibt hier, mit dem Service-Key)
create table if not exists public.bs_ai_usage (
  user_id uuid references auth.users(id) on delete cascade,
  week text not null,
  chat int not null default 0,
  other int not null default 0,
  primary key (user_id, week)
);
alter table public.bs_ai_usage enable row level security;

-- 7) "Konto löschen" entfernt jetzt auch Stufe, öffentliches Profil und KI-Zähler
create or replace function public.delete_user() returns void
language plpgsql security definer set search_path = public as $$
begin
  delete from public.bs_shared where id = auth.uid()::text;
  delete from public.bs_public where id = auth.uid();
  delete from public.bs_plans where user_id = auth.uid();
  delete from public.bs_ai_usage where user_id = auth.uid();
  update public.bs_events set uid = null where uid = auth.uid();
  delete from auth.users where id = auth.uid();
end;
$$;
revoke all on function public.delete_user() from public, anon;
grant execute on function public.delete_user() to authenticated;

-- 8) DICH als Admin eintragen: E-Mail unten ersetzen und diese Zeile ausführen
-- insert into public.bs_admins (user_id) select id from auth.users where email = 'DEINE-EMAIL@beispiel.de' on conflict do nothing;
