from pathlib import Path
from html.parser import HTMLParser
import json, re, subprocess, tempfile, sys

ROOT = Path(__file__).resolve().parents[1]
class Parser(HTMLParser):
    pass

errors=[]
html=(ROOT/'index.html').read_text(encoding='utf-8')
try:
    p=Parser(); p.feed(html); p.close()
except Exception as e: errors.append(f'HTML parse: {e}')
ids=re.findall(r'\bid=["\']([^"\']+)',html)
if len(ids)!=len(set(ids)): errors.append('Duplicate HTML IDs found')
for rel in re.findall(r'(?:src|href)=["\'](\./[^"\']+)',html):
    if not (ROOT/rel[2:]).exists(): errors.append(f'Missing local asset: {rel}')
try:
    manifest=json.loads((ROOT/'manifest.json').read_text(encoding='utf-8'))
    if manifest.get('dir')!='rtl' or manifest.get('lang')!='ar': errors.append('Manifest language/direction is not Arabic RTL')
except Exception as e: errors.append(f'Manifest JSON: {e}')
for path in [ROOT/'js/app.js',ROOT/'js/supabase-service.js',ROOT/'js/demo-data.js',ROOT/'js/printer.js']:
    with tempfile.NamedTemporaryFile('w',suffix='.mjs',delete=False,encoding='utf-8') as f:
        f.write(path.read_text(encoding='utf-8')); tmp=Path(f.name)
    result=subprocess.run(['node','--check',str(tmp)],capture_output=True,text=True)
    tmp.unlink(missing_ok=True)
    if result.returncode: errors.append(f'JS syntax {path.name}: {result.stderr.strip()}')
result=subprocess.run(['node','--check',str(ROOT/'sw.js')],capture_output=True,text=True)
if result.returncode: errors.append(f'Service worker syntax: {result.stderr.strip()}')
sql=(ROOT/'sql/001_initial_schema.sql').read_text(encoding='utf-8')
financial_sql=(ROOT/'sql/002_financial_hardening.sql').read_text(encoding='utf-8')
phase4_sql=(ROOT/'sql/003_promotions_inventory_reporting.sql').read_text(encoding='utf-8')
phase5_sql=(ROOT/'sql/004_atomic_promotion_sales.sql').read_text(encoding='utf-8')
phase6_sql=(ROOT/'sql/005_notifications_audit_indexes.sql').read_text(encoding='utf-8')
phase7_sql=(ROOT/'sql/006_reporting_indexes.sql').read_text(encoding='utf-8')
phase13_sql=(ROOT/'sql/007_security_financial_fixes.sql').read_text(encoding='utf-8')
phase14_sql=(ROOT/'sql/008_idempotent_debt_settlement.sql').read_text(encoding='utf-8')
all_sql=sql+'\n'+financial_sql+'\n'+phase4_sql+'\n'+phase5_sql+'\n'+phase6_sql+'\n'+phase7_sql+'\n'+phase13_sql+'\n'+phase14_sql
if all_sql.count('$$')%2: errors.append('Unbalanced SQL dollar quote delimiters')
if not re.search(r'\bbegin\s*;',sql,re.I) or not re.search(r'\bcommit\s*;',sql,re.I) or not re.search(r'\bbegin\s*;',financial_sql,re.I) or not re.search(r'\bcommit\s*;',financial_sql,re.I) or not re.search(r'\bbegin\s*;',phase4_sql,re.I) or not re.search(r'\bcommit\s*;',phase4_sql,re.I) or not re.search(r'\bbegin\s*;',phase5_sql,re.I) or not re.search(r'\bcommit\s*;',phase5_sql,re.I) or not re.search(r'\bbegin\s*;',phase6_sql,re.I) or not re.search(r'\bcommit\s*;',phase6_sql,re.I) or not re.search(r'\bbegin\s*;',phase7_sql,re.I) or not re.search(r'\bcommit\s*;',phase7_sql,re.I) or not re.search(r'\bbegin\s*;',phase13_sql,re.I) or not re.search(r'\bcommit\s*;',phase13_sql,re.I) or not re.search(r'\bbegin\s*;',phase14_sql,re.I) or not re.search(r'\bcommit\s*;',phase14_sql,re.I): errors.append('SQL transaction wrapper missing')
for required in ['legacy_account_claims','networks','commission_rate_history','wallets','ledger_entries','pos_agent_links','cards','sales','create_sale','create_network','set_commission_rate','upload_cards','record_pos_deposit','edit_pos_deposit','reverse_deposit','transfer_agent_to_central','close_wallet_day','enable row level security']:
    if required.lower() not in sql.lower(): errors.append(f'SQL missing expected element: {required}')
