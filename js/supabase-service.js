import { SUPABASE_URL, SUPABASE_ANON_KEY, isSupabaseConfigured } from './config.js';
let client = null;

const OFFLINE_DB='safinet-v2-private-cache';
const OFFLINE_STORE='workspaces';
function openOfflineDb(){return new Promise((resolve,reject)=>{if(!('indexedDB' in globalThis)){reject(new Error('IndexedDB unavailable'));return;}const req=indexedDB.open(OFFLINE_DB,1);req.onupgradeneeded=()=>{const db=req.result;if(!db.objectStoreNames.contains(OFFLINE_STORE))db.createObjectStore(OFFLINE_STORE,{keyPath:'user_id'});};req.onsuccess=()=>resolve(req.result);req.onerror=()=>reject(req.error);});}
export async function saveOfflineSnapshot(profile,workspace){if(!profile?.id||!workspace)return false;try{const db=await openOfflineDb();await new Promise((resolve,reject)=>{const tx=db.transaction(OFFLINE_STORE,'readwrite');tx.objectStore(OFFLINE_STORE).put({user_id:profile.id,profile:{id:profile.id,full_name:profile.full_name,role:profile.role,status:profile.status},workspace,saved_at:new Date().toISOString()});tx.oncomplete=resolve;tx.onerror=()=>reject(tx.error);});db.close();return true;}catch(error){console.warn('Offline cache unavailable',error);return false;}}
export async function getOfflineSnapshot(userId){if(!userId)return null;try{const db=await openOfflineDb();const result=await new Promise((resolve,reject)=>{const tx=db.transaction(OFFLINE_STORE,'readonly');const req=tx.objectStore(OFFLINE_STORE).get(userId);req.onsuccess=()=>resolve(req.result||null);req.onerror=()=>reject(req.error);});db.close();return result;}catch(error){console.warn('Offline snapshot unavailable',error);return null;}}
export async function clearOfflineSnapshot(userId){if(!userId)return;try{const db=await openOfflineDb();await new Promise((resolve,reject)=>{const tx=db.transaction(OFFLINE_STORE,'readwrite');tx.objectStore(OFFLINE_STORE).delete(userId);tx.oncomplete=resolve;tx.onerror=()=>reject(tx.error);});db.close();}catch(error){console.warn('Offline cache clear failed',error);}}

export async function getSupabase() {
  if (!isSupabaseConfigured) return null;
  if (!client) {
    const { createClient } = await import('https://esm.sh/@supabase/supabase-js@2');
    client = createClient(SUPABASE_URL, SUPABASE_ANON_KEY, { auth: { persistSession:true, autoRefreshToken:true, detectSessionInUrl:true } });
  }
  return client;
}
export async function signIn(email, password) {
  const db = await getSupabase();
  if (!db) throw new Error('لم يتم إعداد الاتصال بقاعدة البيانات بعد. استخدم الدخول التجريبي أو أكمل إعداد Supabase.');
  const { data, error } = await db.auth.signInWithPassword({ email, password });
  if (error) throw error;
  const { data: profile, error: profileError } = await db.from('profiles').select('id,full_name,role,status').eq('id', data.user.id).single();
  if (profileError) throw profileError;
  if (profile.status === 'suspended') { await db.auth.signOut(); throw new Error('الحساب موقوف. راجع الإدارة.'); }
  return { user: data.user, profile };
}
export async function getCurrentProfile() {
  const db = await getSupabase(); if (!db) return null;
  const { data:{session} } = await db.auth.getSession(); if (!session) return null;
  const { data, error } = await db.from('profiles').select('id,full_name,role,status').eq('id',session.user.id).single();
  if (error) {
    const cached=await getOfflineSnapshot(session.user.id);
    if(cached?.profile?.status==='active')return {user:session.user,profile:cached.profile,offline:true,cachedAt:cached.saved_at,workspace:cached.workspace};
    throw error;
  }
  if (data.status === 'suspended') { await db.auth.signOut(); return null; }
  return { user:session.user, profile:data, offline:false };
}
export async function signOut() { const db = await getSupabase(); if (db) await db.auth.signOut(); }
export async function rpc(name, args) { const db = await getSupabase(); if (!db) throw new Error('لا يوجد اتصال بقاعدة البيانات.'); const {data,error}=await db.rpc(name,args); if(error) throw error; return data; }
async function fetchAllRows(buildQuery,pageSize=1000){
  const rows=[];
  for(let offset=0;;offset+=pageSize){
    const {data,error}=await buildQuery().range(offset,offset+pageSize-1);
    if(error)return {data:null,error};
    const batch=data||[];rows.push(...batch);
    if(batch.length<pageSize)break;
  }
  return {data:rows,error:null};
}

