-- SafiNet v2 - Financial workflow hardening (run after 001_initial_schema.sql)
-- Adds the agent-side cash receipt counterpart and strengthens idempotency.
begin;

alter table public.pos_deposits
  add column if not exists agent_cash_entry_id uuid references public.ledger_entries(id) on delete restrict,
  add column if not exists idempotency_key uuid;
create unique index if not exists pos_deposits_idempotency_unique
  on public.pos_deposits(idempotency_key) where idempotency_key is not null;

-- An agent may see the balance of POS accounts currently linked to that agent,
-- but cannot see other agents' POS wallets.
drop policy if exists wallets_read_scope on public.wallets;
create policy wallets_read_scope on public.wallets for select to authenticated
using (
  public.is_admin()
  or owner_id=auth.uid()
  or (wallet_type='pos' and exists(
    select 1 from public.pos_agent_links l
    where l.pos_id=wallets.owner_id and l.agent_id=auth.uid() and l.status='active'
  ))
);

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
  select d.id into v_existing from public.pos_deposits d where d.idempotency_key=p_idempotency_key;
  if v_existing is not null then return v_existing; end if;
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

create or replace function public.reverse_deposit(p_deposit_id uuid,p_reason text)
returns uuid language plpgsql security definer set search_path=public,pg_temp
as $$
declare v_dep public.pos_deposits; v_reverse uuid; v_wallet uuid; v_cash_wallet uuid; v_debt public.pos_debts;
begin
  select * into v_dep from public.pos_deposits where id=p_deposit_id for update;
  if not found then raise exception 'الإيداع غير موجود'; end if;
  if not (public.is_admin() or (auth.uid()=v_dep.created_by and now()<=v_dep.edit_until)) then
    raise exception 'انتهت مهلة التعديل أو لا تملك الصلاحية';
  end if;
  if v_dep.reversed_at is not null then raise exception 'تم عكس الإيداع مسبقاً'; end if;
  if coalesce(trim(p_reason),'')='' then raise exception 'سبب العكس مطلوب'; end if;
  select * into v_debt from public.pos_debts where source_deposit_id=p_deposit_id and reversed_at is null for update;
  if found and v_debt.settled_amount>0 then raise exception 'لا يمكن عكس إيداع آجل تمت تسوية جزء منه؛ راجع الإدارة للتصحيح المحاسبي'; end if;
  select wallet_id into v_wallet from public.ledger_entries where id=v_dep.ledger_entry_id;
  insert into public.ledger_entries(wallet_id,amount,entry_type,reference_type,reference_id,idempotency_key,description,created_by,reversal_of)
  values(v_wallet,-v_dep.amount,'reversal','pos_deposit',v_dep.id,gen_random_uuid(),'عكس إيداع: '||p_reason,auth.uid(),v_dep.ledger_entry_id)
  returning id into v_reverse;
  if v_dep.agent_cash_entry_id is not null then
    select wallet_id into v_cash_wallet from public.ledger_entries where id=v_dep.agent_cash_entry_id;
    insert into public.ledger_entries(wallet_id,amount,entry_type,reference_type,reference_id,idempotency_key,description,created_by,reversal_of)
    values(v_cash_wallet,-v_dep.amount,'reversal','pos_deposit',v_dep.id,gen_random_uuid(),
      'عكس التحصيل النقدي المرتبط بالإيداع: '||p_reason,auth.uid(),v_dep.agent_cash_entry_id);
  end if;
  update public.pos_deposits set reversed_at=now(),reversal_reason=p_reason where id=p_deposit_id;
  update public.pos_debts set reversed_at=now(),settled_amount=amount where source_deposit_id=p_deposit_id and reversed_at is null;
  insert into public.audit_log(actor_id,action,entity_type,entity_id,details)
  values(auth.uid(),'deposit_reversed','pos_deposit',p_deposit_id,jsonb_build_object('reason',p_reason));
  return v_reverse;
end $$;

create or replace function public.edit_pos_deposit(
  p_deposit_id uuid,p_new_amount numeric,p_new_type text,p_reason text,
  p_idempotency_key uuid default gen_random_uuid()
) returns uuid language plpgsql security definer set search_path=public,pg_temp
as $$
declare
  v_dep public.pos_deposits; v_wallet uuid; v_agent_wallet uuid; v_old_cash_wallet uuid;
  v_reverse uuid; v_cash_reverse uuid; v_new_entry uuid; v_new_cash_entry uuid; v_debt public.pos_debts;
