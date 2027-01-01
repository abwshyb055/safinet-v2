-- SafiNet v2 — 020: wallet transfer idempotency and replay payload validation.
begin;

create or replace function public.transfer_agent_to_central(
  p_agent_id uuid,p_amount numeric,p_purpose text,p_reference text,p_note text,
  p_idempotency_key uuid default gen_random_uuid()
) returns uuid language plpgsql security definer set search_path=public,pg_temp
as $$
declare
  v_agent_wallet uuid; v_central_wallet uuid; v_transfer uuid;
  v_balance numeric; v_from_entry uuid; v_to_entry uuid;
  v_existing public.wallet_transfers;
begin
  if not public.is_admin() then raise exception 'الإدارة فقط تعتمد التحويلات'; end if;
  if p_idempotency_key is null then raise exception 'مفتاح منع تكرار التحويل مطلوب'; end if;

  perform pg_advisory_xact_lock(hashtextextended('agent-central-transfer:'||p_idempotency_key::text,0));
  select * into v_existing from public.wallet_transfers where idempotency_key=p_idempotency_key;
  if found then
    if v_existing.created_by<>auth.uid()
      or v_existing.amount<>p_amount
      or v_existing.purpose<>p_purpose
      or v_existing.reference<>p_reference
      or coalesce(v_existing.note,'')<>coalesce(p_note,'')
      or not exists(select 1 from public.wallets w where w.id=v_existing.from_wallet_id and w.owner_id=p_agent_id and w.wallet_type='agent')
    then raise exception 'مفتاح منع التكرار مستخدم لتحويل ببيانات مختلفة'; end if;
    return v_existing.id;
  end if;

  if p_amount is null or p_amount<=0 or p_amount<>round(p_amount,2) then raise exception 'المبلغ غير صحيح؛ استخدم منزلتين عشريتين كحد أقصى'; end if;
  if p_purpose not in ('admin_dues','handover') or coalesce(trim(p_reference),'')='' then
    raise exception 'الغرض والمرجع مطلوبان';
  end if;
  if not exists(select 1 from public.profiles where id=p_agent_id and role='agent' and status='active') then
    raise exception 'حساب الوكيل غير نشط';
  end if;

  select id into v_agent_wallet from public.wallets where owner_id=p_agent_id and wallet_type='agent' for update;
  select id into v_central_wallet from public.wallets where wallet_type='central' and owner_id is null for update;
  if v_agent_wallet is null or v_central_wallet is null then raise exception 'الخزينة غير موجودة'; end if;

  select coalesce(sum(amount),0) into v_balance from public.ledger_entries where wallet_id=v_agent_wallet;
  if v_balance<p_amount then raise exception 'رصيد الوكيل غير كافٍ'; end if;

  insert into public.wallet_transfers(from_wallet_id,to_wallet_id,amount,purpose,reference,note,idempotency_key,created_by)
  values(v_agent_wallet,v_central_wallet,p_amount,p_purpose,trim(p_reference),nullif(trim(p_note),''),p_idempotency_key,auth.uid())
  returning id into v_transfer;

  insert into public.ledger_entries(wallet_id,amount,entry_type,reference_type,reference_id,idempotency_key,description,created_by)
  values(v_agent_wallet,-p_amount,'transfer_debit','wallet_transfer',v_transfer,gen_random_uuid(),'تحويل صادر '||trim(p_reference),auth.uid())
  returning id into v_from_entry;
  insert into public.ledger_entries(wallet_id,amount,entry_type,reference_type,reference_id,idempotency_key,description,created_by)
  values(v_central_wallet,p_amount,'transfer_credit','wallet_transfer',v_transfer,gen_random_uuid(),'تحويل وارد '||trim(p_reference),auth.uid())
  returning id into v_to_entry;
  update public.wallet_transfers set from_entry_id=v_from_entry,to_entry_id=v_to_entry where id=v_transfer;
  insert into public.audit_log(actor_id,action,entity_type,entity_id,details)
  values(auth.uid(),'wallet_transfer_completed','wallet_transfer',v_transfer,
    jsonb_build_object('agent_id',p_agent_id,'amount',p_amount,'purpose',p_purpose,'reference',trim(p_reference)));
  return v_transfer;
end $$;

revoke all on function public.transfer_agent_to_central(uuid,numeric,text,text,text,uuid) from public;
grant execute on function public.transfer_agent_to_central(uuid,numeric,text,text,text,uuid) to authenticated;

commit;
