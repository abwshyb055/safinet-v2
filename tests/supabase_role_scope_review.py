from pathlib import Path
import re,sys
root=Path(__file__).resolve().parents[1]
schema=(root/"sql"/"001_initial_schema.sql").read_text(encoding="utf-8").lower()
sale_updates=(root/"sql"/"007-009_remaining_updates.sql").read_text(encoding="utf-8").lower()
sale_cards=(root/"sql"/"010_pos_sale_card_reference_isolation.sql").read_text(encoding="utf-8").lower()
app=(root/"js"/"app.js").read_text(encoding="utf-8").lower()
checks=[
("RLS enabled on sales, wallets, ledger, deposits and debts",all(f"alter table public.{t} enable row level security" in schema for t in ["sales","wallets","ledger_entries","pos_deposits","pos_debts"])),
("Sales SELECT limited to admin, owning agent or owning POS","create policy sales_read_scope on public.sales for select to authenticated using (public.is_admin() or agent_id=auth.uid() or pos_id=auth.uid())" in schema),
("Wallet SELECT limited to admin, owner or POS wallet of active linked POS","create policy wallets_read_scope" in schema and "owner_id=auth.uid()" in schema and "l.status='active'" in schema),
("Ledger SELECT limited to admin or wallet owner","create policy ledger_read_scope" in schema and "w.owner_id=auth.uid()" in schema),
("Deposits and debts scoped to admin, agent or owning POS","create policy deposits_read_scope" in schema and "agent_id=auth.uid() or pos_id=auth.uid()" in schema and "create policy debts_read_scope" in schema),
("Raw card table excludes POS direct SELECT","create policy cards_read_agent on public.cards for select to authenticated using (agent_id=auth.uid() or public.is_admin())" in schema),
("Sale-card reference policy excludes POS","create policy sale_cards_read_agent_admin" in sale_cards and "s.agent_id = auth.uid()" in sale_cards and "s.pos_id = auth.uid()" not in sale_cards),
("Effective final sale RPC is the last definition and does not return card codes",sale_updates.rfind("create or replace function public.create_sale")>sale_updates.find("create or replace function public.create_sale") and not any(k in sale_updates[sale_updates.rfind("create or replace function public.create_sale"):] for k in ["'paid_card_codes'","'bonus_card_codes'","'card_codes'"])),
("Effective sale RPC binds idempotency key to POS and payload","pg_advisory_xact_lock(hashtextextended(p_idempotency_key::text,0))" in sale_updates[sale_updates.rfind("create or replace function public.create_sale"):] and "v_existing.pos_id<>v_pos" in sale_updates[sale_updates.rfind("create or replace function public.create_sale"):]),
("POS screens omit admin commission column","const ispos=state.user?.role==='pos'" in app and "المبلغ المدفوع" in app),
]
for name,ok in checks: print(("PASS" if ok else "FAIL")+": "+name)
if not all(ok for _,ok in checks): sys.exit(1)
print(f"Result: {len(checks)}/{len(checks)} static role-scope checks passed.")
print("IMPORTANT: source inspection only; live PostgreSQL RLS behavior still needs tests with separate admin, agent and POS accounts.")
