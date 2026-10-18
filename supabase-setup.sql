-- Изолированное пространство Кинодома. Не изменяет таблицы семейного бюджета.
begin;
create schema if not exists kinodom_private;
revoke all on schema kinodom_private from public;
grant usage on schema kinodom_private to authenticated;
create table if not exists public.kinodom_rooms (
 id uuid primary key default gen_random_uuid(), owner_id uuid not null references auth.users(id),
 invite_hash text not null unique, created_at timestamptz not null default now()
);
create table if not exists public.kinodom_members (
 room_id uuid not null references public.kinodom_rooms(id) on delete cascade,
 user_id uuid not null references auth.users(id) on delete cascade, slot smallint not null check(slot in(0,1)),
 name text not null check(length(name) between 1 and 30), primary key(room_id,user_id), unique(room_id,slot), unique(user_id)
);
create table if not exists public.kinodom_events (
 id uuid primary key, seq bigint generated always as identity unique,
 room_id uuid not null references public.kinodom_rooms(id) on delete cascade,
 user_id uuid not null references auth.users(id), slot smallint check(slot in(0,1)),
 entity text not null check(length(entity) between 1 and 180), field text not null check(length(field) between 1 and 80),
 value jsonb, client_at bigint not null check(client_at>0), created_at timestamptz not null default now(),
 check(octet_length(value::text)<=3000000),
 check((slot is null and field in('meta','status','deleted','links','jointProposal')) or
       (slot is not null and (field in('interest','note','rating','review','watched','watchedAt','jointDate','completedAt') or field~'^ep:[0-9]{1,3}:[0-9]{1,4}$')))
);
create index if not exists kinodom_events_room_seq on public.kinodom_events(room_id,seq);
create index if not exists kinodom_events_user on public.kinodom_events(user_id);
create index if not exists kinodom_rooms_owner on public.kinodom_rooms(owner_id);
alter table public.kinodom_rooms enable row level security;
alter table public.kinodom_members enable row level security;
alter table public.kinodom_events enable row level security;
-- SECURITY DEFINER нужен только для проверки членства и атомарного создания пары.
-- Все реализации в неэкспонируемой схеме, фиксированный search_path, auth.uid проверяется.
create or replace function kinodom_private.member_slot(target uuid) returns smallint
language sql stable security definer set search_path='' as $$
 select m.slot from public.kinodom_members m where m.room_id=target and m.user_id=(select auth.uid());
$$;
revoke all on function kinodom_private.member_slot(uuid) from public,anon;
grant execute on function kinodom_private.member_slot(uuid) to authenticated;
drop policy if exists kinodom_room_read on public.kinodom_rooms;
create policy kinodom_room_read on public.kinodom_rooms for select to authenticated using(kinodom_private.member_slot(id) is not null);
drop policy if exists kinodom_member_read on public.kinodom_members;
create policy kinodom_member_read on public.kinodom_members for select to authenticated using(kinodom_private.member_slot(room_id) is not null);
drop policy if exists kinodom_event_read on public.kinodom_events;
create policy kinodom_event_read on public.kinodom_events for select to authenticated using(kinodom_private.member_slot(room_id) is not null);
drop policy if exists kinodom_event_insert on public.kinodom_events;
create policy kinodom_event_insert on public.kinodom_events for insert to authenticated with check(
 user_id=(select auth.uid()) and kinodom_private.member_slot(room_id) is not null
 and (slot is null or slot=kinodom_private.member_slot(room_id))
 and client_at <= (extract(epoch from now())*1000)::bigint+300000
);
revoke all on public.kinodom_rooms,public.kinodom_members,public.kinodom_events from anon;
revoke all on public.kinodom_rooms,public.kinodom_members,public.kinodom_events from authenticated;
grant select on public.kinodom_rooms,public.kinodom_members,public.kinodom_events to authenticated;
grant insert on public.kinodom_events to authenticated;
grant usage,select on sequence public.kinodom_events_seq_seq to authenticated;
create or replace function kinodom_private.create_room(member_name text) returns jsonb
language plpgsql security definer set search_path='' as $$
declare u uuid:=auth.uid(); r uuid; code text;
begin
 if u is null then raise exception 'Войдите в аккаунт';end if;
 if length(trim(member_name)) not between 1 and 30 then raise exception 'Введите имя';end if;
 if exists(select 1 from public.kinodom_members where user_id=u) then raise exception 'Вы уже состоите в паре';end if;
 code:=replace(gen_random_uuid()::text,'-','')||replace(gen_random_uuid()::text,'-','');
 insert into public.kinodom_rooms(owner_id,invite_hash) values(u,encode(sha256(convert_to(code,'UTF8')),'hex')) returning id into r;
 insert into public.kinodom_members values(r,u,0,trim(member_name));
 return jsonb_build_object('room_id',r,'slot',0,'invite_code',code);