begin
  select * into v_dep from public.pos_deposits where id=p_deposit_id for update;
  if not found or v_dep.reversed_at is not null then raise exception 'الإيداع غير متاح للتعديل'; end if;
  if not (public.is_admin() or (auth.uid()=v_dep.created_by and now()<=v_dep.edit_until)) then
    raise exception 'انتهت مهلة التعديل أو لا تملك الصلاحية';
  end if;
  if p_new_amount is null or p_new_amount<=0 then raise exception 'المبلغ الجديد غير صحيح'; end if;
  if p_new_type not in ('cash','deferred') then raise exception 'نوع الإيداع غير صحيح'; end if;
  if coalesce(trim(p_reason),'')='' then raise exception 'سبب التعديل مطلوب'; end if;
  if exists(select 1 from public.ledger_entries where idempotency_key=p_idempotency_key) then
    select id into v_new_entry from public.ledger_entries where idempotency_key=p_idempotency_key;
    return v_new_entry;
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

create or replace function public.settle_pos_debt(
  p_debt_id uuid,p_amount numeric,p_idempotency_key uuid default gen_random_uuid()
) returns uuid language plpgsql security definer set search_path=public,pg_temp
as $$
declare v_debt public.pos_debts; v_wallet uuid; v_entry uuid; v_remaining numeric;
begin
  if not public.is_active_user() or not exists(select 1 from public.profiles where id=auth.uid() and role='agent') then
    raise exception 'الوكيل النشط فقط يستطيع تسوية المديونية';
  end if;
  select id into v_entry from public.ledger_entries where idempotency_key=p_idempotency_key;
  if v_entry is not null then return v_entry; end if;
  select * into v_debt from public.pos_debts where id=p_debt_id for update;
  if not found or v_debt.agent_id<>auth.uid() or v_debt.reversed_at is not null then raise exception 'المديونية غير متاحة'; end if;
  v_remaining:=v_debt.amount-v_debt.settled_amount;
  if p_amount is null or p_amount<=0 or p_amount>v_remaining then raise exception 'مبلغ التسوية غير صحيح'; end if;
  select id into v_wallet from public.wallets where owner_id=v_debt.agent_id and wallet_type='agent' for update;
  insert into public.ledger_entries(wallet_id,amount,entry_type,reference_type,reference_id,idempotency_key,description,created_by)
  values(v_wallet,p_amount,'debt_settlement','pos_debt',p_debt_id,p_idempotency_key,
    'تحصيل تسوية مديونية من نقطة بيع',auth.uid()) returning id into v_entry;
  update public.pos_debts set settled_amount=settled_amount+p_amount where id=p_debt_id;
  insert into public.audit_log(actor_id,action,entity_type,entity_id,details)
  values(auth.uid(),'pos_debt_settled','pos_debt',p_debt_id,jsonb_build_object('amount',p_amount));
  return v_entry;
end $$;


drop policy if exists profiles_read_linked_pos on public.profiles;
create policy profiles_read_linked_pos on public.profiles for select to authenticated
using (role='pos' and exists(select 1 from public.pos_agent_links l where l.agent_id=auth.uid() and l.pos_id=profiles.id and l.status='active'));

-- Search only matching, unlinked POS accounts. This prevents an active agent
-- from enumerating the entire POS directory through a broad table policy.
drop policy if exists profiles_search_active_pos_for_agents on public.profiles;
create or replace function public.search_unlinked_pos(p_query text)
returns table(id uuid,full_name text,phone text,city text,governorate text,district text,address text)
language plpgsql stable security definer set search_path=public,pg_temp
as $$
declare v_q text:=replace(replace(replace(trim(coalesce(p_query,'')),'%',''),'_',''),chr(92),'');
begin
  if not public.is_active_user() or not exists(select 1 from public.profiles where id=auth.uid() and role='agent') then
    raise exception 'البحث متاح للوكلاء النشطين فقط';
  end if;
  if length(v_q)<2 then raise exception 'أدخل حرفين على الأقل للبحث'; end if;
  return query
  select p.id,p.full_name,p.phone,p.city,p.governorate,p.district,p.address
  from public.profiles p
  where p.role='pos' and p.status='active'
    and concat_ws(' ',p.full_name,p.phone,p.city,p.governorate,p.district,p.address) ilike '%'||v_q||'%'
    and not exists(select 1 from public.pos_agent_links l where l.agent_id=auth.uid() and l.pos_id=p.id and l.status in ('active','pending'))
  order by p.full_name limit 25;
