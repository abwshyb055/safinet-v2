from pathlib import Path
import sys
s=(Path(__file__).resolve().parents[1]/"js"/"app.js").read_text(encoding="utf-8")
checks=[
("POS sales rows omit admin commission rate","const isPos=state.user?.role==='pos';return items.map" in s and "${isPos?'':`<td>${s.commission_rate??0}%</td>`}" in s),
("Dashboard uses six POS columns","table(isPos?['رقم العملية','الحساب','الباقة','الكمية','المبلغ المدفوع','الحالة']" in s),
("Reports use six POS columns","table(state.user.role==='pos'?['رقم العملية','الحساب','الباقة','الكمية','المبلغ المدفوع','الحالة']" in s),
("Agent/admin dashboard retains commission column","['رقم العملية','نقطة البيع','الباقة','الكمية','الإجمالي','العمولة','الحالة']" in s),
("Agent/admin reports retain commission column","['رقم العملية','نقطة البيع','الباقة','الكمية','الإجمالي','نسبة العمولة','الحالة']" in s),
("POS sale history remains available","سجل مشترياتي" in s and 'id="salesSearch"' in s),
]
for label,ok in checks: print(("PASS" if ok else "FAIL")+": "+label)
if not all(ok for _,ok in checks): sys.exit(1)
print(f"Result: {len(checks)}/{len(checks)} static checks passed.")
print("NOTE: UI column alignment is static; row-level data isolation requires real Supabase RLS tests.")
