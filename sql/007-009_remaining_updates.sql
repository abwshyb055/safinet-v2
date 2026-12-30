-- ============================================================
-- FILE: 007_security_financial_fixes.sql
-- ============================================================

-- SafiNet v2 — المرحلة 13: مراجعة أمان مالي وتصحيح تسوية المديونية
-- ترحيل إضافي: لا يحذف السجلات، ويصحح القيود الجديدة فقط.
begin;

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
  select * into v_existing from public.sales where idempotency_key=p_idempotency_key;
  if found then
    if v_existing.pos_id<>v_pos then raise exception 'مفتاح العملية مستخدم لعملية بيع تخص حساباً آخر'; end if;
    return jsonb_build_object('sale_id',v_existing.id,'status',v_existing.status,'quantity',v_existing.quantity,
    'bonus_quantity',v_existing.bonus_quantity,'total_amount',v_existing.total_amount,'commission_rate',v_existing.commission_rate,
    'commission_amount',v_existing.commission_amount,'replayed',true); end if;

  select p.agent_id,p.seller_price into v_agent,v_price from public.packages p
    join public.pos_agent_links l on l.agent_id=p.agent_id and l.pos_id=v_pos and l.status='active'
    where p.id=p_package_id and p.is_active=true and p.archived_at is null;
  if v_agent is null then raise exception 'الباقة غير متاحة أو لا يوجد ارتباط فعال مع الوكيل'; end if;
  if exists(select 1 from public.packages p join public.networks n on n.id=p.network_id where p.id=p_package_id and n.status<>'active') then raise exception 'الشبكة غير مفعلة'; end if;
  if not exists(select 1 from public.profiles where id=v_agent and role='agent' and status='active') then raise exception 'حساب الوكيل غير نشط'; end if;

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
  select id into v_central_wallet from public.wallets where wallet_type='central' and owner_id is null for update;
  if v_pos_wallet is null or v_agent_wallet is null or v_central_wallet is null then raise exception 'إحدى الخزائن غير مهيأة'; end if;
  select coalesce(sum(amount),0) into v_balance from public.ledger_entries where wallet_id=v_pos_wallet;
  v_total:=round(v_price*p_quantity,2);
  if v_balance<v_total then raise exception 'الرصيد غير كافٍ في نقطة البيع'; end if;
  select rate into v_rate from public.commission_settings where singleton=true;
  v_commission:=round(v_total*v_rate/100,2); v_net:=v_total-v_commission;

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
  if v_commission>0 then insert into public.ledger_entries(wallet_id,amount,entry_type,reference_type,reference_id,idempotency_key,description,created_by)
    values(v_central_wallet,v_commission,'commission','sale',v_sale,gen_random_uuid(),'عمولة إدارة بيع رقم '||v_sale,v_pos); end if;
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

create or replace function public.settle_pos_debt(
  p_debt_id uuid,p_amount numeric,p_idempotency_key uuid default gen_random_uuid()
) returns uuid language plpgsql security definer set search_path=public,pg_temp
as $$
declare v_debt public.pos_debts; v_agent_wallet uuid; v_pos_wallet uuid; v_agent_entry uuid; v_pos_entry uuid; v_entry uuid; v_remaining numeric;
begin
  if not public.is_active_user() or not exists(select 1 from public.profiles where id=auth.uid() and role='agent') then
    raise exception 'الوكيل النشط فقط يستطيع تسوية المديونية';
  end if;
  select id into v_entry from public.ledger_entries where idempotency_key=p_idempotency_key;
  if v_entry is not null then return v_entry; end if;
  select * into v_debt from public.pos_debts where id=p_debt_id for update;
  if not found or v_debt.agent_id<>auth.uid() or v_debt.reversed_at is not null then raise exception 'المديونية غير متاحة'; end if;
  v_remaining:=v_debt.amount-v_debt.settled_amount;
  if p_amount is null or p_amount<=0 or p_amount>v_remaining then raise exception 'مبلغ التسوية غير صحيح'; end if;
  -- اقفل خزينة نقطة البيع أولاً ثم خزينة الوكيل، بنفس ترتيب عملية البيع.
  select id into v_pos_wallet from public.wallets where owner_id=v_debt.pos_id and wallet_type='pos' for update;
  select id into v_agent_wallet from public.wallets where owner_id=v_debt.agent_id and wallet_type='agent' for update;
  if v_pos_wallet is null or v_agent_wallet is null then raise exception 'خزينة نقطة البيع أو الوكيل غير مهيأة'; end if;
  if (select coalesce(sum(amount),0) from public.ledger_entries where wallet_id=v_pos_wallet)<p_amount then
    raise exception 'رصيد نقطة البيع غير كافٍ لتسوية المديونية';
  end if;
  insert into public.ledger_entries(wallet_id,amount,entry_type,reference_type,reference_id,idempotency_key,description,created_by)
  values(v_pos_wallet,-p_amount,'debt_settlement','pos_debt',p_debt_id,p_idempotency_key,
    'خصم تسوية مديونية من رصيد نقطة البيع',auth.uid()) returning id into v_pos_entry;
  insert into public.ledger_entries(wallet_id,amount,entry_type,reference_type,reference_id,idempotency_key,description,created_by)
  values(v_agent_wallet,p_amount,'debt_settlement','pos_debt',p_debt_id,gen_random_uuid(),
    'تحصيل تسوية مديونية من نقطة بيع',auth.uid()) returning id into v_agent_entry;
  update public.pos_debts set settled_amount=settled_amount+p_amount where id=p_debt_id;
  insert into public.audit_log(actor_id,action,entity_type,entity_id,details)
  values(auth.uid(),'pos_debt_settled','pos_debt',p_debt_id,jsonb_build_object('amount',p_amount));
  return v_pos_entry;
