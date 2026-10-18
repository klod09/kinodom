begin;
create table if not exists kinodom_private.email_invites (
 id uuid primary key default gen_random_uuid(),
 room_id uuid not null references public.kinodom_rooms(id) on delete cascade,
 sender_id uuid not null references auth.users(id),
 email text not null check(length(email) between 3 and 254),
 status text not null default 'pending' check(status in ('pending','sent','failed','cancelled','accepted')),
 created_at timestamptz not null default now(), expires_at timestamptz not null default now()+interval '72 hours'
);
alter table kinodom_private.email_invites enable row level security;
drop policy if exists email_invites_deny_direct_access on kinodom_private.email_invites;
create policy email_invites_deny_direct_access on kinodom_private.email_invites for all to authenticated using (false) with check (false);
revoke all on kinodom_private.email_invites from public,anon,authenticated;
create index if not exists kinodom_invite_room_created on kinodom_private.email_invites(room_id,created_at desc);
create index if not exists kinodom_invite_email on kinodom_private.email_invites(email);
create index if not exists kinodom_invite_sender on kinodom_private.email_invites(sender_id);

create or replace function kinodom_private.prepare_email_invite(invitee_email text) returns jsonb
language plpgsql security definer set search_path='' as $$
declare u uuid:=auth.uid(); r uuid; e text:=lower(trim(invitee_email)); invitation uuid; own_email text;
begin
 select lower(email) into own_email from auth.users where id=u and email_confirmed_at is not null;
 if own_email is null then raise exception 'Сначала подтвердите свою почту и войдите'; end if;
 if e is null or length(e)>254 or e !~ '^[^[:space:]@]+@[^[:space:]@]+\.[^[:space:]@]+$' then raise exception 'Проверьте адрес почты';end if;
 if e=own_email then raise exception 'Укажите почту второго участника, отличную от своей';end if;
 select id into r from public.kinodom_rooms where owner_id=u for update;
 if r is null then raise exception 'Сначала создайте пространство пары';end if;
 if (select count(*) from public.kinodom_members where room_id=r)>=2 then raise exception 'В паре уже два участника';end if;
 if exists(select 1 from kinodom_private.email_invites where room_id=r and created_at>now()-interval '60 seconds') then raise exception 'Подождите минуту перед повторной отправкой';end if;
 if (select count(*) from kinodom_private.email_invites where room_id=r and created_at>now()-interval '1 hour')>=6 then raise exception 'Лимит приглашений исчерпан. Попробуйте через час';end if;
 update kinodom_private.email_invites set status='cancelled' where room_id=r and status in('pending','sent','failed');
 insert into kinodom_private.email_invites(room_id,sender_id,email) values(r,u,e) returning id into invitation;
 return jsonb_build_object('id',invitation,'email',e);
end $$;

create or replace function kinodom_private.mark_email_invite(invitation_id uuid,delivered boolean) returns void
language plpgsql security definer set search_path='' as $$
begin
 if auth.uid() is null then raise exception 'Войдите в аккаунт';end if;
 update kinodom_private.email_invites set status=case when delivered then 'sent' else 'failed' end
 where id=invitation_id and sender_id=auth.uid() and status='pending';
end $$;

create or replace function kinodom_private.pending_email_invites() returns jsonb
language sql stable security definer set search_path='' as $$
 select coalesce(jsonb_agg(jsonb_build_object('id',i.id,'sender_name',m.name,'expires_at',i.expires_at) order by i.created_at desc),'[]'::jsonb)
 from kinodom_private.email_invites i join auth.users u on u.id=auth.uid() and u.email_confirmed_at is not null and lower(u.email)=i.email
 join public.kinodom_members m on m.room_id=i.room_id and m.user_id=i.sender_id
 where i.status in('pending','sent','failed') and i.expires_at>now()
 and not exists(select 1 from public.kinodom_members mine where mine.user_id=u.id)
 and (select count(*) from public.kinodom_members members where members.room_id=i.room_id)<2;
$$;

