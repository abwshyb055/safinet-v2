import { SUPABASE_URL, SUPABASE_ANON_KEY, APP_CONFIG, isSupabaseConfigured } from './config.js';

const $ = id => document.getElementById(id);
const esc = s => String(s ?? '').replace(/[&<>"']/g, c => ({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]));
const toEn = s => String(s||'').replace(/[٠-٩]/g, d => String('٠١٢٣٤٥٦٧٨٩'.indexOf(d))).replace(/[۰-۹]/g, d => String('۰۱۲۳۴۵۶۷۸۹'.indexOf(d)));
const normPhone = s => {
  let d = toEn(s).replace(/\D/g, '');
  if (d.startsWith('00967')) d = d.slice(5);
  else if (d.startsWith('967') && d.length > 9) d = d.slice(3);
  if (d.length === 10 && d[0] === '0') d = d.slice(1);
  return d;
};
const money = n => new Intl.NumberFormat('ar-YE', { maximumFractionDigits: 2 }).format(Number(n||0)) + ' ر.ي';
const dateText = v => { try { return new Intl.DateTimeFormat('ar-YE', { dateStyle: 'medium', timeStyle: 'short' }).format(new Date(v)); } catch(e) { return ''; } };

let toastT = null;
function toast(m, bg) {
  const e = $('toast'); if (!e) return;
  e.textContent = m; e.style.background = bg || '#087fc2'; e.style.color = '#fff';
  e.style.display = 'block'; clearTimeout(toastT);
  toastT = setTimeout(() => { e.style.display = 'none'; }, 4500);
}
function errBox(m) { toast(m, '#c62828'); }
function openM(id) { $(id).style.display = 'flex'; }
function closeM(id) { $(id).style.display = 'none'; }
function togglePass(id, btn) { const el = $(id); el.type = (el.type === 'password' ? 'text' : 'password'); btn.textContent = (el.type === 'password' ? '👁️' : '🙈'); }
function online() { return navigator.onLine; }

let sb = null;
async function getSB() {
  if (!isSupabaseConfigured) return null;
  if (!sb) {
    const { createClient } = await import('https://esm.sh/@supabase/supabase-js@2');
    sb = createClient(SUPABASE_URL, SUPABASE_ANON_KEY, { auth: { persistSession: true, autoRefreshToken: true, detectSessionInUrl: true } });
  }
  return sb;
}
async function rpc(name, args) {
  const c = await getSB(); if (!c) throw new Error('لا يوجد اتصال بقاعدة البيانات');
  const { data, error } = await c.rpc(name, args); if (error) throw error; return data;
}

const S = {
  user: null, profile: null, role: null, mode: 'demo',
  data: { packages: [], sales: [], wallets: [], ledger: [], agents: [], points: [], posCatalog: [], promotions: [], deposits: [], debts: [], notifications: [], pendingUsers: [], pendingLinks: [], uploads: [], commissionRate: 5, linkedSellers: [], incomingRequests: [], agentSales: [], agentWalletBalance: 0, wallet: null, sPosCatalog: [], sPosWallet: 0, sSelectedPkg: null, sSelling: false, sSendMode: localStorage.getItem('safinet.sendmode') || 'whatsapp', stmtSid: null, stmtData: null }
};

const SCREENS = ['loginScreen', 'resetScreen', 'registerScreen', 'pendingScreen', 'ownerScreen', 'agentScreen', 'sellerScreen'];
function show(id) { SCREENS.forEach(s => { const el = $(s); if (el) el.style.display = (s === id ? 'block' : 'none'); }); window.scrollTo(0, 0); }

const CITIES = ['صنعاء','عدن','تعز','الحديدة','حضرموت','إب','ذمار','مأرب','حجة','صعدة','عمران','المحويت','ريمة','البيضاء','لحج','أبين','الضالع','شبوة','المهرة','الجوف','سقطرى'];
function populateCities() { const s = $('regCity'); if (!s || s.options.length > 1) return; CITIES.forEach(c => { const o = document.createElement('option'); o.value = c; o.textContent = c; s.appendChild(o); }); }

let regRole = 'agent';
function setRole(r) { regRole = r; $('rAgent').className = (r === 'agent' ? 'on' : ''); $('rSeller').className = (r === 'pos' ? 'on' : ''); $('regNote').textContent = (r === 'agent' ? 'حساب الوكيل يحتاج موافقة الإدارة.' : 'حساب نقطة البيع يحتاج موافقة الإدارة.'); }

async function registerPosDevice() {
  const c = await getSB(); if (!c) return;
  let deviceId = localStorage.getItem('safinet.device.id');
  if (!deviceId) { deviceId = crypto.randomUUID(); localStorage.setItem('safinet.device.id', deviceId); }
  const ua = navigator.userAgent || '';
  let label = /Android/i.test(ua) ? 'جوال Android' : /iPhone|iPad/i.test(ua) ? 'جهاز Apple' : /Windows/i.test(ua) ? 'جهاز Windows' : /Macintosh/i.test(ua) ? 'جهاز Mac' : 'جهاز ويب';
  const { error } = await c.rpc('register_pos_device', { p_device_id: deviceId, p_device_label: label, p_user_agent: ua.slice(0, 500) });
  if (error) throw new Error(error.message || 'فشل تسجيل الجهاز');
}

async function doLogin() {
  try {
    const email = $('loginEmail').value.trim(), password = $('loginPassword').value;
    if (!email) return errBox('أدخل البريد الإلكتروني');
    if (!password) return errBox('أدخل كلمة المرور');
    if (!online()) return errBox('لا يوجد اتصال بالإنترنت');
    const c = await getSB(); if (!c) return errBox('فشل تحميل مكتبة الاتصال');
    const btn = $('btnLogin'); if (btn) { btn.disabled = true; btn.textContent = 'جاري الدخول...'; }
    const { data, error } = await c.auth.signInWithPassword({ email, password });
    if (btn) { btn.disabled = false; btn.textContent = 'دخول ➜'; }
    if (error) return errBox('بيانات الدخول غير صحيحة');
    const { data: profile, error: pe } = await c.from('profiles').select('*').eq('id', data.user.id).single();
    if (pe || !profile) return errBox('لم يتم العثور على الملف الشخصي');
    if (profile.status === 'suspended') { await c.auth.signOut(); return errBox('الحساب موقوف'); }
    S.user = { id: profile.id, name: profile.full_name, role: profile.role, phone: profile.phone };
    S.profile = profile; S.role = profile.role;
    if (profile.status === 'pending') { showPending(); return; }
    S.mode = 'live';
    if (profile.role === 'pos') { try { await registerPosDevice(); } catch (e) { await c.auth.signOut(); return errBox(e.message); } }
    $('loginPassword').value = '';
    await goHome();
  } catch (err) { const b = $('btnLogin'); if (b) { b.disabled = false; b.textContent = 'دخول ➜'; } errBox('خطأ: ' + (err?.message || err)); }
}

async function doRegister() {
  try {
    const name = $('regName').value.trim(), email = $('regEmail').value.trim(), phone = normPhone($('regPhone').value), city = $('regCity').value, district = $('regDistrict').value.trim(), address = $('regAddress').value.trim(), password = $('regPassword').value;
    if (!name) return errBox('اكتب الاسم');
    if (!email) return errBox('اكتب البريد الإلكتروني');
    if (phone.length < 9) return errBox('رقم الهاتف غير صحيح');
    if (!city) return errBox('اختر المدينة');
    if (password.length < 8) return errBox('كلمة المرور 8 أحرف على الأقل');
    if (!online()) return errBox('لا يوجد اتصال بالإنترنت');
    const c = await getSB(); if (!c) return errBox('فشل تحميل المكتبة');
    const { error } = await c.auth.signUp({ email, password, options: { data: { full_name: name, phone, role: regRole, city, governorate: city, district, address } } });
    if (error) return errBox(error.message);
    $('regPassword').value = '';
    toast('تم إرسال طلب إنشاء الحساب. تحقق من بريدك ثم انتظر اعتماد الإدارة', '#2e7d32');
    show('loginScreen');
  } catch (err) { errBox('خطأ: ' + (err?.message || err)); }
}

function openResetPassword() { $('resetEmail').value = $('loginEmail').value.trim(); $('resetNote').textContent = ''; show('resetScreen'); }
async function doResetPassword() {
  try {
    const email = $('resetEmail').value.trim(); if (!email) return errBox('أدخل البريد الإلكتروني');
    const c = await getSB(); if (!c) return errBox('فشل تحميل المكتبة');
    const btn = $('btnReset'); if (btn) { btn.disabled = true; btn.textContent = 'جاري الإرسال...'; }
    const { error } = await c.auth.resetPasswordForEmail(email, { redirectTo: location.origin + location.pathname });
    if (btn) { btn.disabled = false; btn.textContent = 'إرسال رابط الاستعادة'; }
    if (error) return errBox(error.message);
    $('resetNote').textContent = 'إذا كان البريد مسجلاً، ستصلك رسالة تحتوي رابط الاستعادة.';
    $('resetNote').style.color = '#2e7d32';
  } catch (err) { errBox('خطأ: ' + (err?.message || err)); }
}

async function logout() { try { const c = await getSB(); if (c) await c.auth.signOut(); } catch (e) {} S.user = null; S.profile = null; S.role = null; S.mode = 'demo'; show('loginScreen'); }
function showPending() { show('pendingScreen'); $('pendingText').textContent = 'حسابك بانتظار موافقة إدارة التطبيق. اضغط تحديث الحالة بعد الموافقة.'; }
async function refreshPending() {
  if (!online()) return toast('لا يوجد اتصال', '#c62828');
  try {
    const c = await getSB(); const { data: { session } } = await c.auth.getSession(); if (!session) return logout();
    const { data: profile, error } = await c.from('profiles').select('*').eq('id', session.user.id).single();
    if (error || !profile) return logout();
    S.user = { id: profile.id, name: profile.full_name, role: profile.role, phone: profile.phone }; S.profile = profile; S.role = profile.role;
    if (profile.status === 'pending') return toast('لا يزال قيد المراجعة ⏳', '#fff3cd');
    if (profile.status !== 'active') return errBox('تم رفض/إيقاف الحساب');
    S.mode = 'live';
    if (profile.role === 'pos') { try { await registerPosDevice(); } catch (e) { return errBox(e.message); } }
    toast('تمت الموافقة على حسابك 🎉', '#2e7d32'); await goHome();
  } catch (e) { errBox(e.message); }
}

async function goHome() {
  if (!S.user) { show('loginScreen'); return; }
  updateBars();
  if (S.role === 'admin') { show('ownerScreen'); await loadOwner(); }
  else if (S.role === 'agent') { show('agentScreen'); await loadAgent(); }
  else if (S.role === 'pos') { show('sellerScreen'); await loadSeller(); }
  else show('loginScreen');
}
async function syncNow() {
  if (!online()) return toast('لا يوجد اتصال', '#c62828'); if (!S.user) return;
  try { if (S.role === 'admin') await loadOwner(); else if (S.role === 'agent') await loadAgent(); else if (S.role === 'pos') await loadSeller(); toast('تم التحديث ✅', '#2e7d32'); } catch (e) { errBox(e.message); }
}
function updateBars() {
  if (!S.user) return;
  const ob = $('ownerBar'); if (ob && S.role === 'admin') ob.innerHTML = `<div><div class="pname">👑 ${esc(S.user.name)}</div><div class="pmeta">مالك التطبيق • ${esc(S.user.phone || '')}</div></div><button class="mini pri" onclick="openSettings()">⚙️ إعدادات</button>`;
  const ab = $('agentBar'); if (ab && S.role === 'agent') ab.innerHTML = `<div><div class="pname">👤 ${esc(S.user.name)}</div><div class="pmeta">وكيل • ${esc(S.user.phone || '')}</div></div><button class="mini pri" onclick="openSettings()">⚙️ إعدادات</button>`;
  const sb = $('sellerBar'); if (sb && S.role === 'pos') sb.innerHTML = `<div><div class="pname">🏪 ${esc(S.user.name)}</div><div class="pmeta">نقطة بيع • ${esc(S.user.phone || '')}</div></div><button class="mini pri" onclick="openSettings()">⚙️ إعدادات</button>`;
}

function stBadge(s) { if (s === 'pending') return '<span class="bdg bpen">قيد المراجعة</span>'; if (s === 'suspended') return '<span class="bdg br">موقوف</span>'; if (s === 'rejected') return '<span class="bdg br">مرفوض</span>'; return '<span class="bdg bon">نشط</span>'; }
function matchText(obj, q, keys) { if (!q) return true; q = q.toLowerCase().trim(); const hay = keys.map(k => obj?.[k] || '').join(' ').toLowerCase(); const digits = toEn(q).replace(/\D/g, ''); const ph = toEn(obj?.phone || '').replace(/\D/g, ''); return hay.indexOf(q) !== -1 || (digits.length >= 3 && ph.indexOf(digits) !== -1); }
function matchAgent(a, q) { return matchText(a, q, ['name','full_name','shop_name','phone','city','governorate','area','district','address']); }

async function loadOwner() {
  if (!S.user || S.role !== 'admin') return; if (!online()) return toast('لا يوجد اتصال', '#c62828');
  try {
    const c = await getSB();
    const [aRes, sRes, wRes, saRes, csRes, pRes, plRes] = await Promise.all([
      c.from('profiles').select('*').eq('role','agent').order('created_at', { ascending: false }),
      c.from('profiles').select('*').eq('role','pos').order('created_at', { ascending: false }),
      c.from('wallet_balances').select('id,owner_id,wallet_type,currency,balance'),
      c.from('sales').select('total_amount,quantity,commission_amount,status').eq('status','completed').limit(1000),
      c.from('commission_settings').select('rate').eq('singleton', true).single(),
      c.from('profiles').select('*').eq('status','pending').order('created_at', { ascending: true }),
      c.from('pos_agent_links').select('*').eq('status','pending').order('created_at', { ascending: true })
    ]);
    if (aRes.error) throw aRes.error;
    S.data.agents = (aRes.data || []).map(a => ({ id: a.id, name: a.full_name || '', phone: a.phone || '', city: a.city || '', governorate: a.governorate || '', area: a.district || '', address: a.address || '', status: a.status, created_at: a.created_at, balance: Number((wRes.data || []).find(w => w.owner_id === a.id && w.wallet_type === 'agent')?.balance || 0) }));
    S.data.points = (sRes.data || []).map(s => ({ id: s.id, name: s.full_name || '', phone: s.phone || '', city: s.city || '', governorate: s.governorate || '', area: s.district || '', address: s.address || '', status: s.status, created_at: s.created_at, balance: Number((wRes.data || []).find(w => w.owner_id === s.id && w.wallet_type === 'pos')?.balance || 0) }));
    S.data.wallets = wRes.data || []; S.data.sales = (saRes.data || []); S.data.commissionRate = Number(csRes.data?.rate || 5); S.data.pendingUsers = pRes.data || []; S.data.pendingLinks = plRes.data || [];
    const linkIds = [...new Set(S.data.pendingLinks.flatMap(l => [l.agent_id, l.pos_id]))];
    if (linkIds.length) { const { data: names } = await c.from('profiles').select('id,full_name').in('id', linkIds); const nm = Object.fromEntries((names || []).map(x => [x.id, x.full_name])); S.data.pendingLinks = S.data.pendingLinks.map(l => ({ ...l, agent_name: nm[l.agent_id] || '—', pos_name: nm[l.pos_id] || '—' })); }
    renderOStats(); renderOAgents(); renderOSellers(); renderOApprovals(); renderOReports(); updateBars();
  } catch (e) { console.error('loadOwner', e); errBox('فشل تحميل البيانات: ' + e.message); }
}
function renderOStats() {
  const activeAgents = S.data.agents.filter(a => a.status === 'active').length, pendingAgents = S.data.agents.filter(a => a.status === 'pending').length, sellers = S.data.points.length, totalSales = S.data.sales.reduce((z, x) => z + Number(x.total_amount || 0), 0);
  $('ownerStats').innerHTML = `<div class="stat"><b>${activeAgents}</b><span>وكلاء نشطون</span></div><div class="stat w"><b>${pendingAgents}</b><span>طلبات وكلاء معلقة</span></div><div class="stat g"><b>${sellers}</b><span>نقاط بيع</span></div><div class="stat m"><b>${money(totalSales)}</b><span>إجمالي المبيعات</span></div>`;
}
function renderOAgents() {
  const q = $('oSearchA')?.value || '', list = S.data.agents.filter(a => matchAgent(a, q)), box = $('oAgentsList');
  if (!list.length) { box.innerHTML = '<div class="card"><div class="sub" style="text-align:center">لا نتائج</div></div>'; return; }
  box.innerHTML = list.map(a => {
    const acts = a.status === 'pending' ? `<button class="mini ok" onclick="approveUser('${a.id}')">✓ موافقة</button><button class="mini no" onclick="rejectUser('${a.id}')">✕ رفض</button>` : `<button class="mini ${a.status === 'active' ? 'no' : 'ok'}" onclick="setUStatus('${a.id}','${a.status === 'active' ? 'suspended' : 'active'}')">${a.status === 'active' ? '⏸ إيقاف' : '▶ تفعيل'}</button>`;
    return `<div class="sp"><div class="sp-top"><div><b>${esc(a.name)}</b><div class="sub" style="direction:ltr;text-align:right">📱 ${esc(a.phone)}</div>${a.city ? `<div class="sub">📍 ${esc(a.city)}</div>` : ''}${a.address ? `<div class="sub">${esc(a.address)}</div>` : ''}</div>${stBadge(a.status)}</div><div style="display:flex;gap:6px;margin-top:8px;flex-wrap:wrap">${acts}</div></div>`;
  }).join('');
}
function renderOSellers() {
  const q = $('oSearchS')?.value || '', list = S.data.points.filter(a => matchAgent(a, q)), box = $('oSellersList');
  if (!list.length) { box.innerHTML = '<div class="card"><div class="sub" style="text-align:center">لا نتائج</div></div>'; return; }
  box.innerHTML = list.map(a => {
    const acts = a.status === 'pending' ? `<button class="mini ok" onclick="approveUser('${a.id}')">✓ موافقة</button><button class="mini no" onclick="rejectUser('${a.id}')">✕ رفض</button>` : `<button class="mini ${a.status === 'active' ? 'no' : 'ok'}" onclick="setUStatus('${a.id}','${a.status === 'active' ? 'suspended' : 'active'}')">${a.status === 'active' ? '⏸ إيقاف' : '▶ تفعيل'}</button>`;
    return `<div class="sp"><div class="sp-top"><div><b>${esc(a.name)}</b><div class="sub" style="direction:ltr;text-align:right">📱 ${esc(a.phone)}</div>${a.city ? `<div class="sub">📍 ${esc(a.city)}</div>` : ''}</div>${stBadge(a.status)}</div><div style="display:flex;gap:6px;margin-top:8px;flex-wrap:wrap">${acts}</div></div>`;
  }).join('');
}
function renderOApprovals() {
  const users = S.data.pendingUsers.map(u => `<tr><td><b>${esc(u.full_name || '—')}</b></td><td>${u.role === 'agent' ? 'وكيل' : 'نقطة بيع'}</td><td dir="ltr">${esc(u.phone || '—')}</td><td>${esc(u.city || u.governorate || '—')}</td><td>${dateText(u.created_at)}</td><td><button class="mini ok" onclick="approveUser('${u.id}')">✓ موافقة</button><button class="mini no" onclick="rejectUser('${u.id}')">✕ رفض</button></td></tr>`).join('');
  const links = S.data.pendingLinks.map(l => `<tr><td>${esc(l.agent_name)}</td><td>${esc(l.pos_name)}</td><td>${dateText(l.created_at)}</td><td><button class="mini ok" onclick="approveLink('${l.id}')">✓ اعتماد</button><button class="mini no" onclick="rejectLink('${l.id}')">✕ رفض</button></td></tr>`).join('');
  $('oApprovals').innerHTML = `<div class="section">👤 حسابات جديدة (${S.data.pendingUsers.length})</div><div class="card">${S.data.pendingUsers.length ? `<div style="overflow-x:auto"><table style="width:100%;font-size:13px"><thead><tr><th>الاسم</th><th>النوع</th><th>الهاتف</th><th>الموقع</th><th>التاريخ</th><th>إجراء</th></tr></thead><tbody>${users}</tbody></table></div>` : '<div class="sub">لا حسابات معلقة</div>'}</div><div class="section">🔗 طلبات ربط (${S.data.pendingLinks.length})</div><div class="card">${S.data.pendingLinks.length ? `<div style="overflow-x:auto"><table style="width:100%;font-size:13px"><thead><tr><th>الوكيل</th><th>نقطة البيع</th><th>التاريخ</th><th>إجراء</th></tr></thead><tbody>${links}</tbody></table></div>` : '<div class="sub">لا طلبات ربط معلقة</div>'}</div>`;
}
function renderOReports() {
  const totalSales = S.data.sales.reduce((z, x) => z + Number(x.total_amount || 0), 0), totalCards = S.data.sales.reduce((z, x) => z + Number(x.quantity || 0), 0), totalCommission = S.data.sales.reduce((z, x) => z + Number(x.commission_amount || 0), 0);
  $('oReports').innerHTML = `<div class="line"><span>عمليات البيع</span><b>${S.data.sales.length}</b></div><div class="line"><span>الكروت المباعة</span><b>${totalCards}</b></div><div class="line"><span>قيمة المبيعات</span><b>${money(totalSales)}</b></div><div class="line"><span>عمولة الإدارة</span><b>${money(totalCommission)}</b></div>`;
  if ($('oCommission')) $('oCommission').value = S.data.commissionRate;
}
async function saveCommission() {
  if (!online()) return toast('لا يوجد اتصال', '#c62828');
  const rate = Number(toEn($('oCommission').value)), reason = $('oCommissionReason').value.trim();
  if (!rate || rate < 0 || rate > 30) return toast('النسبة يجب أن تكون بين 0 و30', '#c62828');
  if (!reason) return toast('سبب التعديل مطلوب', '#c62828');
  try { await rpc('set_commission_rate', { p_new_rate: rate, p_reason: reason }); S.data.commissionRate = rate; $('oCommissionReason').value = ''; if ($('oCommissionNote')) { $('oCommissionNote').textContent = 'تم حفظ النسبة الجديدة. تُطبّق على المبيعات الجديدة فقط.'; $('oCommissionNote').style.color = '#2e7d32'; } toast('تم حفظ النسبة ✅', '#2e7d32'); } catch (e) { errBox(e.message); }
}
async function approveUser(id) { if (!online()) return; try { await rpc('approve_user', { p_user_id: id }); toast('تم اعتماد الحساب ✅', '#2e7d32'); await loadOwner(); } catch (e) { errBox(e.message); } }
async function rejectUser(id) { if (!online()) return; const reason = prompt('سبب الرفض:'); if (!reason || !reason.trim()) return toast('سبب الرفض مطلوب', '#c62828'); try { await rpc('reject_user', { p_user_id: id, p_reason: reason.trim() }); toast('تم الرفض', '#e3f2fd'); await loadOwner(); } catch (e) { errBox(e.message); } }
async function setUStatus(id, st) { if (!online()) return; let reason = null; if (st === 'suspended') { reason = prompt('سبب الإيقاف:'); if (!reason || !reason.trim()) return toast('سبب الإيقاف مطلوب', '#c62828'); } try { await rpc('set_user_status', { p_user_id: id, p_status: st, p_reason: reason }); toast('تم التحديث ✅', '#2e7d32'); await loadOwner(); } catch (e) { errBox(e.message); } }
async function approveLink(id) { if (!online()) return; try { await rpc('approve_pos_link', { p_link_id: id }); toast('تم اعتماد الربط ✅', '#2e7d32'); await loadOwner(); } catch (e) { errBox(e.message); } }
async function rejectLink(id) { if (!online()) return; if (!confirm('رفض طلب الربط؟')) return; try { await rpc('reject_pos_link', { p_link_id: id, p_reason: null }); toast('تم رفض طلب الربط', '#e3f2fd'); await loadOwner(); } catch (e) { errBox(e.message); } }
function ownerTab(t) { ['agents','sellers','approvals','reports'].forEach(x => { const el = $('oTab-' + x); if (el) el.style.display = (x === t ? 'block' : 'none'); const nv = $('on-' + x); if (nv) nv.className = 'nav-i' + (x === t ? ' on' : ''); }); $('ownerTtl').textContent = (t === 'agents' ? 'الوكلاء' : t === 'sellers' ? 'نقاط البيع' : t === 'approvals' ? 'الاعتمادات' : 'التقارير'); }

async function loadAgent() {
  if (!S.user || S.role !== 'agent') return; if (!online()) return toast('لا يوجد اتصال — وضع القراءة فقط', '#c62828');
  try {
    const c = await getSB();
    const [pRes, lRes, wRes, rRes, uRes, sRes, prRes, ledRes, dbtRes] = await Promise.all([
      c.from('packages').select('*').eq('agent_id', S.user.id).order('created_at', { ascending: false }),
      c.from('pos_agent_links').select('*,pos:pos_id(id,full_name,phone,city,governorate,district,address)').eq('agent_id', S.user.id).eq('agent_id', S.user.id).order('created_at', { ascending: false }),
      c.from('wallet_balances').select('id,owner_id,wallet_type,balance').eq('owner_id', S.user.id),
      c.from('pos_agent_links').select('*,pos:pos_id(id,full_name,phone)').eq('agent_id', S.user.id).eq('status','pending'),
      c.from('card_upload_batches').select('*').eq('agent_id', S.user.id).order('created_at', { ascending: false }).limit(100),
      c.from('sales').select('*').eq('agent_id', S.user.id).order('created_at', { ascending: false }).limit(100),
      c.from('promotions').select('*').eq('agent_id', S.user.id).order('created_at', { ascending: false }),
      c.from('ledger_entries').select('id,wallet_id,amount,entry_type,description,created_at').order('created_at', { ascending: false }).limit(100),
      c.from('pos_debts').select('id,pos_id,agent_id,amount,settled_amount,reversed_at,created_at').eq('agent_id', S.user.id).order('created_at', { ascending: false }).limit(100)
    ]);
    if (pRes.error) throw pRes.error;
    S.data.packages = (pRes.data || []).map(p => ({ ...p, customer_price: Number(p.customer_price), seller_price: Number(p.seller_price) }));
    S.data.linkedSellers = (lRes.data || []).filter(l => l.status === 'active').map(l => ({ id: l.id, seller_id: l.pos_id, seller: l.pos || {}, status: l.status, balance: 0, mask_card_codes: l.mask_card_codes === true }));
    S.data.wallet = (wRes.data || []).find(w => w.wallet_type === 'agent'); S.data.agentWalletBalance = Number(S.data.wallet?.balance || 0);
    S.data.incomingRequests = (rRes.data || []).map(l => ({ id: l.id, pos_id: l.pos_id, seller: l.pos || {} }));
    S.data.uploads = uRes.data || []; S.data.agentSales = sRes.data || []; S.data.promotions = prRes.data || []; S.data.ledger = ledRes.data || []; S.data.debts = dbtRes.data || [];
    const sellerIds = S.data.linkedSellers.map(s => s.seller_id);
    if (sellerIds.length) { const { data: w } = await c.from('wallet_balances').select('owner_id,balance').in('owner_id', sellerIds).eq('wallet_type', 'pos'); const balMap = Object.fromEntries((w || []).map(x => [x.owner_id, Number(x.balance)])); S.data.linkedSellers.forEach(s => { s.balance = balMap[s.seller_id] || 0; }); }
    renderPkgs(); renderASellers(); renderReqs(); renderAgentWallet(); updateBars();
    if ($('aTab-reports').style.display === 'block') { renderUploadsLog(); renderAReports(); }
  } catch (e) { console.error('loadAgent', e); errBox('فشل تحميل البيانات: ' + e.message); }
}
function agentTab(t) {
  ['packages','sellers','stmt','wallet','reports'].forEach(x => { const e = $('aTab-' + x); if (e) e.style.display = (x === t ? 'block' : 'none'); const n = $('an-' + x); if (n) n.className = 'nav-i' + (x === t ? ' on' : ''); });
  $('aTtl').textContent = (t === 'packages' ? 'الباقات' : t === 'sellers' ? 'نقاط البيع' : t === 'stmt' ? 'كشف الحساب' : t === 'wallet' ? 'خزينتي' : 'التقارير');
  if ($('fabPkg')) $('fabPkg').style.display = (t === 'packages' ? 'block' : 'none');
  if (t === 'reports') { renderUploadsLog(); renderAReports(); } if (t === 'wallet') renderAgentWallet();
}
function renderPkgs() {
  const box = $('pkgsList');
  if (!S.data.packages.length) { box.innerHTML = '<div class="card"><div class="sub" style="text-align:center">لا توجد باقات. اضغط + باقة جديدة</div></div>'; return; }
  box.innerHTML = S.data.packages.map(x => { const act = x.is_active !== false; return `<div class="pkg"><div style="display:flex;justify-content:space-between;align-items:center"><h4>${esc(x.name)}</h4>${act ? '' : '<span class="bdg boff">معطلة</span>'}</div><span class="bdg bg">سعر الزبون: ${x.customer_price} ريال</span> <span class="bdg bb">سعر البقالة: ${x.seller_price} ريال</span><div class="acts"><button class="act" onclick="openPkg('${x.id}')">✏️ تعديل</button><button class="act ${act ? 'o' : 'g'}" onclick="togglePkg('${x.id}',${!act})">${act ? '⏸ تعطيل' : '▶ تفعيل'}</button><button class="act" onclick="openUp('${x.id}')">📤 رفع كروت</button><button class="act r" onclick="delPkg('${x.id}')">🗑 حذف</button></div></div>`; }).join('');
}
function openPkg(id) {
  if (id) { const x = S.data.packages.find(p => p.id === id); if (!x) return; $('pkgMTitle').textContent = '✏️ تعديل الباقة'; $('ePkgId').value = x.id; $('pName').value = x.name; $('pCust').value = x.customer_price; $('pSell').value = x.seller_price; }
  else { $('pkgMTitle').textContent = '➕ باقة جديدة'; $('ePkgId').value = ''; $('pName').value = ''; $('pCust').value = ''; $('pSell').value = ''; }
  openM('pkgModal');
}
async function savePkg() {
  if (!online()) return toast('لا يوجد اتصال', '#c62828');
  const btn = $('btnSavePkg'), eid = $('ePkgId').value, name = $('pName').value.trim(), pc = Number(toEn($('pCust').value)), ps = Number(toEn($('pSell').value));
  if (!name || !pc || !ps) return toast('أكمل البيانات', '#c62828');
  btn.disabled = true; btn.textContent = 'جاري الحفظ...';
  try {
    const c = await getSB();
    if (eid) { const { error } = await c.from('packages').update({ name, customer_price: pc, seller_price: ps }).eq('id', eid).eq('agent_id', S.user.id); if (error) throw error; toast('تم التعديل ✅', '#2e7d32'); }
    else { const { error } = await c.from('packages').insert([{ agent_id: S.user.id, name, customer_price: pc, seller_price: ps, is_active: true }]); if (error) throw error; toast('تمت الإضافة ✅', '#2e7d32'); }
    closeM('pkgModal'); await loadAgent();
  } catch (e) { errBox(e.message); } finally { btn.disabled = false; btn.textContent = '💾 حفظ الباقة'; }
}
async function togglePkg(id, act) { if (!online()) return; try { const c = await getSB(); const { error } = await c.from('packages').update({ is_active: act }).eq('id', id).eq('agent_id', S.user.id); if (error) throw error; toast(act ? 'تم التفعيل' : 'تم التعطيل', '#2e7d32'); await loadAgent(); } catch (e) { errBox(e.message); } }
async function delPkg(id) { if (!online()) return; if (!confirm('حذف الباقة نهائياً؟ لا يمكن التراجع.')) return; try { const c = await getSB(); const { error } = await c.from('packages').delete().eq('id', id).eq('agent_id', S.user.id); if (error) { if (error.message.includes('foreign key') || error.message.includes('constraint')) return errBox('لا يمكن حذف الباقة — تحتوي على كروت أو مبيعات. عطّلها بدلاً من ذلك.'); throw error; } toast('تم الحذف 🗑', '#2e7d32'); await loadAgent(); } catch (e) { errBox(e.message); } }

function openUp(id) { const pkg = S.data.packages.find(p => p.id === id); $('upPkgId').value = id; $('upPkgName').textContent = 'الباقة: ' + (pkg?.name || ''); $('codes').value = ''; previewCardCodes(); openM('upModal'); }
function extractCodes(text) { const out = []; toEn(text).split(/[\n,;\t ]+/).forEach(x => { x = x.trim().replace(/^[-•*:]+|[:.,]+$/g, ''); if (x.length >= 3 && x.length <= 80 && /[A-Za-z0-9]/.test(x)) out.push(x); }); return out; }
function uniqueCodes(list) { const seen = Object.create(null), out = []; let dup = 0; list.forEach(code => { if (seen[code]) dup++; else { seen[code] = 1; out.push(code); } }); return { codes: out, duplicates: dup }; }
function previewCardCodes() { const raw = extractCodes($('codes').value), parsed = uniqueCodes(raw); $('cardsPreview').innerHTML = `الأكواد المقروءة: <b>${raw.length}</b> — الفريدة: <b>${parsed.codes.length}</b> — المكرر داخل النص: <b style="color:${parsed.duplicates ? '#c62828' : '#2e7d32'}">${parsed.duplicates}</b><br><span>سيتم فحص الموجود مسبقاً في قاعدة البيانات قبل الحفظ.</span>`; }
async function readCardFile(e) {
  const f = e.target.files[0]; if (!f) return;
  try {
    let txt = ''; const ext = f.name.split('.').pop().toLowerCase();
    if (ext === 'pdf' || f.type === 'application/pdf') { const pdfjs = await import('https://esm.sh/pdfjs-dist@4.10.38/legacy/build/pdf.mjs'); pdfjs.GlobalWorkerOptions.workerSrc = 'https://cdnjs.cloudflare.com/ajax/libs/pdf.js/4.10.38/pdf.worker.min.mjs'; const pdf = await pdfjs.getDocument({ data: await f.arrayBuffer() }).promise; for (let i = 1; i <= pdf.numPages; i++) { const c = await (await pdf.getPage(i)).getTextContent(); txt += c.items.map(x => x.str || '').join('\n') + '\n'; } }
    else if (ext === 'xlsx' || ext === 'xls') { const XLSX = await import('https://esm.sh/xlsx@0.18.5'); const wb = XLSX.read(await f.arrayBuffer(), { type: 'array' }); txt = wb.SheetNames.map(n => XLSX.utils.sheet_to_csv(wb.Sheets[n])).join('\n'); }
    else txt = await f.text();
    const codes = extractCodes(txt); if (!codes.length) return toast('لم توجد أكواد قابلة للاستخراج', '#c62828');
    $('codes').value = codes.join('\n'); previewCardCodes(); toast(`تم استخراج ${codes.length} عنصر — راجع المعاينة قبل الحفظ`, '#2e7d32');
  } catch (err) { errBox('فشل قراءة الملف: ' + err.message); } finally { e.target.value = ''; }
}
async function upCards() {
  if (!online()) return toast('لا يوجد اتصال', '#c62828');
  const pid = $('upPkgId').value, raw = extractCodes($('codes').value), parsed = uniqueCodes(raw), codes = parsed.codes;
  if (!pid) return toast('اختر الباقة أولاً', '#c62828'); if (!codes.length) return toast('أدخل أكواداً صحيحة', '#c62828');
  if (!confirm(`المعاينة: ${codes.length} كود فريد — ${parsed.duplicates} مكرر داخل النص. حفظ الآن؟`)) return;
  try { const result = await rpc('upload_cards', { p_package_id: pid, p_codes: codes, p_source_name: 'manual' }); toast(`تم حفظ ${result.accepted} كود — ${result.duplicates} مكرر موجود مسبقاً`, '#2e7d32'); $('codes').value = ''; previewCardCodes(); closeM('upModal'); await loadAgent(); } catch (e) { errBox(e.message); }
}

function renderASellers() {
  const q = $('aSearchS')?.value || '', list = (S.data.linkedSellers || []).filter(x => matchAgent(x.seller, q)), box = $('aSellersList');
  if (!list.length) { box.innerHTML = '<div class="card"><div class="sub" style="text-align:center">لا توجد نتائج</div></div>'; return; }
  box.innerHTML = list.map(x => {
    const s = x.seller || {};
    const debt = (S.data.debts || []).filter(d => d.pos_id === x.seller_id && !d.reversed_at).reduce((z, d) => z + (Number(d.amount) - Number(d.settled_amount)), 0);
    const masked = x.mask_card_codes === true;
    return `<div class="sp" onclick="openStmt('${x.seller_id}')"><div class="sp-top"><div><b class="sp-name">${esc(s.full_name || 'نقطة بيع')}</b><div class="sub" style="direction:ltr;text-align:right">(${esc(s.phone || '')})</div>${s.city ? `<div class="sub">📍 ${esc([s.city, s.address].filter(Boolean).join(' • '))}</div>` : ''}${masked ? '<div style="margin-top:4px"><span class="bdg boff">🔒 إخفاء مفعّل</span></div>' : ''}</div><span class="bdg bon">نقطة البيع</span></div><div style="display:flex;justify-content:space-between;align-items:center;margin-top:8px;flex-wrap:wrap;gap:6px"><div><div class="sub">الرصيد:</div><b class="sp-bal">${money(x.balance)}</b>${debt > 0 ? `<div class="debt-tag">مديونية: ${money(debt)}</div>` : ''}</div><div style="display:flex;gap:6px;flex-wrap:wrap" onclick="event.stopPropagation()"><button class="mini" style="background:#ef6c00;color:#fff" onclick="openDep('${x.seller_id}')">إيداع</button><button class="mini pri" onclick="openStmt('${x.seller_id}')">كشف</button><button class="mini ${masked ? 'ok' : 'no'}" onclick="toggleMasking('${x.seller_id}',${!masked})">${masked ? '🔓 إظهار' : '🔒 إخفاء'}</button></div></div></div>`;
  }).join('');
}
function renderReqs() {
  const b = $('reqsBox'), reqs = S.data.incomingRequests || [];
  if (!reqs.length) { b.style.display = 'none'; b.innerHTML = ''; return; }
  b.style.display = 'block';
  b.innerHTML = `<div class="section">🔔 طلبات انضمام معلقة (${reqs.length})</div>` + reqs.map(r => `<div class="req"><div><b>${esc(r.seller?.full_name || '')}</b><div class="sub">${esc(r.seller?.phone || '')}</div></div><div style="display:flex;gap:5px"><button class="mini ok" onclick="approveReq('${r.id}')">موافقة</button><button class="mini no" onclick="rejectReq('${r.id}')">رفض</button></div></div>`).join('');
}
async function approveReq(id) { if (!online()) return; try { await rpc('approve_pos_link', { p_link_id: id }); toast('تمت الموافقة ✅', '#2e7d32'); await loadAgent(); } catch (e) { errBox(e.message); } }
async function rejectReq(id) { if (!online()) return; try { await rpc('reject_pos_link', { p_link_id: id, p_reason: null }); toast('تم الرفض', '#e3f2fd'); await loadAgent(); } catch (e) { errBox(e.message); } }
async function renderFindSellers() {
  const box = $('aFindResults'); if (!box) return; const q = ($('aFindSeller')?.value || '').trim();
  if (q.length < 2) { box.innerHTML = '<div class="sub">اكتب حرفين على الأقل للبحث.</div>'; return; }
  try { const results = await rpc('search_unlinked_pos', { p_query: q }); if (!results?.length) { box.innerHTML = '<div class="sub">لا توجد نتائج مطابقة</div>'; return; } box.innerHTML = results.map(s => `<div class="agent-res"><div style="min-width:0"><b>${esc(s.full_name)}</b><div class="sub">${esc([s.phone, s.city, s.address].filter(Boolean).join(' • '))}</div></div><button class="mini pri" onclick="linkAndDeposit('${s.id}')">ربط وإيداع</button></div>`).join(''); } catch (e) { box.innerHTML = `<div class="sub" style="color:#c62828">${esc(e.message)}</div>`; }
}
async function linkAndDeposit(sellerId) { if (!online()) return; try { await rpc('agent_link_pos', { p_pos_id: sellerId }); toast('تم ربط نقطة البيع ✅', '#2e7d32'); await loadAgent(); openDep(sellerId); } catch (e) { errBox(e.message); } }
function renderUploadsLog() {
  const sum = $('aUploadsSummary'), log = $('aUploadsLog'); if (!sum || !log) return; const list = S.data.uploads || [];
  if (!list.length) { sum.innerHTML = ''; log.innerHTML = '<div class="sub">لا عمليات رفع بعد.</div>'; return; }
  const totalQty = list.reduce((s, x) => s + Number(x.total_count || 0), 0), totalAccepted = list.reduce((s, x) => s + Number(x.accepted_count || 0), 0), totalDup = list.reduce((s, x) => s + Number(x.duplicate_count || 0), 0);
  sum.innerHTML = `<div class="line"><span>إجمالي الكروت المرفوعة</span><b>${totalQty}</b></div><div class="line"><span>المقبول</span><b>${totalAccepted}</b></div><div class="line"><span>المكرر</span><b>${totalDup}</b></div>`;
  log.innerHTML = list.slice(0, 100).map(up => { const pkg = S.data.packages.find(p => p.id === up.package_id); return `<div class="line"><span><b>${esc(pkg?.name || up.package_id)}</b><div class="sub">${dateText(up.created_at)}</div></span><b>${up.total_count} — مقبول ${up.accepted_count} — مكرر ${up.duplicate_count}</b></div>`; }).join('');
}
async function renderAReports() {
  const b = $('aReports'); if (!b) return;
  if (!online()) { b.innerHTML = '<div class="sub">📴 يتطلب إنترنت</div>'; return; }
  b.innerHTML = '<div class="sub">جاري التحميل...</div>';
  try {
    const list = await rpc('list_agent_sales_details', { p_limit: 30 });
    const sales = Array.isArray(list) ? list : [];
    S.data.agentSalesDetails = sales;
    if (!sales.length) {
      b.innerHTML = '<div class="line"><span>عمليات البيع</span><b>0</b></div><div class="sub">لا عمليات بعد</div>';
      return;
    }
    const total = sales.reduce((s, x) => s + Number(x.total_amount || 0), 0);
    const comm = sales.reduce((s, x) => s + Number(x.commission_amount || 0), 0);
    const bonus = sales.reduce((s, x) => s + Number(x.bonus_quantity || 0), 0);
    b.innerHTML = `
      <div class="line"><span>عمليات البيع</span><b>${sales.length}</b></div>
      <div class="line"><span>قيمة المبيعات</span><b>${money(total)}</b></div>
      <div class="line"><span>عمولة الإدارة</span><b>${money(comm)}</b></div>
      <div class="line"><span>صافي مستحقاتك</span><b>${money(total - comm)}</b></div>
      <div class="line"><span>الكروت المجانية</span><b>${bonus}</b></div>
      <h4 style="margin-top:14px">تفاصيل المبيعات (مع أسماء نقاط البيع والأكواد)</h4>
      <div id="aSalesDetailsList"></div>
    `;
    const listBox = $('aSalesDetailsList');
    listBox.innerHTML = sales.map(s => {
      const paid = s.paid_codes || [];
      const bc = s.bonus_codes || [];
      return `<div class="card-b" style="margin-bottom:10px">
        <div class="line"><span><b>${esc(s.package_name || '')}</b><div class="sub">${dateText(s.created_at)} — <b>${esc(s.pos_name || 'نقطة بيع')}</b>${s.pos_phone ? ' (' + esc(s.pos_phone) + ')' : ''}</div></span><b>${money(s.total_amount)}</b></div>
        <div class="sub">الكمية: ${s.quantity}${s.bonus_quantity > 0 ? ' + ' + s.bonus_quantity + ' هدية' : ''} — العمولة: ${s.commission_rate}%</div>
        ${s.customer_phone ? `<div class="sub" dir="ltr">📱 ${esc(s.customer_phone)}</div>` : ''}
        ${paid.length ? `<div style="margin-top:6px"><b>أكواد الكروت المدفوعة:</b>${paid.map(c => `<div class="line"><b dir="ltr">${esc(c)}</b></div>`).join('')}</div>` : ''}
        ${bc.length ? `<div style="margin-top:6px"><b>كروت الهدية:</b>${bc.map(c => `<div class="line"><b dir="ltr">${esc(c)}</b></div>`).join('')}</div>` : ''}
        <div style="display:flex;gap:6px;margin-top:8px;flex-wrap:wrap">
          ${s.customer_phone ? `<button class="mini pri" onclick="resendSaleWhatsApp('${s.sale_id}')">📱 إعادة إرسال واتساب</button>` : '<span class="sub">لا يوجد جوال</span>'}
        </div>
      </div>`;
    }).join('');
  } catch (e) {
    console.error('renderAReports', e);
    b.innerHTML = `<div class="sub" style="color:#c62828">فشل: ${esc(e.message)}</div>`;
  }
}
async function resendSaleWhatsApp(saleId) {
  if (!online()) return toast('يحتاج اتصال', '#c62828');
  const sale = (S.data.agentSalesDetails || []).find(x => x.sale_id === saleId);
  if (!sale) return toast('البيع غير موجود', '#c62828');
  if (!sale.customer_phone) return toast('لا يوجد رقم جوال', '#c62828');
  const phone = normPhone(sale.customer_phone);
  if (phone.length < 9) return toast('رقم الجوال غير صحيح', '#c62828');
  const paid = sale.paid_codes || [];
  const bc = sale.bonus_codes || [];
  const qty = Number(sale.quantity || 0);
  const unitPrice = Number(sale.customer_price || 0);
  const customerTotal = unitPrice * qty;
  const lines = [];
  lines.push('🎉 ' + (S.user.name || 'صافي نت'));
  lines.push('');
  lines.push(`- باقة ${sale.package_name || ''}: عدد (${qty})`);
  paid.forEach(c => lines.push('رقم الكرت: ' + c));
  lines.push(`سعر الكرت: ${unitPrice}`);
  lines.push(`الإجمالي: ${customerTotal}`);
  if (bc.length) {
    lines.push('');
    lines.push(`🎁 مبروك لقد حصلت على ${sale.bonus_quantity} كرت مجاني`);
    lines.push(`باقة ${sale.gift_package_name || 'الإهداء'}: عدد (${bc.length})`);
    bc.forEach(c => lines.push('كود: ' + c));
  }
  lines.push('');
  lines.push(`المبلغ المدفوع: ${customerTotal}`);
  lines.push('شكراً لاستخدامكم صافي نت ❤️');
  const msg = lines.join('\n');
  window.open('https://wa.me/967' + phone + '?text=' + encodeURIComponent(msg), '_blank');
  toast('تم فتح واتساب لإعادة الإرسال', '#2e7d32');
}

function renderAgentWallet() { const t = $('aWalletTotal'); if (t) t.innerHTML = `<div>رصيد خزينتك</div><div style="font-size:27px;font-weight:900">${money(S.data.agentWalletBalance)}</div>`; const l = $('aLedger'); if (l) { const led = S.data.ledger || []; l.innerHTML = led.length ? led.slice(0, 30).map(x => `<div class="line"><span><b>${esc(x.description || x.entry_type)}</b><div class="sub">${dateText(x.created_at)}</div></span><b style="color:${Number(x.amount) >= 0 ? '#2e7d32' : '#c62828'}">${money(x.amount)}</b></div>`).join('') : '<div class="sub">لا حركات</div>'; } }
// ============================================================
// الجزء 2/2 — POS + Statement + Promotions + Settings + Boot
// ============================================================

async function loadSeller() {
  if (!S.user || S.role !== 'pos') return;
  if (!online()) return toast('لا يوجد اتصال — وضع القراءة فقط', '#c62828');
  try {
    const c = await getSB();
    const [catRes, wRes, salesRes] = await Promise.all([
      c.rpc('get_pos_sales_catalog'),
      c.from('wallet_balances').select('owner_id,wallet_type,balance').eq('owner_id', S.user.id),
      c.from('sales').select('*').eq('pos_id', S.user.id).order('created_at', { ascending: false }).limit(100)
    ]);
    if (catRes.error) throw catRes.error;
    S.data.sPosCatalog = Array.isArray(catRes.data) ? catRes.data : [];
    S.data.sPosWallet = Number((wRes.data || []).find(w => w.wallet_type === 'pos')?.balance || 0);
    S.data.agentSales = salesRes.data || [];
    renderSWalletsAndSelect();
    if ($('wTotal')) renderSWallet();
    renderSReports();
    setSendMode(S.data.sSendMode);
    updateBars();
  } catch (e) { console.error('loadSeller', e); errBox('فشل تحميل البيانات: ' + e.message); }
}

function sellerTab(t) {
  ['sell','wallet','reports'].forEach(x => {
    const e = $('sTab-' + x); if (e) e.style.display = (x === t ? 'block' : 'none');
    const n = $('sn-' + x); if (n) n.className = 'nav-i' + (x === t ? ' on' : '');
  });
  $('sTtl').textContent = (t === 'sell' ? 'بيع الكروت' : t === 'wallet' ? 'محفظتي' : 'التقارير');
  if (t === 'wallet') renderSWallet();
  if (t === 'reports') renderSReports();
}

function renderSWalletsAndSelect() {
  const sel = $('sAgentSel');
  const cat = S.data.sPosCatalog || [];
  sel.innerHTML = cat.length
    ? `<option value="">اختر الوكيل</option>` + cat.map(a => `<option value="${esc(a.id)}">${esc(a.name)}${a.phone ? ' — ' + esc(a.phone) : ''}</option>`).join('')
    : '<option value="">لا يوجد وكيل مرتبط بك</option>';
  if (cat.length === 1) { sel.value = cat[0].id; onAgentSel(); }
  else {
    $('sPkgsList').innerHTML = '<div class="card"><div class="sub" style="text-align:center">اختر الوكيل لعرض باقاته</div></div>';
    $('sBanner').style.display = 'none';
    updTot(); updSellBtn();
  }
}

function onAgentSel() {
  const aid = $('sAgentSel').value, banner = $('sBanner');
  if (!aid) { banner.style.display = 'none'; S.data.sSelectedPkg = null; renderSPkgs(); updTot(); updSellBtn(); return; }
  const agent = (S.data.sPosCatalog || []).find(a => a.id === aid);
  if (agent) { banner.style.display = 'block'; banner.innerHTML = `<div style="font-size:12px">الوكيل المختار</div><div class="nm">${esc(agent.name)}</div><div class="bl">💰 رصيدك: ${money(S.data.sPosWallet)}</div>`; }
  S.data.sSelectedPkg = null;
  renderSPkgs();
}

function renderSPkgs() {
  const box = $('sPkgsList'), aid = $('sAgentSel').value;
  if (!aid) { box.innerHTML = '<div class="card"><div class="sub" style="text-align:center">اختر الوكيل لعرض الباقات</div></div>'; return; }
  const agent = (S.data.sPosCatalog || []).find(a => a.id === aid);
  const pkgs = agent?.packages || [];
  if (!pkgs.length) { box.innerHTML = '<div class="card"><div class="sub" style="text-align:center">لا باقات متاحة</div></div>'; return; }
  box.innerHTML = pkgs.map(p => {
    const out = Number(p.available || 0) <= 0, sel = S.data.sSelectedPkg === p.id;
    return `<div class="rad-pkg ${sel ? 'sel' : ''} ${out ? 'out' : ''}" onclick="${out ? '' : `pickPkg('${p.id}')`}"><div class="info"><div class="nm">${esc(p.name)}</div><div class="ln">سعر الزبون: <b>${p.customer_price}</b></div><div class="ln cost">سعرك: ${p.seller_price} ريال</div><div class="ln">ربحك: <b style="color:#2e7d32">${p.customer_price - p.seller_price} ريال</b></div><div class="ln" style="color:${out ? '#c62828' : '#2e7d32'};font-weight:800">${out ? '⛔ نفدت الكمية' : 'متاح: ' + p.available + ' كرت'}</div></div><div class="rad-c"></div></div>`;
  }).join('');
  updTot(); updSellBtn();
}

function pickPkg(id) { S.data.sSelectedPkg = id; renderSPkgs(); }

function chQty(d) { const el = $('qty'); el.value = Math.max(1, Math.min(500, (Number(el.value) || 1) + d)); updTot(); }

function updTot() {
  const aid = $('sAgentSel').value;
  const agent = (S.data.sPosCatalog || []).find(a => a.id === aid);
  const p = agent?.packages?.find(x => x.id === S.data.sSelectedPkg);
  const q = Math.max(1, Number($('qty').value) || 1);
  const b = $('sTot');
  if (!p) { b.textContent = 'اختر باقة لعرض الإجمالي'; updSellBtn(); return; }
  const totalCost = p.seller_price * q, profit = (p.customer_price - p.seller_price) * q;
  b.innerHTML = `الإجمالي: <b>${money(totalCost)}</b> — الربح: <b style="color:#2e7d32">${money(profit)}</b>`;
  updSellBtn();
}

function updSellBtn() {
  const b = $('btnSell'); if (!b) return;
  if (!navigator.onLine) { b.disabled = true; b.textContent = '📴 البيع يتطلب إنترنت'; return; }
  if (S.data.sSelling) { b.disabled = true; b.textContent = 'جاري التنفيذ...'; return; }
  const aid = $('sAgentSel').value;
  const agent = (S.data.sPosCatalog || []).find(a => a.id === aid);
  const p = agent?.packages?.find(x => x.id === S.data.sSelectedPkg);
  const q = Math.max(1, Number($('qty').value) || 1);
  if (!p) { b.disabled = true; b.textContent = 'اختر باقة أولاً'; return; }
  if (Number(p.available || 0) < q) { b.disabled = true; b.textContent = '⛔ المخزون غير كافٍ'; return; }
  const totalCost = p.seller_price * q;
  if (S.data.sPosWallet < totalCost) { b.disabled = true; b.textContent = `رصيدك غير كافٍ (المتاح: ${money(S.data.sPosWallet)})`; return; }
  b.disabled = false; b.textContent = '✓ تنفيذ عملية البيع';
}

function setSendMode(m) {
  S.data.sSendMode = m;
  try { localStorage.setItem('safinet.sendmode', m); } catch (e) {}
  if ($('smWA')) $('smWA').className = (m === 'whatsapp' ? 'on' : '');
  if ($('smSMS')) $('smSMS').className = (m === 'sms' ? 'on' : '');
  if ($('smPrint')) $('smPrint').className = (m === 'print' ? 'on' : '');
}

async function sell() {
  if (S.data.sSelling || !online()) return;
  const aid = $('sAgentSel').value, pid = S.data.sSelectedPkg, q = Math.max(1, Number($('qty').value) || 1), ph = normPhone($('cphone').value);
  if (!aid || !pid) return toast('اختر الوكيل والباقة', '#c62828');
  if (ph && ph.length < 9) return toast('رقم الجوال غير صحيح', '#c62828');
  const agent = (S.data.sPosCatalog || []).find(a => a.id === aid);
  const pkg = agent?.packages?.find(x => x.id === pid);
  S.data.sSelling = true; updSellBtn();
  try {
    const args = { p_package_id: pid, p_quantity: q, p_customer_phone: ph || null, p_idempotency_key: crypto.randomUUID() };
    const result = await rpc('create_sale', args);
    const paidCodes = result.paid_card_codes || [];
    const bonusCodes = result.bonus_card_codes || [];
    const bonusQty = Number(result.bonus_quantity || 0);
    const bonusHidden = result.bonus_codes_hidden === true;

    if (bonusHidden && bonusQty > 0 && ph) {
      try {
        const c = await getSB();
        const { error } = await c.functions.invoke('send-sale-delivery', { body: { sale_id: result.sale_id } });
        if (error) throw error;
        toast(`تم البيع ✅ — أُرسلت الهدايا (${bonusQty}) عبر واتساب`, '#2e7d32');
      } catch (e) {
        console.warn('delivery failed', e);
        toast(`تم البيع — لكن فشل إرسال الهدايا: ${e.message || 'غير معروف'}`, '#ef6c00');
      }
    } else {
      const msg = buildSaleMessage(result, pkg, agent);
      if (S.data.sSendMode === 'print') { toast('تم البيع ✅ — جاري إرسال الكرت للطابعة 🖨', '#2e7d32'); printSaleReceipt(result, pkg, agent, ph); }
      else if (S.data.sSendMode === 'sms') { toast('تم البيع ✅ — جاري فتح الرسائل', '#2e7d32'); if (ph) window.open('sms:+967' + ph + '?body=' + encodeURIComponent(msg), '_blank'); }
      else { toast('تم البيع ✅ — جاري فتح واتساب', '#2e7d32'); if (ph) window.open('https://wa.me/967' + ph + '?text=' + encodeURIComponent(msg), '_blank'); }
    }

    $('cphone').value = ''; $('qty').value = '1'; S.data.sSelectedPkg = null;
    await loadSeller();
  } catch (e) { errBox('فشل البيع: ' + e.message); } finally { S.data.sSelling = false; updSellBtn(); }
}

function buildSaleMessage(result, pkg, agent) {
  const paidCodes = result.paid_card_codes || [];
  const bonusCodes = result.bonus_card_codes || [];
  const qty = Number(result.quantity || 0);
  const unitPrice = Number(pkg?.customer_price || 0);
  const customerTotal = unitPrice * qty;
  const lines = [];
  lines.push('🎉 ' + (agent?.name || 'صافي نت'));
  lines.push('');
  lines.push(`- باقة ${pkg?.name || ''}: عدد (${qty})`);
  paidCodes.forEach(c => lines.push('رقم الكرت: ' + c));
  lines.push(`سعر الكرت: ${unitPrice}`);
  lines.push(`الإجمالي: ${customerTotal}`);
  if (bonusCodes.length) {
    lines.push('');
    lines.push(`🎁 مبروك لقد حصلت على ${result.bonus_quantity} كرت مجاني`);
    lines.push(`باقة ${result.promotion_name || 'الإهداء'}: عدد (${bonusCodes.length})`);
    bonusCodes.forEach(c => lines.push('كود: ' + c));
  }
  lines.push('');
  lines.push(`المبلغ المدفوع: ${customerTotal}`);
  lines.push('شكراً لاستخدامكم صافي نت ❤️');
  return lines.join('\n');
}

function printSaleReceipt(result, pkg, agent, phone) {
  const paidCodes = result.paid_card_codes || [], bonusCodes = result.bonus_card_codes || [], bonusHidden = result.bonus_codes_hidden === true;
  const width = Number(localStorage.getItem('safinet.printer.width') || 72), lines = [];
  lines.push(`<h2 style="text-align:center">🎉 ${esc(agent?.name || 'صافي نت')}</h2>`);
  lines.push(`<div style="text-align:center;font-size:11px">رقم العملية: ${esc(result.sale_id?.slice(0, 8) || '')}</div>`);
  lines.push('<hr>');
  lines.push(`<div><b>الباقة:</b> ${esc(pkg?.name || '')} — الكمية: ${result.quantity}</div>`);
  lines.push(`<div><b>سعر الكرت:</b> ${pkg?.customer_price || 0}</div>`);
  lines.push('<div style="margin-top:6px"><b>أكواد الكروت المدفوعة:</b></div>');
  paidCodes.forEach(c => lines.push(`<div style="direction:ltr;font-family:monospace">${esc(c)}</div>`));
  if (bonusHidden && result.bonus_quantity > 0) { lines.push('<hr>'); lines.push(`<div style="text-align:center;color:#2e7d32"><b>🎁 الهدايا: ${result.bonus_quantity} كرت</b></div>`); lines.push('<div style="text-align:center;font-size:11px">أُرسلت أكواد الهدايا عبر واتساب</div>'); }
  else if (bonusCodes.length) { lines.push('<hr>'); lines.push(`<div style="color:#2e7d32"><b>🎁 هدايا مجانية (${bonusCodes.length})</b></div>`); bonusCodes.forEach(c => lines.push(`<div style="direction:ltr;font-family:monospace">${esc(c)}</div>`)); }
  lines.push('<hr>'); lines.push(`<div style="text-align:center"><b>المبلغ المدفوع: ${result.total_amount} ر.ي</b></div>`);
  if (phone) lines.push(`<div style="text-align:center;font-size:11px">جوال المشتري: ${esc(phone)}</div>`);
  lines.push('<div style="text-align:center;font-size:10px;margin-top:8px">شكراً لاستخدامكم صافي نت ❤️<br>جميع الحقوق محفوظة م/شاجع الهاملي</div>');
  const area = $('receiptArea'); area.style.width = width + 'mm';
  area.innerHTML = `<div style="font-family:Cairo,sans-serif;width:${width - 6}mm;padding:4px;font-size:12px">${lines.join('')}</div>`;
  area.style.display = 'block'; document.body.classList.add('printing');
  setTimeout(() => { window.print(); setTimeout(() => { document.body.classList.remove('printing'); area.style.display = 'none'; }, 800); }, 100);
}

function renderSWallet() {
  const w = $('wTotal'); if (w) w.innerHTML = `<div>إجمالي رصيدك</div><div style="font-size:27px;font-weight:900">${money(S.data.sPosWallet)}</div>`;
  const ag = $('wAgents');
  if (ag) { const cat = S.data.sPosCatalog || []; ag.innerHTML = cat.map(a => `<div class="card-b"><div style="display:flex;justify-content:space-between"><div><b>${esc(a.name)}</b><div class="sub">${esc(a.phone || '')}</div></div><b style="color:#2e7d32">${a.packages?.length || 0} باقة</b></div></div>`).join('') || '<div class="sub" style="text-align:center">لا وكلاء مرتبطون</div>'; }
  const wtx = $('wTx');
  if (wtx) { const sales = S.data.agentSales || []; wtx.innerHTML = sales.slice(0, 15).map(s => `<div class="line"><span>بيع ${esc(s.package_id?.slice(0, 8) || '')}<div class="sub">${dateText(s.created_at)}</div></span><b>${money(s.total_amount)}</b></div>`).join('') || '<div class="sub">لا عمليات</div>'; }
}

function renderSReports() {
  const b = $('sReports'); if (!b) return;
  const sales = S.data.agentSales || [];
  const total = sales.reduce((s, x) => s + Number(x.total_amount || 0), 0);
  const qty = sales.reduce((s, x) => s + Number(x.quantity || 0), 0);
  b.innerHTML = `
    <div class="line"><span>عدد العمليات</span><b>${sales.length}</b></div>
    <div class="line"><span>الكروت المباعة</span><b>${qty}</b></div>
    <div class="line"><span>القيمة</span><b>${money(total)}</b></div>
    <h4 style="margin-top:14px">العمليات (اضغط على أي عملية لعرض التفاصيل والأكواد)</h4>
    <div id="sSalesDetailsList"></div>
  `;
  const listBox = $('sSalesDetailsList');
  if (!sales.length) { listBox.innerHTML = '<div class="sub">لا عمليات بعد</div>'; return; }
  listBox.innerHTML = sales.slice(0, 30).map(s => `
    <div class="line" style="cursor:pointer" onclick="openSaleDetails('${s.id}')">
      <span>
        <b>${esc((s.id || '').slice(0,8))}</b>
        <div class="sub">${dateText(s.created_at)} — الكمية: ${s.quantity}${Number(s.bonus_quantity||0)>0?' + '+s.bonus_quantity+' هدية':''}</div>
      </span>
      <b>${money(s.total_amount)}</b>
    </div>
  `).join('');
}
async function openSaleDetails(saleId) {
  if (!online()) return toast('يحتاج اتصال', '#c62828');
  try {
    const d = await rpc('get_pos_sale_details', { p_sale_id: saleId });
    const paidCodes = d.paid_codes || [];
    const masked = d.masked === true;
    $('saleDetailsTtl').textContent = 'تفاصيل البيع';
    $('saleDetailsBody').innerHTML = `
      <div class="card-b">
        <div class="line"><span>رقم العملية</span><b>${esc((d.sale_id || '').slice(0,8))}</b></div>
        <div class="line"><span>التاريخ</span><b>${dateText(d.created_at)}</b></div>
        <div class="line"><span>الباقة</span><b>${esc(d.package_name || '')}</b></div>
        <div class="line"><span>الكمية المدفوعة</span><b>${d.quantity}</b></div>
        ${d.bonus_quantity > 0 ? `<div class="line"><span>الهدايا</span><b>${d.bonus_quantity}</b></div>` : ''}
        <div class="line"><span>الإجمالي</span><b>${money(d.total_amount)}</b></div>
        ${d.customer_phone ? `<div class="line"><span>جوال المشتري</span><b dir="ltr">${esc(d.customer_phone)}</b></div>` : ''}
        ${d.device_label ? `<div class="line"><span>الجهاز</span><b>${esc(d.device_label)}</b></div>` : ''}
      </div>
      <div class="card-b">
        <h4 style="margin-top:0">أكواد الكروت المدفوعة ${masked ? '(🔒 مخفية جزئياً)' : ''}</h4>
        ${paidCodes.length ? paidCodes.map(c => `<div class="line"><b dir="ltr">${esc(c)}</b></div>`).join('') : '<div class="sub">لا أكواد</div>'}
      </div>
    `;
    openM('saleDetailsModal');
  } catch (e) { errBox(e.message); }
}


function openStmt(sid) { if (!online()) return toast('كشف الحساب يتطلب اتصالاً', '#c62828'); S.data.stmtSid = sid; agentTab('stmt'); renderStmt(sid); }

async function renderStmt(sid) {
  const b = $('stmtBody'); b.innerHTML = '<div class="card"><div class="sub" style="text-align:center">جاري التحميل...</div></div>';
  try {
    const c = await getSB();
    const [wRes, sRes, dRes] = await Promise.all([
      c.from('wallet_balances').select('*').eq('owner_id', sid).eq('wallet_type', 'pos').maybeSingle(),
      c.from('sales').select('*').eq('pos_id', sid).order('created_at', { ascending: false }).limit(100),
      c.from('pos_deposits').select('*').eq('pos_id', sid).order('created_at', { ascending: false }).limit(100)
    ]);
    if (wRes.error) throw wRes.error;
    const posWallet = (await c.from('wallets').select('id').eq('owner_id', sid).eq('wallet_type', 'pos').maybeSingle()).data;
    const ledger = posWallet ? (await c.from('ledger_entries').select('*').eq('wallet_id', posWallet.id).order('created_at', { ascending: false }).limit(100)).data || [] : [];
    const sales = sRes.data || [], deposits = dRes.data || [];
    const posInfo = (await c.from('profiles').select('full_name,phone,city,governorate,address').eq('id', sid).maybeSingle()).data || {};
    const balance = Number(wRes.data?.balance || 0);
    const cashDep = deposits.filter(d => d.deposit_type === 'cash' && !d.reversed_at).reduce((s, x) => s + Number(x.amount), 0);
    const defDep = deposits.filter(d => d.deposit_type === 'deferred' && !d.reversed_at).reduce((s, x) => s + Number(x.amount), 0);
    const totSales = sales.filter(s => s.status === 'completed').reduce((s, x) => s + Number(x.total_amount), 0);
    $('stmtTtl').textContent = 'كشف حساب: ' + (posInfo.full_name || 'نقطة بيع');
    b.innerHTML = `<div class="card" style="border:1.7px solid #16202a;text-align:center"><span class="bdg bb">نقطة البيع</span><h3 style="margin:4px 0">${esc(posInfo.full_name || '')}</h3><div class="sub" style="direction:ltr">${esc(posInfo.phone || '')}</div>${posInfo.city ? `<div class="sub">📍 ${esc([posInfo.city, posInfo.address].filter(Boolean).join(' • '))}</div>` : ''}</div><div class="debt-box"><div style="font-size:13px">الرصيد الحالي</div><div class="v">${money(balance)}</div></div><div class="card"><div class="line"><span>إيداع نقدي</span><b style="color:#2e7d32">${money(cashDep)}</b></div><div class="line"><span>إيداع آجل</span><b style="color:#c62828">${money(defDep)}</b></div><div class="line"><span>مبيعات</span><b>${money(totSales)}</b></div><div class="line"><span>عدد عمليات البيع</span><b>${sales.length}</b></div></div><div class="row no-print" style="margin-bottom:10px"><button class="btn g" style="margin:0" onclick="openDep('${sid}')">💰 إيداع جديد</button><button class="btn ol" style="margin:0" onclick="window.print()">🖨 طباعة</button></div><div class="card"><h4 style="margin-top:0">📋 سجل الإيداعات</h4>${deposits.length ? deposits.slice(0, 30).map(d => `<div class="line"><span><b>${d.deposit_type === 'cash' ? '💵 نقدي' : '📝 آجل'}</b><div class="sub">${dateText(d.created_at)}</div>${d.reversed_at ? '<span class="bdg br">معكوس</span>' : d.edited_at ? '<span class="bdg boff">معدّل</span>' : ''}</span><span><b>${money(d.amount)}</b><br>${!d.reversed_at ? `<button class="mini pri" onclick="editDeposit('${d.id}','${sid}')">✏️</button><button class="mini no" onclick="reverseDeposit('${d.id}','${sid}')">↩</button>` : ''}</span></div>`).join('') : '<div class="sub">لا إيداعات</div>'}</div><div class="card"><h4 style="margin-top:0">📜 سجل الحركات</h4>${ledger.length ? ledger.slice(0, 50).map(l => `<div class="line"><span><b>${esc(l.description || '')}</b><div class="sub">${dateText(l.created_at)}</div></span><b style="color:${Number(l.amount) >= 0 ? '#2e7d32' : '#c62828'}">${money(l.amount)}</b></div>`).join('') : '<div class="sub">لا حركات</div>'}</div>`;
    S.data.stmtData = { sid, balance, posInfo, deposits, sales, ledger };
  } catch (e) { console.error('renderStmt', e); b.innerHTML = `<div class="card"><div class="sub" style="color:#c62828">فشل التحميل: ${esc(e.message)}</div></div>`; }
}

function openDep(sid) {
  const s = (S.data.linkedSellers || []).find(x => x.seller_id === sid);
  $('depSid').value = sid;
  $('depName').textContent = s ? `الرصيد الحالي: ${money(s.balance)}` : '';
  $('depAmt').value = ''; openM('depModal');
}

async function submitDep(act) {
  if (!online()) return toast('لا يوجد اتصال', '#c62828');
  const sid = $('depSid').value, amt = Number(toEn($('depAmt').value));
  if (!amt || amt <= 0) return toast('مبلغ غير صحيح', '#c62828');
  try {
    await rpc('record_pos_deposit', { p_pos_id: sid, p_amount: amt, p_deposit_type: act === 'deposit_cash' ? 'cash' : 'deferred', p_note: null, p_idempotency_key: crypto.randomUUID() });
    closeM('depModal'); toast(act === 'deposit_cash' ? 'تم الإيداع النقدي ✅' : 'تم الإيداع الآجل (رصيد + مديونية) ✅', '#2e7d32');
    await loadAgent();
    if (S.data.stmtSid === sid && $('aTab-stmt').style.display === 'block') renderStmt(sid);
  } catch (e) { errBox(e.message); }
}

function editDeposit(id, sid) {
  const d = S.data.stmtData?.deposits?.find(x => x.id === id); if (!d) return toast('الإيداع غير موجود', '#c62828');
  const newAmt = prompt('المبلغ الجديد:', d.amount); if (!newAmt) return;
  const newType = prompt('النوع (cash / deferred):', d.deposit_type); if (!newType || !['cash','deferred'].includes(newType)) return toast('نوع غير صحيح', '#c62828');
  const reason = prompt('سبب التعديل (إلزامي):'); if (!reason || !reason.trim()) return toast('سبب التعديل مطلوب', '#c62828');
  (async () => { try { await rpc('edit_pos_deposit', { p_deposit_id: id, p_new_amount: Number(newAmt), p_new_type: newType, p_reason: reason.trim(), p_idempotency_key: crypto.randomUUID() }); toast('تم التعديل ✅', '#2e7d32'); await loadAgent(); if (sid) renderStmt(sid); } catch (e) { errBox(e.message); } })();
}

function reverseDeposit(id, sid) {
  const reason = prompt('سبب العكس (إلزامي):'); if (!reason || !reason.trim()) return toast('سبب العكس مطلوب', '#c62828');
  (async () => { try { await rpc('reverse_deposit', { p_deposit_id: id, p_reason: reason.trim() }); toast('تم العكس بقيد مقابل ✅', '#2e7d32'); await loadAgent(); if (sid) renderStmt(sid); } catch (e) { errBox(e.message); } })();
}

function openPromo() { renderPromo(); openM('promoModal'); }

function renderPromo() {
  const list = $('instList'); if (!list) return;
  const pkgs = S.data.packages || [];
  if (!pkgs.length) { list.innerHTML = '<div class="sub">أضف باقة أولاً لتفعيل العروض.</div>'; return; }
  const giftPairPromos = (S.data.promotions || []).filter(p => p.promotion_type === 'gift_pair' && p.is_active);
  list.innerHTML = pkgs.map(x => {
    const existing = giftPairPromos.find(gp => gp.package_id === x.id), rules = existing?.rules || {}, giftPkgId = rules.gift_package_id || '', giftQty = Number(rules.gift_qty || 1);
    const opts = ['<option value="">بدون إهداء</option>'].concat(pkgs.filter(g => g.id !== x.id).map(g => `<option value="${g.id}" ${giftPkgId === g.id ? 'selected' : ''}>إهداء من: ${esc(g.name)}</option>`)).join('');
    const cntOpts = `<option value="1" ${giftQty === 1 ? 'selected' : ''}>1+1 (كرت لكل كرت)</option><option value="2" ${giftQty === 2 ? 'selected' : ''}>1+2 (كرتان لكل كرت)</option>`;
    return `<div style="display:flex;justify-content:space-between;align-items:center;gap:6px;margin:8px 0;flex-wrap:wrap"><b style="font-size:12.5px;flex:1 1 100%">${esc(x.name)}</b><select id="inst_${x.id}" style="width:53%;margin:0">${opts}</select><select id="instc_${x.id}" style="width:43%;margin:0">${cntOpts}</select></div>`;
  }).join('');
}

async function saveInstant() {
  if (!online()) return toast('لا يوجد اتصال', '#c62828');
  const pkgs = S.data.packages || []; if (!pkgs.length) return toast('لا باقات', '#c62828');
  try {
    const c = await getSB();
    let saved = 0, updated = 0;
    for (const x of pkgs) {
      const giftPkgEl = $(`inst_${x.id}`), giftCntEl = $(`instc_${x.id}`); if (!giftPkgEl || !giftCntEl) continue;
      const giftPkgId = giftPkgEl.value || '', giftQty = Number(giftCntEl.value || 1);
      const existing = (S.data.promotions || []).find(p => p.promotion_type === 'gift_pair' && p.package_id === x.id);
      if (!giftPkgId) { if (existing) await c.from('promotions').update({ is_active: false }).eq('id', existing.id).eq('agent_id', S.user.id); continue; }
      const payload = { agent_id: S.user.id, name: `${x.name} — إهداء ${pkgs.find(g => g.id === giftPkgId)?.name || ''} 1+${giftQty}`, promotion_type: 'gift_pair', package_id: x.id, rules: { buy_qty: 1, gift_qty: giftQty, gift_package_id: giftPkgId }, is_active: true, starts_at: null, ends_at: null };
      if (existing) { const { error } = await c.from('promotions').update(payload).eq('id', existing.id).eq('agent_id', S.user.id); if (error) throw error; updated++; }
      else { const { error } = await c.from('promotions').insert([payload]); if (error) throw error; saved++; }
    }
    toast(`تم حفظ الإهداء — جديد: ${saved}، محدّث: ${updated}`, '#2e7d32');
    await loadAgent(); closeM('promoModal');
  } catch (e) { errBox(e.message); }
}

function openSettings() {
  if (!S.user) return;
  const isAdmin = S.role === 'admin', isPos = S.role === 'pos';
  $('setNote').textContent = isAdmin ? 'إعدادات حساب الإدارة' : isPos ? 'إعدادات نقطة البيع والطابعة' : 'إعدادات الحساب والطابعة';
  $('setName').value = S.user.name || '';
  $('setPhone').value = S.user.phone || '';
  $('prName').value = localStorage.getItem('safinet.printer.name') || APP_CONFIG.defaultPrinter;
  $('prWidth').value = localStorage.getItem('safinet.printer.width') || String(APP_CONFIG.defaultPaperWidthMm);
  $('prAuto').checked = localStorage.getItem('safinet.printer.auto') === '1';
  openM('settingsModal');
}

async function saveSettings() {
  const phone = normPhone($('setPhone').value);
  if (phone && phone.length < 9) return toast('رقم الهاتف غير صحيح', '#c62828');
  localStorage.setItem('safinet.printer.name', $('prName').value.trim() || APP_CONFIG.defaultPrinter);
  localStorage.setItem('safinet.printer.width', $('prWidth').value);
  localStorage.setItem('safinet.printer.auto', $('prAuto').checked ? '1' : '0');
  if (phone && online()) { try { await rpc('update_my_phone', { p_phone: phone }); S.user.phone = phone; } catch (e) { console.warn('phone update', e); toast('فشل حفظ الهاتف: ' + e.message, '#c62828'); } }
  closeM('settingsModal'); toast('تم حفظ الإعدادات ✅', '#2e7d32'); updateBars();
}

function testPrint() {
  const width = Number($('prWidth').value || 72), header = APP_CONFIG.appName || 'صافي نت';
  const lines = ['<h2 style="text-align:center;font-size:16px">' + esc(header) + '</h2>', '<hr>', '<div style="text-align:center"><b>إيصال اختبار</b></div>', '<div style="text-align:center">الباقة: باقة تجريبية</div>', '<div style="text-align:center">الكمية: 1</div>', '<div style="text-align:center;direction:ltr;font-family:monospace">TEST-CODE-001</div>', '<hr>', '<div style="text-align:center"><b>المبلغ: 0 ر.ي</b></div>', '<div style="text-align:center;font-size:10px;margin-top:8px">شكراً لاستخدامكم صافي نت</div>'];
  const area = $('receiptArea'); area.style.width = width + 'mm';
  area.innerHTML = `<div style="font-family:Cairo,sans-serif;width:${width - 6}mm;padding:4px;font-size:12px">${lines.join('')}</div>`;
  area.style.display = 'block'; document.body.classList.add('printing');
  setTimeout(() => { window.print(); setTimeout(() => { document.body.classList.remove('printing'); area.style.display = 'none'; }, 800); }, 100);
}

async function openDevices() {
  if (!online()) return toast('لا يوجد اتصال', '#c62828');
  try {
    const c = await getSB(); const { data, error } = await c.rpc('list_my_pos_devices');
    if (error) throw error;
    const list = data || [];
    $('devicesList').innerHTML = list.map(d => `<div class="line"><span><b>${esc(d.device_label || 'جهاز')}</b>${d.is_current ? ' <span class="bdg bg">الحالي</span>' : ''}<div class="sub">${dateText(d.last_seen_at)}</div></span><span>${d.is_current ? '<span class="sub">نشط الآن</span>' : `<button class="mini no" onclick="revokeDevice('${esc(d.id)}')">تسجيل خروج</button>`}</span></div>`).join('') || '<div class="sub" style="text-align:center">لا توجد أجهزة مسجلة.</div>';
    openM('devicesModal');
  } catch (e) { errBox(e.message); }
}

async function revokeDevice(id) {
  if (!confirm('هل تريد تسجيل خروج هذا الجهاز عن بُعد؟')) return;
  try { const c = await getSB(); const { error } = await c.rpc('revoke_my_pos_device', { p_device_session_id: id }); if (error) throw error; toast('تم تسجيل الخروج ✅', '#2e7d32'); await openDevices(); } catch (e) { errBox(e.message); }
}

function updOff() {
  const b = $('offBar'); if (b) b.style.display = navigator.onLine ? 'none' : 'block';
  const n = $('offNote'); if (n) n.style.display = navigator.onLine ? 'none' : 'block';
  if (typeof updSellBtn === 'function') updSellBtn();
}

window.addEventListener('online', () => { updOff(); toast('🌐 عاد الاتصال', '#2e7d32'); if (S.user) syncNow(); });
window.addEventListener('offline', () => { updOff(); toast('📴 انقطع الاتصال — وضع القراءة فقط', '#c62828'); });
document.addEventListener('visibilitychange', () => { if (document.visibilityState === 'visible' && S.user && online()) syncNow(); });

(async () => {
  if (!window.Capacitor?.isNativePlatform?.()) return;
  try {
    const { App } = await import('@capacitor/app');
    const { Network } = await import('@capacitor/network');
    App.addListener('backButton', ({ canGoBack }) => {
      const openModals = ['pkgModal','upModal','cardsModal','promoModal','depModal','settingsModal','devicesModal'];
      for (const m of openModals) { const el = $(m); if (el && el.style.display === 'flex') { closeM(m); return; } }
      if (S.role === 'admin') ownerTab('agents'); else if (S.role === 'agent') agentTab('packages'); else if (S.role === 'pos') sellerTab('sell'); else if (canGoBack) history.back();
    });
    App.addListener('appStateChange', ({ isActive }) => { if (isActive && S.user && online()) syncNow(); });
    Network.addListener('networkStatusChange', status => { updOff(); if (status.connected && S.user) syncNow(); else if (!status.connected) toast('📴 انقطع الاتصال', '#c62828'); });
  } catch (e) { console.warn('Android lifecycle', e); }
})();

// === GLOBAL EXPORTS ===
window.$ = $; window.esc = esc; window.toEn = toEn; window.normPhone = normPhone; window.money = money; window.dateText = dateText;
window.toast = toast; window.errBox = errBox; window.openM = openM; window.closeM = closeM; window.togglePass = togglePass;
window.show = show; window.doLogin = doLogin; window.doRegister = doRegister; window.openResetPassword = openResetPassword; window.doResetPassword = doResetPassword;
window.logout = logout; window.refreshPending = refreshPending; window.goHome = goHome; window.syncNow = syncNow;
window.setRole = setRole; window.updateBars = updateBars; window.openSettings = openSettings; window.saveSettings = saveSettings;
window.testPrint = testPrint; window.openDevices = openDevices; window.revokeDevice = revokeDevice;
window.ownerTab = ownerTab; window.agentTab = agentTab; window.sellerTab = sellerTab;
window.renderOAgents = renderOAgents; window.renderOSellers = renderOSellers; window.renderOApprovals = renderOApprovals;
window.renderASellers = renderASellers; window.renderPkgs = renderPkgs; window.renderSPkgs = renderSPkgs;
window.onAgentSel = onAgentSel; window.pickPkg = pickPkg; window.chQty = chQty; window.updTot = updTot; window.updSellBtn = updSellBtn;
window.setSendMode = setSendMode; window.sell = sell; window.openPromo = openPromo; window.saveInstant = saveInstant;
window.openPkg = openPkg; window.savePkg = savePkg; window.togglePkg = togglePkg; window.delPkg = delPkg;
window.openUp = openUp; window.readCardFile = readCardFile; window.previewCardCodes = previewCardCodes; window.upCards = upCards;
window.renderFindSellers = renderFindSellers; window.linkAndDeposit = linkAndDeposit;
window.openDep = openDep; window.submitDep = submitDep; window.openStmt = openStmt; window.renderStmt = renderStmt;
window.editDeposit = editDeposit; window.reverseDeposit = reverseDeposit;
window.saveCommission = saveCommission; window.renderUploadsLog = renderUploadsLog; window.renderAReports = renderAReports;
window.renderAgentWallet = renderAgentWallet; window.approveReq = approveReq; window.rejectReq = rejectReq;
window.approveUser = approveUser; window.rejectUser = rejectUser; window.setUStatus = setUStatus;
window.approveLink = approveLink; window.rejectLink = rejectLink;
window.openSaleDetails = openSaleDetails;
window.resendSaleWhatsApp = resendSaleWhatsApp;
async function toggleMasking(posId, newValue) {
  if (!online()) return toast('لا يوجد اتصال', '#c62828');
  try {
    await rpc('set_link_masking', { p_pos_id: posId, p_mask: newValue });
    toast(newValue ? '🔒 تم تفعيل الإخفاء على هذه النقطة' : '🔓 تم إلغاء الإخفاء', '#2e7d32');
    await loadAgent();
  } catch (e) { errBox(e.message); }
}
async function toggleMasking(posId, newValue) {
  if (!online()) return toast('لا يوجد اتصال', '#c62828');
  try {
    await rpc('set_link_masking', { p_pos_id: posId, p_mask: newValue });
    toast(newValue ? '🔒 تم تفعيل الإخفاء على هذه النقطة' : '🔓 تم إلغاء الإخفاء', '#2e7d32');
    await loadAgent();
  } catch (e) { errBox(e.message); }
}
window.toggleMasking = toggleMasking;
// === BOOT ===
async function boot() {
  updOff();
  try {
    const c = await getSB();
    if (!c) { show('loginScreen'); return; }
    const { data: { session } } = await c.auth.getSession();
    if (!session) { show('loginScreen'); return; }
    const { data: profile, error } = await c.from('profiles').select('*').eq('id', session.user.id).single();
    if (error || !profile) { await c.auth.signOut(); show('loginScreen'); return; }
    if (profile.status === 'suspended') { await c.auth.signOut(); show('loginScreen'); return; }
    S.user = { id: profile.id, name: profile.full_name, role: profile.role, phone: profile.phone };
    S.profile = profile; S.role = profile.role;
    if (profile.status === 'pending') { showPending(); return; }
    S.mode = 'live';
    if (profile.role === 'pos') { try { await registerPosDevice(); } catch (e) { await c.auth.signOut(); show('loginScreen'); return; } }
    await goHome();
  } catch (e) { console.warn('boot', e); show('loginScreen'); }
}

(async () => {
  populateCities(); setRole('agent'); setSendMode(S.data.sSendMode);
  const c = await getSB();
  if (c) {
    c.auth.onAuthStateChange((event) => {
      if (event === 'PASSWORD_RECOVERY') {
        const newPass = prompt('أدخل كلمة المرور الجديدة (8 أحرف على الأقل):');
        if (newPass && newPass.length >= 8) {
          c.auth.updateUser({ password: newPass }).then(({ error }) => {
            if (error) errBox(error.message); else { toast('تم تغيير كلمة المرور ✅', '#2e7d32'); logout(); }
          });
        }
      }
    });
  }
  boot();
})();
