from pathlib import Path
import sys
s=(Path(__file__).resolve().parents[1]/"js"/"app.js").read_text(encoding="utf-8")
checks=[
("Settings contains password update form",'id="changePasswordForm"' in s),
("New password has minimum length validation",'minlength="8"' in s and "password.length<8" in s),
("Password confirmation is checked","password!==confirm" in s),
("Password change uses Supabase Auth updateUser","db.auth.updateUser({password})" in s),
("Password change is blocked in demo/offline mode","state.mode!=='live'" in s),
("Password input is not persisted to local app data","form.reset()" in s),
]
failed=[n for n,ok in checks if not ok]
for n,ok in checks: print(("PASS" if ok else "FAIL")+": "+n)
if failed: sys.exit(1)
print(f"Result: {len(checks)}/{len(checks)} static checks passed.")
print("Live authentication and password reset behavior require a real Supabase test account.")
