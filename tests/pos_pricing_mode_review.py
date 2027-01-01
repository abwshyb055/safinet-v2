from pathlib import Path

root = Path(__file__).resolve().parents[1]
sql = (root / "sql/019_pos_pricing_mode.sql").read_text(encoding="utf-8")
app = (root / "js/app.js").read_text(encoding="utf-8")
service = (root / "js/supabase-service.js").read_text(encoding="utf-8")

checks = {
    "relationship scoped pricing mode": "pos_agent_links" in sql and "pricing_mode text not null default 'commission'" in sql,
    "only agent owner can change mode": "if v_agent<>auth.uid()" in sql,
    "reason and audit recorded": "nullif(trim(p_reason),'')" in sql and "pos_pricing_mode_changed" in sql,
    "no-commission charges customer price": "when l.pricing_mode='no_commission' then p.customer_price else p.seller_price" in sql,
    "historical pricing snapshots": "pricing_mode_snapshot" in sql and "customer_unit_price" in sql and "pos_profit_amount" in sql,
    "commission remains separate": "v_commission:=round(v_total*v_rate/100,2)" in sql,
    "agent UI can configure linked POS": "data-pricing-link" in app and "set_pos_link_pricing_mode" in app,
    "POS UI sees effective price": "modeByAgent.get(pkg.agent_id)==='no_commission'" in service,
}
for label, ok in checks.items():
    print(("PASS" if ok else "FAIL") + " - " + label)
if not all(checks.values()):
    raise SystemExit(1)
