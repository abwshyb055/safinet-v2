from pathlib import Path
ROOT=Path(__file__).resolve().parents[1]
worker=(ROOT/"supabase/functions/dispatch-customer-delivery/index.ts").read_text(encoding="utf-8")
checks=[
 ("POST only", 'request.method !== "POST"' in worker),
 ("requires server secrets", all(x in worker for x in ["SUPABASE_SERVICE_ROLE_KEY","WHATSAPP_ACCESS_TOKEN","WHATSAPP_PHONE_NUMBER_ID","WHATSAPP_TEMPLATE_NAME","WHATSAPP_TEMPLATE_LANGUAGE"])),
 ("claims delivery before loading payload", worker.index('rpc("claim_customer_delivery"') < worker.index('rpc("get_customer_delivery_payload"')),
 ("loads codes only through server RPC", 'rpc("get_customer_delivery_payload"' in worker),
 ("sends approved WhatsApp template", 'type: "template"' in worker and 'messaging_product: "whatsapp"' in worker),
 ("separates paid and bonus codes", 'payload.paid_codes.join' in worker and 'payload.bonus_codes.join' in worker),
 ("does not log or return card codes", 'console.log' not in worker and 'paid_codes:' not in worker and 'bonus_codes:' not in worker),
 ("marks success only with provider message id", 'result?.messages?.[0]?.id' in worker and 'p_status: "sent"' in worker),
 ("records provider failures", 'p_status: "failed"' in worker),
 ("does not contain hardcoded secrets", "EAAG" not in worker and "service_role_key_here" not in worker),
]
print("SafiNet Edge Function source review")
for label,ok in checks: print(("PASS" if ok else "FAIL")+": "+label)
if not all(ok for _,ok in checks): raise SystemExit(1)
print("NOTE: source checks do not prove Meta template approval, delivery, or live Supabase behavior.")
