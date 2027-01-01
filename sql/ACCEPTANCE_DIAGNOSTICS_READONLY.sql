-- SafiNet v2 — فحوص قبول للقراءة فقط (شغّلها بعد الترحيلات على قاعدة تجريبية)
-- لا تعدّل أي بيانات أو إعدادات.

-- 1) حالة RLS للجداول الحساسة.
select n.nspname as schema_name,c.relname as table_name,c.relrowsecurity as rls_enabled,
       c.relforcerowsecurity as rls_forced
from pg_class c join pg_namespace n on n.oid=c.relnamespace
where n.nspname='public' and c.relkind='r'
  and c.relname in ('profiles','networks','packages','pos_agent_links','cards','wallets','sales',
                    'sale_cards','ledger_entries','pos_deposits','pos_debts','promotions','notifications','audit_log','commission_dues','commission_settlements')
order by c.relname;

-- 2) السياسات المعرّفة على الجداول الحساسة.
select schemaname,tablename,policyname,cmd,roles,qual,with_check
from pg_policies
where schemaname='public'
  and tablename in ('profiles','networks','packages','pos_agent_links','cards','wallets','sales',
                    'sale_cards','ledger_entries','pos_deposits','pos_debts','promotions','notifications','audit_log','commission_dues','commission_settlements','commission_due_reversals')
order by tablename,policyname;

-- 3) دوال SECURITY DEFINER التي لا تثبّت search_path.
select n.nspname as schema_name,p.proname as function_name,
       pg_get_function_identity_arguments(p.oid) as arguments,
       p.proconfig
from pg_proc p join pg_namespace n on n.oid=p.pronamespace
where n.nspname='public' and p.prosecdef
  and not exists(select 1 from unnest(coalesce(p.proconfig,array[]::text[])) cfg
                 where cfg like 'search_path=public, pg_temp%')
order by p.proname;

-- 4) فحص صافي الوكيل وفق نظام القيود التاريخي والجديد.
-- قبل فصل المستحقات: صافي الوكيل = الإجمالي - العمولة.
-- بعد إنشاء commission_dues: يُقيد للوكيل كامل الإجمالي وتبقى العمولة مستحقاً مستقلاً.
select s.id,s.total_amount,s.commission_amount,s.agent_net_amount,
       case when exists(select 1 from public.commission_dues d where d.sale_id=s.id)
            then 'commission_due_model' else 'legacy_or_zero_commission' end as accounting_model
from public.sales s
where (exists(select 1 from public.commission_dues d where d.sale_id=s.id)
       and round(s.total_amount-s.agent_net_amount,2)<>0)
   or (not exists(select 1 from public.commission_dues d where d.sale_id=s.id)
       and round(s.total_amount-s.commission_amount-s.agent_net_amount,2)<>0);

-- 5) الكروت المرتبطة بأكثر من عملية (المتوقع صفر صفوف).
select card_id,count(*) as sale_links
from public.sale_cards group by card_id having count(*)>1;

-- 6) أرصدة الخزائن وفق دفتر القيود.
select w.id,w.owner_id,w.wallet_type,w.currency,coalesce(sum(le.amount),0) as ledger_balance
from public.wallets w left join public.ledger_entries le on le.wallet_id=w.id
group by w.id,w.owner_id,w.wallet_type,w.currency order by w.wallet_type,w.owner_id;

-- 7) تسويات المديونية: يجب أن يتساوى مجموع الخصم والإضافة لكل مديونية.
select reference_id,
       round(sum(case when w.wallet_type='pos' then le.amount else 0 end),2) as pos_delta,
       round(sum(case when w.wallet_type='agent' then le.amount else 0 end),2) as agent_delta,
       round(sum(le.amount),2) as net_delta
from public.ledger_entries le join public.wallets w on w.id=le.wallet_id
where le.entry_type='debt_settlement' and le.reference_type='pos_debt'
group by reference_id order by reference_id;
