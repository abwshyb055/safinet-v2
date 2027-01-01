from pathlib import Path
ROOT=Path(__file__).resolve().parents[1]
sql=(ROOT/"sql"/"013_delivery_payload_server_only.sql").read_text(encoding="utf-8").lower()
checks=[
 ("payload RPC requires service role","coalesce(auth.role(),'')<>'service_role'" in sql),
 ("payload RPC is granted only to service role","revoke all on function public.get_customer_delivery_payload(uuid,integer) from public,anon,authenticated" in sql and "grant execute on function public.get_customer_delivery_payload(uuid,integer) to service_role" in sql),
 ("delivery must be processing for the current attempt","v_delivery.status<>'processing' or v_delivery.attempts<>p_attempt_no" in sql),
 ("sale must belong to the delivery and be completed","where id=v_delivery.sale_id and status='completed'" in sql),
 ("paid and bonus codes are separated","filter(where sc.card_role='paid')" in sql and "filter(where sc.card_role='bonus')" in sql),
 ("codes are joined only through sale card references","join public.cards c on c.id=sc.card_id and c.sale_id=v_sale.id" in sql),
 ("paid code count matches sale quantity","array_length(v_paid,1),0)<>v_sale.quantity" in sql),
 ("bonus code count matches bonus quantity","array_length(v_bonus,1),0)<>v_sale.bonus_quantity" in sql),
 ("no partial payload is returned on count mismatch","عدد أكواد البطاقات لا يطابق تفاصيل عملية البيع" in sql),
 ("payload includes no credentials or provider secrets","access_token" not in sql and "app_secret" not in sql),
]
print("SafiNet server-only delivery payload review")
for label,ok in checks: print(("PASS" if ok else "FAIL")+": "+label)
if not all(ok for _,ok in checks): raise SystemExit(1)
print("NOTE: the function returns codes only to service_role; an Edge Function and real provider setup are still required.")