end $$;
-- منح صلاحيات الواجهة التي كانت تنقصها رغم وجود سياسات RLS.
-- العروض: سياسات المرحلة 003 تقصر الإدراج والتحديث على الوكيل المالك.
grant insert, update on public.promotions to authenticated;
-- الإشعارات: السماح بتغيير read_at فقط، مع سياسة notifications_update_own.
grant update (read_at) on public.notifications to authenticated;

revoke all on function public.settle_pos_debt(uuid,numeric,uuid) from public;
grant execute on function public.settle_pos_debt(uuid,numeric,uuid) to authenticated;

commit;


-- ============================================================
-- FILE: 008_idempotent_debt_settlement.sql
-- ============================================================

-- SafiNet v2 — المرحلة 14: منع تكرار تسوية المديونية والتحقق من ملكية مفتاح العملية
-- Migration additive: لا يحذف أو يغيّر القيود المالية السابقة.
begin;

create or replace function public.settle_pos_debt(
  p_debt_id uuid,
  p_amount numeric,
  p_idempotency_key uuid default gen_random_uuid()
) returns uuid
language plpgsql security definer set search_path=public,pg_temp
as $$
declare
  v_debt public.pos_debts;
  v_pos_wallet uuid;
  v_agent_wallet uuid;
  v_pos_entry uuid;
  v_agent_entry uuid;
  v_existing record;
  v_amount numeric(14,2);
  v_remaining numeric(14,2);
  v_pos_balance numeric(14,2);
begin
  if auth.uid() is null or not public.is_active_user()
     or not exists(select 1 from public.profiles where id=auth.uid() and role='agent') then
    raise exception 'الوكيل النشط فقط يستطيع تسوية المديونية';
  end if;
  if p_idempotency_key is null then
    raise exception 'مفتاح منع التكرار مطلوب';
  end if;
  if p_amount is null or p_amount<=0 then
    raise exception 'مبلغ التسوية غير صحيح';
  end if;
  v_amount:=round(p_amount,2);
  if v_amount<=0 or p_amount<>v_amount then
    raise exception 'مبلغ التسوية يجب أن يكون موجباً وبحد أقصى منزلتين عشريتين';
  end if;

  -- قفل حسب المفتاح يمنع تنفيذ طلبين متزامنين بالمفتاح نفسه.
  perform pg_advisory_xact_lock(hashtextextended(p_idempotency_key::text,0));

  -- إعادة المحاولة لا تعيد إلا قيد الخصم المطابق لنفس الوكيل والمديونية والمبلغ.
  select le.id,le.reference_type,le.reference_id,le.amount,w.owner_id,w.wallet_type
    into v_existing
  from public.ledger_entries le
  join public.wallets w on w.id=le.wallet_id
  where le.idempotency_key=p_idempotency_key;
  if found then
    if v_existing.reference_type='pos_debt'
       and v_existing.reference_id=p_debt_id
       and v_existing.owner_id=auth.uid()
       and v_existing.wallet_type='pos'
       and v_existing.amount=-v_amount then
      return v_existing.id;
    end if;
    raise exception 'مفتاح منع التكرار مستخدم في عملية أخرى';
  end if;

  select * into v_debt from public.pos_debts where id=p_debt_id for update;
  if not found or v_debt.agent_id<>auth.uid() or v_debt.reversed_at is not null then
    raise exception 'المديونية غير متاحة لهذا الوكيل';
  end if;
  v_remaining:=round(v_debt.amount-v_debt.settled_amount,2);
  if v_amount>v_remaining then
    raise exception 'مبلغ التسوية يتجاوز المبلغ المتبقي';
  end if;

  -- ترتيب الأقفال موحد مع البيع: محفظة نقطة البيع ثم محفظة الوكيل.
  select id into v_pos_wallet from public.wallets
    where owner_id=v_debt.pos_id and wallet_type='pos' for update;
  select id into v_agent_wallet from public.wallets
    where owner_id=v_debt.agent_id and wallet_type='agent' for update;
  if v_pos_wallet is null or v_agent_wallet is null then
    raise exception 'خزينة نقطة البيع أو الوكيل غير مهيأة';
  end if;

  select coalesce(sum(amount),0)::numeric(14,2) into v_pos_balance
    from public.ledger_entries where wallet_id=v_pos_wallet;
  if v_pos_balance<v_amount then
    raise exception 'رصيد نقطة البيع غير كافٍ لتسوية المديونية';
  end if;

  insert into public.ledger_entries(
    wallet_id,amount,entry_type,reference_type,reference_id,idempotency_key,description,created_by
  ) values(
    v_pos_wallet,-v_amount,'debt_settlement','pos_debt',p_debt_id,p_idempotency_key,
    'خصم تسوية مديونية من رصيد نقطة البيع',auth.uid()
  ) returning id into v_pos_entry;

  insert into public.ledger_entries(
    wallet_id,amount,entry_type,reference_type,reference_id,idempotency_key,description,created_by
  ) values(
    v_agent_wallet,v_amount,'debt_settlement','pos_debt',p_debt_id,gen_random_uuid(),
    'تحصيل تسوية مديونية من نقطة بيع',auth.uid()
  ) returning id into v_agent_entry;

  update public.pos_debts
    set settled_amount=settled_amount+v_amount
    where id=p_debt_id;

  insert into public.audit_log(actor_id,action,entity_type,entity_id,details)
  values(auth.uid(),'pos_debt_settled','pos_debt',p_debt_id,
    jsonb_build_object('amount',v_amount,'pos_ledger_entry',v_pos_entry,'agent_ledger_entry',v_agent_entry));

  return v_pos_entry;