create or replace function kinodom_private.accept_email_invite(invitation_id uuid,member_name text) returns jsonb
language plpgsql security definer set search_path='' as $$
declare u uuid:=auth.uid(); e text; r uuid; invitation kinodom_private.email_invites%rowtype; current_room uuid;
begin
 select lower(email) into e from auth.users where id=u and email_confirmed_at is not null;
 if e is null then raise exception 'Подтвердите почту и войдите';end if;
 if member_name is null or length(trim(member_name)) not between 1 and 30 then raise exception 'Укажите своё имя';end if;
 select room_id into r from kinodom_private.email_invites where id=invitation_id and email=e;
 if r is null then raise exception 'Приглашение не найдено для вашей почты';end if;
 perform 1 from public.kinodom_rooms where id=r for update;
 select * into invitation from kinodom_private.email_invites where id=invitation_id and email=e for update;
 if invitation.status='accepted' and exists(select 1 from public.kinodom_members where user_id=u and room_id=r) then return jsonb_build_object('room_id',r,'slot',1);end if;
 if invitation.status not in('pending','sent','failed') or invitation.expires_at<=now() then raise exception 'Приглашение отменено или срок истёк';end if;
 select room_id into current_room from public.kinodom_members where user_id=u;
 if current_room is not null then raise exception 'Вы уже состоите в паре';end if;
 if (select count(*) from public.kinodom_members where room_id=r)>=2 then raise exception 'В паре уже два участника';end if;
 insert into public.kinodom_members(room_id,user_id,slot,name) values(r,u,1,trim(member_name));
 update kinodom_private.email_invites set status=case when id=invitation_id then 'accepted' else 'cancelled' end where room_id=r and status in('pending','sent','failed');
 update public.kinodom_rooms set invite_hash=encode(sha256(convert_to(gen_random_uuid()::text,'UTF8')),'hex') where id=r;
 return jsonb_build_object('room_id',r,'slot',1);
end $$;

create or replace function kinodom_private.email_invite_status() returns jsonb
language sql stable security definer set search_path='' as $$
 select jsonb_build_object('email',email,'status',status,'expires_at',expires_at) from kinodom_private.email_invites
 where sender_id=auth.uid() order by created_at desc limit 1;
$$;

revoke all on function kinodom_private.prepare_email_invite(text),kinodom_private.mark_email_invite(uuid,boolean),kinodom_private.pending_email_invites(),kinodom_private.accept_email_invite(uuid,text),kinodom_private.email_invite_status() from public,anon;
grant execute on function kinodom_private.prepare_email_invite(text),kinodom_private.mark_email_invite(uuid,boolean),kinodom_private.pending_email_invites(),kinodom_private.accept_email_invite(uuid,text),kinodom_private.email_invite_status() to authenticated;
create or replace function public.kinodom_prepare_email_invite(invitee_email text) returns jsonb language sql security invoker set search_path='' as $$select kinodom_private.prepare_email_invite(invitee_email)$$;
create or replace function public.kinodom_mark_email_invite(invitation_id uuid,delivered boolean) returns void language sql security invoker set search_path='' as $$select kinodom_private.mark_email_invite(invitation_id,delivered)$$;
create or replace function public.kinodom_pending_email_invites() returns jsonb language sql security invoker set search_path='' as $$select kinodom_private.pending_email_invites()$$;
create or replace function public.kinodom_accept_email_invite(invitation_id uuid,member_name text) returns jsonb language sql security invoker set search_path='' as $$select kinodom_private.accept_email_invite(invitation_id,member_name)$$;
create or replace function public.kinodom_email_invite_status() returns jsonb language sql security invoker set search_path='' as $$select kinodom_private.email_invite_status()$$;
revoke all on function public.kinodom_prepare_email_invite(text),public.kinodom_mark_email_invite(uuid,boolean),public.kinodom_pending_email_invites(),public.kinodom_accept_email_invite(uuid,text),public.kinodom_email_invite_status() from public,anon;
grant execute on function public.kinodom_prepare_email_invite(text),public.kinodom_mark_email_invite(uuid,boolean),public.kinodom_pending_email_invites(),public.kinodom_accept_email_invite(uuid,text),public.kinodom_email_invite_status() to authenticated;
commit;
