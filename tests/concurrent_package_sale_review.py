from pathlib import Path
import sys
ROOT=Path(__file__).resolve().parents[1]
sql=(ROOT/"sql"/"017_serialize_concurrent_package_sales.sql").read_text(encoding="utf-8").lower()
base=(ROOT/"sql"/"007-009_remaining_updates.sql").read_text(encoding="utf-8").lower()
fn=sql[sql.rfind("create or replace function public.create_sale"):]
checks=[
("Migration replaces the final create_sale implementation","create or replace function public.create_sale" in fn),
("Same idempotency key is serialized","pg_advisory_xact_lock(hashtextextended(p_idempotency_key::text,0))" in fn),
("Same agent/package inventory is serialized","pg_advisory_xact_lock(hashtextextended(v_agent::text||':'||p_package_id::text,3))" in fn),
("Package lock is acquired before inventory allocation",fn.index("hashtextextended(v_agent::text||':'||p_package_id::text,3)")<fn.index("from public.cards where agent_id=v_agent and package_id=p_package_id")),
("Paid card selection remains row-locked","limit p_quantity for update skip locked" in fn),
("Bonus card selection remains row-locked","limit v_bonus for update skip locked" in fn),
("Insufficient stock aborts the full transaction","المخزون المدفوع غير كافٍ" in fn and "مخزون الكروت المجانية غير كافٍ" in fn),
("Paid and bonus card references are recorded separately","insert into public.sale_cards(sale_id,card_id,card_role)" in fn and "'paid'" in fn and "'bonus'" in fn),
("Sale response does not expose card codes",not any(x in fn for x in ["'paid_card_codes'","'bonus_card_codes'","'card_codes'"])),
("Saved commission rate remains on each sale","commission_rate,commission_amount" in fn and "v_rate" in fn),
]
for label,ok in checks: print(("PASS" if ok else "FAIL")+": "+label)
if not all(ok for _,ok in checks): sys.exit(1)
print(f"Result: {len(checks)}/{len(checks)} static concurrency checks passed.")
print("NOTE: advisory-lock behavior must still be load-tested with concurrent sessions on disposable PostgreSQL/Supabase.")
