from pathlib import Path
import re, sys
ROOT=Path(__file__).resolve().parents[1]
files=sorted((ROOT/'sql').glob('[0-9][0-9][0-9]_*.sql'))
errors=[]
all_sql='\n'.join(p.read_text(encoding='utf-8') for p in files)
# Required protections must exist in the source migrations.
checks={
 'RLS enabled for core tables': r'alter table public\.(profiles|networks|packages|cards|wallets|sales|ledger_entries) enable row level security',
 'ledger reversal uniqueness': r'ledger_one_reversal_per_entry',
 'card uniqueness per agent/package': r'unique\s*\(agent_id,\s*package_id,\s*code\)',
 'unique idempotency key for ledger': r'idempotency_key uuid not null unique',
 'admin-only audit read policy': r'audit_admin_read.*public\.is_admin\(\)',
 'own notification update restriction': r'grant update \(read_at\) on public\.notifications',
 'atomic sale lock': r'for update skip locked',
 'debt settlement advisory lock': r'pg_advisory_xact_lock',
 'sale idempotency advisory lock': r'pg_advisory_xact_lock\(hashtextextended\(p_idempotency_key::text,0\)\)',
 'sale idempotency payload binding': r'v_existing\.package_id<>p_package_id or v_existing\.quantity<>p_quantity',
 'agent/pos double-entry settlement': r'خصم تسوية مديونية من رصيد نقطة البيع.*?تحصيل تسوية مديونية من نقطة بيع',
}
for label,pat in checks.items():
    if not re.search(pat,all_sql,re.I|re.S): errors.append('Missing: '+label)
# Check that no SQL file contains broad destructive commands.
if re.search(r'\b(drop\s+table|truncate\s+table)\b',all_sql,re.I): errors.append('Destructive table command found')
# Security-definer functions should pin search_path.
for m in re.finditer(r'create\s+or\s+replace\s+function\s+public\.([\w]+)\b(.*?)(?=\bas\s+\$\$)',all_sql,re.I|re.S):
    signature,body=m.group(1),m.group(2)
    if re.search(r'\bsecurity\s+definer\b',body,re.I) and not re.search(r'\bset\s+search_path\s*=\s*public\s*,\s*pg_temp',body,re.I):
        errors.append(f'SECURITY DEFINER without pinned search_path: {signature}')
# New migrations must be transaction-wrapped.
for p in files:
    t=p.read_text(encoding='utf-8')
    if not re.search(r'^begin\s*;',t,re.I|re.M) or not re.search(r'^commit\s*;',t,re.I|re.M):
        errors.append(f'Migration lacks transaction wrapper: {p.name}')
if errors:
    print('\n'.join('FAIL: '+e for e in errors)); sys.exit(1)
print(f'PASS: {len(files)} SQL migration files inspected')
if not (ROOT/'sql/ACCEPTANCE_DIAGNOSTICS_READONLY.sql').exists():
    print('FAIL: read-only acceptance diagnostics missing'); sys.exit(1)
print('PASS: read-only Supabase acceptance diagnostics present')
print(f'PASS: {len(checks)} core security and accounting invariants present')
print('PASS: SECURITY DEFINER search_path and transaction wrappers inspected')
print('NOTE: static source audit only; PostgreSQL/Supabase execution and role-based tests remain required')
