-- SafiNet v2 — المرحلة السابعة: تحسين استعلامات التقارير
-- فهارس إضافية غير مدمرة؛ لا تغيّر أرصدة أو سجلات مالية.
begin;
create index if not exists sales_created_status_idx
  on public.sales(created_at desc,status);
create index if not exists sales_agent_created_status_idx
  on public.sales(agent_id,created_at desc,status);
create index if not exists sales_pos_created_status_idx
  on public.sales(pos_id,created_at desc,status);
create index if not exists ledger_reference_created_idx
  on public.ledger_entries(reference_type,reference_id,created_at desc);
create index if not exists daily_closings_wallet_date_idx
  on public.daily_closings(wallet_id,business_date desc);
commit;
