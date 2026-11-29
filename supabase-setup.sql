-- Better Self: Tabelle für die Daten jedes Kontos
-- In Supabase: SQL Editor → New query → alles einfügen → Run
-- Legt nur Neues an und ändert nichts Bestehendes.

create table if not exists public.bs_data (
  user_id uuid primary key references auth.users(id) on delete cascade,
  data jsonb not null default '{}'::jsonb,
  name text,
  updated_at timestamptz not null default now()
);

alter table public.bs_data enable row level security;

-- Jeder darf nur seine eigenen Daten sehen und ändern
drop policy if exists "bs_select_own" on public.bs_data;
drop policy if exists "bs_insert_own" on public.bs_data;
drop policy if exists "bs_update_own" on public.bs_data;
drop policy if exists "bs_delete_own" on public.bs_data;
create policy "bs_select_own" on public.bs_data for select using (auth.uid() = user_id);
create policy "bs_insert_own" on public.bs_data for insert with check (auth.uid() = user_id);
create policy "bs_update_own" on public.bs_data for update using (auth.uid() = user_id) with check (auth.uid() = user_id);
create policy "bs_delete_own" on public.bs_data for delete using (auth.uid() = user_id);

-- Damit "Konto löschen" in der App auch die Anmeldung selbst entfernt
create or replace function public.delete_user()
returns void
language plpgsql
security definer
set search_path = public
as $$
begin
  delete from auth.users where id = auth.uid();
end;
$$;
revoke all on function public.delete_user() from public, anon;
grant execute on function public.delete_user() to authenticated;
