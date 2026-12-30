-- SafiNet v2 - initial schema for a NEW Supabase project.
-- Review in a disposable project first. This file is not a migration for the legacy database.
begin;
create extension if not exists pgcrypto;

create table if not exists public.legacy_account_claims (
  id uuid primary key default gen_random_uuid(),
  legacy_user_ref text not null unique,
  phone text not null unique,
  verified_email text not null,
  full_name text not null,
  role text not null check (role in ('agent','pos')),
  city text,
  governorate text,
  district text,
  address text,
  legacy_status text not null default 'active' check (legacy_status in ('active','pending','suspended')),
  claim_status text not null default 'unclaimed' check (claim_status in ('unclaimed','claimed','blocked')),
  claimed_auth_user_id uuid references auth.users(id) on delete restrict,
  imported_by uuid references auth.users(id) on delete restrict,
  imported_at timestamptz not null default now(),
  claimed_at timestamptz
);
create unique index if not exists legacy_claim_email_unique on public.legacy_account_claims(lower(verified_email));

create table if not exists public.profiles (
  id uuid primary key references auth.users(id) on delete restrict,
  full_name text not null,
  phone text,
  city text,
  governorate text,
  district text,
  address text,
  role text not null check (role in ('admin','agent','pos')),
  status text not null default 'pending' check (status in ('pending','active','suspended')),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table if not exists public.networks (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null references public.profiles(id) on delete restrict,
  name text not null,
  governorate text,
  city text,
  district text,
  address text,
  status text not null default 'pending' check (status in ('pending','active','suspended')),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique(owner_id,name)
);
create index if not exists networks_owner_status_idx on public.networks(owner_id,status);

create table if not exists public.packages (
  id uuid primary key default gen_random_uuid(),
  agent_id uuid not null references public.profiles(id) on delete restrict,
  network_id uuid references public.networks(id) on delete restrict,
  name text not null,
  customer_price numeric(14,2) not null check (customer_price >= 0),
  seller_price numeric(14,2) not null check (seller_price > 0),
  is_active boolean not null default true,
  archived_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (agent_id, name)
);

create table if not exists public.pos_agent_links (
  id uuid primary key default gen_random_uuid(),
  agent_id uuid not null references public.profiles(id) on delete restrict,
  pos_id uuid not null references public.profiles(id) on delete restrict,
  status text not null default 'pending' check (status in ('pending','active','rejected','ended')),
  requested_by uuid not null references public.profiles(id) on delete restrict,
  approved_by uuid references public.profiles(id) on delete restrict,
  approved_at timestamptz,
  ended_at timestamptz,
  created_at timestamptz not null default now(),
  check (agent_id <> pos_id)
);
create unique index if not exists pos_agent_links_one_active on public.pos_agent_links(agent_id,pos_id) where status='active';
create unique index if not exists pos_agent_links_one_pending on public.pos_agent_links(agent_id,pos_id) where status='pending';
create index if not exists pos_agent_links_pos_idx on public.pos_agent_links(pos_id,status);

create table if not exists public.card_upload_batches (
  id uuid primary key default gen_random_uuid(),
  agent_id uuid not null references public.profiles(id) on delete restrict,
  package_id uuid not null references public.packages(id) on delete restrict,
  source_name text,
  total_count integer not null default 0,
  accepted_count integer not null default 0,
  duplicate_count integer not null default 0,
  created_by uuid not null references public.profiles(id) on delete restrict,
  created_at timestamptz not null default now()
);

create table if not exists public.cards (
  id uuid primary key default gen_random_uuid(),
  agent_id uuid not null references public.profiles(id) on delete restrict,
  package_id uuid not null references public.packages(id) on delete restrict,
  code text not null,
  status text not null default 'available' check (status in ('available','sold','gift','reserved','void')),
  batch_id uuid,
  sale_id uuid,
  created_at timestamptz not null default now(),
  sold_at timestamptz,
  unique (agent_id, package_id, code)
);
create index if not exists cards_agent_package_status_idx on public.cards(agent_id,package_id,status);
create index if not exists cards_agent_status_idx on public.cards(agent_id,status);

create table if not exists public.wallets (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid references public.profiles(id) on delete restrict,
  wallet_type text not null check (wallet_type in ('central','agent','pos')),
  currency text not null default 'YER',
  created_at timestamptz not null default now(),
  check ((wallet_type='central' and owner_id is null) or (wallet_type<>'central' and owner_id is not null))
);
create unique index if not exists wallets_owner_type_unique on public.wallets(owner_id,wallet_type) where owner_id is not null;
create unique index if not exists wallets_one_central on public.wallets(wallet_type) where wallet_type='central';

create table if not exists public.sales (
  id uuid primary key default gen_random_uuid(),
  pos_id uuid not null references public.profiles(id) on delete restrict,
  agent_id uuid not null references public.profiles(id) on delete restrict,
  package_id uuid not null references public.packages(id) on delete restrict,
  quantity integer not null check (quantity > 0),
  unit_price numeric(14,2) not null check (unit_price >= 0),
  total_amount numeric(14,2) not null check (total_amount >= 0),
  commission_rate numeric(7,4) not null check (commission_rate >= 0 and commission_rate <= 100),
  commission_amount numeric(14,2) not null check (commission_amount >= 0),
  agent_net_amount numeric(14,2) not null check (agent_net_amount >= 0),
  customer_phone text,
  status text not null default 'completed' check (status in ('completed','cancelled','reversed')),
  idempotency_key uuid not null unique,
  created_at timestamptz not null default now(),
  cancelled_at timestamptz,
  cancelled_by uuid references public.profiles(id) on delete restrict,
  cancellation_reason text
);
create index if not exists sales_agent_date_idx on public.sales(agent_id,created_at desc);
create index if not exists sales_pos_date_idx on public.sales(pos_id,created_at desc);

alter table public.cards drop constraint if exists cards_sale_id_fkey;
alter table public.cards add constraint cards_sale_id_fkey foreign key (sale_id) references public.sales(id) on delete restrict;
alter table public.cards add constraint cards_batch_id_fkey foreign key (batch_id) references public.card_upload_batches(id) on delete restrict;

create table if not exists public.sale_cards (
  sale_id uuid not null references public.sales(id) on delete restrict,
  card_id uuid not null references public.cards(id) on delete restrict,
  primary key (sale_id,card_id),
  unique (card_id)
);

create table if not exists public.ledger_entries (
  id uuid primary key default gen_random_uuid(),
  wallet_id uuid not null references public.wallets(id) on delete restrict,
  amount numeric(14,2) not null check (amount <> 0),
  entry_type text not null check (entry_type in ('opening','sale_debit','sale_credit','commission','deposit_cash','deposit_deferred','debt_settlement','transfer_debit','transfer_credit','reversal','expense','adjustment')),
  reference_type text,
  reference_id uuid,
  idempotency_key uuid not null unique,
  description text not null,
  created_by uuid references public.profiles(id) on delete restrict,
  reversal_of uuid references public.ledger_entries(id) on delete restrict,
  created_at timestamptz not null default now()
);
create index if not exists ledger_wallet_date_idx on public.ledger_entries(wallet_id,created_at desc);
create unique index if not exists ledger_one_reversal_per_entry on public.ledger_entries(reversal_of) where reversal_of is not null;

create table if not exists public.commission_settings (
  singleton boolean primary key default true check (singleton),
  rate numeric(7,4) not null default 5 check (rate >= 0 and rate <= 100),
  basis text not null default 'seller_amount' check (basis in ('seller_amount')),
  updated_by uuid references public.profiles(id) on delete restrict,
  updated_at timestamptz not null default now()
);
insert into public.commission_settings(singleton,rate,basis) values(true,5,'seller_amount') on conflict(singleton) do nothing;

create table if not exists public.commission_rate_history (
  id uuid primary key default gen_random_uuid(),
  old_rate numeric(7,4) not null,
  new_rate numeric(7,4) not null,
  reason text not null,
  changed_by uuid not null references public.profiles(id) on delete restrict,
  changed_at timestamptz not null default now()
);

create table if not exists public.wallet_transfers (
  id uuid primary key default gen_random_uuid(),
  from_wallet_id uuid not null references public.wallets(id) on delete restrict,
  to_wallet_id uuid not null references public.wallets(id) on delete restrict,
  amount numeric(14,2) not null check (amount > 0),
  purpose text not null check (purpose in ('admin_dues','handover')),
  reference text not null,
  note text,
  status text not null default 'completed' check (status in ('pending','completed','reversed')),
  from_entry_id uuid references public.ledger_entries(id) on delete restrict,
  to_entry_id uuid references public.ledger_entries(id) on delete restrict,
  idempotency_key uuid not null unique,
  created_by uuid not null references public.profiles(id) on delete restrict,
  created_at timestamptz not null default now()
);

create table if not exists public.pos_debts (
  id uuid primary key default gen_random_uuid(),
  pos_id uuid not null references public.profiles(id) on delete restrict,
  agent_id uuid not null references public.profiles(id) on delete restrict,
  source_deposit_id uuid,
  amount numeric(14,2) not null check (amount > 0),
  settled_amount numeric(14,2) not null default 0 check (settled_amount >= 0 and settled_amount <= amount),
  reversed_at timestamptz,
  created_at timestamptz not null default now()
);

create table if not exists public.pos_deposits (
  id uuid primary key default gen_random_uuid(),
  agent_id uuid not null references public.profiles(id) on delete restrict,
  pos_id uuid not null references public.profiles(id) on delete restrict,
  amount numeric(14,2) not null check (amount > 0),
  deposit_type text not null check (deposit_type in ('cash','deferred')),
  note text,
  ledger_entry_id uuid not null references public.ledger_entries(id) on delete restrict,
  agent_cash_entry_id uuid references public.ledger_entries(id) on delete restrict,
  created_by uuid not null references public.profiles(id) on delete restrict,
  created_at timestamptz not null default now(),
  edit_until timestamptz not null,
  reversed_at timestamptz,
  reversal_reason text,
  edited_at timestamptz,
  last_edit_reason text,
  idempotency_key uuid not null unique default gen_random_uuid()
);

create table if not exists public.pos_deposit_edit_log (
  id uuid primary key default gen_random_uuid(),
  deposit_id uuid not null references public.pos_deposits(id) on delete restrict,
  old_amount numeric(14,2) not null,
  new_amount numeric(14,2) not null,
  old_type text not null,
  new_type text not null,
  reason text not null,
  actor_id uuid not null references public.profiles(id) on delete restrict,
  created_at timestamptz not null default now()
);

create table if not exists public.daily_closings (
  id uuid primary key default gen_random_uuid(),
  wallet_id uuid not null references public.wallets(id) on delete restrict,
  business_date date not null,
  timezone_name text not null default 'Asia/Aden',
  opening_balance numeric(14,2) not null,
  credits numeric(14,2) not null,
  debits numeric(14,2) not null,
  closing_balance numeric(14,2) not null,
  difference numeric(14,2) not null,
  closed_by uuid not null references public.profiles(id) on delete restrict,
  created_at timestamptz not null default now(),
  unique(wallet_id,business_date)
);

create table if not exists public.promotions (
  id uuid primary key default gen_random_uuid(),
  agent_id uuid not null references public.profiles(id) on delete restrict,
  name text not null,
  promotion_type text not null check (promotion_type in ('instant','accumulative','tiered')),
  rules jsonb not null default '{}'::jsonb,
  is_active boolean not null default true,
  starts_at timestamptz,
  ends_at timestamptz,
  created_at timestamptz not null default now()
);

create table if not exists public.notifications (
  id uuid primary key default gen_random_uuid(),
  recipient_id uuid not null references public.profiles(id) on delete restrict,
  title text not null,
  body text not null,
  notification_type text not null default 'info',
  read_at timestamptz,
  created_at timestamptz not null default now()
);

create table if not exists public.audit_log (
  id uuid primary key default gen_random_uuid(),
  actor_id uuid references public.profiles(id) on delete restrict,
  action text not null,
  entity_type text not null,
  entity_id uuid,
  details jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now()
);

create or replace function public.is_active_user()
returns boolean language sql stable security definer set search_path=public,pg_temp
as $$ select exists(select 1 from public.profiles p where p.id=auth.uid() and p.status='active') $$;
create or replace function public.is_admin()
returns boolean language sql stable security definer set search_path=public,pg_temp
as $$ select exists(select 1 from public.profiles p where p.id=auth.uid() and p.role='admin' and p.status='active') $$;
create or replace function public.is_active_agent()
returns boolean language sql stable security definer set search_path=public,pg_temp
as $$ select exists(select 1 from public.profiles p where p.id=auth.uid() and p.role='agent' and p.status='active') $$;

create or replace function public.handle_new_auth_user()
returns trigger language plpgsql security definer set search_path=public,pg_temp
as $$
declare v_role text; v_name text;
begin
  v_role:=coalesce(new.raw_user_meta_data->>'role','pos');
  if v_role not in ('agent','pos') then v_role:='pos'; end if;
  v_name:=coalesce(nullif(trim(new.raw_user_meta_data->>'full_name'),''),split_part(new.email,'@',1));
  insert into public.profiles(id,full_name,phone,city,governorate,district,address,role,status)
  values(new.id,v_name,new.raw_user_meta_data->>'phone',new.raw_user_meta_data->>'city',new.raw_user_meta_data->>'governorate',new.raw_user_meta_data->>'district',new.raw_user_meta_data->>'address',v_role,'pending')
  on conflict(id) do nothing;
  return new;
end $$;
drop trigger if exists on_auth_user_created on auth.users;
create trigger on_auth_user_created after insert on auth.users for each row execute function public.handle_new_auth_user();

create or replace function public.claim_legacy_account(p_phone text)
returns jsonb language plpgsql security definer set search_path=public,pg_temp
as $$
declare v_email text; v_confirmed timestamptz; v_claim public.legacy_account_claims;
begin
  if auth.uid() is null then raise exception 'يجب تسجيل الدخول أولاً'; end if;
  select email,email_confirmed_at into v_email,v_confirmed from auth.users where id=auth.uid();
  if v_confirmed is null then raise exception 'يجب تأكيد البريد الإلكتروني قبل ربط الحساب القديم'; end if;
  select * into v_claim from public.legacy_account_claims where phone=trim(p_phone) and lower(verified_email)=lower(v_email) and claim_status='unclaimed' for update;
  if not found then raise exception 'لا يوجد حساب قديم غير مربوط يطابق رقم الهاتف والبريد المؤكد'; end if;
  if not exists(select 1 from public.profiles where id=auth.uid()) then raise exception 'ملف المستخدم غير مهيأ'; end if;
  update public.profiles set full_name=v_claim.full_name,phone=v_claim.phone,city=v_claim.city,governorate=v_claim.governorate,district=v_claim.district,address=v_claim.address,role=v_claim.role,status=v_claim.legacy_status,updated_at=now() where id=auth.uid();
  if v_claim.role='agent' then insert into public.wallets(owner_id,wallet_type) values(auth.uid(),'agent') on conflict do nothing;
  elsif v_claim.role='pos' then insert into public.wallets(owner_id,wallet_type) values(auth.uid(),'pos') on conflict do nothing;
  end if;
  update public.legacy_account_claims set claim_status='claimed',claimed_auth_user_id=auth.uid(),claimed_at=now() where id=v_claim.id;
  insert into public.audit_log(actor_id,action,entity_type,entity_id,details) values(auth.uid(),'legacy_account_claimed','legacy_account_claim',v_claim.id,jsonb_build_object('legacy_user_ref',v_claim.legacy_user_ref));
  return jsonb_build_object('status','claimed','role',v_claim.role,'full_name',v_claim.full_name);
end $$;

create or replace function public.create_network(p_name text,p_governorate text default null,p_city text default null,p_district text default null,p_address text default null)
returns uuid language plpgsql security definer set search_path=public,pg_temp
as $$
declare v_id uuid; v_status text;
begin
  if not public.is_active_user() or not exists(select 1 from public.profiles where id=auth.uid() and role='agent') then raise exception 'الوكيل النشط فقط يستطيع إضافة شبكة'; end if;
  if coalesce(trim(p_name),'')='' then raise exception 'اسم الشبكة مطلوب'; end if;
  v_status:='active';
  insert into public.networks(owner_id,name,governorate,city,district,address,status)
  values(auth.uid(),trim(p_name),p_governorate,p_city,p_district,p_address,v_status) returning id into v_id;
  insert into public.audit_log(actor_id,action,entity_type,entity_id,details) values(auth.uid(),'network_created','network',v_id,jsonb_build_object('name',p_name));
  return v_id;
end $$;

create or replace function public.create_user_wallets()
returns trigger language plpgsql security definer set search_path=public,pg_temp
as $$
begin
  if new.role='agent' then insert into public.wallets(owner_id,wallet_type) values(new.id,'agent') on conflict do nothing;
  elsif new.role='pos' then insert into public.wallets(owner_id,wallet_type) values(new.id,'pos') on conflict do nothing;
  elsif new.role='admin' then insert into public.wallets(owner_id,wallet_type) values(null,'central') on conflict do nothing;
  end if;
  return new;
end $$;
drop trigger if exists profiles_create_wallets on public.profiles;
create trigger profiles_create_wallets after insert on public.profiles for each row execute function public.create_user_wallets();

create or replace view public.wallet_balances with (security_invoker=true) as
select w.id,w.owner_id,w.wallet_type,w.currency,coalesce(sum(le.amount),0)::numeric(14,2) as balance
from public.wallets w left join public.ledger_entries le on le.wallet_id=w.id
group by w.id,w.owner_id,w.wallet_type,w.currency;

create or replace function public.set_commission_rate(p_new_rate numeric,p_reason text)
returns public.commission_settings language plpgsql security definer set search_path=public,pg_temp
as $$
declare v_old numeric; v_row public.commission_settings;
begin
  if not public.is_admin() then raise exception 'غير مصرح: الإدارة فقط'; end if;
  if p_new_rate is null or p_new_rate<0 or p_new_rate>30 then raise exception 'نسبة العمولة يجب أن تكون بين 0 و30'; end if;
  if coalesce(trim(p_reason),'')='' then raise exception 'سبب التعديل مطلوب'; end if;
  select rate into v_old from public.commission_settings where singleton=true for update;
  update public.commission_settings set rate=p_new_rate,updated_by=auth.uid(),updated_at=now() where singleton=true returning * into v_row;
  insert into public.commission_rate_history(old_rate,new_rate,reason,changed_by) values(v_old,p_new_rate,p_reason,auth.uid());
  insert into public.audit_log(actor_id,action,entity_type,details) values(auth.uid(),'commission_rate_changed','commission_settings',jsonb_build_object('old_rate',v_old,'new_rate',p_new_rate,'reason',p_reason));
  return v_row;
end $$;

create or replace function public.create_sale(
  p_package_id uuid,
  p_quantity integer,
  p_customer_phone text default null,
  p_idempotency_key uuid default gen_random_uuid()
) returns jsonb language plpgsql security definer set search_path=public,pg_temp
as $$
declare
  v_pos uuid:=auth.uid(); v_role text; v_agent uuid; v_pos_wallet uuid; v_agent_wallet uuid; v_central_wallet uuid;
  v_price numeric(14,2); v_total numeric(14,2); v_rate numeric(7,4); v_commission numeric(14,2); v_net numeric(14,2);
  v_sale uuid; v_existing public.sales; v_card_ids uuid[]; v_codes text[]; v_balance numeric(14,2);
begin
  if v_pos is null or not public.is_active_user() then raise exception 'يجب تسجيل الدخول بحساب نشط'; end if;
  select role into v_role from public.profiles where id=v_pos;
  if v_role<>'pos' then raise exception 'هذه العملية متاحة لنقطة البيع فقط'; end if;
  if p_quantity is null or p_quantity<1 or p_quantity>500 then raise exception 'الكمية غير صحيحة'; end if;
  if p_idempotency_key is null then raise exception 'مفتاح منع التكرار مطلوب'; end if;
  select * into v_existing from public.sales where idempotency_key=p_idempotency_key;
  if found then return jsonb_build_object('sale_id',v_existing.id,'status',v_existing.status,'replayed',true); end if;
  select p.agent_id,p.seller_price into v_agent,v_price from public.packages p
   join public.pos_agent_links l on l.agent_id=p.agent_id and l.pos_id=v_pos and l.status='active'
   where p.id=p_package_id and p.is_active=true and p.archived_at is null;
  if v_agent is null then raise exception 'الباقة غير متاحة أو لا يوجد ارتباط فعال مع الوكيل'; end if;
  if exists(select 1 from public.packages p join public.networks n on n.id=p.network_id where p.id=p_package_id and n.status<>'active') then raise exception 'الشبكة غير مفعلة'; end if;
  if not exists(select 1 from public.profiles where id=v_agent and role='agent' and status='active') then raise exception 'حساب الوكيل غير نشط'; end if;
  select id into v_pos_wallet from public.wallets where owner_id=v_pos and wallet_type='pos' for update;
  select id into v_agent_wallet from public.wallets where owner_id=v_agent and wallet_type='agent' for update;
  select id into v_central_wallet from public.wallets where wallet_type='central' and owner_id is null for update;
  if v_pos_wallet is null or v_agent_wallet is null or v_central_wallet is null then raise exception 'إحدى الخزائن غير مهيأة'; end if;
  select coalesce(sum(amount),0) into v_balance from public.ledger_entries where wallet_id=v_pos_wallet;
  v_total:=round(v_price*p_quantity,2);
  if v_balance<v_total then raise exception 'الرصيد غير كافٍ في نقطة البيع'; end if;
  select rate into v_rate from public.commission_settings where singleton=true;
  v_commission:=round(v_total*v_rate/100,2); v_net:=v_total-v_commission;
  select array_agg(id order by created_at,id),array_agg(code order by created_at,id) into v_card_ids,v_codes
  from (select id,code,created_at from public.cards where agent_id=v_agent and package_id=p_package_id and status='available' order by created_at,id limit p_quantity for update skip locked) c;
  if coalesce(array_length(v_card_ids,1),0)<>p_quantity then raise exception 'المخزون غير كافٍ'; end if;
  insert into public.sales(pos_id,agent_id,package_id,quantity,unit_price,total_amount,commission_rate,commission_amount,agent_net_amount,customer_phone,idempotency_key)
  values(v_pos,v_agent,p_package_id,p_quantity,v_price,v_total,v_rate,v_commission,v_net,nullif(trim(p_customer_phone),''),p_idempotency_key) returning id into v_sale;
  update public.cards set status='sold',sale_id=v_sale,sold_at=now() where id=any(v_card_ids);
  insert into public.sale_cards(sale_id,card_id) select v_sale,unnest(v_card_ids);
  insert into public.ledger_entries(wallet_id,amount,entry_type,reference_type,reference_id,idempotency_key,description,created_by)
  values
  (v_pos_wallet,-v_total,'sale_debit','sale',v_sale,gen_random_uuid(),'قيمة شراء كروت رقم '||v_sale,v_pos),
  (v_agent_wallet,v_net,'sale_credit','sale',v_sale,gen_random_uuid(),'صافي مستحقات بيع رقم '||v_sale,v_pos);
  if v_commission>0 then
    insert into public.ledger_entries(wallet_id,amount,entry_type,reference_type,reference_id,idempotency_key,description,created_by)
    values(v_central_wallet,v_commission,'commission','sale',v_sale,gen_random_uuid(),'عمولة إدارة بيع رقم '||v_sale,v_pos);
  end if;
  insert into public.audit_log(actor_id,action,entity_type,entity_id,details) values(v_pos,'sale_created','sale',v_sale,jsonb_build_object('quantity',p_quantity,'total',v_total,'commission_rate',v_rate,'commission',v_commission));
  return jsonb_build_object('sale_id',v_sale,'quantity',p_quantity,'total_amount',v_total,'commission_rate',v_rate,'commission_amount',v_commission,'agent_net_amount',v_net,'card_codes',to_jsonb(v_codes),'replayed',false);
end $$;

create or replace function public.record_pos_deposit(p_pos_id uuid,p_amount numeric,p_deposit_type text,p_note text default null,p_idempotency_key uuid default gen_random_uuid())
returns uuid language plpgsql security definer set search_path=public,pg_temp
as $$
declare v_agent uuid:=auth.uid(); v_wallet uuid; v_entry uuid; v_deposit uuid;
begin
  if not public.is_active_user() or not exists(select 1 from public.profiles where id=v_agent and role='agent') then raise exception 'الوكيل النشط فقط يستطيع الإيداع'; end if;
  if p_amount is null or p_amount<=0 then raise exception 'قيمة الإيداع غير صحيحة'; end if;
  if p_idempotency_key is null then raise exception 'مفتاح منع التكرار مطلوب'; end if;
  if p_deposit_type not in ('cash','deferred') then raise exception 'نوع الإيداع غير صحيح'; end if;
  if not exists(select 1 from public.pos_agent_links where agent_id=v_agent and pos_id=p_pos_id and status='active') then raise exception 'نقطة البيع غير مرتبطة بهذا الوكيل'; end if;
  select id into v_wallet from public.wallets where owner_id=p_pos_id and wallet_type='pos' for update;
  insert into public.ledger_entries(wallet_id,amount,entry_type,reference_type,idempotency_key,description,created_by)
  values(v_wallet,p_amount,case when p_deposit_type='cash' then 'deposit_cash' else 'deposit_deferred' end,'pos_deposit',p_idempotency_key,coalesce(p_note,'إيداع نقطة بيع'),v_agent) returning id into v_entry;
  insert into public.pos_deposits(agent_id,pos_id,amount,deposit_type,note,ledger_entry_id,created_by,edit_until)
  values(v_agent,p_pos_id,p_amount,p_deposit_type,p_note,v_entry,v_agent,now()+interval '30 minutes') returning id into v_deposit;
  if p_deposit_type='deferred' then insert into public.pos_debts(pos_id,agent_id,source_deposit_id,amount) values(p_pos_id,v_agent,v_deposit,p_amount); end if;
  insert into public.audit_log(actor_id,action,entity_type,entity_id,details) values(v_agent,'pos_deposit_created','pos_deposit',v_deposit,jsonb_build_object('amount',p_amount,'type',p_deposit_type));
  return v_deposit;
end $$;

create or replace function public.cancel_sale(p_sale_id uuid,p_reason text)
returns void language plpgsql security definer set search_path=public,pg_temp
as $$
declare v_sale public.sales; v_entry record; v_reversal_key uuid;
begin
  if not public.is_admin() then raise exception 'الإدارة فقط تستطيع اعتماد إلغاء البيع'; end if;
  if coalesce(trim(p_reason),'')='' then raise exception 'سبب الإلغاء مطلوب'; end if;
  select * into v_sale from public.sales where id=p_sale_id for update;
  if not found or v_sale.status<>'completed' then raise exception 'عملية البيع غير متاحة للإلغاء'; end if;
  for v_entry in select * from public.ledger_entries where reference_type='sale' and reference_id=p_sale_id loop
    insert into public.ledger_entries(wallet_id,amount,entry_type,reference_type,reference_id,idempotency_key,description,created_by,reversal_of)
    values(v_entry.wallet_id,-v_entry.amount,'reversal','sale',p_sale_id,gen_random_uuid(),'عكس عملية بيع: '||p_reason,auth.uid(),v_entry.id);
  end loop;
  -- Sold cards are marked void for traceability; they are never silently returned to available stock.
  update public.cards set status='void' where sale_id=p_sale_id and status='sold';
  update public.sales set status='cancelled',cancelled_at=now(),cancelled_by=auth.uid(),cancellation_reason=p_reason where id=p_sale_id;
  insert into public.audit_log(actor_id,action,entity_type,entity_id,details) values(auth.uid(),'sale_cancelled','sale',p_sale_id,jsonb_build_object('reason',p_reason));
end $$;

create or replace function public.request_pos_link(p_pos_id uuid)
returns uuid language plpgsql security definer set search_path=public,pg_temp
as $$
declare v_agent uuid:=auth.uid(); v_id uuid;
begin
  if not public.is_active_user() or not exists(select 1 from public.profiles where id=v_agent and role='agent') then raise exception 'الوكيل النشط فقط يستطيع طلب الربط'; end if;
  if not exists(select 1 from public.profiles where id=p_pos_id and role='pos' and status='active') then raise exception 'نقطة البيع غير موجودة أو غير نشطة'; end if;
  insert into public.pos_agent_links(agent_id,pos_id,status,requested_by) values(v_agent,p_pos_id,'pending',v_agent) returning id into v_id;
  return v_id;
end $$;

create or replace function public.approve_pos_link(p_link_id uuid)
returns void language plpgsql security definer set search_path=public,pg_temp
as $$
declare v_link public.pos_agent_links;
begin
  if not public.is_admin() then raise exception 'الإدارة فقط تعتمد الربط'; end if;
  select * into v_link from public.pos_agent_links where id=p_link_id for update;
  if not found or v_link.status<>'pending' then raise exception 'طلب الربط غير متاح'; end if;
  if not exists(select 1 from public.profiles where id=v_link.agent_id and role='agent' and status='active') or not exists(select 1 from public.profiles where id=v_link.pos_id and role='pos' and status='active') then raise exception 'يجب أن يكون الحسابان نشطين لاعتماد الربط'; end if;
  update public.pos_agent_links set status='active',approved_by=auth.uid(),approved_at=now() where id=p_link_id;
  insert into public.audit_log(actor_id,action,entity_type,entity_id) values(auth.uid(),'pos_link_approved','pos_agent_link',p_link_id);
end $$;

create or replace function public.reverse_deposit(p_deposit_id uuid,p_reason text)
returns uuid language plpgsql security definer set search_path=public,pg_temp
as $$
declare v_dep public.pos_deposits; v_reverse uuid; v_wallet uuid;
begin
  select * into v_dep from public.pos_deposits where id=p_deposit_id for update;
  if not found then raise exception 'الإيداع غير موجود'; end if;
  if not (public.is_admin() or (auth.uid()=v_dep.created_by and now()<=v_dep.edit_until)) then raise exception 'انتهت مهلة التعديل أو لا تملك الصلاحية'; end if;
  if v_dep.reversed_at is not null then raise exception 'تم عكس الإيداع مسبقاً'; end if;
  if coalesce(trim(p_reason),'')='' then raise exception 'سبب العكس مطلوب'; end if;
  select wallet_id into v_wallet from public.ledger_entries where id=v_dep.ledger_entry_id;
  insert into public.ledger_entries(wallet_id,amount,entry_type,reference_type,reference_id,idempotency_key,description,created_by,reversal_of)
  values(v_wallet,-v_dep.amount,'reversal','pos_deposit',v_dep.id,gen_random_uuid(),'عكس إيداع: '||p_reason,auth.uid(),v_dep.ledger_entry_id) returning id into v_reverse;
  update public.pos_deposits set reversed_at=now(),reversal_reason=p_reason where id=p_deposit_id;
  update public.pos_debts set reversed_at=now(),settled_amount=amount where source_deposit_id=p_deposit_id;
  insert into public.audit_log(actor_id,action,entity_type,entity_id,details) values(auth.uid(),'deposit_reversed','pos_deposit',p_deposit_id,jsonb_build_object('reason',p_reason));
  return v_reverse;
end $$;


create or replace function public.edit_pos_deposit(p_deposit_id uuid,p_new_amount numeric,p_new_type text,p_reason text,p_idempotency_key uuid default gen_random_uuid())
returns uuid language plpgsql security definer set search_path=public,pg_temp
as $$
declare v_dep public.pos_deposits; v_wallet uuid; v_old_entry uuid; v_reverse uuid; v_new_entry uuid; v_debt public.pos_debts;
begin
  select * into v_dep from public.pos_deposits where id=p_deposit_id for update;
  if not found or v_dep.reversed_at is not null then raise exception 'الإيداع غير متاح للتعديل'; end if;
  if not (public.is_admin() or (auth.uid()=v_dep.created_by and now()<=v_dep.edit_until)) then raise exception 'انتهت مهلة التعديل أو لا تملك الصلاحية'; end if;
  if p_new_amount is null or p_new_amount<=0 then raise exception 'المبلغ الجديد غير صحيح'; end if;
  if p_new_type not in ('cash','deferred') then raise exception 'نوع الإيداع غير صحيح'; end if;
  if coalesce(trim(p_reason),'')='' then raise exception 'سبب التعديل مطلوب'; end if;
  v_old_entry:=v_dep.ledger_entry_id;
  select wallet_id into v_wallet from public.ledger_entries where id=v_old_entry;
  insert into public.ledger_entries(wallet_id,amount,entry_type,reference_type,reference_id,idempotency_key,description,created_by,reversal_of)
  values(v_wallet,-v_dep.amount,'reversal','pos_deposit',v_dep.id,gen_random_uuid(),'عكس قيمة الإيداع قبل التعديل: '||p_reason,auth.uid(),v_old_entry) returning id into v_reverse;
  insert into public.ledger_entries(wallet_id,amount,entry_type,reference_type,reference_id,idempotency_key,description,created_by)
  values(v_wallet,p_new_amount,case when p_new_type='cash' then 'deposit_cash' else 'deposit_deferred' end,'pos_deposit',v_dep.id,p_idempotency_key,'قيمة الإيداع بعد التعديل: '||p_reason,auth.uid()) returning id into v_new_entry;
  update public.pos_debts set reversed_at=now(),settled_amount=amount where source_deposit_id=p_deposit_id and reversed_at is null;
  if p_new_type='deferred' then insert into public.pos_debts(pos_id,agent_id,source_deposit_id,amount) values(v_dep.pos_id,v_dep.agent_id,p_deposit_id,p_new_amount); end if;
  insert into public.pos_deposit_edit_log(deposit_id,old_amount,new_amount,old_type,new_type,reason,actor_id)
  values(p_deposit_id,v_dep.amount,p_new_amount,v_dep.deposit_type,p_new_type,p_reason,auth.uid());
  update public.pos_deposits set amount=p_new_amount,deposit_type=p_new_type,ledger_entry_id=v_new_entry,edited_at=now(),last_edit_reason=p_reason where id=p_deposit_id;
  insert into public.audit_log(actor_id,action,entity_type,entity_id,details) values(auth.uid(),'pos_deposit_edited','pos_deposit',p_deposit_id,jsonb_build_object('old_amount',v_dep.amount,'new_amount',p_new_amount,'old_type',v_dep.deposit_type,'new_type',p_new_type,'reason',p_reason));
  return v_new_entry;
end $$;

create or replace function public.upload_cards(p_package_id uuid,p_codes text[],p_source_name text default null)
returns jsonb language plpgsql security definer set search_path=public,pg_temp
as $$
declare v_agent uuid:=auth.uid(); v_batch uuid; v_total integer; v_input_total integer; v_clean text[]; v_added integer:=0; v_dups integer:=0;
begin
  if not public.is_active_user() or not exists(select 1 from public.profiles where id=v_agent and role='agent') then raise exception 'الوكيل النشط فقط يستطيع رفع الكروت'; end if;
  if p_codes is null or coalesce(array_length(p_codes,1),0)=0 then raise exception 'لم يتم إدخال أي كروت'; end if;
  if not exists(select 1 from public.packages where id=p_package_id and agent_id=v_agent and is_active=true and archived_at is null) then raise exception 'الباقة غير متاحة لهذا الوكيل'; end if;
  select count(*) into v_input_total from unnest(p_codes) as u(code) where trim(code)<>'';
  select array_agg(distinct trim(code)) filter(where trim(code)<>'') into v_clean from unnest(p_codes) as u(code);
  v_total:=coalesce(array_length(v_clean,1),0);
  if v_total=0 then raise exception 'الأكواد فارغة'; end if;
  insert into public.card_upload_batches(agent_id,package_id,source_name,total_count,created_by) values(v_agent,p_package_id,p_source_name,v_input_total,v_agent) returning id into v_batch;
  insert into public.cards(agent_id,package_id,code,batch_id)
  select v_agent,p_package_id,code,v_batch from unnest(v_clean) as u(code)
  on conflict(agent_id,package_id,code) do nothing;
  get diagnostics v_added = row_count;
  v_dups:=v_input_total-v_added;
  update public.card_upload_batches set accepted_count=v_added,duplicate_count=v_dups where id=v_batch;
  insert into public.audit_log(actor_id,action,entity_type,entity_id,details) values(v_agent,'cards_uploaded','card_upload_batch',v_batch,jsonb_build_object('total',v_total,'accepted',v_added,'duplicates',v_dups));
  return jsonb_build_object('batch_id',v_batch,'total',v_input_total,'accepted',v_added,'duplicates',v_dups);
end $$;

create or replace function public.transfer_agent_to_central(p_agent_id uuid,p_amount numeric,p_purpose text,p_reference text,p_note text,p_idempotency_key uuid default gen_random_uuid())
returns uuid language plpgsql security definer set search_path=public,pg_temp
as $$
declare v_agent_wallet uuid; v_central_wallet uuid; v_transfer uuid; v_balance numeric; v_from_entry uuid; v_to_entry uuid;
begin
  if not public.is_admin() then raise exception 'الإدارة فقط تعتمد التحويلات'; end if;
  if p_amount is null or p_amount<=0 then raise exception 'المبلغ غير صحيح'; end if;
  if p_purpose not in ('admin_dues','handover') or coalesce(trim(p_reference),'')='' then raise exception 'الغرض والمرجع مطلوبان'; end if;
  select id into v_agent_wallet from public.wallets where owner_id=p_agent_id and wallet_type='agent' for update;
  select id into v_central_wallet from public.wallets where wallet_type='central' and owner_id is null for update;
  if v_agent_wallet is null or v_central_wallet is null then raise exception 'الخزينة غير موجودة'; end if;
  select coalesce(sum(amount),0) into v_balance from public.ledger_entries where wallet_id=v_agent_wallet;
  if v_balance<p_amount then raise exception 'رصيد الوكيل غير كافٍ'; end if;
  insert into public.wallet_transfers(from_wallet_id,to_wallet_id,amount,purpose,reference,note,idempotency_key,created_by)
  values(v_agent_wallet,v_central_wallet,p_amount,p_purpose,p_reference,p_note,p_idempotency_key,auth.uid()) returning id into v_transfer;
  insert into public.ledger_entries(wallet_id,amount,entry_type,reference_type,reference_id,idempotency_key,description,created_by)
  values(v_agent_wallet,-p_amount,'transfer_debit','wallet_transfer',v_transfer,gen_random_uuid(),'تحويل صادر '||p_reference,auth.uid()) returning id into v_from_entry;
  insert into public.ledger_entries(wallet_id,amount,entry_type,reference_type,reference_id,idempotency_key,description,created_by)
  values(v_central_wallet,p_amount,'transfer_credit','wallet_transfer',v_transfer,gen_random_uuid(),'تحويل وارد '||p_reference,auth.uid()) returning id into v_to_entry;
  update public.wallet_transfers set from_entry_id=v_from_entry,to_entry_id=v_to_entry where id=v_transfer;
  insert into public.audit_log(actor_id,action,entity_type,entity_id,details) values(auth.uid(),'wallet_transfer_completed','wallet_transfer',v_transfer,jsonb_build_object('amount',p_amount,'purpose',p_purpose,'reference',p_reference));
  return v_transfer;
end $$;


create or replace function public.close_wallet_day(p_wallet_id uuid,p_business_date date,p_counted_balance numeric,p_timezone text default 'Asia/Aden')
returns public.daily_closings language plpgsql security definer set search_path=public,pg_temp
as $$
declare v_wallet public.wallets; v_start timestamptz; v_end timestamptz; v_open numeric; v_credit numeric; v_debit numeric; v_close numeric; v_difference numeric; v_row public.daily_closings;
begin
  select * into v_wallet from public.wallets where id=p_wallet_id for update;
  if not found then raise exception 'الخزينة غير موجودة'; end if;
  if not (public.is_admin() or v_wallet.owner_id=auth.uid()) then raise exception 'لا تملك صلاحية إغلاق هذه الخزينة'; end if;
  v_start:=p_business_date::timestamp at time zone p_timezone;
  v_end:=(p_business_date+1)::timestamp at time zone p_timezone;
  select coalesce(sum(amount),0) into v_open from public.ledger_entries where wallet_id=p_wallet_id and created_at<v_start;
  select coalesce(sum(amount) filter(where amount>0),0),coalesce(-sum(amount) filter(where amount<0),0) into v_credit,v_debit from public.ledger_entries where wallet_id=p_wallet_id and created_at>=v_start and created_at<v_end;
  v_close:=v_open+v_credit-v_debit;
  if p_counted_balance is null then raise exception 'الرصيد الفعلي المعدود مطلوب للمطابقة'; end if;
  v_difference:=p_counted_balance-v_close;
  insert into public.daily_closings(wallet_id,business_date,timezone_name,opening_balance,credits,debits,closing_balance,difference,closed_by)
  values(p_wallet_id,p_business_date,p_timezone,v_open,v_credit,v_debit,p_counted_balance,v_difference,auth.uid()) returning * into v_row;
  insert into public.audit_log(actor_id,action,entity_type,entity_id,details) values(auth.uid(),'wallet_day_closed','daily_closing',v_row.id,jsonb_build_object('wallet_id',p_wallet_id,'date',p_business_date,'expected_balance',v_close,'counted_balance',p_counted_balance,'difference',v_difference));
  return v_row;
exception when unique_violation then
  raise exception 'تم إغلاق هذه الخزينة لهذا اليوم مسبقاً';
end $$;

create or replace function public.approve_user(p_user_id uuid)
returns void language plpgsql security definer set search_path=public,pg_temp
as $$
begin
  if not public.is_admin() then raise exception 'الإدارة فقط تعتمد الحسابات'; end if;
  update public.profiles set status='active',updated_at=now() where id=p_user_id and role in ('agent','pos') and status='pending';
  if not found then raise exception 'الحساب غير موجود أو ليس بانتظار الاعتماد'; end if;
  update public.networks set status='active',updated_at=now() where owner_id=p_user_id and status='pending';
  insert into public.audit_log(actor_id,action,entity_type,entity_id) values(auth.uid(),'user_approved','profile',p_user_id);
end $$;

create or replace function public.settle_pos_debt(p_debt_id uuid,p_amount numeric,p_idempotency_key uuid default gen_random_uuid())
returns uuid language plpgsql security definer set search_path=public,pg_temp
as $$
declare v_debt public.pos_debts; v_wallet uuid; v_entry uuid; v_remaining numeric;
begin
  if not public.is_active_user() or not exists(select 1 from public.profiles where id=auth.uid() and role='agent') then raise exception 'الوكيل النشط فقط يستطيع تسوية المديونية'; end if;
  select * into v_debt from public.pos_debts where id=p_debt_id for update;
  if not found or v_debt.agent_id<>auth.uid() or v_debt.reversed_at is not null then raise exception 'المديونية غير متاحة'; end if;
  v_remaining:=v_debt.amount-v_debt.settled_amount;
  if p_amount is null or p_amount<=0 or p_amount>v_remaining then raise exception 'مبلغ التسوية غير صحيح'; end if;
  select id into v_wallet from public.wallets where owner_id=v_debt.agent_id and wallet_type='agent' for update;
  insert into public.ledger_entries(wallet_id,amount,entry_type,reference_type,reference_id,idempotency_key,description,created_by)
  values(v_wallet,p_amount,'debt_settlement','pos_debt',p_debt_id,p_idempotency_key,'تحصيل تسوية مديونية من نقطة بيع',auth.uid()) returning id into v_entry;
  update public.pos_debts set settled_amount=settled_amount+p_amount where id=p_debt_id;
  insert into public.audit_log(actor_id,action,entity_type,entity_id,details) values(auth.uid(),'pos_debt_settled','pos_debt',p_debt_id,jsonb_build_object('amount',p_amount));
  return v_entry;
end $$;

-- RLS: clients cannot directly write ledgers, sales, cards, wallets or commission settings.
alter table public.legacy_account_claims enable row level security;
alter table public.profiles enable row level security;
alter table public.networks enable row level security;
alter table public.packages enable row level security;
alter table public.pos_agent_links enable row level security;
alter table public.cards enable row level security;
alter table public.wallets enable row level security;
alter table public.sales enable row level security;
alter table public.sale_cards enable row level security;
alter table public.ledger_entries enable row level security;
alter table public.commission_settings enable row level security;
alter table public.commission_rate_history enable row level security;
alter table public.wallet_transfers enable row level security;
alter table public.pos_deposits enable row level security;
alter table public.pos_debts enable row level security;
alter table public.pos_deposit_edit_log enable row level security;
alter table public.card_upload_batches enable row level security;
alter table public.audit_log enable row level security;
alter table public.daily_closings enable row level security;
alter table public.promotions enable row level security;
alter table public.notifications enable row level security;

create policy legacy_claims_admin_read on public.legacy_account_claims for select to authenticated using (public.is_admin());
create policy profiles_read_self_admin on public.profiles for select to authenticated using (id=auth.uid() or public.is_admin());
create policy profiles_insert_self_pending on public.profiles for insert to authenticated with check (id=auth.uid() and role in ('agent','pos') and status='pending');
create policy profiles_search_active_pos_for_agents on public.profiles for select to authenticated using (role='pos' and status='active' and public.is_active_agent());
create policy profiles_update_admin on public.profiles for update to authenticated using (public.is_admin()) with check (public.is_admin());
create policy networks_read_scope on public.networks for select to authenticated using (public.is_admin() or owner_id=auth.uid());
create policy networks_insert_owner on public.networks for insert to authenticated with check (owner_id=auth.uid() and exists(select 1 from public.profiles p where p.id=auth.uid() and p.role='agent' and p.status='active'));
create policy networks_update_admin on public.networks for update to authenticated using (public.is_admin()) with check (public.is_admin());
create policy packages_read_scope on public.packages for select to authenticated using (public.is_admin() or agent_id=auth.uid() or exists(select 1 from public.pos_agent_links l where l.agent_id=packages.agent_id and l.pos_id=auth.uid() and l.status='active'));
create policy packages_insert_agent on public.packages for insert to authenticated with check (agent_id=auth.uid() and exists(select 1 from public.profiles p where p.id=auth.uid() and p.role='agent' and p.status='active') and (network_id is null or exists(select 1 from public.networks n where n.id=network_id and n.owner_id=auth.uid() and n.status='active')));
create policy packages_update_agent on public.packages for update to authenticated using (agent_id=auth.uid() or public.is_admin()) with check ((agent_id=auth.uid() and (network_id is null or exists(select 1 from public.networks n where n.id=network_id and n.owner_id=auth.uid() and n.status='active'))) or public.is_admin());
create policy links_read_scope on public.pos_agent_links for select to authenticated using (public.is_admin() or agent_id=auth.uid() or pos_id=auth.uid());
create policy cards_read_agent on public.cards for select to authenticated using (agent_id=auth.uid() or public.is_admin());
create policy wallets_read_scope on public.wallets for select to authenticated using (public.is_admin() or owner_id=auth.uid() or (wallet_type='pos' and exists(select 1 from public.pos_agent_links l where l.pos_id=wallets.owner_id and l.agent_id=auth.uid() and l.status='active')));
create policy sales_read_scope on public.sales for select to authenticated using (public.is_admin() or agent_id=auth.uid() or pos_id=auth.uid());
create policy sale_cards_read_scope on public.sale_cards for select to authenticated using (exists(select 1 from public.sales s where s.id=sale_cards.sale_id and (public.is_admin() or s.agent_id=auth.uid() or s.pos_id=auth.uid())));
create policy ledger_read_scope on public.ledger_entries for select to authenticated using (public.is_admin() or exists(select 1 from public.wallets w where w.id=ledger_entries.wallet_id and w.owner_id=auth.uid()));
create policy commission_settings_read_auth on public.commission_settings for select to authenticated using (public.is_active_user());
create policy commission_history_admin_read on public.commission_rate_history for select to authenticated using (public.is_admin());
create policy transfers_read_scope on public.wallet_transfers for select to authenticated using (public.is_admin() or exists(select 1 from public.wallets w where w.id=from_wallet_id and w.owner_id=auth.uid()) or exists(select 1 from public.wallets w where w.id=to_wallet_id and w.owner_id=auth.uid()));
create policy deposits_read_scope on public.pos_deposits for select to authenticated using (public.is_admin() or agent_id=auth.uid() or pos_id=auth.uid());
create policy debts_read_scope on public.pos_debts for select to authenticated using (public.is_admin() or agent_id=auth.uid() or pos_id=auth.uid());
create policy deposit_edit_log_read_scope on public.pos_deposit_edit_log for select to authenticated using (public.is_admin() or exists(select 1 from public.pos_deposits d where d.id=deposit_id and (d.agent_id=auth.uid() or d.pos_id=auth.uid())));
create policy card_batches_read_scope on public.card_upload_batches for select to authenticated using (public.is_admin() or agent_id=auth.uid());
create policy audit_admin_read on public.audit_log for select to authenticated using (public.is_admin());
create policy daily_closings_read_scope on public.daily_closings for select to authenticated using (public.is_admin() or exists(select 1 from public.wallets w where w.id=wallet_id and w.owner_id=auth.uid()));
create policy promotions_read_scope on public.promotions for select to authenticated using (public.is_admin() or agent_id=auth.uid() or exists(select 1 from public.pos_agent_links l where l.agent_id=promotions.agent_id and l.pos_id=auth.uid() and l.status='active'));
create policy notifications_read_own on public.notifications for select to authenticated using (recipient_id=auth.uid() or public.is_admin());
create policy notifications_update_own on public.notifications for update to authenticated using (recipient_id=auth.uid()) with check (recipient_id=auth.uid());

grant usage on schema public to authenticated;
grant select on public.legacy_account_claims,public.profiles,public.networks,public.packages,public.pos_agent_links,public.cards,public.card_upload_batches,public.wallets,public.wallet_balances,public.sales,public.sale_cards,public.ledger_entries,public.commission_settings,public.commission_rate_history,public.wallet_transfers,public.pos_deposits,public.pos_debts,public.pos_deposit_edit_log,public.daily_closings,public.promotions,public.notifications,public.audit_log to authenticated;
grant insert on public.profiles,public.networks,public.packages to authenticated;
grant update on public.packages,public.networks,public.profiles to authenticated;

-- RPC permissions. SECURITY DEFINER functions still perform explicit role/ownership checks.
revoke all on function public.create_network(text,text,text,text,text) from public;
revoke all on function public.claim_legacy_account(text) from public;
revoke all on function public.set_commission_rate(numeric,text) from public;
revoke all on function public.create_sale(uuid,integer,text,uuid) from public;
revoke all on function public.record_pos_deposit(uuid,numeric,text,text,uuid) from public;
revoke all on function public.request_pos_link(uuid) from public;
revoke all on function public.approve_pos_link(uuid) from public;
revoke all on function public.reverse_deposit(uuid,text) from public;
revoke all on function public.edit_pos_deposit(uuid,numeric,text,text,uuid) from public;
revoke all on function public.upload_cards(uuid,text[],text) from public;
revoke all on function public.transfer_agent_to_central(uuid,numeric,text,text,text,uuid) from public;
revoke all on function public.approve_user(uuid) from public;
revoke all on function public.settle_pos_debt(uuid,numeric,uuid) from public;
revoke all on function public.cancel_sale(uuid,text) from public;
revoke all on function public.close_wallet_day(uuid,date,numeric,text) from public;
revoke all on function public.is_active_user() from public;
revoke all on function public.is_admin() from public;
revoke all on function public.is_active_agent() from public;
grant execute on function public.create_network(text,text,text,text,text) to authenticated;
grant execute on function public.claim_legacy_account(text) to authenticated;
grant execute on function public.set_commission_rate(numeric,text) to authenticated;
grant execute on function public.create_sale(uuid,integer,text,uuid) to authenticated;
grant execute on function public.record_pos_deposit(uuid,numeric,text,text,uuid) to authenticated;
grant execute on function public.request_pos_link(uuid) to authenticated;
grant execute on function public.approve_pos_link(uuid) to authenticated;
grant execute on function public.reverse_deposit(uuid,text) to authenticated;
grant execute on function public.edit_pos_deposit(uuid,numeric,text,text,uuid) to authenticated;
grant execute on function public.upload_cards(uuid,text[],text) to authenticated;
grant execute on function public.transfer_agent_to_central(uuid,numeric,text,text,text,uuid) to authenticated;
grant execute on function public.approve_user(uuid) to authenticated;
grant execute on function public.settle_pos_debt(uuid,numeric,uuid) to authenticated;
grant execute on function public.cancel_sale(uuid,text) to authenticated;
grant execute on function public.close_wallet_day(uuid,date,numeric,text) to authenticated;
grant execute on function public.is_active_user() to authenticated;
grant execute on function public.is_admin() to authenticated;
grant execute on function public.is_active_agent() to authenticated;

-- The central wallet is created when the first admin profile is inserted.
commit;
