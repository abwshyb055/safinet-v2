from pathlib import Path
import sys
s=(Path(__file__).resolve().parents[1]/"js"/"app.js").read_text(encoding="utf-8")
checks=[
("POS dashboard counts today's completed purchases from loaded sales","const todaySales=d.sales.filter" in s and "posCardsToday=todaySales.reduce" in s),
("POS dashboard transaction count uses today's sales","state.mode==='live'?todaySales.length:8" in s),
("POS dashboard debt total is scoped to current POS","x.pos_id===state.user.id&&!x.reversed_at" in s and "posDebts=" in s),
("Demo-only figures remain separated from live figures","state.mode==='live'?posCardsToday:32" in s and "state.mode==='live'?posDebts:0" in s),
("POS dashboard and report tables use POS-safe columns","table(isPos?['رقم العملية','الحساب','الباقة','الكمية','المبلغ المدفوع','الحالة']" in s and "table(state.user.role==='pos'?['رقم العملية','الحساب','الباقة','الكمية','المبلغ المدفوع','الحالة']" in s),
]
for label,ok in checks: print(("PASS" if ok else "FAIL")+": "+label)
if not all(ok for _,ok in checks): sys.exit(1)
print(f"Result: {len(checks)}/{len(checks)} static checks passed.")
print("NOTE: displayed figures depend on Supabase RLS returning only the current POS's records; verify with real role accounts.")
