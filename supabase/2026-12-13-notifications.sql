-- Notifications for @mentions in build comments.
-- Run once in the Supabase dashboard: SQL Editor -> New query -> paste -> Run.
-- Safe to re-run. Needs the build_comments file to have been run first.
--
-- What it adds:
--   notifications - one row per person mentioned in a comment ("@username")
--   A trigger on build_comments that creates them. People never insert notifications themselves.
--   Each person can read, mark as read, and delete only their own notifications.

do $$
declare idtype text;
begin
  select format_type(a.atttypid, a.atttypmod) into idtype
    from pg_attribute a where a.attrelid = 'public.builds'::regclass and a.attname = 'id';

  execute format($f$
    create table if not exists public.notifications (
      id          bigint generated always as identity primary key,
      user_id     uuid not null references auth.users(id) on delete cascade,
      kind        text not null default 'mention',
      build_id    %s references public.builds(id) on delete cascade,
      comment_id  bigint references public.build_comments(id) on delete cascade,
      actor_name  text,
      build_name  text,
      snippet     text,
      created_at  timestamptz not null default now(),
      read_at     timestamptz
    )$f$, idtype);
end $$;

create index if not exists notifications_user_idx on public.notifications (user_id, created_at desc);

alter table public.notifications enable row level security;

drop policy if exists "people read their own notifications" on public.notifications;
create policy "people read their own notifications"
  on public.notifications for select using (auth.uid() = user_id);

drop policy if exists "people update their own notifications" on public.notifications;
create policy "people update their own notifications"
  on public.notifications for update using (auth.uid() = user_id) with check (auth.uid() = user_id);

drop policy if exists "people delete their own notifications" on public.notifications;
create policy "people delete their own notifications"
  on public.notifications for delete using (auth.uid() = user_id);

grant select, update, delete on public.notifications to authenticated;

-- When a comment is posted, notify everyone it @mentions (usernames are letters, numbers and underscores).
create or replace function public.build_comments_notify() returns trigger
language plpgsql security definer set search_path = public as $$
declare m text; target uuid; bname text; seen uuid[] := '{}';
begin
  select b.name into bname from public.builds b where b.id = new.build_id;
  for m in select (regexp_matches(new.body, '@([A-Za-z0-9_]{3,20})', 'g'))[1] loop
    select p.user_id into target from public.profiles p where lower(p.display_name) = lower(m) limit 1;
    if target is not null and target <> new.user_id and not (target = any(seen)) then
      seen := seen || target;
      insert into public.notifications (user_id, kind, build_id, comment_id, actor_name, build_name, snippet)
      values (target, 'mention', new.build_id, new.id, new.author_name, bname, left(new.body, 140));
    end if;
  end loop;
  return null;
end $$;

drop trigger if exists build_comments_notify_trg on public.build_comments;
create trigger build_comments_notify_trg after insert on public.build_comments
  for each row execute function public.build_comments_notify();
