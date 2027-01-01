-- SafiNet v2 — المرحلة 17: تطبيق وضع تسعير نقطة البيع وفصل مستحقات الإدارة
-- Migration additive. Review and test on a staging database before applying.
begin;

alter table public.pos_agent_links add column if not exists pricing_mode text not null default 'commission';
alter table public.pos_agent_links drop constraint if exists pos_agent_links_pricing_mode_check;
alter table public.pos_agent_links add constraint pos_agent_links_pricing_mode_check check (pricing_mode in ('commission','no_commission'));

create table if not exists public.commission_dues (
 id uuid primary key default gen_random_uuid(),
 agent_id uuid not null references public.profiles(id) on delete restrict,
 sale_id uuid not null unique references public.sales(id) on delete restrict,
 commission_rate numeric(7,4) not null check (commission_rate between 0 and 100),
 amount numeric(14,2) not null check (amount > 0),
 created_at timestamptz not null default now()
);
create index if not exists commission_dues_agent_date_idx on public.commission_dues(agent_id,created_at desc);

create table if not exists public.commission_settlements (
 id uuid primary key default gen_random_uuid(),
 agent_id uuid not null references public.profiles(id) on delete restrict,
 amount numeric(14,2) not null check (amount > 0),
 payment_method text not null check (payment_method in ('cash','external_transfer')),
 external_reference text,
 note text,
 received_by uuid not null references public.profiles(id) on delete restrict,
 received_at timestamptz not null default now(),
 check (payment_method <> 'external_transfer' or nullif(trim(external_reference),'') is not null)
);
create index if not exists commission_settlements_agent_date_idx on public.commission_settlements(agent_id,received_at desc);

alter table public.commission_dues enable row level security;
alter table public.commission_settlements enable row level security;
drop policy if exists commission_dues_admin_read on public.commission_dues;
create policy commission_dues_admin_read on public.commission_dues for select to authenticated using (public.is_admin());
drop policy if exists commission_dues_agent_read on public.commission_dues;
create policy commission_dues_agent_read on public.commission_dues for select to authenticated using (agent_id=auth.uid());
drop policy if exists commission_settlements_admin_read on public.commission_settlements;
create policy commission_settlements_admin_read on public.commission_settlements for select to authenticated using (public.is_admin());
drop policy if exists commission_settlements_agent_read on public.commission_settlements;
create policy commission_settlements_agent_read on public.commission_settlements for select to authenticated using (agent_id=auth.uid());
grant select on public.commission_dues,public.commission_settlements to authenticated;

create or replace function public.record_commission_settlement(
 p_agent_id uuid,p_amount numeric,p_payment_method text,p_external_reference text default null,p_note text default null
) returns jsonb language plpgsql security definer set search_path=public,pg_temp
as $$
declare v_due numeric(14,2); v_paid numeric(14,2); v_row public.commission_settlements;
begin
 if not public.is_admin() then raise exception 'غير مصرح: الإدارة فقط'; end if;
 if p_amount is null or p_amount<=0 then raise exception 'مبلغ التسوية يجب أن يكون أكبر من صفر'; end if;
 if p_payment_method not in ('cash','external_transfer') then raise exception 'طريقة السداد غير صحيحة'; end if;
 if p_payment_method='external_transfer' and nullif(trim(p_external_reference),'') is null then raise exception 'مرجع الحوالة مطلوب'; end if;
 perform 1 from public.profiles where id=p_agent_id and role='agent' for update;
 if not found then raise exception 'الوكيل غير موجود'; end if;
 select coalesce(sum(amount),0) into v_due from public.commission_dues where agent_id=p_agent_id;
 select coalesce(sum(amount),0) into v_paid from public.commission_settlements where agent_id=p_agent_id;
 if p_amount>v_due-v_paid then raise exception 'مبلغ التسوية يتجاوز مستحقات الإدارة المتراكمة'; end if;
 insert into public.commission_settlements(agent_id,amount,payment_method,external_reference,note,received_by)
 values(p_agent_id,p_amount,p_payment_method,nullif(trim(p_external_reference),''),nullif(trim(p_note),''),auth.uid()) returning * into v_row;
 insert into public.audit_log(actor_id,action,entity_type,entity_id,details)
 values(auth.uid(),'commission_settlement_received','commission_settlement',v_row.id,jsonb_build_object('agent_id',p_agent_id,'amount',p_amount,'method',p_payment_method,'reference',p_external_reference));
 return jsonb_build_object('settlement_id',v_row.id,'agent_id',p_agent_id,'paid_amount',p_amount,'outstanding_amount',v_due-v_paid-p_amount);
