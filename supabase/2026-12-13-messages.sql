-- Private messages between signed-in users.
-- Run once in the Supabase dashboard: SQL Editor -> New query -> paste -> Run.
-- Safe to re-run. Run the language-filter file first if you have not (it defines text_is_clean).
--
-- How it works:
--   conversations - one row per pair of people. The first message from a stranger makes it a
--                   'pending' request that the other person accepts or declines. Once accepted
--                   (or once they reply) both can message freely.
--   messages      - one row per message (1-1000 characters).
--   blocks        - who has blocked whom. A block stops all messages in both directions.
--   Nobody writes to these tables directly: everything goes through the functions below, which
--   take the sender from the login (never from the page), run the language filter, limit speed
--   to one message per 2 seconds, and refuse blocked or self messages.
--   People can read only their own conversations and messages.

create table if not exists public.conversations (
  id              bigint generated always as identity primary key,
  user_a          uuid not null references auth.users(id) on delete cascade,
  user_b          uuid not null references auth.users(id) on delete cascade,
  requested_by    uuid not null references auth.users(id) on delete cascade,
  status          text not null default 'pending' check (status in ('pending','accepted')),
  hidden_a        boolean not null default false,
  hidden_b        boolean not null default false,
  created_at      timestamptz not null default now(),
  last_message_at timestamptz not null default now(),
  check (user_a < user_b),
  unique (user_a, user_b)
);
create index if not exists conversations_a_idx on public.conversations (user_a, last_message_at desc);
create index if not exists conversations_b_idx on public.conversations (user_b, last_message_at desc);

create table if not exists public.messages (
  id              bigint generated always as identity primary key,
  conversation_id bigint not null references public.conversations(id) on delete cascade,
  sender_id       uuid not null references auth.users(id) on delete cascade,
  body            text not null check (char_length(body) between 1 and 1000),
  created_at      timestamptz not null default now(),
  read_at         timestamptz
);
create index if not exists messages_conv_idx on public.messages (conversation_id, created_at);

create table if not exists public.blocks (
  blocker_id uuid not null references auth.users(id) on delete cascade,
  blocked_id uuid not null references auth.users(id) on delete cascade,
  created_at timestamptz not null default now(),
  primary key (blocker_id, blocked_id)
);

alter table public.conversations enable row level security;
alter table public.messages enable row level security;
alter table public.blocks enable row level security;

drop policy if exists "people read their conversations" on public.conversations;
create policy "people read their conversations" on public.conversations for select
  using (auth.uid() = user_a or auth.uid() = user_b);

drop policy if exists "people read their messages" on public.messages;
create policy "people read their messages" on public.messages for select
  using (exists (select 1 from public.conversations c where c.id = conversation_id
                 and (auth.uid() = c.user_a or auth.uid() = c.user_b)));

drop policy if exists "people read their blocks" on public.blocks;
create policy "people read their blocks" on public.blocks for select using (auth.uid() = blocker_id);

grant select on public.conversations, public.messages, public.blocks to authenticated;

-- ---- send a message (starts a request if there is no conversation yet)
create or replace function public.send_message(to_user uuid, msg text) returns bigint
language plpgsql security definer set search_path = public as $$
declare me uuid := auth.uid(); a uuid; b uuid; c public.conversations; body text := btrim(msg); n int; mid bigint;
begin
  if me is null then raise exception 'Log in to send messages.'; end if;
  if to_user is null or to_user = me then raise exception 'You cannot message yourself.'; end if;
  if body is null or char_length(body) < 1 then raise exception 'Write a message first.'; end if;
  if char_length(body) > 1000 then raise exception 'Messages are limited to 1000 characters.'; end if;
  if not public.text_is_clean(body) then raise exception 'That text contains language that isn''t allowed here.'; end if;
  if not exists (select 1 from public.profiles p where p.user_id = to_user) then raise exception 'That person could not be found.'; end if;
  if exists (select 1 from public.blocks k where (k.blocker_id = me and k.blocked_id = to_user) or (k.blocker_id = to_user and k.blocked_id = me)) then
    raise exception 'You cannot message this person.';
  end if;
  if exists (select 1 from public.messages m where m.sender_id = me and m.created_at > now() - interval '2 seconds') then
    raise exception 'Slow down a little.';
  end if;
  a := least(me, to_user); b := greatest(me, to_user);
  select * into c from public.conversations where user_a = a and user_b = b;
  if not found then
    insert into public.conversations (user_a, user_b, requested_by) values (a, b, me) returning * into c;
  elsif c.status = 'pending' then
    if c.requested_by = me then
      select count(*) into n from public.messages where conversation_id = c.id;
      if n >= 1 then raise exception 'Wait for them to accept your message request.'; end if;
    else
      update public.conversations set status = 'accepted' where id = c.id;   -- replying accepts
    end if;
  end if;
  insert into public.messages (conversation_id, sender_id, body) values (c.id, me, body) returning id into mid;
  update public.conversations set last_message_at = now(), hidden_a = false, hidden_b = false where id = c.id;
  return c.id;
