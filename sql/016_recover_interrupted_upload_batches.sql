-- SafiNet v2 — 016: recover interrupted upload batches from persistent history.
-- Additive migration; do not run on production before review and approval.
begin;

create or replace function public.resume_card_upload_batch(p_batch_id uuid)
returns jsonb
language plpgsql security definer set search_path=public,pg_temp
as $$
declare
  v_batch public.card_upload_batches;
  v_previous_status text;
begin
  if auth.uid() is null or not public.is_active_user()
     or not exists(select 1 from public.profiles where id=auth.uid() and role='agent') then
    raise exception 'الوكيل النشط فقط يستطيع استكمال رفع الكروت';
  end if;

  select * into v_batch
  from public.card_upload_batches
  where id=p_batch_id and agent_id=auth.uid()
  for update;

  if not found then raise exception 'دفعة الرفع غير موجودة لهذا الوكيل'; end if;
  if v_batch.status not in ('paused','queued','processing') then
    raise exception 'لا يمكن استكمال دفعة مكتملة أو ملغاة أو غير قابلة للاستكمال';
  end if;

  v_previous_status:=v_batch.status;
  update public.card_upload_batches
  set status='queued',last_error=null
  where id=p_batch_id
  returning * into v_batch;

  insert into public.audit_log(actor_id,action,entity_type,entity_id,details)
  values(auth.uid(),'cards_upload_resumed','card_upload_batch',p_batch_id,
    jsonb_build_object('previous_status',v_previous_status,'processed_count',v_batch.processed_count));

  return jsonb_build_object('batch_id',p_batch_id,'status',v_batch.status,
    'processed',v_batch.processed_count,'previous_status',v_previous_status);
end;
$$;

revoke all on function public.resume_card_upload_batch(uuid) from public,anon;
grant execute on function public.resume_card_upload_batch(uuid) to authenticated;

commit;