end $$;
revoke all on function public.record_commission_settlement(uuid,numeric,text,text,text) from public;
grant execute on function public.record_commission_settlement(uuid,numeric,text,text,text) to authenticated;

create or replace function public.set_pos_pricing_mode(
 p_pos_id uuid,p_pricing_mode text
) returns jsonb language plpgsql security definer set search_path=public,pg_temp
as $$
declare v_link_id uuid;
begin
 if not public.is_active_user() or not exists(select 1 from public.profiles where id=auth.uid() and role='agent') then
  raise exception 'الوكيل النشط فقط يستطيع تغيير نظام عمولة نقاط البيع';
 end if;
 if p_pricing_mode not in ('commission','no_commission') then raise exception 'نظام التسعير غير صحيح'; end if;
 update public.pos_agent_links set pricing_mode=p_pricing_mode
 where agent_id=auth.uid() and pos_id=p_pos_id and status='active'
 returning id into v_link_id;
 if v_link_id is null then raise exception 'نقطة البيع غير مرتبطة بك أو أن الربط غير نشط'; end if;
 insert into public.audit_log(actor_id,action,entity_type,entity_id,details)
 values(auth.uid(),'pos_pricing_mode_changed','pos_agent_link',v_link_id,jsonb_build_object('pos_id',p_pos_id,'pricing_mode',p_pricing_mode));
 return jsonb_build_object('link_id',v_link_id,'pos_id',p_pos_id,'pricing_mode',p_pricing_mode);
end $$;
revoke all on function public.set_pos_pricing_mode(uuid,text) from public;
grant execute on function public.set_pos_pricing_mode(uuid,text) to authenticated;

create or replace function public.create_sale(
  p_package_id uuid,p_quantity integer,p_customer_phone text default null,
  p_idempotency_key uuid default gen_random_uuid()
) returns jsonb language plpgsql security definer set search_path=public,pg_temp
as $$
declare
  v_pos uuid:=auth.uid(); v_role text; v_agent uuid; v_pos_wallet uuid; v_agent_wallet uuid; v_central_wallet uuid;
  v_price numeric(14,2); v_total numeric(14,2); v_rate numeric(7,4); v_commission numeric(14,2); v_net numeric(14,2);
  v_sale uuid; v_existing public.sales; v_paid_ids uuid[]; v_paid_codes text[]; v_bonus_ids uuid[]; v_bonus_codes text[];
  v_balance numeric(14,2); v_promo public.promotions; v_rules jsonb; v_tier jsonb;
  v_min integer:=1; v_reward integer:=0; v_bonus integer:=0;