end $$;

revoke all on function public.settle_pos_debt(uuid,numeric,uuid) from public;
grant execute on function public.settle_pos_debt(uuid,numeric,uuid) to authenticated;

commit;


-- ============================================================
-- FILE: 009_sale_idempotency_payload_lock.sql
-- ============================================================

-- SafiNet v2 — المرحلة 16: ربط مفتاح البيع بالطلب ومنع سباق الطلبات المتزامنة
-- Migration additive: لا يحذف المبيعات أو القيود السابقة.
begin;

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
    return jsonb_build_object('sale_id',v_existing.id,'status',v_existing.status,'quantity',v_existing.quantity,
    'bonus_quantity',v_existing.bonus_quantity,'total_amount',v_existing.total_amount,'commission_rate',v_existing.commission_rate,
    'commission_amount',v_existing.commission_amount,'replayed',true); end if;

  select p.agent_id,p.seller_price into v_agent,v_price from public.packages p
    join public.pos_agent_links l on l.agent_id=p.agent_id and l.pos_id=v_pos and l.status='active'
    where p.id=p_package_id and p.is_active=true and p.archived_at is null;
  if v_agent is null then raise exception 'الباقة غير متاحة أو لا يوجد ارتباط فعال مع الوكيل'; end if;
  if exists(select 1 from public.packages p join public.networks n on n.id=p.network_id where p.id=p_package_id and n.status<>'active') then raise exception 'الشبكة غير مفعلة'; end if;
  if not exists(select 1 from public.profiles where id=v_agent and role='agent' and status='active') then raise exception 'حساب الوكيل غير نشط'; end if;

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
  select id into v_central_wallet from public.wallets where wallet_type='central' and owner_id is null for update;
  if v_pos_wallet is null or v_agent_wallet is null or v_central_wallet is null then raise exception 'إحدى الخزائن غير مهيأة'; end if;
  select coalesce(sum(amount),0) into v_balance from public.ledger_entries where wallet_id=v_pos_wallet;
  v_total:=round(v_price*p_quantity,2);
  if v_balance<v_total then raise exception 'الرصيد غير كافٍ في نقطة البيع'; end if;
  select rate into v_rate from public.commission_settings where singleton=true;
  v_commission:=round(v_total*v_rate/100,2); v_net:=v_total-v_commission;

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
  if v_commission>0 then insert into public.ledger_entries(wallet_id,amount,entry_type,reference_type,reference_id,idempotency_key,description,created_by)
    values(v_central_wallet,v_commission,'commission','sale',v_sale,gen_random_uuid(),'عمولة إدارة بيع رقم '||v_sale,v_pos); end if;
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
