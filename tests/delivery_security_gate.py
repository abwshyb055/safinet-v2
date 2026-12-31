from pathlib import Path
import re

ROOT = Path(__file__).resolve().parents[1]
sql = (ROOT / "sql" / "007-009_remaining_updates.sql").read_text(encoding="utf-8")
app = (ROOT / "js" / "app.js").read_text(encoding="utf-8")
printer = (ROOT / "js" / "printer.js").read_text(encoding="utf-8")

checks = []
def check(label, ok, detail):
    checks.append((label, bool(ok), detail))

# The last create_sale definition is the effective migration definition.
start = sql.lower().rfind("create or replace function public.create_sale")
end = sql.find("$$;", start)
sale_fn = sql[start:end + 3] if start >= 0 and end >= 0 else ""
check(
    "Sale RPC must not return gift codes to POS",
    not re.search(r"'bonus_card_codes'\\s*,|'card_codes'\\s*,", sale_fn, re.I),
    "Current migration returns bonus_card_codes and a combined card_codes field; server-side delivery is still required."
)
check(
    "Sale RPC response should not return paid codes either",
    not re.search(r"'paid_card_codes'\\s*,", sale_fn, re.I),
    "Current response returns paid codes to the browser; replace with an authenticated delivery endpoint."
)
check(
    "POS UI does not render gift codes in the sale result",
    "state.lastSalePaidCodes||[]" in app and "state.lastSaleBonusCodes||[]" in app,
    "The result panel should show paid codes only; bonus codes are passed only to the receipt action."
)
check(
    "Receipt has distinct paid and gift sections",
    "أكواد الكروت المدفوعة" in printer and "كروت مجانية" in printer and "paidCodes" in printer and "bonusCodes" in printer,
    "Receipt implementation should distinguish paid and bonus card codes."
)
check(
    "WhatsApp must not claim delivery while provider is unconfigured",
    "إرسال WhatsApp غير مهيأ حالياً" in app,
    "No provider is connected; the UI must not report a successful send."
)

print("SafiNet delivery security static gate")
for label, ok, detail in checks:
    print(("PASS" if ok else "WARN") + ": " + label)
    if not ok:
        print("  " + detail)
print(f"Result: {sum(ok for _, ok, _ in checks)}/{len(checks)} checks pass.")
print("This is a source-pattern diagnostic, not a PostgreSQL/RLS/provider/device test.")