export async function loadWorkspace(profile) {
  const db = await getSupabase(); if (!db) return null;
  const role = profile.role;
  const [packagesRes,salesRes,walletsRes,ledgerRes,commissionRes,depositsRes,debtsRes,closingsRes,promotionsRes,cardsRes,notificationsRes,commissionDuesRes,commissionSettlementsRes,commissionDueReversalsRes] = await Promise.all([
    db.from('packages').select('id,agent_id,network_id,name,customer_price,seller_price,is_active').eq('is_active',true).order('created_at',{ascending:false}),
    fetchAllRows(()=>db.from('sales').select('id,created_at,quantity,bonus_quantity,promotion_name_snapshot,total_amount,commission_rate,commission_amount,status,package_id,pos_id,agent_id').order('created_at',{ascending:false}).order('id',{ascending:true})),
    db.from('wallet_balances').select('id,owner_id,wallet_type,currency,balance'),
    db.from('ledger_entries').select('id,wallet_id,amount,entry_type,description,created_at').order('created_at',{ascending:false}).limit(100),
    db.from('commission_settings').select('rate').eq('singleton',true).single(),
    db.from('pos_deposits').select('id,agent_id,pos_id,amount,deposit_type,note,created_by,created_at,edit_until,reversed_at,reversal_reason,edited_at,last_edit_reason').order('created_at',{ascending:false}).limit(100),
    db.from('pos_debts').select('id,pos_id,agent_id,source_deposit_id,amount,settled_amount,reversed_at,created_at').order('created_at',{ascending:false}).limit(100),
    db.from('daily_closings').select('id,wallet_id,business_date,opening_balance,credits,debits,closing_balance,difference,created_at').order('business_date',{ascending:false}).limit(30),
    db.from('promotions').select('id,agent_id,package_id,name,promotion_type,rules,is_active,starts_at,ends_at,created_at').order('created_at',{ascending:false}).limit(100),
    role==='pos'?Promise.resolve({data:[],error:null}):db.rpc('get_inventory_summary'),
    db.from('notifications').select('id,title,body,notification_type,read_at,created_at').eq('recipient_id',profile.id).order('created_at',{ascending:false}).limit(100),
    db.from('commission_dues').select('id,agent_id,sale_id,commission_rate,amount,created_at').order('created_at',{ascending:false}).limit(500),
    db.from('commission_settlements').select('id,agent_id,amount,payment_method,external_reference,note,received_by,received_at').order('received_at',{ascending:false}).limit(500),
    db.from('commission_due_reversals').select('id,agent_id,sale_id,amount,reason,reversed_by,reversed_at').order('reversed_at',{ascending:false}).limit(500)
  ]);
  // Commission tables are introduced by migrations 010/011. Keep the existing
  // application usable before those migrations, but surface other DB errors.
  const optionalCommissionTables=[commissionDuesRes,commissionSettlementsRes,commissionDueReversalsRes];
  for(const result of optionalCommissionTables){
    if(result.error && !['42P01','PGRST205'].includes(result.error.code)) throw result.error;
    if(result.error) result.data=[];
  }
  for (const result of [packagesRes,salesRes,walletsRes,ledgerRes,commissionRes,depositsRes,debtsRes,closingsRes,promotionsRes,cardsRes,notificationsRes]) if (result.error) throw result.error;
  let audit=[];if(role==='admin'){const {data,error}=await db.from('audit_log').select('id,actor_id,action,entity_type,entity_id,details,created_at').order('created_at',{ascending:false}).limit(100);if(error)throw error;audit=data||[];}
  let pendingUsers=[];let pendingLinks=[];let pendingPosIds=[];if(role==='admin'){const [usersRes,linksRes]=await Promise.all([db.from('profiles').select('id,full_name,phone,role,city,governorate,created_at').eq('status','pending').order('created_at',{ascending:true}),db.from('pos_agent_links').select('id,agent_id,pos_id,created_at').eq('status','pending').order('created_at',{ascending:true})]);if(usersRes.error)throw usersRes.error;if(linksRes.error)throw linksRes.error;pendingUsers=usersRes.data||[];const ids=[...new Set([...(linksRes.data||[]).map(x=>x.agent_id),...(linksRes.data||[]).map(x=>x.pos_id)])];let names={};if(ids.length){const {data,error}=await db.from('profiles').select('id,full_name').in('id',ids);if(error)throw error;names=Object.fromEntries((data||[]).map(x=>[x.id,x.full_name]));}pendingLinks=(linksRes.data||[]).map(x=>({...x,agent_name:names[x.agent_id],pos_name:names[x.pos_id]}));}
  let networks=[];if(role!=='pos'){ const {data,error}=await db.from('networks').select('id,owner_id,name,governorate,city,district,address,status').order('created_at',{ascending:false});if(error)throw error;networks=data||[];}
  let points=[]; let agents=[];
  if (role==='admin') {
    const {data,error}=await db.from('profiles').select('id,full_name,phone,city,governorate,district,address,status,role').in('role',['agent','pos']);
    if(error) throw error;
    const balances=walletsRes.data;
    const {data:activeLinks,error:activeLinksError}=await db.from('pos_agent_links').select('agent_id,pos_id,pricing_mode').eq('status','active');
    if(activeLinksError) throw activeLinksError;
    const salesByAgent=new Map();for(const sale of (salesRes.data||[])){const current=salesByAgent.get(sale.agent_id)||0;salesByAgent.set(sale.agent_id,current+Number(sale.total_amount||0));}
    agents=data.filter(x=>x.role==='agent').map(x=>({id:x.id,name:x.full_name,phone:x.phone||'',city:x.city||'',balance:Number(balances.find(w=>w.owner_id===x.id)?.balance||0),status:x.status==='active'?'active':'suspended',sales:salesByAgent.get(x.id)||0}));
    const activeByPos=new Map((activeLinks||[]).map(link=>[link.pos_id,link]));
    points=data.filter(x=>x.role==='pos').map(x=>{const link=activeByPos.get(x.id);return {id:x.id,name:x.full_name,phone:x.phone||'',city:x.city||'',governorate:x.governorate||'',district:x.district||'',address:x.address||'',agent_id:link?.agent_id||null,balance:Number(balances.find(w=>w.owner_id===x.id)?.balance||0),status:x.status!=='active'?'suspended':link?'linked':'unlinked',pricing_mode:link?.pricing_mode||'commission'};});
  } else if (role==='agent') {
    const {data:links,error:linkError}=await db.from('pos_agent_links').select('pos_id,pricing_mode').eq('agent_id',profile.id).eq('status','active');
    if(linkError) throw linkError;
    const ids=(links||[]).map(x=>x.pos_id);
    if(ids.length){const {data,error}=await db.from('profiles').select('id,full_name,phone,city,governorate,district,address').in('id',ids);if(error)throw error;points=data.map(x=>({id:x.id,name:x.full_name,phone:x.phone||'',city:x.city||'',governorate:x.governorate||'',district:x.district||'',address:x.address||'',agent_id:profile.id,balance:Number(walletsRes.data.find(w=>w.owner_id===x.id)?.balance||0),status:'linked',pricing_mode:(links||[]).find(l=>l.pos_id===x.id)?.pricing_mode||'commission'}));}
  }
  if(role==='pos'){
    const {data:activeLinks,error:activeLinkError}=await db.from('pos_agent_links').select('agent_id,pricing_mode').eq('pos_id',profile.id).eq('status','active');
    if(activeLinkError) throw activeLinkError;
    const agentIds=[...new Set((activeLinks||[]).map(x=>x.agent_id).filter(Boolean))];
    if(agentIds.length){
      const {data:linkedProfiles,error:profilesError}=await db.from('profiles').select('id,full_name,phone,city,status').in('id',agentIds).eq('status','active');
      if(profilesError) throw profilesError;
      agents=(linkedProfiles||[]).map(x=>({id:x.id,name:x.full_name,phone:x.phone||'',city:x.city||'',status:'active'}));
    }
    const activeAgentIds=new Set(agents.map(a=>a.id));
    const modeByAgent=new Map((activeLinks||[]).map(x=>[x.agent_id,x.pricing_mode||'commission']));
    packagesRes.data=packagesRes.data.filter(pkg=>activeAgentIds.has(pkg.agent_id));
    for(const pkg of packagesRes.data){if(modeByAgent.get(pkg.agent_id)==='no_commission')pkg.seller_price=Number(pkg.customer_price);}
  }
  const packageMap=new Map(packagesRes.data.map(x=>[x.id,x.name]));
  const pointMap=new Map(points.map(x=>[x.id,x.name]));
  const agentMap=new Map(agents.map(x=>[x.id,x.name]));
  const sales=salesRes.data.map(x=>({id:x.id.slice(0,8).toUpperCase(),raw_id:x.id,date:x.created_at,package:packageMap.get(x.package_id)||'باقة',qty:x.quantity,bonus_qty:Number(x.bonus_quantity||0),promotion_name:x.promotion_name_snapshot||null,total:Number(x.total_amount),commission_rate:Number(x.commission_rate),commission:Number(x.commission_amount),status:x.status,seller:role==='pos'?(agentMap.get(x.agent_id)||'وكيل'):pointMap.get(x.pos_id)||'نقطة بيع'}));
  const ledger=ledgerRes.data.map(x=>({id:x.id,date:x.created_at,description:x.description,type:x.entry_type,amount:Number(x.amount)}));
  const cardCounts=new Map();for(const c of (cardsRes.data||[])){const k=c.package_id;const v=cardCounts.get(k)||{available:0,sold:0,gift:0,reserved:0,void:0};if(c.status in v)v[c.status]+=Number(c.quantity||0);cardCounts.set(k,v);}
  const packages=packagesRes.data.map(x=>({id:x.id,agent_id:x.agent_id,name:x.name,network_id:x.network_id,customer_price:Number(x.customer_price),seller_price:Number(x.seller_price),available:cardCounts.get(x.id)?.available||0,active:x.is_active}));
  return { role, networks, packages, sales, points, agents, ledger, wallets:walletsRes.data, deposits:depositsRes.data||[], debts:debtsRes.data||[], closings:closingsRes.data||[], promotions:promotionsRes.data||[], inventory:[...cardCounts.entries()].map(([package_id,v])=>({package_id,...v})), commissionRate:Number(commissionRes.data.rate), commissionDues:commissionDuesRes.data||[], commissionSettlements:commissionSettlementsRes.data||[], commissionDueReversals:commissionDueReversalsRes.data||[], notifications:notificationsRes.data||[], audit, pendingUsers, pendingLinks, pendingPosIds };
}

export async function signUp(payload) {
  const db = await getSupabase();
  if (!db) throw new Error('إعداد Supabase مطلوب لإنشاء حساب حقيقي.');
  const { data, error } = await db.auth.signUp({ email:payload.email, password:payload.password, options:{ data:{ full_name:payload.full_name, phone:payload.phone, role:payload.role, city:payload.city, governorate:payload.governorate, district:payload.district, address:payload.address } } });
  if (error) throw error;
  return data;
}