if re.search(r'\b(drop\s+table|truncate\s+table)\b',all_sql,re.I): errors.append('Destructive DROP TABLE/TRUNCATE found')
config=(ROOT/'js/config.js').read_text(encoding='utf-8')
if re.search(r'(?i)service[_ ]role\s*[:=]\s*["\']',config): errors.append('Potential service-role credential in browser config')
if errors:
    print('\n'.join('FAIL: '+e for e in errors)); sys.exit(1)
print('PASS: HTML parse and unique IDs')
print('PASS: local assets and manifest')
print('PASS: JavaScript syntax (app, Supabase service, demo data, service worker)')
for token in ['agent_cash_entry_id','search_unlinked_pos','record_pos_deposit','reverse_deposit','edit_pos_deposit','settle_pos_debt','transfer_agent_to_central']:
    if token.lower() not in financial_sql.lower() and token.lower() not in sql.lower(): errors.append(f'Financial SQL missing: {token}')
upload_start=sql.lower().find('create or replace function public.upload_cards')
upload_end=sql.lower().find('create or replace function',upload_start+1)
upload_block=sql[upload_start:upload_end if upload_end!=-1 else len(sql)] if upload_start!=-1 else ''
upload_decl=re.search(r'declare(.*?)begin',upload_block,re.I|re.S)
if re.search(r'\bv_input_total\b',upload_block,re.I) and not (upload_decl and re.search(r'\bv_input_total\s+integer',upload_decl.group(1),re.I)): errors.append('upload_cards uses undeclared v_input_total')
if errors:
    print('\n'.join('FAIL: '+e for e in errors)); sys.exit(1)
print('PASS: SQL static structure checks (not a PostgreSQL execution test)')
print(f'HTML IDs: {len(ids)}')

# approval workflow checks
app_js = (ROOT / 'js' / 'app.js').read_text(encoding='utf-8')
service_js = (ROOT / 'js' / 'supabase-service.js').read_text(encoding='utf-8')
for token in ['get_inventory_summary','promotions_agent_insert_own','promotions_agent_update_own']:
    assert token.lower() in phase4_sql.lower(), f'phase4 SQL missing: {token}'
for token in ['promotionsPage','promotionForm','filter-report','print-report','get_inventory_summary']:
    assert token in app_js or token in service_js, f'missing phase4 UI/service feature: {token}'
print('PASS: phase 4 inventory, promotions setup and report UI static checks')
for token in ['approvalsPage', 'data-approve-user', 'data-approve-link', 'data-link-point', "rpc('request_pos_link'"]:
    assert token in app_js, f'missing approval UI/action: {token}'
for token in ['pendingUsers', 'pendingLinks', 'pendingPosIds', 'pos_agent_links', 'depositsRes', 'debtsRes', 'closingsRes']:
    assert token in service_js, f'missing approval data loader: {token}'
print('PASS: approval and POS-link workflow static checks')
for token in ['data-edit-deposit','data-reverse-deposit','data-settle-debt','data-agent-transfer','editDepositForm','reverseDepositForm','settleDebtForm','transfer_agent_to_central','search_unlinked_pos']:
    assert token in app_js or token in financial_sql, f'missing finance UI/action: {token}'
print('PASS: financial ledger UI and restricted POS search static checks')

# phase 5 atomic promotion-aware sale checks
for token in ['bonus_quantity','promotion_rules_snapshot','card_role','create_sale','skip locked','العرض مستحق لكن مخزون الكروت المجانية غير كافٍ','cancel_sale']:
    assert token.lower() in phase5_sql.lower(), f'phase5 SQL missing: {token}'
