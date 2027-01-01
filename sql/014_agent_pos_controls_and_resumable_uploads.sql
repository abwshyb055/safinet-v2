-- SafiNet v2 — 014: agent-controlled POS links and resumable card uploads.
-- Additive migration. Test on a disposable Supabase project before any production use.
begin;

-- Keep the relationship row and its history. 'ended' disables this agent/POS link;
-- reactivation changes the same row back to 'active'.
create or replace function public.set_pos_link_enabled(
  p_link_id uuid,
  p_enabled boolean,
  p_reason text
) returns public.pos_agent_links
language plpgsql
security definer
set search_path=public,pg_temp
as $$
declare
  v_link public.pos_agent_links;
  v_result public.pos_agent_links;
  v_reason text:=nullif(trim(p_reason),'');
begin
  if auth.uid() is null or not public.is_active_user()
     or not exists(select 1 from public.profiles where id=auth.uid() and role='agent') then
    raise exception 'الوكيل النشط فقط يستطيع تغيير حالة نقطة البيع';
  end if;
  if p_link_id is null or p_enabled is null or v_reason is null then
    raise exception 'يجب تحديد نقطة البيع والحالة وسبب التغيير';
  end if;
  select * into v_link from public.pos_agent_links
    where id=p_link_id and agent_id=auth.uid() for update;
  if not found then raise exception 'نقطة البيع غير مرتبطة بهذا الوكيل'; end if;
  if v_link.status not in ('active','ended') then
    raise exception 'لا يمكن تغيير حالة طلب ربط غير معتمد';
  end if;
  if p_enabled and v_link.status='ended' then
    if exists(select 1 from public.pos_agent_links
      where agent_id=auth.uid() and pos_id=v_link.pos_id and status='active' and id<>v_link.id) then
      raise exception 'يوجد ارتباط فعال آخر لنقطة البيع';
    end if;
    update public.pos_agent_links set status='active',ended_at=null
      where id=v_link.id returning * into v_result;
  elsif not p_enabled and v_link.status='active' then
    update public.pos_agent_links set status='ended',ended_at=now()
      where id=v_link.id returning * into v_result;
  else
    v_result:=v_link;
  end if;
  insert into public.audit_log(actor_id,action,entity_type,entity_id,details)
  values(auth.uid(),case when p_enabled then 'pos_link_enabled' else 'pos_link_disabled' end,
    'pos_agent_link',v_link.id,jsonb_build_object('pos_id',v_link.pos_id,'enabled',p_enabled,'reason',v_reason));
  insert into public.notifications(recipient_id,title,body,notification_type)
  values(v_link.pos_id,case when p_enabled then 'إعادة تفعيل الربط' else 'تعطيل الربط' end,
    case when p_enabled then 'أعاد الوكيل تفعيل ارتباط نقطة البيع.' else 'عطّل الوكيل ارتباط نقطة البيع. لن تتمكن من الشراء من هذا الوكيل حتى إعادة التفعيل.' end,
    'account');
  return v_result;
end;
$$;
revoke all on function public.set_pos_link_enabled(uuid,boolean,text) from public,anon;
grant execute on function public.set_pos_link_enabled(uuid,boolean,text) to authenticated;

-- Staged upload metadata. Existing historical batches are treated as completed.
alter table public.card_upload_batches
  add column if not exists status text not null default 'completed',
  add column if not exists processed_count integer not null default 0,
  add column if not exists completed_at timestamptz,
  add column if not exists cancelled_at timestamptz,
  add column if not exists last_error text;

alter table public.card_upload_batches
  drop constraint if exists card_upload_batches_status_check;
alter table public.card_upload_batches
  add constraint card_upload_batches_status_check
  check(status in ('queued','processing','paused','completed','cancelled','failed'));

create table if not exists public.card_upload_batch_items (
  id bigint generated always as identity primary key,
  batch_id uuid not null references public.card_upload_batches(id) on delete restrict,
  code text not null,
  status text not null default 'pending' check(status in ('pending','imported','duplicate')),
  created_at timestamptz not null default now(),
  processed_at timestamptz,
  unique(batch_id,code)
);
create index if not exists card_upload_batch_items_pending_idx
  on public.card_upload_batch_items(batch_id,id) where status='pending';
alter table public.card_upload_batch_items enable row level security;
revoke all on public.card_upload_batch_items from anon,authenticated;

create or replace function public.start_card_upload_batch(
  p_package_id uuid,p_codes text[],p_source_name text default null
) returns jsonb
language plpgsql security definer set search_path=public,pg_temp
as $$
declare
  v_agent uuid:=auth.uid(); v_batch uuid; v_total integer; v_unique integer; v_duplicates integer;
