-- SafiNet v2 — المرحلة السادسة: تحسين مركز الإشعارات وسجل التدقيق
-- لا يحذف بيانات ولا يغير صلاحيات RLS القائمة.
begin;
create index if not exists notifications_recipient_created_idx
  on public.notifications(recipient_id, created_at desc);
create index if not exists notifications_unread_idx
  on public.notifications(recipient_id, created_at desc) where read_at is null;
create index if not exists audit_log_created_idx
  on public.audit_log(created_at desc);
create index if not exists audit_log_entity_idx
  on public.audit_log(entity_type, entity_id, created_at desc);
-- تأكيد سياسات القراءة الموجودة في المخطط الأساسي دون فتح السجلات للمستخدمين الآخرين.
-- notifications_read_own: recipient_id = auth.uid() OR admin
-- notifications_update_own: recipient_id = auth.uid()
-- audit_admin_read: admin only
commit;
