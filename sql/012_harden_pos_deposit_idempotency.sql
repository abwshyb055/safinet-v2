-- SafiNet v2 — المرحلة 19: إحكام منع تكرار إيداع نقطة البيع
-- يعيد الطلب السابق فقط إذا تطابقت هوية الوكيل ونقطة البيع والمبلغ والنوع والملاحظة.
-- لا يغيّر أرصدة أو قيوداً موجودة.
begin;

create or replace function public.record_pos_deposit(
 p_pos_id uuid,
 p_amount numeric,
 p_deposit_type text,
 p_note text default null,
 p_idempotency_key uuid default gen_random_uuid()
) returns uuid
language plpgsql
security definer
set search_path=public,pg_temp
as $$
declare
 v_agent uuid:=auth.uid();
 v_pos_wallet uuid;
 v_agent_wallet uuid;
 v_pos_entry uuid;
 v_agent_entry uuid;
 v_deposit uuid;
 v_existing public.pos_deposits;
 v_note text:=nullif(trim(p_note),'');
 v_amount numeric(14,2):=round(p_amount,2);
begin
 if not public.is_active_user()
    or not exists(select 1 from public.profiles where id=v_agent and role='agent') then
   raise exception 'الوكيل النشط فقط يستطيع الإيداع';
 end if;
 if p_amount is null or p_amount<=0 or p_amount<>v_amount or v_amount<=0 then
   raise exception 'قيمة الإيداع يجب أن تكون أكبر من صفر وبحد أقصى منزلتين عشريتين';
 end if;
 if p_idempotency_key is null then
   raise exception 'مفتاح منع التكرار مطلوب';
 end if;
 if p_deposit_type is null or p_deposit_type not in ('cash','deferred') then
   raise exception 'نوع الإيداع غير صحيح';
 end if;

 -- قفل المفتاح قبل البحث يمنع تنفيذ طلبين متزامنين بالمفتاح نفسه.
 perform pg_advisory_xact_lock(hashtextextended(p_idempotency_key::text,0));

 select * into v_existing
 from public.pos_deposits d
 where d.idempotency_key=p_idempotency_key
 for update;

 if found then
   if v_existing.agent_id<>v_agent
      or v_existing.pos_id<>p_pos_id
      or v_existing.amount<>v_amount
      or v_existing.deposit_type<>p_deposit_type
      or v_existing.note is distinct from v_note then
     raise exception 'مفتاح منع التكرار مستخدم في إيداع ببيانات مختلفة';
   end if;
   return v_existing.id;
 end if;

 if not exists(
   select 1 from public.pos_agent_links
   where agent_id=v_agent and pos_id=p_pos_id and status='active'
 ) then
   raise exception 'نقطة البيع غير مرتبطة بهذا الوكيل';
 end if;

 select id into v_pos_wallet
 from public.wallets
 where owner_id=p_pos_id and wallet_type='pos'
 for update;

 select id into v_agent_wallet
 from public.wallets
 where owner_id=v_agent and wallet_type='agent'
 for update;

 if v_pos_wallet is null or v_agent_wallet is null then
   raise exception 'خزينة الوكيل أو نقطة البيع غير مهيأة';
 end if;

 insert into public.ledger_entries(
   wallet_id,amount,entry_type,reference_type,idempotency_key,description,created_by
 )
 values(
   v_pos_wallet,v_amount,
   case when p_deposit_type='cash' then 'deposit_cash' else 'deposit_deferred' end,
   'pos_deposit',p_idempotency_key,coalesce(v_note,'إيداع نقطة بيع'),v_agent
 )
 returning id into v_pos_entry;

 if p_deposit_type='cash' then
   insert into public.ledger_entries(
     wallet_id,amount,entry_type,reference_type,reference_id,idempotency_key,description,created_by
   )
   values(
     v_agent_wallet,v_amount,'deposit_cash','pos_deposit',v_pos_entry,
     gen_random_uuid(),'تحصيل نقدي من نقطة بيع '||p_pos_id,v_agent
   )
   returning id into v_agent_entry;
 end if;

 insert into public.pos_deposits(
   agent_id,pos_id,amount,deposit_type,note,ledger_entry_id,
   agent_cash_entry_id,created_by,edit_until,idempotency_key
 )
 values(
   v_agent,p_pos_id,v_amount,p_deposit_type,v_note,v_pos_entry,
   v_agent_entry,v_agent,now()+interval '30 minutes',p_idempotency_key
 )
 returning id into v_deposit;

 if p_deposit_type='deferred' then
   insert into public.pos_debts(pos_id,agent_id,source_deposit_id,amount)
   values(p_pos_id,v_agent,v_deposit,v_amount);
 end if;

 insert into public.audit_log(actor_id,action,entity_type,entity_id,details)
 values(
   v_agent,'pos_deposit_created','pos_deposit',v_deposit,
   jsonb_build_object('amount',p_amount,'type',p_deposit_type)
 );

 return v_deposit;
end;
$$;

revoke all on function public.record_pos_deposit(uuid,numeric,text,text,uuid) from public;
grant execute on function public.record_pos_deposit(uuid,numeric,text,text,uuid) to authenticated;

commit;
