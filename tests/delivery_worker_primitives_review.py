from pathlib import Path
ROOT=Path(__file__).resolve().parents[1]
sql=(ROOT/"sql"/"012_delivery_worker_primitives.sql").read_text(encoding="utf-8").lower()
checks=[
 ("claim RPC is service-role only","coalesce(auth.role(),'')<>'service_role'" in sql and "grant execute on function public.claim_customer_delivery(uuid) to service_role" in sql),
 ("claim locks a single queue row","for update skip locked" in sql),
 ("claim accepts only retryable states","v_delivery.status not in ('pending','failed')" in sql),
 ("cancelled sales are not dispatched","status='cancelled'" in sql and "sale_not_completed" in sql),
 ("attempt counter increments once per claim","v_attempt:=v_delivery.attempts+1" in sql),
 ("delivery retries are capped at five","v_delivery.attempts>=5" in sql and "retry_limit_reached" in sql),
 ("claim creates an attempt audit row","insert into public.delivery_attempts" in sql),
 ("finish RPC is service-role only","grant execute on function public.finish_customer_delivery(uuid,integer,text,text,text) to service_role" in sql),
 ("sent requires provider reference","p_status='sent' and nullif(trim(p_provider_reference),'') is null" in sql),
 ("failed requires an error code","p_status='failed' and nullif(trim(p_error_code),'') is null" in sql),
 ("finish validates current attempt and processing state","v_delivery.status<>'processing' or v_delivery.attempts<>p_attempt_no" in sql),
 ("only sent state receives sent_at","sent_at=case when p_status='sent' then now() else null end" in sql),
 ("worker RPCs do not return card codes","paid_card_codes" not in sql and "bonus_card_codes" not in sql and "card_codes" not in sql),
 ("public and user roles cannot execute worker RPCs","from public,anon,authenticated" in sql),
]
print("SafiNet delivery worker primitives static review")
for label,ok in checks: print(("PASS" if ok else "FAIL")+": "+label)
if not all(ok for _,ok in checks): raise SystemExit(1)
print("NOTE: these RPCs do not send messages; the Edge Function and provider setup remain separate.")
