-- SafiNet v2 — 012: service-role-only delivery worker primitives.
-- These RPCs only claim and finalize metadata. They never return customer card codes.
begin;

create or replace function public.claim_customer_delivery(p_delivery_id uuid)
returns jsonb
language plpgsql
security definer
set search_path=public,pg_temp
as $$
declare
  v_delivery public.customer_deliveries;
  v_attempt integer;
begin
  if coalesce(auth.role(),'')<>'service_role' then
    raise exception 'خدمة التسليم الداخلية فقط';
  end if;
  if p_delivery_id is null then raise exception 'معرف طلب التسليم مطلوب'; end if;

  select * into v_delivery
  from public.customer_deliveries
  where id=p_delivery_id
  for update skip locked;

  if not found then raise exception 'طلب التسليم غير موجود أو قيد المعالجة'; end if;
  if v_delivery.status not in ('pending','failed') then
    raise exception 'حالة طلب التسليم لا تسمح بالمحاولة';
  end if;
  if v_delivery.attempts>=5 then
    return jsonb_build_object('delivery_id',v_delivery.id,'status','failed','reason','retry_limit_reached');
  end if;
  if exists (
    select 1 from public.sales s
    where s.id=v_delivery.sale_id and s.status<>'completed'
  ) then
    update public.customer_deliveries
      set status='cancelled',updated_at=now(),last_error_code='sale_not_completed'
      where id=v_delivery.id;
    return jsonb_build_object('delivery_id',v_delivery.id,'status','cancelled','reason','sale_not_completed');
  end if;

  v_attempt:=v_delivery.attempts+1;
  update public.customer_deliveries
    set status='processing',attempts=v_attempt,updated_at=now(),last_error_code=null
    where id=v_delivery.id;

  insert into public.delivery_attempts(delivery_id,attempt_no,status,started_at)
    values(v_delivery.id,v_attempt,'processing',now());

  return jsonb_build_object(
    'delivery_id',v_delivery.id,
    'sale_id',v_delivery.sale_id,
    'channel',v_delivery.channel,
    'attempt_no',v_attempt
  );
end;
$$;

create or replace function public.finish_customer_delivery(
  p_delivery_id uuid,
  p_attempt_no integer,
  p_status text,
  p_provider_reference text default null,
  p_error_code text default null
) returns jsonb
language plpgsql
security definer
set search_path=public,pg_temp
as $$
declare
  v_delivery public.customer_deliveries;
begin
  if coalesce(auth.role(),'')<>'service_role' then
    raise exception 'خدمة التسليم الداخلية فقط';
  end if;
  if p_status is distinct from 'sent' and p_status is distinct from 'failed' then
    raise exception 'نتيجة محاولة التسليم غير صالحة';
  end if;
  if p_attempt_no is null or p_attempt_no<1 then
    raise exception 'رقم المحاولة غير صالح';
  end if;
  if p_status='sent' and nullif(trim(p_provider_reference),'') is null then
    raise exception 'مرجع المزود مطلوب لتأكيد الإرسال';
  end if;
  if p_status='failed' and nullif(trim(p_error_code),'') is null then
    raise exception 'رمز الخطأ مطلوب عند فشل الإرسال';
  end if;

  select * into v_delivery from public.customer_deliveries
    where id=p_delivery_id for update;
  if not found or v_delivery.status<>'processing' or v_delivery.attempts<>p_attempt_no then
    raise exception 'طلب التسليم أو رقم المحاولة لا يطابق الحالة الحالية';
  end if;

  update public.delivery_attempts
    set status=p_status,
        provider_reference=case when p_status='sent' then p_provider_reference end,
        error_code=case when p_status='failed' then left(p_error_code,120) end,
        completed_at=now()
    where delivery_id=p_delivery_id and attempt_no=p_attempt_no and status='processing';
  if not found then raise exception 'سجل محاولة التسليم غير موجود'; end if;

  update public.customer_deliveries
    set status=p_status,
        provider_reference=case when p_status='sent' then p_provider_reference end,
        last_error_code=case when p_status='failed' then left(p_error_code,120) end,
        sent_at=case when p_status='sent' then now() else null end,
        updated_at=now()
    where id=p_delivery_id;

  return jsonb_build_object('delivery_id',p_delivery_id,'status',p_status,'attempt_no',p_attempt_no);
end;
$$;

revoke all on function public.claim_customer_delivery(uuid) from public,anon,authenticated;
revoke all on function public.finish_customer_delivery(uuid,integer,text,text,text) from public,anon,authenticated;
grant execute on function public.claim_customer_delivery(uuid) to service_role;
grant execute on function public.finish_customer_delivery(uuid,integer,text,text,text) to service_role;

commit;
