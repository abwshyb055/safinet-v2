-- SafiNet v2 — المرحلة 14: منع تكرار تسوية المديونية والتحقق من ملكية مفتاح العملية
-- Migration additive: لا يحذف أو يغيّر القيود المالية السابقة.
begin;

create or replace function public.settle_pos_debt(
  p_debt_id uuid,
  p_amount numeric,
  p_idempotency_key uuid default gen_random_uuid()
) returns uuid
language plpgsql security definer set search_path=public,pg_temp
as $$
declare
  v_debt public.pos_debts;
  v_pos_wallet uuid;
  v_agent_wallet uuid;
  v_pos_entry uuid;
  v_agent_entry uuid;
  v_existing record;
  v_amount numeric(14,2);
  v_remaining numeric(14,2);
  v_pos_balance numeric(14,2);
begin
  if auth.uid() is null or not public.is_active_user()
     or not exists(select 1 from public.profiles where id=auth.uid() and role='agent') then
    raise exception 'الوكيل النشط فقط يستطيع تسوية المديونية';
  end if;
  if p_idempotency_key is null then
    raise exception 'مفتاح منع التكرار مطلوب';
  end if;
  if p_amount is null or p_amount<=0 then
    raise exception 'مبلغ التسوية غير صحيح';
  end if;
  v_amount:=round(p_amount,2);
  if v_amount<=0 or p_amount<>v_amount then
    raise exception 'مبلغ التسوية يجب أن يكون موجباً وبحد أقصى منزلتين عشريتين';
  end if;

  -- قفل حسب المفتاح يمنع تنفيذ طلبين متزامنين بالمفتاح نفسه.
  perform pg_advisory_xact_lock(hashtextextended(p_idempotency_key::text,0));

  -- إعادة المحاولة لا تعيد إلا قيد الخصم المطابق لنفس الوكيل والمديونية والمبلغ.
  select le.id,le.reference_type,le.reference_id,le.amount,w.owner_id,w.wallet_type
    into v_existing
  from public.ledger_entries le
  join public.wallets w on w.id=le.wallet_id
  where le.idempotency_key=p_idempotency_key;
  if found then
    if v_existing.reference_type='pos_debt'
       and v_existing.reference_id=p_debt_id
       and v_existing.owner_id=auth.uid()
       and v_existing.wallet_type='pos'
       and v_existing.amount=-v_amount then
      return v_existing.id;
    end if;
    raise exception 'مفتاح منع التكرار مستخدم في عملية أخرى';
  end if;

  select * into v_debt from public.pos_debts where id=p_debt_id for update;
  if not found or v_debt.agent_id<>auth.uid() or v_debt.reversed_at is not null then
    raise exception 'المديونية غير متاحة لهذا الوكيل';
  end if;
  v_remaining:=round(v_debt.amount-v_debt.settled_amount,2);
  if v_amount>v_remaining then
    raise exception 'مبلغ التسوية يتجاوز المبلغ المتبقي';
  end if;

  -- ترتيب الأقفال موحد مع البيع: محفظة نقطة البيع ثم محفظة الوكيل.
  select id into v_pos_wallet from public.wallets
    where owner_id=v_debt.pos_id and wallet_type='pos' for update;
  select id into v_agent_wallet from public.wallets
    where owner_id=v_debt.agent_id and wallet_type='agent' for update;
  if v_pos_wallet is null or v_agent_wallet is null then
    raise exception 'خزينة نقطة البيع أو الوكيل غير مهيأة';
  end if;

  select coalesce(sum(amount),0)::numeric(14,2) into v_pos_balance
    from public.ledger_entries where wallet_id=v_pos_wallet;
  if v_pos_balance<v_amount then
    raise exception 'رصيد نقطة البيع غير كافٍ لتسوية المديونية';
  end if;

  insert into public.ledger_entries(
    wallet_id,amount,entry_type,reference_type,reference_id,idempotency_key,description,created_by
  ) values(
    v_pos_wallet,-v_amount,'debt_settlement','pos_debt',p_debt_id,p_idempotency_key,
    'خصم تسوية مديونية من رصيد نقطة البيع',auth.uid()
  ) returning id into v_pos_entry;

  insert into public.ledger_entries(
    wallet_id,amount,entry_type,reference_type,reference_id,idempotency_key,description,created_by
  ) values(
    v_agent_wallet,v_amount,'debt_settlement','pos_debt',p_debt_id,gen_random_uuid(),
    'تحصيل تسوية مديونية من نقطة بيع',auth.uid()
  ) returning id into v_agent_entry;

  update public.pos_debts
    set settled_amount=settled_amount+v_amount
    where id=p_debt_id;

  insert into public.audit_log(actor_id,action,entity_type,entity_id,details)
  values(auth.uid(),'pos_debt_settled','pos_debt',p_debt_id,
    jsonb_build_object('amount',v_amount,'pos_ledger_entry',v_pos_entry,'agent_ledger_entry',v_agent_entry));

  return v_pos_entry;
end $$;

revoke all on function public.settle_pos_debt(uuid,numeric,uuid) from public;
grant execute on function public.settle_pos_debt(uuid,numeric,uuid) to authenticated;

commit;
