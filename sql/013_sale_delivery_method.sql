-- SafiNet v2 — migration 013: persist selected delivery channel without claiming delivery success.
begin;

alter table public.sales
  add column if not exists delivery_method text;

do $$
begin
  if not exists (
    select 1 from pg_constraint
    where conname='sales_delivery_method_check'
      and conrelid='public.sales'::regclass
  ) then
    alter table public.sales
      add constraint sales_delivery_method_check
      check (delivery_method is null or delivery_method in ('whatsapp','sms','print'));
  end if;
end $$;

create or replace function public.set_sale_delivery_method(
  p_sale_id uuid,
  p_delivery_method text
) returns jsonb
language plpgsql
security definer
set search_path=public,pg_temp
as $$
declare
  v_sale public.sales;
begin
  if auth.uid() is null or not public.is_active_user()
     or not exists (
       select 1 from public.profiles
       where id=auth.uid() and role='pos'
     ) then
    raise exception 'نقطة البيع النشطة فقط تستطيع تسجيل طريقة التسليم';
  end if;

  if p_delivery_method is null
     or p_delivery_method not in ('whatsapp','sms','print') then
    raise exception 'طريقة التسليم غير صحيحة';
  end if;

  select * into v_sale
  from public.sales
  where id=p_sale_id and pos_id=auth.uid()
  for update;

  if not found then
    raise exception 'عملية البيع غير موجودة أو لا تخص نقطة البيع الحالية';
  end if;

  if v_sale.status<>'completed' then
    raise exception 'لا يمكن تسجيل طريقة التسليم لعملية غير مكتملة';
  end if;

  if v_sale.delivery_method is not null
     and v_sale.delivery_method<>p_delivery_method then
    raise exception 'تم تسجيل طريقة تسليم مختلفة لهذه العملية؛ لا يمكن استبدالها';
  end if;

  if v_sale.delivery_method is null then
    update public.sales
    set delivery_method=p_delivery_method
    where id=p_sale_id;

    insert into public.audit_log(actor_id,action,entity_type,entity_id,details)
    values (
      auth.uid(),'sale_delivery_method_selected','sale',p_sale_id,
      jsonb_build_object('delivery_method',p_delivery_method)
    );
  end if;

  return jsonb_build_object(
    'sale_id',p_sale_id,
    'delivery_method',p_delivery_method,
    'recorded',true,
    'delivery_confirmed',false
  );
end;
$$;

revoke all on function public.set_sale_delivery_method(uuid,text) from public;
grant execute on function public.set_sale_delivery_method(uuid,text) to authenticated;

commit;
