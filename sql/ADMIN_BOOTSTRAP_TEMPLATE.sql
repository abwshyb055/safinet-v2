-- شغّل هذا فقط في مشروع Supabase الجديد بعد إنشاء مستخدم الإدارة في Authentication.
-- استبدل UUID بالمعرّف الحقيقي لحساب Auth الذي أنشأته بنفسك.
-- لا تستخدم هذا الاستعلام على قاعدة المشروع القديم.

update public.profiles
set role='admin', status='active', updated_at=now()
where id='PUT_AUTH_USER_UUID_HERE';

-- أنشئ الخزينة المركزية مرة واحدة فقط.
insert into public.wallets(owner_id,wallet_type,currency)
values(null,'central','YER')
on conflict do nothing;

-- تحقق من وجود حساب الإدارة والخزينة المركزية.
select p.id,p.full_name,p.role,p.status,w.id as central_wallet_id
from public.profiles p
left join public.wallets w on w.wallet_type='central' and w.owner_id is null
where p.id='PUT_AUTH_USER_UUID_HERE';
