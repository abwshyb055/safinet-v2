from pathlib import Path
ROOT=Path(__file__).resolve().parents[1]
sql=(ROOT/"sql"/"007-009_remaining_updates.sql").read_text(encoding="utf-8")
app=(ROOT/"js"/"app.js").read_text(encoding="utf-8")
printer=(ROOT/"js"/"printer.js").read_text(encoding="utf-8")
start=sql.lower().rfind("create or replace function public.create_sale")
end=sql.find("$$;",start)
sale_fn=sql[start:end+3] if start>=0 and end>=0 else ""
checks=[
("Sale RPC does not return paid or gift codes",not any(k in sale_fn for k in ["'paid_card_codes'","'bonus_card_codes'","'card_codes'"])),
("POS sale result does not render or copy card codes", "أكواد الكروت المدفوعة" not in app[app.find("async function submitSale"):app.find("async function submitCommission")] and "copy-sale-codes" not in app[app.find("async function submitSale"):app.find("async function submitCommission")] and "print-sale-codes" not in app[app.find("async function submitSale"):app.find("async function submitCommission")]),
("POS does not retain code arrays from RPC","state.lastSalePaidCodes=result." not in app and "state.lastSaleBonusCodes=result." not in app),
("Receipt template keeps separate paid/gift sections for future trusted delivery","أكواد الكروت المدفوعة" in printer and "كروت مجانية" in printer and "paidCodes" in printer and "bonusCodes" in printer),
("WhatsApp does not claim success while unconfigured","إرسال WhatsApp غير مهيأ حالياً. لم يتم إرسال أي رسالة." in app),
("Sale UI explains customer delivery is not configured","تسليم الأكواد للمشتري غير متاح من هذه الشاشة حالياً" in app)]
print("SafiNet customer-code delivery security static gate")
for label,ok in checks: print(("PASS" if ok else "FAIL")+": "+label)
if not all(ok for _,ok in checks): raise SystemExit(1)
print(f"Result: {sum(ok for _,ok in checks)}/{len(checks)} checks pass.")
print("Static source check only; PostgreSQL/RLS/provider/device tests remain required.")