begin
  if v_agent is null or not public.is_active_user()
     or not exists(select 1 from public.profiles where id=v_agent and role='agent') then
    raise exception 'الوكيل النشط فقط يستطيع رفع الكروت';
  end if;
  if p_package_id is null or not exists(select 1 from public.packages
    where id=p_package_id and agent_id=v_agent and is_active and archived_at is null) then
    raise exception 'الباقة غير متاحة لهذا الوكيل';
  end if;
  if p_codes is null then raise exception 'لم يتم إدخال أي كروت'; end if;
  select count(*) into v_total from unnest(p_codes) x(code) where nullif(trim(code),'') is not null;
  if v_total<1 or v_total>100000 then raise exception 'عدد الكروت يجب أن يكون بين 1 و100000'; end if;
  select count(distinct trim(code)) into v_unique from unnest(p_codes) x(code) where nullif(trim(code),'') is not null;
  v_duplicates:=v_total-v_unique;
  insert into public.card_upload_batches(agent_id,package_id,source_name,total_count,accepted_count,duplicate_count,created_by,status,processed_count)
  values(v_agent,p_package_id,left(coalesce(p_source_name,'إدخال يدوي'),180),v_total,0,v_duplicates,v_agent,'queued',0)
  returning id into v_batch;
  insert into public.card_upload_batch_items(batch_id,code)
  select v_batch,trim(code) from unnest(p_codes) x(code)
  where nullif(trim(code),'') is not null
  group by trim(code)
  on conflict(batch_id,code) do nothing;
  return jsonb_build_object('batch_id',v_batch,'total',v_total,'unique_count',v_unique,
    'duplicates_in_upload',v_duplicates,'status','queued');
end;
$$;
revoke all on function public.start_card_upload_batch(uuid,text[],text) from public,anon;
grant execute on function public.start_card_upload_batch(uuid,text[],text) to authenticated;

create or replace function public.process_card_upload_batch(p_batch_id uuid,p_limit integer default 250)
returns jsonb
language plpgsql security definer set search_path=public,pg_temp
as $$
declare
  v_agent uuid:=auth.uid(); v_batch public.card_upload_batches; v_item record;
  v_added integer:=0; v_dups integer:=0; v_count integer:=0; v_pending integer;
begin
  if v_agent is null or not public.is_active_user()
     or not exists(select 1 from public.profiles where id=v_agent and role='agent') then
    raise exception 'الوكيل النشط فقط يستطيع معالجة دفعة الرفع';
  end if;
  if p_limit is null or p_limit<1 or p_limit>500 then raise exception 'حجم الدفعة يجب أن يكون بين 1 و500'; end if;
  select * into v_batch from public.card_upload_batches
    where id=p_batch_id and agent_id=v_agent for update;
  if not found then raise exception 'دفعة الرفع غير موجودة'; end if;
  if v_batch.status not in ('queued','processing') then
    raise exception 'دفعة الرفع ليست في حالة تسمح بالمعالجة';
  end if;
  update public.card_upload_batches set status='processing',last_error=null where id=p_batch_id;
  for v_item in
    select id,code from public.card_upload_batch_items
    where batch_id=p_batch_id and status='pending'
    order by id for update skip locked limit p_limit
  loop
    insert into public.cards(agent_id,package_id,code,batch_id)
    values(v_agent,v_batch.package_id,v_item.code,p_batch_id)
    on conflict(agent_id,package_id,code) do nothing;
    if found then
      v_added:=v_added+1;
      update public.card_upload_batch_items set status='imported',processed_at=now() where id=v_item.id;
    else
      v_dups:=v_dups+1;
      update public.card_upload_batch_items set status='duplicate',processed_at=now() where id=v_item.id;
    end if;
    v_count:=v_count+1;
  end loop;
  update public.card_upload_batches
    set accepted_count=accepted_count+v_added,
        duplicate_count=duplicate_count+v_dups,
        processed_count=processed_count+v_count
    where id=p_batch_id;
  select count(*) into v_pending from public.card_upload_batch_items
    where batch_id=p_batch_id and status='pending';
  if v_pending=0 then
    update public.card_upload_batches set status='completed',completed_at=now() where id=p_batch_id;
  end if;
  insert into public.audit_log(actor_id,action,entity_type,entity_id,details)
  values(v_agent,'cards_upload_batch_progress','card_upload_batch',p_batch_id,
    jsonb_build_object('processed',v_count,'accepted',v_added,'duplicates',v_dups,'pending',v_pending));
  return jsonb_build_object('batch_id',p_batch_id,'processed',v_count,'accepted',v_added,
    'duplicates',v_dups,'pending',v_pending,'status',case when v_pending=0 then 'completed' else 'processing' end);
