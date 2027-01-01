from pathlib import Path
ROOT=Path(__file__).resolve().parents[1]
schema=(ROOT/"sql"/"001_initial_schema.sql").read_text(encoding="utf-8").lower()
sql_updates=(ROOT/"sql"/"007-009_remaining_updates.sql").read_text(encoding="utf-8").lower()\naccess_migration=(ROOT/"sql"/"010_pos_sale_card_reference_isolation.sql").read_text(encoding="utf-8").lower()
app=(ROOT/"js"/"app.js").read_text(encoding="utf-8")
effective_sale=sql_updates[sql_updates.rfind("create or replace function public.create_sale"):]
a=schema.find("create table if not exists public.sale_cards")
b=schema.find(");",a)
definition=schema[a:b+2] if a>=0 and b>=0 else ""
checks=[
("cards table has RLS enabled","alter table public.cards enable row level security" in schema),
("cards read policy excludes POS role","create policy cards_read_agent" in schema and "agent_id=auth.uid() or public.is_admin()" in schema),
("sale_cards has RLS enabled","alter table public.sale_cards enable row level security" in schema and "alter table public.sale_cards enable row level security" in access_migration),\n("sale_cards direct-read policy excludes POS accounts","drop policy if exists sale_cards_read_scope" in access_migration and "create policy sale_cards_read_agent_admin" in access_migration and "s.agent_id = auth.uid()" in access_migration and "s.pos_id = auth.uid()" not in access_migration),
("sale_cards stores references, not plaintext codes",bool(definition) and "card_id uuid" in definition and "code text" not in definition),
("sale_cards records paid/bonus role","insert into public.sale_cards(sale_id,card_id,card_role)" in effective_sale and "'paid'" in effective_sale and "'bonus'" in effective_sale),
("create_sale does not return card-code fields",not any(k in effective_sale for k in ["'paid_card_codes'","'bonus_card_codes'","'card_codes'"])),
("POS sale dialog does not expose paid card codes", "أكواد الكروت المدفوعة" not in app[app.find("async function submitSale"):app.find("async function submitCommission")] and "copy-sale-codes" not in app[app.find("async function submitSale"):app.find("async function submitCommission")] and "print-sale-codes" not in app[app.find("async function submitSale"):app.find("async function submitCommission")])]
print("SafiNet card-code access static review")
for label,ok in checks: print(("PASS" if ok else "FAIL")+": "+label)
if not all(ok for _,ok in checks): raise SystemExit(1)
print("PASS: no card-code fields are returned to or rendered by POS.")
print("NOTE: secure customer delivery remains a separate, not-yet-configured server-side workflow.")
