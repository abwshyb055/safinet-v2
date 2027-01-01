from pathlib import Path
import sys
ROOT=Path(__file__).resolve().parents[1]
sql14=(ROOT/"sql"/"014_agent_pos_controls_and_resumable_uploads.sql").read_text(encoding="utf-8")
sql15=(ROOT/"sql"/"015_persistent_upload_batch_history.sql").read_text(encoding="utf-8")
app=(ROOT/"js"/"app.js").read_text(encoding="utf-8")
checks=[
("Persistent batch history RPC is agent-only","role='agent'" in sql15 and "b.agent_id=auth.uid()" in sql15),
("History RPC returns metadata only","returns table(" in sql15 and "code text" not in sql15),
("History RPC limits requested rows","p_limit>100" in sql15),
("History RPC is not public or anonymous","revoke all on function public.list_agent_card_upload_batches(integer) from public,anon" in sql15),
("Agent upload dialog loads persistent history","openUploadDialog(){uploadDialog();loadUploadBatchHistory();}" in app),
("UI can resume a saved upload batch","data-upload-resume" in app and "resume_card_upload_batch" in app),
("UI can cancel a saved upload batch with a reason","data-upload-cancel" in app and "cancel_card_upload_batch" in app),
("Upload progress is displayed accessibly",'aria-live="polite"' in app),
("Chunk processing and pause/resume RPCs are wired","process_card_upload_batch" in app and "pause_card_upload_batch" in app),
("Only owner agent can manage batch records","agent_id=auth.uid()" in sql14),
]
errors=[label for label,ok in checks if not ok]
print("SafiNet persistent upload recovery static review")
for label,ok in checks: print(("PASS" if ok else "FAIL")+": "+label)
if errors: sys.exit(1)
print(f"Result: {len(checks)}/{len(checks)} checks pass.")
print("Static source review only; actual SQL, RLS, and UI behavior need disposable Supabase testing.")