end $$;

-- ---- accept or decline a request
create or replace function public.respond_message_request(conv bigint, accept boolean) returns void
language plpgsql security definer set search_path = public as $$
declare me uuid := auth.uid(); c public.conversations;
begin
  select * into c from public.conversations where id = conv and (user_a = me or user_b = me);
  if not found or c.status <> 'pending' or c.requested_by = me then raise exception 'That request is not available.'; end if;
  if accept then update public.conversations set status = 'accepted' where id = conv;
  else delete from public.conversations where id = conv; end if;
end $$;

-- ---- my inbox: one row per conversation with the other person's name and photo
create or replace function public.my_conversations() returns table (
  id bigint, other_id uuid, other_name text, other_avatar text, status text, requested_by uuid,
  last_body text, last_sender uuid, last_message_at timestamptz, unread bigint)
language sql stable security definer set search_path = public as $$
  select c.id,
         case when c.user_a = auth.uid() then c.user_b else c.user_a end,
         p.display_name, p.avatar_url, c.status, c.requested_by,
         lm.body, lm.sender_id, c.last_message_at,
         (select count(*) from public.messages m where m.conversation_id = c.id and m.sender_id <> auth.uid() and m.read_at is null)
    from public.conversations c
    left join public.profiles p on p.user_id = case when c.user_a = auth.uid() then c.user_b else c.user_a end
    left join lateral (select m.body, m.sender_id from public.messages m where m.conversation_id = c.id order by m.created_at desc limit 1) lm on true
   where (c.user_a = auth.uid() and not c.hidden_a) or (c.user_b = auth.uid() and not c.hidden_b)
   order by c.last_message_at desc
   limit 100
$$;

create or replace function public.unread_message_count() returns bigint
language sql stable security definer set search_path = public as $$
  select count(*) from public.messages m join public.conversations c on c.id = m.conversation_id
   where m.sender_id <> auth.uid() and m.read_at is null
     and ((c.user_a = auth.uid() and not c.hidden_a) or (c.user_b = auth.uid() and not c.hidden_b))
$$;

create or replace function public.mark_conversation_read(conv bigint) returns void
language sql security definer set search_path = public as $$
  update public.messages m set read_at = now()
   where m.conversation_id = conv and m.sender_id <> auth.uid() and m.read_at is null
     and exists (select 1 from public.conversations c where c.id = conv and (c.user_a = auth.uid() or c.user_b = auth.uid()))
$$;

-- ---- remove a conversation from my inbox (it comes back if they write again)
create or replace function public.hide_conversation(conv bigint) returns void
language sql security definer set search_path = public as $$
  update public.conversations set hidden_a = hidden_a or (user_a = auth.uid()), hidden_b = hidden_b or (user_b = auth.uid())
   where id = conv and (user_a = auth.uid() or user_b = auth.uid())
$$;

-- ---- block / unblock
create or replace function public.block_user(target uuid) returns void
language plpgsql security definer set search_path = public as $$
begin
  if auth.uid() is null or target is null or target = auth.uid() then return; end if;
  insert into public.blocks (blocker_id, blocked_id) values (auth.uid(), target) on conflict do nothing;
  update public.conversations set hidden_a = hidden_a or (user_a = auth.uid()), hidden_b = hidden_b or (user_b = auth.uid())
   where (user_a = auth.uid() and user_b = target) or (user_b = auth.uid() and user_a = target);
end $$;

create or replace function public.unblock_user(target uuid) returns void
language sql security definer set search_path = public as $$
  delete from public.blocks where blocker_id = auth.uid() and blocked_id = target
$$;

create or replace function public.am_blocking(target uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.blocks where blocker_id = auth.uid() and blocked_id = target)
$$;

revoke all on function public.send_message(uuid, text), public.respond_message_request(bigint, boolean), public.my_conversations(),
  public.unread_message_count(), public.mark_conversation_read(bigint), public.hide_conversation(bigint),
  public.block_user(uuid), public.unblock_user(uuid), public.am_blocking(uuid) from public;
grant execute on function public.send_message(uuid, text), public.respond_message_request(bigint, boolean), public.my_conversations(),
  public.unread_message_count(), public.mark_conversation_read(bigint), public.hide_conversation(bigint),
  public.block_user(uuid), public.unblock_user(uuid), public.am_blocking(uuid) to authenticated;

-- ---- live updates: new messages appear without refreshing
do $$ begin
  begin alter publication supabase_realtime add table public.messages; exception when duplicate_object then null; end;
  begin alter publication supabase_realtime add table public.conversations; exception when duplicate_object then null; end;
end $$;