for token in ['bonus_quantity','promotion_name_snapshot','bonus_qty','promotionForm','package_id:f.get']:
    assert token in app_js or token in service_js, f'phase5 UI/service missing: {token}'
print('PASS: phase 5 atomic sale and promotion integration static checks')

# phase 6 notification center and audit trail checks
for token in ['notificationsPage','data-read-notification','refresh-notifications','notification-card']:
    assert token in app_js or token in (ROOT/'assets/styles.css').read_text(encoding='utf-8'), f'missing notification UI: {token}'
for token in ['notificationsRes','recipient_id','audit_log','notifications']:
    assert token in service_js, f'missing notification/audit data load: {token}'
for token in ['notifications_recipient_created_idx','notifications_unread_idx','audit_log_created_idx','audit_log_entity_idx']:
    assert token in phase6_sql, f'phase6 SQL missing index: {token}'
print('PASS: phase 6 notification center and admin audit static checks')

# phase 7 report export and indexes
for token in ['sales_created_status_idx','sales_agent_created_status_idx','sales_pos_created_status_idx','ledger_reference_created_idx']:
    assert token in phase7_sql, f'phase7 SQL missing: {token}'
for token in ['exportXLSX','export-xlsx','الكروت المجانية','safinet-sales-report.xlsx']:
    assert token in app_js, f'phase7 report UI missing: {token}'
print('PASS: phase 7 reporting export and query indexes static checks')

# phase 8 offline read-only cache checks
for token in ['saveOfflineSnapshot','getOfflineSnapshot','OFFLINE_DB','IndexedDB']:
    assert token in service_js, f'missing offline cache service: {token}'
for token in ["state.mode==='offline'",'للقراءة فقط','saveOfflineSnapshot','getCurrentProfile()']:
    assert token in app_js, f'missing offline read-only handling: {token}'
assert "safinet-v2-shell-12" in (ROOT/'sw.js').read_text(encoding='utf-8')
assert (ROOT/'docs/OFFLINE_MODE_AR.md').exists()
print('PASS: phase 8 offline read-only cache and safety guards static checks')

# phase 9 printer settings and receipt workflow
printer_js=(ROOT/'js/printer.js').read_text(encoding='utf-8')
for token in ['getPrinterSettings','savePrinterSettings','printReceipt','printTestReceipt','connectBluetoothPrinter','requestDevice','XP-P326B']:
    assert token.lower() in printer_js.lower(), f'phase9 printer module missing: {token}'
for token in ['printerSettingsForm','printer-test','printer-connect','printer-disconnect','printReceipt']:
    assert token in app_js, f'phase9 printer UI/action missing: {token}'
assert "'./js/printer.js'" in (ROOT/'sw.js').read_text(encoding='utf-8')
print('PASS: phase 9 printer preferences, receipt print and Bluetooth capability checks')

# phase 10 Android/Capacitor preparation checks
capacitor=json.loads((ROOT/'capacitor.config.json').read_text(encoding='utf-8'))
package=json.loads((ROOT/'package.json').read_text(encoding='utf-8'))
assert capacitor.get('appId')=='net.safinet.app'
assert capacitor.get('appName')=='صافي نت'
assert capacitor.get('webDir')=='.'
for dep in ['@capacitor/core','@capacitor/android','@capacitor/app','@capacitor/status-bar']:
    assert dep in package.get('dependencies',{}), f'Capacitor dependency missing: {dep}'
for rel in ['docs/ANDROID_BUILD_GUIDE_AR.md','docs/RELEASE_CHECKLIST_AR.md','android-prepare.sh']:
    assert (ROOT/rel).is_file(), f'Android preparation file missing: {rel}'
assert 'net.safinet.app' in (ROOT/'docs/ANDROID_BUILD_GUIDE_AR.md').read_text(encoding='utf-8')
assert 'SPP' in (ROOT/'docs/ANDROID_BUILD_GUIDE_AR.md').read_text(encoding='utf-8')
print('PASS: phase 10 Capacitor Android preparation and release checklist static checks')

