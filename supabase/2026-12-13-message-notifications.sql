-- Show new private messages in the notifications bell.
-- Run once in the Supabase dashboard: SQL Editor -> New query -> paste -> Run.
-- Safe to re-run. Needs the messages file and the notifications file to have been run first.
--
-- A new message adds one notification for the person who received it. While that person has not
-- read the conversation, further messages from the same person update that one notification
-- instead of adding more. Opening the conversation marks it read.

alter table public.notifications add column if not exists conversation_id bigint references public.conversations(id) on delete cascade;

create or replace function public.messages_notify() returns trigger
language plpgsql security definer set search_path = public as $$
declare c public.conversations; rcpt uuid; nm text; nid bigint;
begin
  select * into c from public.conversations where id = new.conversation_id;
  if not found then return null; end if;
  rcpt := case when c.user_a = new.sender_id then c.user_b else c.user_a end;
  select p.display_name into nm from public.profiles p where p.user_id = new.sender_id;
  select n.id into nid from public.notifications n
   where n.user_id = rcpt and n.kind = 'message' and n.conversation_id = new.conversation_id and n.read_at is null limit 1;
  if nid is not null then
    update public.notifications set snippet = left(new.body, 140), actor_name = nm, created_at = now() where id = nid;
  else
    insert into public.notifications (user_id, kind, conversation_id, actor_name, snippet)
    values (rcpt, 'message', new.conversation_id, nm, left(new.body, 140));
  end if;
  return null;
end $$;

drop trigger if exists messages_notify_trg on public.messages;
create trigger messages_notify_trg after insert on public.messages
  for each row execute function public.messages_notify();

create or replace function public.mark_conversation_read(conv bigint) returns void
language plpgsql security definer set search_path = public as $$
begin
  update public.messages m set read_at = now()
   where m.conversation_id = conv and m.sender_id <> auth.uid() and m.read_at is null
     and exists (select 1 from public.conversations c where c.id = conv and (c.user_a = auth.uid() or c.user_b = auth.uid()));
  update public.notifications set read_at = now()
   where user_id = auth.uid() and kind = 'message' and conversation_id = conv and read_at is null;
end $$;
revoke all on function public.mark_conversation_read(bigint) from public;
grant execute on function public.mark_conversation_read(bigint) to authenticated;
