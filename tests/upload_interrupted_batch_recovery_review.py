from pathlib import Path
import sys
ROOT=Path(__file__).resolve().parents[1]
sql=(ROOT/"sql"/"016_recover_interrupted_upload_batches.sql").read_text(encoding="utf-8").lower()
sql14=(ROOT/"sql"/"014_agent_pos_controls_and_resumable_uploads.sql").read_text(encoding="utf-8").lower()
app=(ROOT/"js"/"app.js").read_text(encoding="utf-8")
checks=[
("Recovery migration replaces the existing resume RPC","create or replace function public.resume_card_upload_batch" in sql),
("Only active agent accounts can recover batches","public.is_active_user()" in sql and "role='agent'" in sql),
("Recovery is restricted to the owning agent","where id=p_batch_id and agent_id=auth.uid()" in sql),
("Queued, processing and paused batches can resume","v_batch.status not in ('paused','queued','processing')" in sql),
("Completed and cancelled batches remain non-resumable","status not in ('paused','queued','processing')" in sql),
("Batch row is locked during recovery","for update" in sql),
("Recovery resets status to queued and clears prior error","set status='queued',last_error=null" in sql),
("Recovery records prior state in audit log","'cards_upload_resumed'" in sql and "'previous_status',v_previous_status" in sql),
("Authenticated users alone can execute the RPC","revoke all on function public.resume_card_upload_batch(uuid) from public,anon" in sql and "grant execute on function public.resume_card_upload_batch(uuid) to authenticated" in sql),
("UI offers recovery for paused, queued and processing batches","['paused','queued','processing'].includes(b.status)" in app),
("UI invokes resume RPC for saved batch","resume_card_upload_batch" in app and "data-upload-resume" in app),
]
for label,ok in checks: print(("PASS" if ok else "FAIL")+": "+label)
if not all(ok for _,ok in checks): sys.exit(1)
print(f"Result: {len(checks)}/{len(checks)} static recovery checks passed.")
print("Static review only; apply migration 016 only to a disposable Supabase test project before any production consideration.")