# phase 11 Android lifecycle and network bridge checks
native_js=(ROOT/'js'/'native-android.js').read_text(encoding='utf-8')
for token in ['App.addListener(\'backButton\'','appStateChange','Network.addListener','Network.getStatus','onNetworkChange']:
    assert token in native_js, f'phase11 native bridge missing: {token}'
assert "'./js/native-android.js'" in (ROOT/'sw.js').read_text(encoding='utf-8')
assert 'safinet-v2-shell-12' in (ROOT/'sw.js').read_text(encoding='utf-8')
assert '@capacitor/network' in json.loads((ROOT/'package.json').read_text(encoding='utf-8'))['dependencies']
assert 'setupNativeAndroid' in (ROOT/'js'/'app.js').read_text(encoding='utf-8')
assert (ROOT/'docs'/'ANDROID_PHASE11_AR.md').is_file()
print('PASS: phase 11 Android lifecycle, network bridge and resume-refresh static checks')

# phase 12 reproducible Android build pipeline checks
phase12 = (ROOT / 'docs' / 'ANDROID_PHASE12_AR.md').read_text(encoding='utf-8')
preflight = (ROOT / 'scripts' / 'android-preflight.mjs').read_text(encoding='utf-8')
build_script = (ROOT / 'android-build.sh').read_text(encoding='utf-8')
workflow = (ROOT / '.github' / 'workflows' / 'android-debug.yml').read_text(encoding='utf-8')
for token in ['android:preflight', 'android:build:debug:local']:
    assert token in package.get('scripts', {}), f'phase12 package script missing: {token}'
for token in ['ANDROID_HOME', 'ANDROID_SDK_ROOT', 'net.safinet.app', 'service[_ -]?role']:
    assert token in preflight, f'phase12 preflight missing: {token}'
for token in ['assembleDebug', 'cap sync android', 'JAVA_HOME', 'app-debug.apk']:
    assert token in build_script, f'phase12 build script missing: {token}'
for token in ['workflow_dispatch', 'setup-node', 'setup-java', 'assembleDebug', 'upload-artifact']:
    assert token in workflow, f'phase12 CI workflow missing: {token}'
assert 'debug' in phase12.lower() and 'keystore' in phase12.lower()
print('PASS: phase 12 Android preflight, local build script and CI debug APK workflow static checks')


# phase 13 financial security review and debt settlement correctness
for token in [
    "v_existing.pos_id<>v_pos",
    "خصم تسوية مديونية من رصيد نقطة البيع",
    "تحصيل تسوية مديونية من نقطة بيع",
    "رصيد نقطة البيع غير كافٍ لتسوية المديونية",
    "for update",
    "grant execute on function public.settle_pos_debt",
    "grant insert, update on public.promotions to authenticated",
    "grant update (read_at) on public.notifications to authenticated"
]:
    assert token.lower() in phase13_sql.lower(), f'phase13 SQL missing security/ledger guard: {token}'
assert "v_pos_wallet" in phase13_sql and "v_agent_wallet" in phase13_sql
print('PASS: phase 13 debt settlement double-entry and idempotency ownership static checks')

# phase 14 idempotent debt settlement and concurrency guards
for token in ['pg_advisory_xact_lock','hashtextextended','v_existing.reference_id=p_debt_id','v_existing.owner_id=auth.uid()','v_existing.amount=-v_amount','مفتاح منع التكرار مستخدم في عملية أخرى','مبلغ التسوية يجب أن يكون موجباً وبحد أقصى منزلتين عشريتين']:
    assert token.lower() in phase14_sql.lower(), f'phase14 SQL missing idempotency/concurrency guard: {token}'
assert 'for update' in phase14_sql.lower() and 'grant execute on function public.settle_pos_debt' in phase14_sql.lower()
assert (ROOT/'docs/SECURITY_REVIEW_PHASE14_AR.md').is_file()
print('PASS: phase 14 debt-settlement idempotency, ownership, amount and concurrency static checks')


# phase 15 database acceptance gate documentation and static audit
assert (ROOT/'tests/security_audit.py').is_file()
assert (ROOT/'docs/DATABASE_ACCEPTANCE_PHASE15_AR.md').is_file()
assert (ROOT/'docs/SECURITY_REVIEW_PHASE15_AR.md').is_file()
assert 'Supabase' in (ROOT/'docs/DATABASE_ACCEPTANCE_PHASE15_AR.md').read_text(encoding='utf-8')
print('PASS: phase 15 database acceptance matrix and security audit files present')


