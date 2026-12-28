-- Optional category on personal map pins. Run once in the SQL Editor; safe to re-run.
alter table public.map_pins add column if not exists category text not null default '' check (char_length(category) <= 30);
grant insert (category), update (category) on public.map_pins to authenticated;
notify pgrst, 'reload schema';