begin
  if v_pos is null or not public.is_active_user() then raise exception 'يجب تسجيل الدخول بحساب نشط'; end if;
  select role into v_role from public.profiles where id=v_pos;
  if v_role<>'pos' then raise exception 'هذه العملية متاحة لنقطة البيع فقط'; end if;
  if p_quantity is null or p_quantity<1 or p_quantity>500 then raise exception 'الكمية غير صحيحة'; end if;
  if p_idempotency_key is null then raise exception 'مفتاح منع التكرار مطلوب'; end if;
  -- Serialize requests sharing a key, then bind the key to the exact sale payload.
  perform pg_advisory_xact_lock(hashtextextended(p_idempotency_key::text,0));
  select * into v_existing from public.sales where idempotency_key=p_idempotency_key;
  if found then
    if v_existing.pos_id<>v_pos then raise exception 'مفتاح العملية مستخدم لعملية بيع تخص حساباً آخر'; end if;
    if v_existing.package_id<>p_package_id or v_existing.quantity<>p_quantity
       or coalesce(v_existing.customer_phone,'')<>coalesce(nullif(trim(p_customer_phone),''),'') then
      raise exception 'مفتاح منع التكرار مرتبط ببيانات بيع مختلفة';
    end if;
    if v_existing.status<>'completed' then raise exception 'هذه العملية ملغاة أو غير مكتملة؛ لا يمكن إعادة تسليم أكوادها'; end if;
    return jsonb_build_object('sale_id',v_existing.id,'status',v_existing.status,'quantity',v_existing.quantity,
    'bonus_quantity',v_existing.bonus_quantity,'total_amount',v_existing.total_amount,'commission_rate',v_existing.commission_rate,
    'commission_amount',v_existing.commission_amount,'paid_card_codes',(select coalesce(jsonb_agg(c.code order by c.created_at,c.id),'[]'::jsonb) from public.sale_cards sc join public.cards c on c.id=sc.card_id where sc.sale_id=v_existing.id and sc.card_role='paid'),
    'bonus_card_codes',(select coalesce(jsonb_agg(c.code order by c.created_at,c.id),'[]'::jsonb) from public.sale_cards sc join public.cards c on c.id=sc.card_id where sc.sale_id=v_existing.id and sc.card_role='bonus'),'replayed',true); end if;

  select p.agent_id,case when l.pricing_mode='no_commission' then p.customer_price else p.seller_price end into v_agent,v_price from public.packages p
    join public.pos_agent_links l on l.agent_id=p.agent_id and l.pos_id=v_pos and l.status='active'
    where p.id=p_package_id and p.is_active=true and p.archived_at is null;
  if v_agent is null then raise exception 'الباقة غير متاحة أو لا يوجد ارتباط فعال مع الوكيل'; end if;
  if exists(select 1 from public.packages p join public.networks n on n.id=p.network_id where p.id=p_package_id and n.status<>'active') then raise exception 'الشبكة غير مفعلة'; end if;
  if not exists(select 1 from public.profiles where id=v_agent and role='agent' and status='active') then raise exception 'حساب الوكيل غير نشط'; end if;
  -- Serialize accruals with manual settlements for this agent.
  perform 1 from public.profiles where id=v_agent for update;

  -- يطبق عرض واحد: العرض المحدد لهذه الباقة يتقدم على العرض العام.
  select * into v_promo from public.promotions pr where pr.agent_id=v_agent and pr.is_active=true
    and (pr.package_id is null or pr.package_id=p_package_id)
    and (pr.starts_at is null or pr.starts_at<=now()) and (pr.ends_at is null or pr.ends_at>=now())
    order by (pr.package_id is not null) desc,pr.created_at desc limit 1;
  if found then
    v_rules:=coalesce(v_promo.rules,'{}'::jsonb);
    if v_promo.promotion_type in ('instant','accumulative') then
      v_min:=greatest(1,coalesce((v_rules->>'min_qty')::integer,(v_rules->>'threshold')::integer,1));
      v_reward:=least(500,greatest(0,coalesce((v_rules->>'reward_qty')::integer,(v_rules->>'free_qty')::integer,1)));
      v_bonus:=least(500,(p_quantity/v_min)*v_reward);
    elsif v_promo.promotion_type='tiered' then
      if jsonb_typeof(v_rules->'tiers')='array' then
        for v_tier in select value from jsonb_array_elements(v_rules->'tiers') loop
          if p_quantity>=greatest(1,coalesce((v_tier->>'min_qty')::integer,1))
             and least(500,greatest(0,coalesce((v_tier->>'reward_qty')::integer,0)))>=v_reward then
            v_min:=greatest(1,coalesce((v_tier->>'min_qty')::integer,1));
            v_reward:=least(500,greatest(0,coalesce((v_tier->>'reward_qty')::integer,0)));
          end if;
        end loop;
        v_bonus:=least(500,v_reward);
      else
        v_min:=greatest(1,coalesce((v_rules->>'min_qty')::integer,1));
        v_reward:=least(500,greatest(0,coalesce((v_rules->>'reward_qty')::integer,0)));
        if p_quantity>=v_min then v_bonus:=least(500,v_reward); end if;
      end if;
    end if;
  end if;

  select id into v_pos_wallet from public.wallets where owner_id=v_pos and wallet_type='pos' for update;
  select id into v_agent_wallet from public.wallets where owner_id=v_agent and wallet_type='agent' for update;
  if v_pos_wallet is null or v_agent_wallet is null then raise exception 'خزينة نقطة البيع أو الوكيل غير مهيأة'; end if;
  select coalesce(sum(amount),0) into v_balance from public.ledger_entries where wallet_id=v_pos_wallet;
  v_total:=round(v_price*p_quantity,2);
  if v_balance<v_total then raise exception 'الرصيد غير كافٍ في نقطة البيع'; end if;
  select rate into v_rate from public.commission_settings where singleton=true;
  if v_rate is null or v_rate<0 or v_rate>100 then raise exception 'إعداد نسبة عمولة الإدارة غير موجود أو غير صحيح'; end if;
  v_commission:=round(v_total*v_rate/100,2); v_net:=v_total;

  select array_agg(id order by created_at,id),array_agg(code order by created_at,id) into v_paid_ids,v_paid_codes
  from (select id,code,created_at from public.cards where agent_id=v_agent and package_id=p_package_id and status='available'
    order by created_at,id limit p_quantity for update skip locked) c;
  if coalesce(array_length(v_paid_ids,1),0)<>p_quantity then raise exception 'المخزون المدفوع غير كافٍ'; end if;
  if v_bonus>0 then
    select array_agg(id order by created_at,id),array_agg(code order by created_at,id) into v_bonus_ids,v_bonus_codes
    from (select id,code,created_at from public.cards where agent_id=v_agent and package_id=p_package_id and status='available'
      and id<>all(v_paid_ids) order by created_at,id limit v_bonus for update skip locked) c;
    if coalesce(array_length(v_bonus_ids,1),0)<>v_bonus then
      raise exception 'العرض مستحق لكن مخزون الكروت المجانية غير كافٍ؛ لم يتم تنفيذ البيع';
    end if;
  end if;

  insert into public.sales(pos_id,agent_id,package_id,quantity,unit_price,total_amount,commission_rate,commission_amount,
    agent_net_amount,customer_phone,idempotency_key,bonus_quantity,promotion_id,promotion_name_snapshot,promotion_rules_snapshot)
  values(v_pos,v_agent,p_package_id,p_quantity,v_price,v_total,v_rate,v_commission,v_net,nullif(trim(p_customer_phone),''),
    p_idempotency_key,v_bonus,case when v_bonus>0 then v_promo.id end,case when v_bonus>0 then v_promo.name end,
    case when v_bonus>0 then v_rules end) returning id into v_sale;
  update public.cards set status='sold',sale_id=v_sale,sold_at=now() where id=any(v_paid_ids);
  if v_bonus>0 then update public.cards set status='gift',sale_id=v_sale,sold_at=now() where id=any(v_bonus_ids); end if;
  insert into public.sale_cards(sale_id,card_id,card_role) select v_sale,unnest(v_paid_ids),'paid';
  if v_bonus>0 then insert into public.sale_cards(sale_id,card_id,card_role) select v_sale,unnest(v_bonus_ids),'bonus'; end if;

  insert into public.ledger_entries(wallet_id,amount,entry_type,reference_type,reference_id,idempotency_key,description,created_by)
  values (v_pos_wallet,-v_total,'sale_debit','sale',v_sale,gen_random_uuid(),'قيمة شراء كروت رقم '||v_sale,v_pos),
    (v_agent_wallet,v_net,'sale_credit','sale',v_sale,gen_random_uuid(),'صافي مستحقات بيع رقم '||v_sale,v_pos);
  if v_commission>0 then insert into public.commission_dues(agent_id,sale_id,commission_rate,amount)
    values(v_agent,v_sale,v_rate,v_commission); end if;
  insert into public.notifications(recipient_id,title,body,notification_type)
    values(v_agent,'عملية بيع جديدة','تم بيع '||p_quantity||' كرت، مع '||v_bonus||' كرت مجاني.','sale');
  if v_bonus>0 then insert into public.notifications(recipient_id,title,body,notification_type)
    values(v_pos,'تم تطبيق عرض ترويجي','استلمت '||v_bonus||' كرت مجاني ضمن عرض '||v_promo.name||'.','promotion'); end if;
  insert into public.audit_log(actor_id,action,entity_type,entity_id,details)
    values(v_pos,'sale_created','sale',v_sale,jsonb_build_object('quantity',p_quantity,'bonus_quantity',v_bonus,'total',v_total,
      'commission_rate',v_rate,'commission',v_commission,'promotion_id',v_promo.id));
  return jsonb_build_object('sale_id',v_sale,'quantity',p_quantity,'bonus_quantity',v_bonus,'total_amount',v_total,
    'commission_rate',v_rate,'commission_amount',v_commission,'agent_net_amount',v_net,
    'promotion_name',case when v_bonus>0 then v_promo.name end,
    'paid_card_codes',to_jsonb(coalesce(v_paid_codes,array[]::text[])),
    'bonus_card_codes',to_jsonb(coalesce(v_bonus_codes,array[]::text[])),
    'card_codes',to_jsonb(coalesce(v_paid_codes,array[]::text[])||coalesce(v_bonus_codes,array[]::text[])),'replayed',false);
end $$;

commit;
