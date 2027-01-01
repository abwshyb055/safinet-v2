-- SafiNet v2 — 018: harden deposit/edit idempotency against concurrent retries.
-- Additive development migration. Review and test on disposable PostgreSQL before production.
begin;

create or replace function public.record_pos_deposit(
  p_pos_id uuid,p_amount numeric,p_deposit_type text,p_note text default null,
  p_idempotency_key uuid default gen_random_uuid()
) returns uuid language plpgsql security definer set search_path=public,pg_temp
as $$
declare
  v_agent uuid:=auth.uid(); v_pos_wallet uuid; v_agent_wallet uuid;
  v_pos_entry uuid; v_agent_entry uuid; v_deposit uuid; v_existing uuid;
begin
  if not public.is_active_user() or not exists(select 1 from public.profiles where id=v_agent and role='agent') then
    raise exception 'الوكيل النشط فقط يستطيع الإيداع';
  end if;
  if p_amount is null or p_amount<=0 then raise exception 'قيمة الإيداع غير صحيحة'; end if;
  if p_idempotency_key is null then raise exception 'مفتاح منع التكرار مطلوب'; end if;
  if p_deposit_type not in ('cash','deferred') then raise exception 'نوع الإيداع غير صحيح'; end if;
  if p_amount<>round(p_amount,2) then raise exception 'المبلغ يجب ألا يتجاوز منزلتين عشريتين'; end if;
  perform pg_advisory_xact_lock(hashtextextended(p_idempotency_key::text,0));
  select d.id into v_existing from public.pos_deposits d where d.idempotency_key=p_idempotency_key;
  if v_existing is not null then
    if not exists(select 1 from public.pos_deposits d where d.id=v_existing
      and d.agent_id=v_agent and d.pos_id=p_pos_id and d.amount=p_amount
      and d.deposit_type=p_deposit_type and coalesce(d.note,'')=coalesce(p_note,'')
      and d.created_by=v_agent) then
      raise exception 'مفتاح منع التكرار مرتبط بإيداع مختلف';
    end if;
    return v_existing;
  end if;
  if not exists(select 1 from public.pos_agent_links where agent_id=v_agent and pos_id=p_pos_id and status='active') then
    raise exception 'نقطة البيع غير مرتبطة بهذا الوكيل';
  end if;
  select id into v_pos_wallet from public.wallets where owner_id=p_pos_id and wallet_type='pos' for update;
  select id into v_agent_wallet from public.wallets where owner_id=v_agent and wallet_type='agent' for update;
  if v_pos_wallet is null or v_agent_wallet is null then raise exception 'خزينة الوكيل أو نقطة البيع غير مهيأة'; end if;
  insert into public.ledger_entries(wallet_id,amount,entry_type,reference_type,idempotency_key,description,created_by)
  values(v_pos_wallet,p_amount,case when p_deposit_type='cash' then 'deposit_cash' else 'deposit_deferred' end,
    'pos_deposit',p_idempotency_key,coalesce(p_note,'إيداع نقطة بيع'),v_agent)
  returning id into v_pos_entry;
  if p_deposit_type='cash' then
    insert into public.ledger_entries(wallet_id,amount,entry_type,reference_type,reference_id,idempotency_key,description,created_by)
    values(v_agent_wallet,p_amount,'deposit_cash','pos_deposit',v_pos_entry,gen_random_uuid(),
      'تحصيل نقدي من نقطة بيع '||p_pos_id,v_agent) returning id into v_agent_entry;
  end if;
  insert into public.pos_deposits(agent_id,pos_id,amount,deposit_type,note,ledger_entry_id,agent_cash_entry_id,created_by,edit_until,idempotency_key)
  values(v_agent,p_pos_id,p_amount,p_deposit_type,p_note,v_pos_entry,v_agent_entry,v_agent,now()+interval '30 minutes',p_idempotency_key)
  returning id into v_deposit;
  if p_deposit_type='deferred' then
    insert into public.pos_debts(pos_id,agent_id,source_deposit_id,amount) values(p_pos_id,v_agent,v_deposit,p_amount);
  end if;
  insert into public.audit_log(actor_id,action,entity_type,entity_id,details)
  values(v_agent,'pos_deposit_created','pos_deposit',v_deposit,jsonb_build_object('amount',p_amount,'type',p_deposit_type));
  return v_deposit;
end $$;

create or replace function public.edit_pos_deposit(
  p_deposit_id uuid,p_new_amount numeric,p_new_type text,p_reason text,
  p_idempotency_key uuid default gen_random_uuid()
) returns uuid language plpgsql security definer set search_path=public,pg_temp
as $$
declare
  v_dep public.pos_deposits; v_wallet uuid; v_agent_wallet uuid; v_old_cash_wallet uuid;
  v_reverse uuid; v_cash_reverse uuid; v_new_entry uuid; v_new_cash_entry uuid; v_debt public.pos_debts; v_existing record;