end $$;
create or replace function kinodom_private.join_room(invite_code text,member_name text) returns jsonb
language plpgsql security definer set search_path='' as $$
declare u uuid:=auth.uid(); r uuid;
begin
 if u is null then raise exception 'Войдите в аккаунт';end if;
 if length(trim(member_name)) not between 1 and 30 then raise exception 'Введите имя';end if;
 if exists(select 1 from public.kinodom_members where user_id=u) then raise exception 'Вы уже состоите в паре';end if;
 if length(invite_code)<>64 then raise exception 'Неверный код приглашения';end if;
 select id into r from public.kinodom_rooms where invite_hash=encode(sha256(convert_to(invite_code,'UTF8')),'hex') for update;
 if r is null then raise exception 'Неверный код приглашения';end if;
 if (select count(*) from public.kinodom_members where room_id=r)>=2 then raise exception 'В этой паре уже два участника';end if;
 insert into public.kinodom_members values(r,u,1,trim(member_name));
 -- Код становится непригодным после присоединения второго участника.
 update public.kinodom_rooms set invite_hash=encode(sha256(convert_to(gen_random_uuid()::text,'UTF8')),'hex') where id=r;
 return jsonb_build_object('room_id',r,'slot',1);
end $$;
create or replace function kinodom_private.rotate_invite() returns jsonb
language plpgsql security definer set search_path='' as $$
declare u uuid:=auth.uid(); code text; r uuid;
begin
 if u is null then raise exception 'Войдите в аккаунт';end if;
 select id into r from public.kinodom_rooms where owner_id=u;
 if r is null then raise exception 'Только создатель пары может получить код';end if;
 if (select count(*) from public.kinodom_members where room_id=r)>=2 then raise exception 'В паре уже два участника';end if;
 code:=replace(gen_random_uuid()::text,'-','')||replace(gen_random_uuid()::text,'-','');
 update public.kinodom_rooms set invite_hash=encode(sha256(convert_to(code,'UTF8')),'hex') where id=r;
 return jsonb_build_object('invite_code',code);
end $$;
revoke all on function kinodom_private.create_room(text),kinodom_private.join_room(text,text),kinodom_private.rotate_invite() from public,anon;
grant execute on function kinodom_private.create_room(text),kinodom_private.join_room(text,text),kinodom_private.rotate_invite() to authenticated;
create or replace function public.kinodom_create_room(member_name text) returns jsonb language sql security invoker set search_path='' as $$select kinodom_private.create_room(member_name)$$;
create or replace function public.kinodom_join_room(invite_code text,member_name text) returns jsonb language sql security invoker set search_path='' as $$select kinodom_private.join_room(invite_code,member_name)$$;
create or replace function public.kinodom_rotate_invite() returns jsonb language sql security invoker set search_path='' as $$select kinodom_private.rotate_invite()$$;
revoke all on function public.kinodom_create_room(text),public.kinodom_join_room(text,text),public.kinodom_rotate_invite() from public,anon;
grant execute on function public.kinodom_create_room(text),public.kinodom_join_room(text,text),public.kinodom_rotate_invite() to authenticated;
commit;
