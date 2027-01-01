-- SafiNet v2 — المرحلة 18: عكس مستحق العمولة عند إلغاء البيع
-- يعتمد على migration 010. Append-only: لا نحذف مستحقات أو تسويات سابقة.
-- عند إلغاء بيع سبق تسوية عمولته، يظهر الفرق كرصيد دائن للوكيل
-- ويُستهلك من مستحقات عمولات المبيعات اللاحقة؛ لا نمنع الإلغاء ولا نمحو التسوية الخارجية.
begin;

create table if not exists public.commission_due_reversals (
 id uuid primary key default gen_random_uuid(),
 agent_id uuid not null references public.profiles(id) on delete restrict,
 sale_id uuid not null unique references public.sales(id) on delete restrict,
 amount numeric(14,2) not null check (amount > 0),
 reason text not null check (length(trim(reason)) > 0),
 reversed_by uuid not null references public.profiles(id) on delete restrict,
 reversed_at timestamptz not null default now()
);
create index if not exists commission_due_reversals_agent_date_idx
 on public.commission_due_reversals(agent_id,reversed_at desc);

alter table public.commission_due_reversals enable row level security;
drop policy if exists commission_due_reversals_admin_read on public.commission_due_reversals;
create policy commission_due_reversals_admin_read on public.commission_due_reversals
 for select to authenticated using (public.is_admin());
drop policy if exists commission_due_reversals_agent_read on public.commission_due_reversals;
create policy commission_due_reversals_agent_read on public.commission_due_reversals
 for select to authenticated using (agent_id=auth.uid());
grant select on public.commission_due_reversals to authenticated;

-- التسوية تحسب الرصيد الصافي: المستحقات - العكوس - المبالغ المستلمة.
-- إذا كان الناتج سالباً فهذا رصيد دائن للوكيل يُرحّل تلقائياً مقابل مستحقات لاحقة.
create or replace function public.record_commission_settlement(
 p_agent_id uuid,p_amount numeric,p_payment_method text,
 p_external_reference text default null,p_note text default null
) returns jsonb language plpgsql security definer set search_path=public,pg_temp
as $$
declare v_due numeric(14,2); v_reversed numeric(14,2); v_paid numeric(14,2);
 v_net_before numeric(14,2); v_row public.commission_settlements;
begin
 if not public.is_admin() then raise exception 'غير مصرح: الإدارة فقط'; end if;
 if p_amount is null or p_amount<=0 then raise exception 'مبلغ التسوية يجب أن يكون أكبر من صفر'; end if;
 if p_payment_method not in ('cash','external_transfer') then raise exception 'طريقة السداد غير صحيحة'; end if;
 if p_payment_method='external_transfer' and nullif(trim(p_external_reference),'') is null then raise exception 'مرجع الحوالة مطلوب'; end if;
 perform 1 from public.profiles where id=p_agent_id and role='agent' for update;
 if not found then raise exception 'الوكيل غير موجود'; end if;
 select coalesce(sum(amount),0) into v_due from public.commission_dues where agent_id=p_agent_id;
 select coalesce(sum(amount),0) into v_reversed from public.commission_due_reversals where agent_id=p_agent_id;
 select coalesce(sum(amount),0) into v_paid from public.commission_settlements where agent_id=p_agent_id;
 v_net_before:=v_due-v_reversed-v_paid;
 if p_amount>greatest(0,v_net_before) then
   raise exception 'مبلغ التسوية يتجاوز مستحقات الإدارة الصافية المتراكمة';
 end if;
 insert into public.commission_settlements(agent_id,amount,payment_method,external_reference,note,received_by)
 values(p_agent_id,p_amount,p_payment_method,nullif(trim(p_external_reference),''),nullif(trim(p_note),''),auth.uid())
 returning * into v_row;
 insert into public.audit_log(actor_id,action,entity_type,entity_id,details)
 values(auth.uid(),'commission_settlement_received','commission_settlement',v_row.id,
 jsonb_build_object('agent_id',p_agent_id,'amount',p_amount,'method',p_payment_method,'reference',p_external_reference));
 return jsonb_build_object(
   'settlement_id',v_row.id,'agent_id',p_agent_id,'paid_amount',p_amount,
   'outstanding_amount',greatest(0,v_net_before-p_amount),
   -- Existing credit is the negative cumulative balance before this receipt.
   -- Overpayment is rejected above, so p_amount-v_net_before is never a valid credit calculation.
   'agent_credit_amount',greatest(0,-v_net_before),
   'net_balance_after',v_net_before-p_amount
 );
end $$;
revoke all on function public.record_commission_settlement(uuid,numeric,text,text,text) from public;
grant execute on function public.record_commission_settlement(uuid,numeric,text,text,text) to authenticated;

-- إلغاء البيع يعكس قيد المحفظة ومستحق العمولة في سجل مستقل.
-- لا نمنع الإلغاء بسبب تسويات سابقة: ينتج عنها رصيد دائن للوكيل.
create or replace function public.cancel_sale(p_sale_id uuid,p_reason text)
returns void language plpgsql security definer set search_path=public,pg_temp
as $$
declare v_sale public.sales; v_entry record;
begin
 if not public.is_admin() then raise exception 'الإدارة فقط تستطيع اعتماد إلغاء البيع'; end if;
 if coalesce(trim(p_reason),'')='' then raise exception 'سبب الإلغاء مطلوب'; end if;
 select * into v_sale from public.sales where id=p_sale_id for update;
 if not found or v_sale.status<>'completed' then raise exception 'عملية البيع غير متاحة للإلغاء'; end if;
 perform 1 from public.profiles where id=v_sale.agent_id for update;
 for v_entry in select * from public.ledger_entries where reference_type='sale' and reference_id=p_sale_id loop
   insert into public.ledger_entries(wallet_id,amount,entry_type,reference_type,reference_id,idempotency_key,description,created_by,reversal_of)
   values(v_entry.wallet_id,-v_entry.amount,'reversal','sale',p_sale_id,gen_random_uuid(),
   'عكس عملية بيع: '||trim(p_reason),auth.uid(),v_entry.id);
 end loop;
 insert into public.commission_due_reversals(agent_id,sale_id,amount,reason,reversed_by)
 select agent_id,sale_id,amount,trim(p_reason),auth.uid()
 from public.commission_dues where sale_id=p_sale_id
 on conflict(sale_id) do nothing;
 update public.cards set status='void' where sale_id=p_sale_id and status in ('sold','gift');
 update public.sales set status='cancelled',cancelled_at=now(),cancelled_by=auth.uid(),
 cancellation_reason=trim(p_reason) where id=p_sale_id;
 insert into public.audit_log(actor_id,action,entity_type,entity_id,details)
 values(auth.uid(),'sale_cancelled','sale',p_sale_id,jsonb_build_object('reason',trim(p_reason)));
end $$;
revoke all on function public.cancel_sale(uuid,text) from public;
grant execute on function public.cancel_sale(uuid,text) to authenticated;

commit;
