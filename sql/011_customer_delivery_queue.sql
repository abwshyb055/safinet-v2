-- SafiNet v2 — 011: create a metadata-only customer delivery queue.
-- No card codes or message payloads are stored in these tables.
-- WhatsApp dispatch is NOT enabled by this migration; a reviewed server worker is still required.
begin;

create table if not exists public.customer_deliveries (
  id uuid primary key default gen_random_uuid(),
  sale_id uuid not null references public.sales(id) on delete restrict,
  requested_by uuid not null references public.profiles(id) on delete restrict,
  channel text not null check (channel in ('whatsapp')),
  status text not null default 'pending'
    check (status in ('pending','processing','queued','sent','failed','cancelled')),
  destination_mask text,
  idempotency_key uuid not null,
  attempts integer not null default 0 check (attempts >= 0),
  provider_reference text,
  last_error_code text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  sent_at timestamptz,
  unique (requested_by,idempotency_key)
);
create index if not exists customer_deliveries_sale_idx
  on public.customer_deliveries(sale_id,created_at desc);
create index if not exists customer_deliveries_pending_idx
  on public.customer_deliveries(status,created_at)
  where status in ('pending','failed');
-- At most one live delivery request per sale/channel; failed/cancelled requests may be retried.
create unique index if not exists customer_deliveries_one_live_per_sale_channel
  on public.customer_deliveries(sale_id,channel)
  where status in ('pending','processing','queued','sent');

create table if not exists public.delivery_attempts (
  id uuid primary key default gen_random_uuid(),
  delivery_id uuid not null references public.customer_deliveries(id) on delete restrict,
  attempt_no integer not null check (attempt_no > 0),
  status text not null check (status in ('processing','queued','sent','failed')),
  provider_reference text,
  error_code text,
  started_at timestamptz not null default now(),
  completed_at timestamptz,
  unique (delivery_id,attempt_no)
);

alter table public.customer_deliveries enable row level security;
alter table public.delivery_attempts enable row level security;

drop policy if exists customer_deliveries_read_own on public.customer_deliveries;
create policy customer_deliveries_read_own
  on public.customer_deliveries for select to authenticated
  using (requested_by=auth.uid() or public.is_admin());

-- Deliberately no authenticated policy for delivery_attempts.
-- POS receives only delivery status metadata, never provider payloads or card codes.

create or replace function public.request_customer_delivery(
  p_sale_id uuid,
  p_channel text,
  p_idempotency_key uuid
) returns jsonb
language plpgsql
security definer
set search_path=public,pg_temp
as $$
declare
  v_user uuid:=auth.uid();
  v_role text;
  v_sale public.sales;
  v_existing public.customer_deliveries;
  v_delivery uuid;
  v_mask text;
begin
  if v_user is null or not public.is_active_user() then
    raise exception 'يجب تسجيل الدخول بحساب نشط';
  end if;
  select role into v_role from public.profiles where id=v_user;
  if v_role<>'pos' then raise exception 'طلب التسليم متاح لنقطة البيع فقط'; end if;
  if p_channel is distinct from 'whatsapp' then raise exception 'قناة التسليم غير مدعومة حالياً'; end if;
  if p_sale_id is null or p_idempotency_key is null then
    raise exception 'بيانات طلب التسليم غير مكتملة';
  end if;

  -- Serialize both same-key retries and requests using different keys for the same sale.
  perform pg_advisory_xact_lock(hashtextextended(p_sale_id::text,2));
  perform pg_advisory_xact_lock(hashtextextended(p_idempotency_key::text,1));
  select * into v_sale from public.sales
    where id=p_sale_id and pos_id=v_user
    for share;
  if not found then raise exception 'عملية البيع غير موجودة لهذا الحساب'; end if;
  if v_sale.status<>'completed' then raise exception 'لا يمكن تسليم عملية غير مكتملة أو ملغاة'; end if;
  if nullif(trim(v_sale.customer_phone),'') is null
     or length(regexp_replace(v_sale.customer_phone,'[^0-9]','','g'))<7 then
    raise exception 'رقم المستلم المحفوظ غير صالح أو غير مكتمل';
  end if;

  select * into v_existing from public.customer_deliveries
    where requested_by=v_user and idempotency_key=p_idempotency_key;
  if found then
    if v_existing.sale_id<>p_sale_id or v_existing.channel<>p_channel then
      raise exception 'مفتاح طلب التسليم مستخدم لعملية أو قناة مختلفة';
    end if;
    return jsonb_build_object('delivery_id',v_existing.id,'status',v_existing.status,'channel',v_existing.channel,'replayed',true);
  end if;

  -- Reuse an active/sent request instead of queueing a second customer message.
  select * into v_existing from public.customer_deliveries
    where sale_id=p_sale_id and channel=p_channel
      and status in ('pending','processing','queued','sent')
    order by created_at desc limit 1;
  if found then
    return jsonb_build_object('delivery_id',v_existing.id,'status',v_existing.status,
      'channel',v_existing.channel,'replayed',true,
      'message','يوجد طلب تسليم قائم لهذه العملية؛ لم يتم إنشاء رسالة مكررة.');
  end if;

  v_mask:=repeat('*',greatest(length(regexp_replace(v_sale.customer_phone,'[^0-9]','','g'))-3,0))
    ||right(regexp_replace(v_sale.customer_phone,'[^0-9]','','g'),3);
  insert into public.customer_deliveries(sale_id,requested_by,channel,status,destination_mask,idempotency_key)
  values(p_sale_id,v_user,p_channel,'pending',v_mask,p_idempotency_key)
  returning id into v_delivery;

  return jsonb_build_object('delivery_id',v_delivery,'status','pending','channel',p_channel,'replayed',false,
    'message','تم تسجيل طلب التسليم. لم يتم الإرسال حتى تفعيل خدمة الإرسال الآمنة.');
end;
$$;

revoke all on function public.request_customer_delivery(uuid,text,uuid) from public;
grant execute on function public.request_customer_delivery(uuid,text,uuid) to authenticated;
revoke all on public.customer_deliveries from anon,authenticated;
revoke all on public.delivery_attempts from anon,authenticated;
grant select on public.customer_deliveries to authenticated;

commit;
