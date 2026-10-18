begin;
do $$ declare c record;begin
 for c in select conname from pg_constraint where conrelid='public.kinodom_events'::regclass and contype='c' and pg_get_constraintdef(oid) like '%jointProposal%'
 loop execute format('alter table public.kinodom_events drop constraint %I',c.conname);end loop;
end $$;
alter table public.kinodom_events add constraint kinodom_events_shared_episode_fields check (
 (slot is null and (field in('meta','status','deleted','links','jointProposal') or field~'^ep:[0-9]{1,3}:[0-9]{1,4}$')) or
 (slot is not null and (field in('interest','note','rating','review','watched','watchedAt','jointDate','completedAt') or field~'^ep:[0-9]{1,3}:[0-9]{1,4}$'))
);
commit;
