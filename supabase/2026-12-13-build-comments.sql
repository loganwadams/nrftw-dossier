-- Comments on community builds.
-- Run once in the Supabase dashboard: SQL Editor -> New query -> paste -> Run.
-- Safe to re-run. Run the language-filter file first if you have not (it defines text_is_clean).
--
-- What it adds:
--   build_comments - one row per comment on a public build (1-500 characters)
--   Anyone can READ comments on public builds. Signed-in users can add their own.
--   A comment can be deleted by its author or by the owner of the build it is on.
--   The author's name is filled in on the server from their profile, never taken from the page.
--   Comments go through the same language filter as build names, and are limited to one per 10 seconds.

do $$
declare idtype text;
begin
  select format_type(a.atttypid, a.atttypmod) into idtype
    from pg_attribute a where a.attrelid = 'public.builds'::regclass and a.attname = 'id';

  execute format($f$
    create table if not exists public.build_comments (
      id          bigint generated always as identity primary key,
      build_id    %s not null references public.builds(id) on delete cascade,
      user_id     uuid not null default auth.uid() references auth.users(id) on delete cascade,
      author_name text,
      body        text not null check (char_length(body) between 1 and 500),
      created_at  timestamptz not null default now()
    )$f$, idtype);
end $$;

create index if not exists build_comments_build_idx on public.build_comments (build_id, created_at);

alter table public.build_comments enable row level security;

create or replace function public.build_comments_before_insert() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  new.user_id := auth.uid();
  new.body := btrim(new.body);
  if not public.text_is_clean(new.body) then
    raise exception 'That text contains language that isn''t allowed here.';
  end if;
  if exists (select 1 from public.build_comments c where c.user_id = new.user_id and c.created_at > now() - interval '10 seconds') then
    raise exception 'Slow down a little before posting another comment.';
  end if;
  new.author_name := coalesce(nullif((select p.display_name from public.profiles p where p.user_id = new.user_id), ''), 'Anonymous');
  return new;
end $$;
drop trigger if exists build_comments_before_insert_trg on public.build_comments;
create trigger build_comments_before_insert_trg before insert on public.build_comments
  for each row execute function public.build_comments_before_insert();

-- Is this user the owner of the build? (the owner column is looked up, as in the profiles file)
create or replace function public.is_build_owner(bid anyelement) returns boolean
language plpgsql stable security definer set search_path = public as $$
declare owner_col text; ok boolean;
begin
  select column_name into owner_col from information_schema.columns
   where table_schema = 'public' and table_name = 'builds' and data_type = 'uuid'
     and column_name in ('user_id','owner_id','owner','uid','user','author_id','created_by')
   order by case column_name when 'user_id' then 0 else 1 end limit 1;
  if owner_col is null then return false; end if;
  execute format('select exists (select 1 from public.builds b where b.id = $1 and b.%I = auth.uid())', owner_col) into ok using bid;
  return coalesce(ok, false);
end $$;

drop policy if exists "comments on public builds are readable by anyone" on public.build_comments;
create policy "comments on public builds are readable by anyone"
  on public.build_comments for select
  using (exists (select 1 from public.builds b where b.id = build_id and b.is_public));

drop policy if exists "signed-in users can comment on public builds" on public.build_comments;
create policy "signed-in users can comment on public builds"
  on public.build_comments for insert
  with check (auth.uid() = user_id and exists (select 1 from public.builds b where b.id = build_id and b.is_public));

drop policy if exists "authors and build owners can delete comments" on public.build_comments;
create policy "authors and build owners can delete comments"
  on public.build_comments for delete
  using (auth.uid() = user_id or public.is_build_owner(build_id));

grant select on public.build_comments to anon, authenticated;
grant insert, delete on public.build_comments to authenticated;
grant select on public.builds to anon;
