const STORAGE_KEY = 'safinet.printer.settings.v1';
const DEFAULTS = Object.freeze({name:'Xprinter XP-P326B',paperWidth:72,transport:'system'});
let bluetoothDevice = null;
let bluetoothCharacteristic = null;

export function getPrinterSettings(){
  try { return {...DEFAULTS,...JSON.parse(localStorage.getItem(STORAGE_KEY)||'{}')}; }
  catch { return {...DEFAULTS}; }
}
export function savePrinterSettings(patch){
  const next={...getPrinterSettings(),...patch};
  localStorage.setItem(STORAGE_KEY,JSON.stringify(next));
  return next;
}
function escapeHtml(value){return String(value??'').replace(/[&<>"']/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]));}
export function printReceipt({title='إيصال صافي نت',saleId='',packageName='',quantity=0,bonus=0,total='',codes=[],paidCodes=null,bonusCodes=[],bonusPackageName='',customerPhone='',date=new Date()}={}){
  const settings=getPrinterSettings();
  const width=Math.max(48,Math.min(80,Number(settings.paperWidth)||72));
  // Backward compatible: legacy callers that pass only codes retain the old paid-code behavior.
  const paid=Array.isArray(paidCodes)?paidCodes:(Array.isArray(codes)?codes:[]);
  const gifts=Array.isArray(bonusCodes)?bonusCodes:[];
  const renderCodes=(items)=>items.map((code,i)=>`<div class="code"><b>${i+1}.</b> ${escapeHtml(code)}</div>`).join('')||'<p class="muted">لا توجد أكواد</p>';
  const html=`<!doctype html><html lang="ar" dir="rtl"><head><meta charset="utf-8"><title>${escapeHtml(title)}</title><style>
  @page{size:${width}mm auto;margin:3mm}*{box-sizing:border-box}body{font-family:Tahoma,Arial,sans-serif;width:${width-6}mm;margin:0 auto;color:#111;font-size:12px}h2{text-align:center;font-size:17px;margin:0 0 5px}.muted{text-align:center;color:#555;font-size:10px}.line{border-top:1px dashed #555;margin:7px 0}.row{display:flex;justify-content:space-between;gap:8px;margin:4px 0}.code{direction:ltr;text-align:center;word-break:break-all;font-family:monospace;font-size:12px;padding:3px 0;border-bottom:1px dotted #bbb}.total{font-size:15px;font-weight:bold}.foot{text-align:center;font-size:10px;margin-top:8px}.section-title{font-weight:bold;margin:7px 0 3px}
  </style></head><body><h2>صافي نت</h2><div class="muted">${escapeHtml(title)}</div><div class="line"></div><div class="row"><span>رقم العملية</span><b>${escapeHtml(saleId||'—')}</b></div><div class="row"><span>التاريخ</span><b>${escapeHtml(new Intl.DateTimeFormat('ar-YE',{dateStyle:'short',timeStyle:'short'}).format(date))}</b></div><div class="row"><span>الباقة المدفوعة</span><b>${escapeHtml(packageName||'—')}</b></div><div class="row"><span>الكمية المدفوعة</span><b>${Number(quantity)||0}</b></div><div class="line"></div><div class="section-title">أكواد الكروت المدفوعة</div>${renderCodes(paid)}<div class="line"></div><div class="section-title">كروت مجانية — ${escapeHtml(bonusPackageName||packageName||'باقة الهدية')}</div><div class="row"><span>الكمية المجانية</span><b>${Number(bonus)||gifts.length}</b></div>${renderCodes(gifts)}${customerPhone?`<div class="row"><span>هاتف العميل</span><b>${escapeHtml(customerPhone)}</b></div>`:''}<div class="line"></div><div class="row total"><span>الإجمالي المدفوع</span><b>${escapeHtml(total)}</b></div><div class="line"></div><div class="foot">شكراً لاستخدامكم صافي نت<br>جميع الحقوق محفوظة م/شاجع الهاملي</div><script>window.addEventListener('load',()=>setTimeout(()=>window.print(),250));<\/script></body></html>`;
  const win=window.open('','_blank','width=480,height=720');
  if(!win) throw new Error('اسمح بفتح نافذة الطباعة لهذا الموقع ثم أعد المحاولة.');
  win.document.open();win.document.write(html);win.document.close();
}
export function printTestReceipt(){printReceipt({title:'اختبار الطابعة',saleId:'TEST-0001',packageName:'باقة تجريبية',quantity:2,bonus:1,total:'0 ر.ي',paidCodes:['SAFINET-PAID-001','SAFINET-PAID-002'],bonusCodes:['SAFINET-GIFT-001']});}
export async function connectBluetoothPrinter(){
  if(!('bluetooth' in navigator)) throw new Error('هذا المتصفح لا يدعم Web Bluetooth. على Android استخدم Chrome مع HTTPS، والطابعة يجب أن تدعم BLE GATT.');
  const device=await navigator.bluetooth.requestDevice({acceptAllDevices:true,optionalServices:['0000ff00-0000-1000-8000-00805f9b34fb','0000ffe0-0000-1000-8000-00805f9b34fb','000018f0-0000-1000-8000-00805f9b34fb']});
  const server=await device.gatt.connect();
  let found=null;
  for(const service of await server.getPrimaryServices()){
    for(const characteristic of await service.getCharacteristics()){
      const p=characteristic.properties;
      if(p.write||p.writeWithoutResponse){found=characteristic;break;}
    }
    if(found)break;
  }
  if(!found){device.gatt.disconnect();throw new Error('اتصل الجهاز، لكن لم نعثر على قناة كتابة BLE متوافقة. قد تكون الطابعة Bluetooth Classic SPP؛ هذا النوع يحتاج تطبيق Android أصلي.');}
  bluetoothDevice=device;bluetoothCharacteristic=found;
  device.addEventListener('gattserverdisconnected',()=>{bluetoothDevice=null;bluetoothCharacteristic=null;});
  savePrinterSettings({name:device.name||'طابعة Bluetooth',transport:'ble'});
  return device.name||'طابعة Bluetooth';
}
export function getBluetoothStatus(){return Boolean(bluetoothDevice?.gatt?.connected&&bluetoothCharacteristic);}
export function disconnectBluetoothPrinter(){if(bluetoothDevice?.gatt?.connected)bluetoothDevice.gatt.disconnect();bluetoothDevice=null;bluetoothCharacteristic=null;}
