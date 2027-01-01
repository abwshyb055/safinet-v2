-- SafiNet v2 — 013: server-only retrieval of customer delivery contents.
-- This is the only approved database read path for card codes during delivery.
begin;

create or replace function public.get_customer_delivery_payload(
  p_delivery_id uuid,
  p_attempt_no integer
) returns jsonb
language plpgsql
security definer
set search_path=public,pg_temp
as $$
declare
  v_delivery public.customer_deliveries;
  v_sale public.sales;
  v_package public.packages;
  v_paid text[];
  v_bonus text[];
  v_total integer;
begin
  if coalesce(auth.role(),'')<>'service_role' then
    raise exception 'محتوى التسليم متاح لخدمة الخادم فقط';
  end if;
  if p_delivery_id is null or p_attempt_no is null or p_attempt_no<1 then
    raise exception 'بيانات محاولة التسليم غير مكتملة';
  end if;

  select * into v_delivery
  from public.customer_deliveries
  where id=p_delivery_id
  for share;
  if not found or v_delivery.status<>'processing' or v_delivery.attempts<>p_attempt_no then
    raise exception 'طلب التسليم ليس في حالة معالجة لهذه المحاولة';
  end if;
  if v_delivery.channel<>'whatsapp' then
    raise exception 'قناة التسليم غير مدعومة';
  end if;

  select * into v_sale from public.sales
    where id=v_delivery.sale_id and status='completed'
    for share;
  if not found then raise exception 'عملية البيع غير مكتملة أو ملغاة'; end if;
  if nullif(trim(v_sale.customer_phone),'') is null then
    raise exception 'رقم العميل غير متوفر';
  end if;
  select * into v_package from public.packages where id=v_sale.package_id;
  if not found then raise exception 'الباقة غير موجودة'; end if;

  select
    coalesce(array_agg(c.code order by c.created_at,c.id) filter(where sc.card_role='paid'),array[]::text[]),
    coalesce(array_agg(c.code order by c.created_at,c.id) filter(where sc.card_role='bonus'),array[]::text[])
  into v_paid,v_bonus
  from public.sale_cards sc
  join public.cards c on c.id=sc.card_id and c.sale_id=v_sale.id
  where sc.sale_id=v_sale.id;

  v_total:=coalesce(array_length(v_paid,1),0)+coalesce(array_length(v_bonus,1),0);
  if coalesce(array_length(v_paid,1),0)<>v_sale.quantity
     or coalesce(array_length(v_bonus,1),0)<>v_sale.bonus_quantity
     or v_total<>v_sale.quantity+v_sale.bonus_quantity then
    raise exception 'عدد أكواد البطاقات لا يطابق تفاصيل عملية البيع؛ أوقف التسليم للمراجعة';
  end if;

  return jsonb_build_object(
    'delivery_id',v_delivery.id,
    'attempt_no',p_attempt_no,
    'sale_id',v_sale.id,
    'customer_phone',v_sale.customer_phone,
    'package_name',v_package.name,
    'paid_quantity',v_sale.quantity,
    'bonus_quantity',v_sale.bonus_quantity,
    'paid_codes',to_jsonb(v_paid),
    'bonus_codes',to_jsonb(v_bonus),
    'total_amount',v_sale.total_amount
  );
end;
$$;

revoke all on function public.get_customer_delivery_payload(uuid,integer) from public,anon,authenticated;
grant execute on function public.get_customer_delivery_payload(uuid,integer) to service_role;

commit;
