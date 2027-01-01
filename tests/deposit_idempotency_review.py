from pathlib import Path
import sys
root=Path(__file__).resolve().parents[1]
s=(root/"sql"/"018_deposit_idempotency_hardening.sql").read_text(encoding="utf-8").lower()
checks=[
("Deposit function locks idempotency key before lookup","record_pos_deposit" in s and "pg_advisory_xact_lock(hashtextextended(p_idempotency_key::text,0))" in s),
("Deposit replay verifies same agent and POS","d.agent_id=v_agent and d.pos_id=p_pos_id" in s),
("Deposit replay verifies amount, type and note","d.amount=p_amount" in s and "d.deposit_type=p_deposit_type" in s and "coalesce(d.note,'')=coalesce(p_note,'')" in s),
("Deposit amount precision is validated","p_amount<>round(p_amount,2)" in s),
("Edit function locks idempotency key before lookup","edit_pos_deposit" in s and s.count("pg_advisory_xact_lock(hashtextextended(p_idempotency_key::text,0))")>=2),
("Edit replay validates deposit, amount, type and actor","v_existing.reference_id=p_deposit_id" in s and "v_existing.amount=p_new_amount" in s and "v_existing.created_by=auth.uid()" in s),
("Edit replay validates exact reason and POS ownership","v_existing.description='قيمة الإيداع بعد التعديل: '||p_reason" in s and "v_existing.owner_id=v_dep.pos_id" in s),
("Deferred debt is not silently edited after partial settlement","v_debt.settled_amount>0" in s),
("Financial history remains append-only through reversal entries","entry_type,reference_type,reference_id,idempotency_key,description,created_by,reversal_of" in s),
("RPC privileges are explicitly restricted","revoke all on function public.record_pos_deposit" in s and "grant execute on function public.edit_pos_deposit" in s),
]
for label,ok in checks: print(("PASS" if ok else "FAIL")+": "+label)
if not all(ok for _,ok in checks): sys.exit(1)
print(f"Result: {sum(ok for _,ok in checks)}/{len(checks)} static checks passed.")
print("NOTE: static source checks only; run concurrent duplicate requests and financial reconciliation against disposable PostgreSQL.")
