from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
schema = (ROOT / "sql" / "001_initial_schema.sql").read_text(encoding="utf-8").lower()
sql_updates = (ROOT / "sql" / "007-009_remaining_updates.sql").read_text(encoding="utf-8").lower()
app = (ROOT / "js" / "app.js").read_text(encoding="utf-8")
effective_sale = sql_updates[sql_updates.rfind("create or replace function public.create_sale"):]

sale_cards_start = schema.find("create table if not exists public.sale_cards")
sale_cards_end = schema.find(");", sale_cards_start)
sale_cards_definition = schema[sale_cards_start:sale_cards_end + 2] if sale_cards_start >= 0 and sale_cards_end >= 0 else ""

checks = [
    ("cards table has RLS enabled", "alter table public.cards enable row level security" in schema),
    ("cards read policy excludes POS role", "create policy cards_read_agent" in schema and "agent_id=auth.uid() or public.is_admin()" in schema),
    ("sale_cards has RLS enabled", "alter table public.sale_cards enable row level security" in schema),
    ("sale_cards stores references, not plaintext codes", bool(sale_cards_definition) and "card_id uuid" in sale_cards_definition and "code text" not in sale_cards_definition),
    ("sale_cards records paid/bonus role in sale migration", "insert into public.sale_cards(sale_id,card_id,card_role)" in effective_sale and "'paid'" in effective_sale and "'bonus'" in effective_sale),
    ("create_sale still leaks card-code fields (known blocker)", any(k in effective_sale for k in ["'paid_card_codes'", "'bonus_card_codes'", "'card_codes'"])),
    ("POS browser currently exposes paid codes (known blocker)", "أكواد الكروت المدفوعة" in app and "copy-sale-codes" in app),
]
print("SafiNet card-code access static review")
for label, ok in checks:
    print(("WARN" if ("known blocker" in label and ok) else "PASS" if ok else "FAIL") + ": " + label)
print("WARN entries identify known delivery blockers; they do not mean the security requirements are satisfied.")
if any(not ok for label, ok in checks if "known blocker" not in label):
    raise SystemExit(1)
