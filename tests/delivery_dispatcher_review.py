from pathlib import Path
ROOT=Path(__file__).resolve().parents[1]
worker=(ROOT/"supabase/functions/dispatch-customer-delivery/index.ts").read_text(encoding="utf-8")
dispatcher=(ROOT/"supabase/functions/dispatch-pending-deliveries/index.ts").read_text(encoding="utf-8")
config=(ROOT/"supabase/config.toml").read_text(encoding="utf-8")
checks=[
 ("both functions require JWT verification", config.count("verify_jwt = true") >= 2),
 ("worker requires a private secret", '"DELIVERY_WORKER_SECRET"' in worker and 'x-safinet-worker-secret' in worker),
 ("worker uses constant-time secret comparison", "constantTimeEqual" in worker and "mismatch |= " in worker),
 ("worker claims before loading payload", worker.index('rpc("claim_customer_delivery"') < worker.index('rpc("get_customer_delivery_payload"')),
 ("worker does not expose codes in logs or response", "console.log" not in worker and 'paid_codes:' not in worker and 'bonus_codes:' not in worker),
 ("worker avoids automatic retry after provider acceptance", 'attemptNo > 0 && !providerAccepted' in worker),
 ("dispatcher requires private secret", '"DELIVERY_WORKER_SECRET"' in dispatcher and 'x-safinet-worker-secret' in dispatcher),
 ("dispatcher lists pending metadata only", "select=id&status=eq.pending" in dispatcher),
 ("dispatcher limits each batch", "limit=10" in dispatcher),
 ("dispatcher invokes worker with server credentials", 'functions/v1/dispatch-customer-delivery' in dispatcher and 'authorization: `Bearer ${serviceKey}`' in dispatcher),
 ("dispatcher does not read or return card codes", "paid_codes" not in dispatcher and "bonus_codes" not in dispatcher and "card_code" not in dispatcher),
 ("dispatcher does not expose provider payload", "access_token" not in dispatcher),
]
print("SafiNet scheduled delivery pipeline review")
for label,ok in checks: print(("PASS" if ok else "FAIL")+": "+label)
if not all(ok for _,ok in checks): raise SystemExit(1)
print("NOTE: static review only; scheduler configuration and live Supabase/Meta tests remain required.")
