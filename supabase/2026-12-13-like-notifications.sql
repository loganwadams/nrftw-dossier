-- Notify a build's owner when someone likes it.
-- Run once in the Supabase dashboard: SQL Editor -> New query -> paste -> Run.
-- Safe to re-run. Needs the notifications file to have been run first.
-- Liking your own build does nothing, and unliking then liking again does not notify twice.

create or replace function public.build_likes_notify() returns trigger
language plpgsql security definer set search_path = public as $$
declare j jsonb; owner uuid; bname text; actor text;
begin
  select to_jsonb(b) into j from public.builds b where b.id = new.build_id;
  if j is null then return null; end if;
  begin
    owner := coalesce(j->>'user_id', j->>'owner_id', j->>'owner', j->>'uid', j->>'author_id', j->>'created_by', j->>'user')::uuid;
  exception when others then return null;
  end;
  if owner is null or owner = new.user_id then return null; end if;
  bname := j->>'name';
  select p.display_name into actor from public.profiles p where p.user_id = new.user_id limit 1;
  actor := coalesce(actor, 'Someone');
  if exists (select 1 from public.notifications n where n.user_id = owner and n.kind = 'like' and n.build_id = new.build_id and n.actor_name = actor) then
    return null;
  end if;
  insert into public.notifications (user_id, kind, build_id, actor_name, build_name)
  values (owner, 'like', new.build_id, actor, bname);
  return null;
end $$;

drop trigger if exists build_likes_notify_trg on public.build_likes;
create trigger build_likes_notify_trg after insert on public.build_likes
  for each row execute function public.build_likes_notify();
