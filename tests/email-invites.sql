begin;
create temporary table kd_mail_test(owner_id uuid,buddy_id uuid,outsider_id uuid,room_id uuid,invitation_id uuid,next_invitation uuid);
insert into kd_mail_test values(gen_random_uuid(),gen_random_uuid(),gen_random_uuid(),null,null,null);
insert into auth.users(id,email,email_confirmed_at) select owner_id,owner_id::text||'@example.invalid',now() from kd_mail_test union all select buddy_id,buddy_id::text||'@example.invalid',now() from kd_mail_test union all select outsider_id,outsider_id::text||'@example.invalid',now() from kd_mail_test;
grant select,update on kd_mail_test to authenticated;
select set_config('request.jwt.claim.sub',(select owner_id::text from kd_mail_test),true);
set local role authenticated;
update kd_mail_test set room_id=(public.kinodom_create_room('Owner')->>'room_id')::uuid;
update kd_mail_test set invitation_id=(public.kinodom_prepare_email_invite(buddy_id::text||'@example.invalid')->>'id')::uuid;
do $$ begin
 if jsonb_array_length(public.kinodom_pending_email_invites())<>0 then raise exception 'Owner can see recipient invitations';end if;
 begin perform public.kinodom_prepare_email_invite('too-soon@example.invalid');raise exception 'Rate limit failed';exception when raise_exception then if sqlerrm='Rate limit failed' then raise;end if;end;
 begin perform 1 from kinodom_private.email_invites;raise exception 'Private table exposed';exception when insufficient_privilege then null;end;
end $$;
reset role;
select set_config('request.jwt.claim.sub',(select outsider_id::text from kd_mail_test),true);
set local role authenticated;
do $$ begin
 if jsonb_array_length(public.kinodom_pending_email_invites())<>0 then raise exception 'Outsider sees invite';end if;
 begin perform public.kinodom_accept_email_invite((select invitation_id from kd_mail_test),'Wrong');raise exception 'Wrong email accepted';exception when raise_exception then if sqlerrm='Wrong email accepted' then raise;end if;end;
end $$;
reset role;
update kinodom_private.email_invites set expires_at=now()-interval '1 minute' where id=(select invitation_id from kd_mail_test);
select set_config('request.jwt.claim.sub',(select buddy_id::text from kd_mail_test),true);
set local role authenticated;
do $$ begin
 if jsonb_array_length(public.kinodom_pending_email_invites())<>0 then raise exception 'Expired invite shown';end if;
 begin perform public.kinodom_accept_email_invite((select invitation_id from kd_mail_test),'Buddy');raise exception 'Expired invite accepted';exception when raise_exception then if sqlerrm='Expired invite accepted' then raise;end if;end;
end $$;
reset role;
update kinodom_private.email_invites set expires_at=now()+interval '1 day',created_at=now()-interval '2 minutes' where id=(select invitation_id from kd_mail_test);
select set_config('request.jwt.claim.sub',(select owner_id::text from kd_mail_test),true);
set local role authenticated;
update kd_mail_test set next_invitation=(public.kinodom_prepare_email_invite(buddy_id::text||'@example.invalid')->>'id')::uuid;
select public.kinodom_mark_email_invite((select next_invitation from kd_mail_test),false);
reset role;
select set_config('request.jwt.claim.sub',(select buddy_id::text from kd_mail_test),true);
set local role authenticated;
do $$ begin
 if jsonb_array_length(public.kinodom_pending_email_invites())<>1 then raise exception 'Recipient does not see exactly one current invite';end if;
 begin perform public.kinodom_accept_email_invite((select invitation_id from kd_mail_test),'Buddy');raise exception 'Cancelled invite accepted';exception when raise_exception then if sqlerrm='Cancelled invite accepted' then raise;end if;end;
 if public.kinodom_accept_email_invite((select next_invitation from kd_mail_test),'Buddy')->>'slot'<>'1' then raise exception 'Wrong member slot';end if;
 perform public.kinodom_accept_email_invite((select next_invitation from kd_mail_test),'Buddy');
 if (select count(*) from public.kinodom_members where room_id=(select room_id from kd_mail_test))<>2 then raise exception 'Wrong room capacity';end if;
end $$;
reset role;
select set_config('request.jwt.claim.sub',(select owner_id::text from kd_mail_test),true);
set local role authenticated;
do $$ begin
 begin perform public.kinodom_prepare_email_invite('third@example.invalid');raise exception 'Third member invited';exception when raise_exception then if sqlerrm='Third member invited' then raise;end if;end;
end $$;
reset role;
rollback;
select 'PASS: owner-only sending, email-bound acceptance, private table access, rate limit, expiry, cancellation, idempotence, capacity, fallback without mail; all test data rolled back' as result;
