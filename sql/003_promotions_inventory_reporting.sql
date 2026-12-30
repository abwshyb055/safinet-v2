-- SafiNet v2 — المرحلة الرابعة: صلاحيات إعداد العروض وفهارس المخزون
-- Migration additive فقط؛ لا تحذف أو تعدل أي سجل مالي أو بطاقة.
begin;

create index if not exists promotions_agent_active_idx
  on public.promotions(agent_id,is_active,starts_at,ends_at);
create index if not exists cards_agent_package_status_created_idx
  on public.cards(agent_id,package_id,status,created_at);

alter table public.promotions enable row level security;

drop policy if exists promotions_agent_insert_own on public.promotions;
create policy promotions_agent_insert_own on public.promotions
  for insert to authenticated
  with check (
    agent_id=auth.uid()
    and public.is_active_user()
    and exists(select 1 from public.profiles p where p.id=auth.uid() and p.role='agent')
  );

drop policy if exists promotions_agent_update_own on public.promotions;
create policy promotions_agent_update_own on public.promotions
  for update to authenticated
  using (
    agent_id=auth.uid()
    and public.is_active_user()
    and exists(select 1 from public.profiles p where p.id=auth.uid() and p.role='agent')
  )
  with check (
    agent_id=auth.uid()
    and public.is_active_user()
    and exists(select 1 from public.profiles p where p.id=auth.uid() and p.role='agent')
  );

create or replace function public.get_inventory_summary()
returns table(package_id uuid,status text,quantity bigint)
language plpgsql stable security definer set search_path=public,pg_temp
as $$
declare v_role text;
begin
  if not public.is_active_user() then raise exception 'الحساب غير نشط'; end if;
  select role into v_role from public.profiles where id=auth.uid();
  if v_role not in ('agent','admin') then raise exception 'ملخص المخزون متاح للوكيل والإدارة فقط'; end if;
  return query
    select c.package_id,c.status,count(*)::bigint
    from public.cards c
    where (v_role='admin' or c.agent_id=auth.uid())
    group by c.package_id,c.status;
end $$;
revoke all on function public.get_inventory_summary() from public;
grant execute on function public.get_inventory_summary() to authenticated;

-- إعداد العرض لا يمنح كروتاً مجانية ولا يغيّر عملية بيع؛ يلزم ترحيل منفصل
-- لمحرك استحقاق ذري يربط rewards بسجلات البيع والمخزون قبل تفعيل ذلك تجارياً.
commit;
