from pathlib import Path
import re,sys
ROOT=Path(__file__).resolve().parents[1]
sql=(ROOT/"sql"/"014_agent_pos_controls_and_resumable_uploads.sql").read_text(encoding="utf-8")
app=(ROOT/"js"/"app.js").read_text(encoding="utf-8")
service=(ROOT/"js"/"supabase-service.js").read_text(encoding="utf-8")
checks=[
("POS link toggle is agent-only", "role='agent'" in sql and "agent_id=auth.uid()" in sql),
("POS link toggle records reason in audit", "pos_link_disabled" in sql and "'reason',v_reason" in sql),
("POS link toggle uses ended state, preserving link history", "status='ended'" in sql and "ended_at=now()" in sql),
("POS link reactivation restores active link", "status='active',ended_at=null" in sql),
("Upload batches support paused and completed states", all(x in sql for x in ["'paused'","'completed'","'cancelled'"])),
("Upload processing is chunked and row-locked", "for update skip locked limit p_limit" in sql.lower()),
("Upload deduplicates within batch and inventory", "unique(batch_id,code)" in sql and "on conflict(agent_id,package_id,code) do nothing" in sql),
("Upload cancellation voids available cards and refuses used cards", "status in ('sold','gift','reserved')" in sql and "set status='void'" in sql),
("Staged card codes are not directly readable by authenticated clients", "alter table public.card_upload_batch_items enable row level security" in sql and "revoke all on public.card_upload_batch_items from anon,authenticated" in sql),
("Agent UI exposes enable/disable controls", "data-toggle-pos-link" in app and "set_pos_link_enabled" in app),
("Agent workspace loads active and ended links", ".in('status',['active','ended'])" in service),
]
errors=[label for label,ok in checks if not ok]
print("SafiNet agent controls and resumable upload static review")
for label,ok in checks: print(("PASS" if ok else "FAIL")+": "+label)
if errors: sys.exit(1)
print(f"Result: {len(checks)}/{len(checks)} checks pass.")
print("Static source review only; PostgreSQL/RLS, concurrent upload, and live role tests remain required.")
