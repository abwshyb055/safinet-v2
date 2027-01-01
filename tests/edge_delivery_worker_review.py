from pathlib import Path
ROOT=Path(__file__).resolve().parents[1]
worker=(ROOT/"supabase/functions/dispatch-customer-delivery/index.ts").read_text(encoding="utf-8")
config=(ROOT/"supabase/config.toml").read_text(encoding="utf-8")
checks=[
 ("JWT verification enabled", "[functions.dispatch-customer-delivery]" in config and "verify_jwt = true" in config),
 ("requires private worker secret", '"DELIVERY_WORKER_SECRET"' in worker and 'x-safinet-worker-secret' in worker),
 ("rejects missing or incorrect secret", 'return json({ error: "unauthorized" }, 401)' in worker),
 ("uses constant-time secret comparison", "constantTimeEqual" in worker and "mismatch |= " in worker),
 ("claims before loading payload", worker.index('rpc("claim_customer_delivery"') < worker.index('rpc("get_customer_delivery_payload"')),
 ("does not expose card codes in response or logs", "console.log" not in worker and 'paid_codes:' not in worker and 'bonus_codes:' not in worker),
 ("tracks provider acceptance before final database update", worker.index("providerAccepted = true") < worker.index('p_status: "sent"')),
 ("does not mark accepted messages retryable after DB failure", 'attemptNo > 0 && !providerAccepted' in worker),
 ("requires Meta message id before sent state", 'result?.messages?.[0]?.id' in worker),
]
print("SafiNet Edge delivery worker security review")
for label,ok in checks: print(("PASS" if ok else "FAIL")+": "+label)
if not all(ok for _,ok in checks): raise SystemExit(1)
print("NOTE: static source review only; deployment and live provider delivery remain untested.")
