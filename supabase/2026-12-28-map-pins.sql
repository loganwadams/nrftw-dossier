-- Personal pins on the Interactive Map.
-- Run once in the Supabase dashboard: SQL Editor -> New query -> paste -> Run.
-- Safe to re-run.
--
-- map_pins - one row per pin. Private: people can only see, add, change and delete their own.
-- Limits: name 1-40 characters, description up to 300, 200 pins per person.

create table if not exists public.map_pins (
  id          bigint generated always as identity primary key,
  user_id     uuid not null default auth.uid() references auth.users(id) on delete cascade,
  map         text not null check (map in ('isola','trench')),
  x           numeric(5,2) not null check (x between 0 and 100),
  y           numeric(5,2) not null check (y between 0 and 100),
  icon        text not null check (icon ~ '^[a-z0-9-]{1,40}$'),
  name        text not null check (char_length(btrim(name)) between 1 and 40 and char_length(name) <= 40),
  note        text not null default '' check (char_length(note) <= 300),
  created_at  timestamptz not null default now()
);
create index if not exists map_pins_user_idx on public.map_pins (user_id, created_at);

alter table public.map_pins enable row level security;

create or replace function public.map_pins_before_insert() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  new.user_id := auth.uid();
  if (select count(*) from public.map_pins p where p.user_id = new.user_id) >= 200 then
    raise exception 'You''ve reached the limit of 200 pins. Delete one to add another.';
  end if;
  return new;
end $$;
drop trigger if exists map_pins_before_insert_trg on public.map_pins;
create trigger map_pins_before_insert_trg before insert on public.map_pins
  for each row execute function public.map_pins_before_insert();

drop policy if exists "people read their own map pins" on public.map_pins;
create policy "people read their own map pins" on public.map_pins for select using (auth.uid() = user_id);
drop policy if exists "people add their own map pins" on public.map_pins;
create policy "people add their own map pins" on public.map_pins for insert with check (auth.uid() = user_id);
drop policy if exists "people change their own map pins" on public.map_pins;
create policy "people change their own map pins" on public.map_pins for update using (auth.uid() = user_id) with check (auth.uid() = user_id);
drop policy if exists "people delete their own map pins" on public.map_pins;
create policy "people delete their own map pins" on public.map_pins for delete using (auth.uid() = user_id);

revoke all on public.map_pins from anon, authenticated;
grant select, delete on public.map_pins to authenticated;
grant insert (map, x, y, icon, name, note) on public.map_pins to authenticated;
grant update (map, x, y, icon, name, note) on public.map_pins to authenticated;