begin
  select * into v_dep from public.pos_deposits where id=p_deposit_id for update;
  if not found or v_dep.reversed_at is not null then raise exception 'الإيداع غير متاح للتعديل'; end if;
  if not (public.is_admin() or (auth.uid()=v_dep.created_by and now()<=v_dep.edit_until)) then
    raise exception 'انتهت مهلة التعديل أو لا تملك الصلاحية';
  end if;
  if p_new_amount is null or p_new_amount<=0 then raise exception 'المبلغ الجديد غير صحيح'; end if;
  if p_new_type not in ('cash','deferred') then raise exception 'نوع الإيداع غير صحيح'; end if;
  if coalesce(trim(p_reason),'')='' then raise exception 'سبب التعديل مطلوب'; end if;
  if p_idempotency_key is null then raise exception 'مفتاح منع التكرار مطلوب'; end if;
  if p_new_amount<>round(p_new_amount,2) then raise exception 'المبلغ يجب ألا يتجاوز منزلتين عشريتين'; end if;
  perform pg_advisory_xact_lock(hashtextextended(p_idempotency_key::text,0));
  select le.id,le.reference_type,le.reference_id,le.amount,le.entry_type,le.created_by,
         le.description,w.id as wallet_id,w.owner_id,w.wallet_type
    into v_existing
  from public.ledger_entries le join public.wallets w on w.id=le.wallet_id
  where le.idempotency_key=p_idempotency_key;
  if found then
    if v_existing.reference_type='pos_deposit' and v_existing.reference_id=p_deposit_id
       and v_existing.amount=p_new_amount
       and v_existing.entry_type=case when p_new_type='cash' then 'deposit_cash' else 'deposit_deferred' end
       and v_existing.created_by=auth.uid()
       and v_existing.description='قيمة الإيداع بعد التعديل: '||p_reason
       and v_existing.wallet_type='pos'
       and v_existing.owner_id=v_dep.pos_id then
      return v_existing.id;
    end if;
    raise exception 'مفتاح منع التكرار مستخدم في عملية تعديل أخرى';
  end if;
  select * into v_debt from public.pos_debts where source_deposit_id=p_deposit_id and reversed_at is null for update;
  if found and v_debt.settled_amount>0 then raise exception 'لا يمكن تعديل إيداع آجل تمت تسوية جزء منه'; end if;
  select wallet_id into v_wallet from public.ledger_entries where id=v_dep.ledger_entry_id;
  select id into v_agent_wallet from public.wallets where owner_id=v_dep.agent_id and wallet_type='agent' for update;
  insert into public.ledger_entries(wallet_id,amount,entry_type,reference_type,reference_id,idempotency_key,description,created_by,reversal_of)
  values(v_wallet,-v_dep.amount,'reversal','pos_deposit',v_dep.id,gen_random_uuid(),
    'عكس قيمة الإيداع قبل التعديل: '||p_reason,auth.uid(),v_dep.ledger_entry_id) returning id into v_reverse;
  if v_dep.agent_cash_entry_id is not null then
    select wallet_id into v_old_cash_wallet from public.ledger_entries where id=v_dep.agent_cash_entry_id;
    insert into public.ledger_entries(wallet_id,amount,entry_type,reference_type,reference_id,idempotency_key,description,created_by,reversal_of)
    values(v_old_cash_wallet,-v_dep.amount,'reversal','pos_deposit',v_dep.id,gen_random_uuid(),
      'عكس التحصيل النقدي قبل التعديل: '||p_reason,auth.uid(),v_dep.agent_cash_entry_id) returning id into v_cash_reverse;
  end if;
  insert into public.ledger_entries(wallet_id,amount,entry_type,reference_type,reference_id,idempotency_key,description,created_by)
  values(v_wallet,p_new_amount,case when p_new_type='cash' then 'deposit_cash' else 'deposit_deferred' end,
    'pos_deposit',v_dep.id,p_idempotency_key,'قيمة الإيداع بعد التعديل: '||p_reason,auth.uid()) returning id into v_new_entry;
  if p_new_type='cash' then
    insert into public.ledger_entries(wallet_id,amount,entry_type,reference_type,reference_id,idempotency_key,description,created_by)
    values(v_agent_wallet,p_new_amount,'deposit_cash','pos_deposit',v_dep.id,gen_random_uuid(),
      'تحصيل نقدي بعد تعديل إيداع نقطة بيع '||v_dep.pos_id,auth.uid()) returning id into v_new_cash_entry;
  end if;
  update public.pos_debts set reversed_at=now(),settled_amount=amount where source_deposit_id=p_deposit_id and reversed_at is null;
  if p_new_type='deferred' then
    insert into public.pos_debts(pos_id,agent_id,source_deposit_id,amount) values(v_dep.pos_id,v_dep.agent_id,p_deposit_id,p_new_amount);
  end if;
  insert into public.pos_deposit_edit_log(deposit_id,old_amount,new_amount,old_type,new_type,reason,actor_id)
  values(p_deposit_id,v_dep.amount,p_new_amount,v_dep.deposit_type,p_new_type,p_reason,auth.uid());
  update public.pos_deposits set amount=p_new_amount,deposit_type=p_new_type,ledger_entry_id=v_new_entry,
    agent_cash_entry_id=v_new_cash_entry,edited_at=now(),last_edit_reason=p_reason where id=p_deposit_id;
  insert into public.audit_log(actor_id,action,entity_type,entity_id,details)
  values(auth.uid(),'pos_deposit_edited','pos_deposit',p_deposit_id,
    jsonb_build_object('old_amount',v_dep.amount,'new_amount',p_new_amount,'old_type',v_dep.deposit_type,'new_type',p_new_type,'reason',p_reason));
  return v_new_entry;
end $$;

revoke all on function public.record_pos_deposit(uuid,numeric,text,text,uuid) from public;
grant execute on function public.record_pos_deposit(uuid,numeric,text,text,uuid) to authenticated;
revoke all on function public.edit_pos_deposit(uuid,numeric,text,text,uuid) from public;
grant execute on function public.edit_pos_deposit(uuid,numeric,text,text,uuid) to authenticated;

commit;
