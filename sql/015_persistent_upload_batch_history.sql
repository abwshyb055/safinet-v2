-- SafiNet v2 — 015: persistent agent upload-batch history and recovery.
-- Additive only. No migration is executed against a live database here.
begin;

create or replace function public.list_agent_card_upload_batches(p_limit integer default 30)
returns table(
  batch_id uuid,package_id uuid,source_name text,total_count integer,
  accepted_count integer,duplicate_count integer,processed_count integer,
  status text,created_at timestamptz,completed_at timestamptz,
  cancelled_at timestamptz,last_error text
)
language plpgsql security definer set search_path=public,pg_temp
as $$
begin
  if auth.uid() is null or not public.is_active_user()
     or not exists(select 1 from public.profiles where id=auth.uid() and role='agent') then
    raise exception 'الوكيل النشط فقط يستطيع عرض سجل دفعات الرفع';
  end if;
  if p_limit is null or p_limit<1 or p_limit>100 then
    raise exception 'عدد الدفعات المطلوب غير صحيح';
  end if;
  return query
  select b.id,b.package_id,b.source_name,b.total_count,b.accepted_count,
    b.duplicate_count,b.processed_count,b.status,b.created_at,b.completed_at,
    b.cancelled_at,b.last_error
  from public.card_upload_batches b
  where b.agent_id=auth.uid()
  order by b.created_at desc
  limit p_limit;
end;
$$;
revoke all on function public.list_agent_card_upload_batches(integer) from public,anon;
grant execute on function public.list_agent_card_upload_batches(integer) to authenticated;

commit;