# Phase 16: sale idempotency payload lock and read-only acceptance diagnostics.
phase16_sql = (ROOT / 'sql/009_sale_idempotency_payload_lock.sql').read_text(encoding='utf-8')
assert 'pg_advisory_xact_lock' in phase16_sql
assert 'v_existing.package_id<>p_package_id' in phase16_sql
assert 'v_existing.quantity<>p_quantity' in phase16_sql
assert (ROOT / 'sql/ACCEPTANCE_DIAGNOSTICS_READONLY.sql').is_file()
print('PASS: phase 16 sale idempotency payload lock and read-only diagnostics')

# Sale UX regression: a committed sale must not be reported as failed if the
# subsequent workspace refresh fails. The user must be warned not to retry.
sale_submit_start = app_js.find('async function submitSale(')
sale_submit_end = app_js.find('async function submitCommission(', sale_submit_start)
sale_submit = app_js[sale_submit_start:sale_submit_end] if sale_submit_start >= 0 and sale_submit_end > sale_submit_start else ''
assert "Sale completed but workspace refresh failed" in sale_submit
assert "تم تنفيذ البيع، لكن تعذر تحديث بيانات الشاشة" in sale_submit
assert "لا تكرر البيع" in sale_submit
print('PASS: committed sale is not misreported as failed after refresh errors')

# POS double-submit guard: ignore repeated clicks while one sale request is pending.
assert "if(form.dataset.submitting==='true')return" in sale_submit
assert "submitButton.disabled=true" in sale_submit
assert "unlockSubmit()" in sale_submit
print('PASS: POS sale form blocks concurrent duplicate submissions')

# Keep the same idempotency key when a request fails ambiguously (e.g. timeout),
# and clear it only after the RPC confirms a completed sale.
assert "if(!form.dataset.saleIdempotencyKey){form.dataset.saleFingerprint=saleFingerprint;form.dataset.saleIdempotencyKey=crypto.randomUUID();}" in sale_submit
assert "p_idempotency_key:form.dataset.saleIdempotencyKey" in sale_submit
assert "const result=await rpc('create_sale',args);delete form.dataset.saleIdempotencyKey" in sale_submit
print('PASS: POS retries reuse idempotency key until sale RPC succeeds')

# An idempotency key must remain bound to the exact sale payload. If the POS
# changes package, quantity or phone after a failed attempt, a fresh key is required.
assert "const saleFingerprint=JSON.stringify(salePayload)" in sale_submit
assert "if(form.dataset.saleIdempotencyKey&&form.dataset.saleFingerprint!==saleFingerprint)" in sale_submit
assert "form.dataset.saleIdempotencyKey=crypto.randomUUID()" in sale_submit
assert "delete form.dataset.saleFingerprint" in sale_submit
print('PASS: POS retry idempotency key is bound to exact sale payload')

# Ambiguous network failures must not allow a changed payload to create a new sale.
assert "if(form.dataset.saleIdempotencyKey&&form.dataset.saleFingerprint!==saleFingerprint)" in sale_submit
assert "أعد المحاولة بالبيانات نفسها أولاً" in sale_submit
assert "if(e&&typeof e.code==='string'&&e.code)" in sale_submit
print('PASS: ambiguous POS retries cannot switch payload and create a second sale')

# Idempotent replay responses intentionally omit card codes. Never show empty
# copy/print actions or claim customer delivery for a replayed sale.
assert "result.replayed===true" in sale_submit
assert "!Array.isArray(result.paid_card_codes)||!Array.isArray(result.bonus_card_codes)" in sale_submit
assert "العملية مسجلة مسبقاً" in sale_submit
assert "لم تُرجع قاعدة البيانات أكواد الكروت في رد الإعادة" in sale_submit
assert "راجع سجل العملية أو المسؤول لاستكمال تسليم الأكواد" in sale_submit
print('PASS: replayed sale without returned codes is clearly flagged and has no empty delivery actions')
