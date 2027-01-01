from pathlib import Path
import sys
ROOT=Path(__file__).resolve().parents[1]
app=(ROOT/"js"/"app.js").read_text(encoding="utf-8")
sql=(ROOT/"sql"/"014_agent_pos_controls_and_resumable_uploads.sql").read_text(encoding="utf-8").lower()
start=app.find("async function extractCodesFromFile")
end=app.find("\nfunction renderPointRows",start)
parser=app[start:end]
checks=[
("TXT and CSV supported","['txt','csv'].includes(ext)" in parser),
("XLS and XLSX supported","['xlsx','xls'].includes(ext)" in parser),
("PDF text extraction supported","ext==='pdf'" in parser and "pdf.getPage(i)" in parser),
("UTF-8 BOM removed from text files","replace(/^\\uFEFF/,'')" in parser),
("File size limited to 20 MiB","20*1024*1024" in parser),
("PDF page count limited to 200","pdf.numPages>200" in parser),
("Extracted value count limited to 100000","codes.length>100000" in parser and "v_total>100000" in sql),
("Upload batch staged privately before chunk processing","start_card_upload_batch" in app and "process_card_upload_batch" in app),
("Duplicate inventory protection remains agent/package/code scoped","on conflict(agent_id,package_id,code) do nothing" in sql),
("Preview reports in-file duplicates before upload","المكرر داخل الملف" in app),
]
for label,ok in checks: print(("PASS" if ok else "FAIL")+": "+label)
if not all(ok for _,ok in checks): sys.exit(1)
print(f"Result: {len(checks)}/{len(checks)} static upload-parser checks passed.")
print("NOTE: PDF text extraction cannot reliably read scanned/image-only PDFs; OCR is not implemented. Validate extracted preview before import.")
