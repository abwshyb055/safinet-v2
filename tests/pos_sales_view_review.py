from pathlib import Path
import sys
s=(Path(__file__).resolve().parents[1]/"js"/"app.js").read_text(encoding="utf-8")
checks=[
("POS history is labelled as purchases","سجل مشترياتي" in s),
("POS history uses buyer-facing paid amount label","المبلغ المدفوع" in s),
("POS history does not render admin commission rate", "const isPos=state.user?.role==='pos';return items.map" in s and "${isPos?'':`<td>${s.commission_rate??0}%</td>`}" in s),
("Agent/admin sales history retains saved commission column","العمولة المحفوظة" in s),
("POS history search remains available",'id="salesSearch"' in s),
]
for label,ok in checks: print(("PASS" if ok else "FAIL")+": "+label)
if not all(ok for _,ok in checks): sys.exit(1)
print(f"Result: {len(checks)}/{len(checks)} static checks passed.")
print("NOTE: UI review only; actual row isolation depends on verified Supabase RLS.")
