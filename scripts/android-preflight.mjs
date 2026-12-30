import fs from 'node:fs';
import path from 'node:path';
import process from 'node:process';

const root = process.cwd();
const errors = [];
const warnings = [];
const readJson = (file) => JSON.parse(fs.readFileSync(path.join(root, file), 'utf8'));
const pkg = readJson('package.json');
const cap = readJson('capacitor.config.json');

for (const file of ['index.html', 'manifest.json', 'sw.js', 'js/app.js', 'js/native-android.js', 'assets/icon.svg']) {
  if (!fs.existsSync(path.join(root, file))) errors.push(`ملف أساسي مفقود: ${file}`);
}
if (cap.appId !== 'net.safinet.app') errors.push('معرف Android غير مطابق للمعرف المعتمد.');
if (cap.appName !== 'صافي نت') errors.push('اسم التطبيق غير مطابق.');
if (cap.webDir !== '.') errors.push('webDir يجب أن يشير إلى جذر المشروع الحالي.');
for (const dep of ['@capacitor/core', '@capacitor/android', '@capacitor/app', '@capacitor/network', '@capacitor/status-bar']) {
  if (!pkg.dependencies?.[dep]) errors.push(`اعتماد Capacitor مفقود: ${dep}`);
}
if (!pkg.scripts?.['android:sync']) errors.push('أمر android:sync غير معرف.');
if (fs.existsSync('.env')) warnings.push('يوجد ملف .env؛ تأكد أنه غير مضمّن في الحزمة أو Git.');
if (!fs.existsSync('android')) warnings.push('مجلد Android الأصلي غير مولّد بعد؛ شغّل android:prepare في بيئة بها npm والإنترنت.');
if (!process.env.ANDROID_HOME && !process.env.ANDROID_SDK_ROOT) warnings.push('لم يتم اكتشاف ANDROID_HOME أو ANDROID_SDK_ROOT في هذه البيئة.');
if (!process.env.JAVA_HOME) warnings.push('JAVA_HOME غير محدد؛ يلزم JDK متوافق لبناء APK.');
const config = fs.readFileSync('js/config.js', 'utf8');
if (/service[_ -]?role\s*[:=]\s*["'`][^"'`]+["'`]/i.test(config)) errors.push('احتمال وجود Service Role Key داخل إعدادات العميل.');
if (/BEGIN (RSA |EC )?PRIVATE KEY|AIza[0-9A-Za-z_-]{30,}/.test(config)) errors.push('احتمال وجود مفتاح خاص أو مفتاح API داخل إعدادات العميل.');

console.log('SafiNet Android preflight');
console.log(`App: ${cap.appName} (${cap.appId})`);
console.log(`Capacitor: ${pkg.dependencies['@capacitor/core']}`);
for (const warning of warnings) console.log(`WARN: ${warning}`);
for (const error of errors) console.error(`FAIL: ${error}`);
if (errors.length) process.exit(1);
console.log('PASS: إعدادات المشروع الأساسية سليمة مبدئياً. هذا الفحص لا يبني APK ولا يختبر التشغيل على جهاز.');
