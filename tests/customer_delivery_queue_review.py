from pathlib import Path
import re
ROOT=Path(__file__).resolve().parents[1]
sql=(ROOT/"sql"/"011_customer_delivery_queue.sql").read_text(encoding="utf-8").lower()
checks=[
 ("delivery queue stores metadata only","create table if not exists public.customer_deliveries" in sql and "destination_mask text" in sql and "card_code" not in sql and "payload jsonb" not in sql),
 ("delivery attempts contain no card payload","create table if not exists public.delivery_attempts" in sql and "provider_reference text" in sql and "  code text" not in sql),
 ("POS delivery requests are owner-bound","where id=p_sale_id and pos_id=v_user" in sql),
 ("only completed sales can be requested","v_sale.status<>'completed'" in sql),
 ("customer phone must already exist on sale","v_sale.customer_phone" in sql and "length(regexp_replace(v_sale.customer_phone" in sql and "رقم المستلم المحفوظ غير صالح" in sql),
 ("request is idempotent and payload-bound","unique (requested_by,idempotency_key)" in sql and "v_existing.sale_id<>p_sale_id or v_existing.channel<>p_channel" in sql),
 ("unsupported channels are rejected","p_channel is distinct from 'whatsapp'" in sql),
 ("delivery attempts are not readable by authenticated users","alter table public.delivery_attempts enable row level security" in sql and not any("create policy" in line and "delivery_attempts" in line for line in sql.splitlines())),
 ("function does not return codes","'delivery_id'" in sql and "paid_card_codes" not in sql and "bonus_card_codes" not in sql and "card_codes" not in sql),
 ("request function is not public-executable","revoke all on function public.request_customer_delivery(uuid,text,uuid) from public" in sql),
 ("one active delivery per sale/channel","customer_deliveries_one_live_per_sale_channel" in sql and "where status in ('pending','processing','queued','sent')" in sql),
 ("requests for one sale are serialized","pg_advisory_xact_lock(hashtextextended(p_sale_id::text,2))" in sql),
 ("existing live request is reused","يوجد طلب تسليم قائم لهذه العملية" in sql),
 ("clients cannot directly mutate delivery records","revoke all on public.customer_deliveries from anon,authenticated" in sql and "revoke all on public.delivery_attempts from anon,authenticated" in sql),
]
print("SafiNet customer-delivery queue static review")
for label,ok in checks: print(("PASS" if ok else "FAIL")+": "+label)
if not all(ok for _,ok in checks): raise SystemExit(1)
print("NOTE: queue creation is not message delivery; a separately reviewed server worker and provider credentials are still required.")