end $$;
revoke all on function public.search_unlinked_pos(text) from public;
grant execute on function public.search_unlinked_pos(text) to authenticated;


create or replace function public.transfer_agent_to_central(
  p_agent_id uuid,p_amount numeric,p_purpose text,p_reference text,p_note text,
  p_idempotency_key uuid default gen_random_uuid()
) returns uuid language plpgsql security definer set search_path=public,pg_temp
as $$
declare v_agent_wallet uuid; v_central_wallet uuid; v_transfer uuid; v_balance numeric; v_from_entry uuid; v_to_entry uuid;
begin
  if not public.is_admin() then raise exception 'الإدارة فقط تعتمد التحويلات'; end if;
  select id into v_transfer from public.wallet_transfers where idempotency_key=p_idempotency_key;
  if v_transfer is not null then return v_transfer; end if;
  if p_amount is null or p_amount<=0 then raise exception 'المبلغ غير صحيح'; end if;
  if p_purpose not in ('admin_dues','handover') or coalesce(trim(p_reference),'')='' then raise exception 'الغرض والمرجع مطلوبان'; end if;
  if not exists(select 1 from public.profiles where id=p_agent_id and role='agent' and status='active') then raise exception 'حساب الوكيل غير نشط'; end if;
  select id into v_agent_wallet from public.wallets where owner_id=p_agent_id and wallet_type='agent' for update;
  select id into v_central_wallet from public.wallets where wallet_type='central' and owner_id is null for update;
  if v_agent_wallet is null or v_central_wallet is null then raise exception 'الخزينة غير موجودة'; end if;
  select coalesce(sum(amount),0) into v_balance from public.ledger_entries where wallet_id=v_agent_wallet;
  if v_balance<p_amount then raise exception 'رصيد الوكيل غير كافٍ'; end if;
  insert into public.wallet_transfers(from_wallet_id,to_wallet_id,amount,purpose,reference,note,idempotency_key,created_by)
  values(v_agent_wallet,v_central_wallet,p_amount,p_purpose,p_reference,p_note,p_idempotency_key,auth.uid()) returning id into v_transfer;
  insert into public.ledger_entries(wallet_id,amount,entry_type,reference_type,reference_id,idempotency_key,description,created_by)
  values(v_agent_wallet,-p_amount,'transfer_debit','wallet_transfer',v_transfer,gen_random_uuid(),'تحويل صادر '||p_reference,auth.uid()) returning id into v_from_entry;
  insert into public.ledger_entries(wallet_id,amount,entry_type,reference_type,reference_id,idempotency_key,description,created_by)
  values(v_central_wallet,p_amount,'transfer_credit','wallet_transfer',v_transfer,gen_random_uuid(),'تحويل وارد '||p_reference,auth.uid()) returning id into v_to_entry;
  update public.wallet_transfers set from_entry_id=v_from_entry,to_entry_id=v_to_entry where id=v_transfer;
  insert into public.audit_log(actor_id,action,entity_type,entity_id,details)
  values(auth.uid(),'wallet_transfer_completed','wallet_transfer',v_transfer,jsonb_build_object('amount',p_amount,'purpose',p_purpose,'reference',p_reference));
  return v_transfer;
end $$;
revoke all on function public.transfer_agent_to_central(uuid,numeric,text,text,text,uuid) from public;
grant execute on function public.transfer_agent_to_central(uuid,numeric,text,text,text,uuid) to authenticated;

-- Remove default PUBLIC execution and grant only to authenticated sessions.
revoke all on function public.record_pos_deposit(uuid,numeric,text,text,uuid) from public;
revoke all on function public.reverse_deposit(uuid,text) from public;
revoke all on function public.edit_pos_deposit(uuid,numeric,text,text,uuid) from public;
revoke all on function public.settle_pos_debt(uuid,numeric,uuid) from public;
grant execute on function public.record_pos_deposit(uuid,numeric,text,text,uuid) to authenticated;
grant execute on function public.reverse_deposit(uuid,text) to authenticated;
grant execute on function public.edit_pos_deposit(uuid,numeric,text,text,uuid) to authenticated;
grant execute on function public.settle_pos_debt(uuid,numeric,uuid) to authenticated;

commit;
