// ضع رابط مشروع Supabase والمفتاح publishable/anon هنا بعد إنشاء قاعدة البيانات.
// لا تضع Service Role Key أو أي مفتاح سري في ملفات المتصفح.
export const SUPABASE_URL = 'https://vvvqwmazchlaneaunsgl.supabase.co';
export const SUPABASE_ANON_KEY = 'sb_publishable_k51wS9SPnO69LjYylPZ-iw_IOWLo4CT';
export const APP_CONFIG = {
  appName: 'صافي نت',
  supportPhone: '772414919',
  defaultCommissionRate: 5,
  defaultPrinter: 'Xprinter XP-P326B',
  defaultPaperWidthMm: 72
};
export const isSupabaseConfigured = Boolean(SUPABASE_URL && SUPABASE_ANON_KEY);
