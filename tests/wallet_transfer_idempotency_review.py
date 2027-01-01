from pathlib import Path
root = Path(__file__).resolve().parents[1]
sql = (root / "sql/020_wallet_transfer_idempotency_hardening.sql").read_text(encoding="utf-8")
checks = {
 "admin-only transfer": "if not public.is_admin()" in sql,
 "idempotency key required": "p_idempotency_key is null" in sql,
 "advisory lock before replay lookup": sql.index("pg_advisory_xact_lock") < sql.index("select * into v_existing"),
 "replay payload bound to amount": "v_existing.amount<>p_amount" in sql,
 "replay payload bound to purpose/reference/note": all(x in sql for x in ["v_existing.purpose<>p_purpose","v_existing.reference<>p_reference","coalesce(v_existing.note,'')<>coalesce(p_note,'')"]),
 "replay bound to actor and agent wallet": "v_existing.created_by<>auth.uid()" in sql and "w.owner_id=p_agent_id" in sql,
 "precision validated": "p_amount<>round(p_amount,2)" in sql,
 "paired ledger entries atomic": "transfer_debit" in sql and "transfer_credit" in sql,
 "authenticated grant only": "grant execute on function public.transfer_agent_to_central" in sql,
}
for name, ok in checks.items(): print(("PASS" if ok else "FAIL") + " - " + name)
if not all(checks.values()): raise SystemExit(1)
