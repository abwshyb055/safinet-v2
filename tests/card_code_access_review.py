from pathlib import Path
import re

ROOT = Path(__file__).resolve().parents[1]
schema = (ROOT / "sql" / "001_initial_schema.sql").read_text(encoding="utf-8")
sql_updates = (ROOT / "sql" / "007-009_remaining_updates.sql").read_text(encoding="utf-8")
effective_sale = sql_updates[sql_updates.lower().rfind("create or replace function public.create_sale"):]

checks = [
    ("cards table has RLS enabled", bool(re.search(r"alter table public\\.cards enable row level security", schema, re.I))),
    ("cards read policy excludes POS role", "create policy cards_read_agent" in schema and "agent_id=auth.uid() or public.is_admin()" in schema),
    ("sale_cards has RLS enabled", bool(re.search(r"alter table public\\.sale_cards enable row level security", schema, re.I))),
    ("sale_cards stores references, not plaintext codes", bool(re.search(r"create table if not exists public\\.sale_cards\\s*\\(\\s*sale_id uuid.*?card_id uuid.*?card_role", schema, re.I | re.S)) and not bool(re.search(r"create table if not exists public\\.sale_cards.*?code\\s+text", schema, re.I | re.S))),
    ("create_sale still leaks card-code fields (known blocker)", any(k in effective_sale for k in ["'paid_card_codes'", "'bonus_card_codes'", "'card_codes'"])),
]
print("SafiNet card-code access static review")
for label, ok in checks:
    print(("WARN" if label.startswith("create_sale") and ok else "PASS" if ok else "FAIL") + ": " + label)
print("A WARN on create_sale is expected until the secure delivery endpoint is implemented.")
if any(not ok for label, ok in checks if not label.startswith("create_sale")):
    raise SystemExit(1)