end;
$$;
revoke all on function public.process_card_upload_batch(uuid,integer) from public,anon;
grant execute on function public.process_card_upload_batch(uuid,integer) to authenticated;

create or replace function public.pause_card_upload_batch(p_batch_id uuid,p_reason text)
returns jsonb
language plpgsql security definer set search_path=public,pg_temp
as $$
declare v_batch public.card_upload_batches;
begin
  if auth.uid() is null or not public.is_active_user() then raise exception 'يجب تسجيل الدخول بحساب نشط'; end if;
  if nullif(trim(p_reason),'') is null then raise exception 'سبب الإيقاف مطلوب'; end if;
  update public.card_upload_batches set status='paused',last_error=left(trim(p_reason),300)
  where id=p_batch_id and agent_id=auth.uid() and status in ('queued','processing')
  returning * into v_batch;
  if not found then raise exception 'لا يمكن إيقاف هذه الدفعة'; end if;
  insert into public.audit_log(actor_id,action,entity_type,entity_id,details)
  values(auth.uid(),'cards_upload_paused','card_upload_batch',p_batch_id,jsonb_build_object('reason',trim(p_reason)));
  return jsonb_build_object('batch_id',p_batch_id,'status',v_batch.status,'processed',v_batch.processed_count);
end;
$$;
revoke all on function public.pause_card_upload_batch(uuid,text) from public,anon;
grant execute on function public.pause_card_upload_batch(uuid,text) to authenticated;

create or replace function public.resume_card_upload_batch(p_batch_id uuid)
returns jsonb
language plpgsql security definer set search_path=public,pg_temp
as $$
declare v_batch public.card_upload_batches;
begin
  if auth.uid() is null or not public.is_active_user()
     or not exists(select 1 from public.profiles where id=auth.uid() and role='agent') then
    raise exception 'الوكيل النشط فقط يستطيع استكمال رفع الكروت';
  end if;
  update public.card_upload_batches set status='queued',last_error=null
  where id=p_batch_id and agent_id=auth.uid() and status='paused'
  returning * into v_batch;
  if not found then raise exception 'دفعة الرفع ليست متوقفة مؤقتاً'; end if;
  insert into public.audit_log(actor_id,action,entity_type,entity_id,details)
  values(auth.uid(),'cards_upload_resumed','card_upload_batch',p_batch_id,'{}'::jsonb);
  return jsonb_build_object('batch_id',p_batch_id,'status',v_batch.status,'processed',v_batch.processed_count);
end;
$$;
revoke all on function public.resume_card_upload_batch(uuid) from public,anon;
grant execute on function public.resume_card_upload_batch(uuid) to authenticated;

create or replace function public.cancel_card_upload_batch(p_batch_id uuid,p_reason text)
returns jsonb
language plpgsql security definer set search_path=public,pg_temp
as $$
declare v_batch public.card_upload_batches; v_used integer; v_voided integer;
begin
  if auth.uid() is null or not public.is_active_user()
     or not exists(select 1 from public.profiles where id=auth.uid() and role='agent') then
    raise exception 'الوكيل النشط فقط يستطيع إلغاء دفعة الرفع';
  end if;
  if nullif(trim(p_reason),'') is null then raise exception 'سبب الإلغاء مطلوب'; end if;
  select * into v_batch from public.card_upload_batches
    where id=p_batch_id and agent_id=auth.uid() for update;
  if not found or v_batch.status not in ('queued','processing','paused','completed') then
    raise exception 'دفعة الرفع غير قابلة للإلغاء';
  end if;
  select count(*) into v_used from public.cards
    where batch_id=p_batch_id and status in ('sold','gift','reserved');
  if v_used>0 then raise exception 'تحتوي الدفعة على كروت مستخدمة أو محجوزة؛ لا يمكن التراجع عنها آلياً'; end if;
  update public.cards set status='void' where batch_id=p_batch_id and status='available';
  get diagnostics v_voided=row_count;
  update public.card_upload_batches set status='cancelled',cancelled_at=now(),
    last_error=left(trim(p_reason),300) where id=p_batch_id;
  insert into public.audit_log(actor_id,action,entity_type,entity_id,details)
  values(auth.uid(),'cards_upload_cancelled','card_upload_batch',p_batch_id,
    jsonb_build_object('reason',trim(p_reason),'voided_cards',v_voided));
  return jsonb_build_object('batch_id',p_batch_id,'status','cancelled','voided_cards',v_voided);
end;
$$;
revoke all on function public.cancel_card_upload_batch(uuid,text) from public,anon;
grant execute on function public.cancel_card_upload_batch(uuid,text) to authenticated;

commit;
