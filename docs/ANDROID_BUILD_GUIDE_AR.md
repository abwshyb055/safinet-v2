# دليل تجهيز تطبيق صافي نت لنظام Android

## ما أُضيف
- إعداد Capacitor 7 لتغليف واجهة SafiNet الحالية كتطبيق Android.
- معرف التطبيق: `net.safinet.app`.
- الاسم الظاهر: `صافي نت`.
- إعداد لون شريط الحالة ومنع محتوى HTTP غير المشفر.
- أوامر إضافة منصة Android ومزامنتها وفتحها وبناء نسخة Debug.

## المتطلبات
1. Node.js 20 أو أحدث وnpm.
2. Android Studio حديث.
3. Android SDK ومنصة Android مناسبة، وAndroid SDK Build-Tools.
4. JDK 21 (أو إصدار Java الذي توصي به نسخة Android Gradle Plugin التي يولدها Capacitor).

## إنشاء مشروع Android لأول مرة
من داخل مجلد المشروع:

```bash
npm install
npx cap add android
npx cap sync android
npx cap open android
```

افتح المشروع في Android Studio وانتظر اكتمال Gradle Sync ثم ابنِ APK تجريبياً من:
`Build > Build Bundle(s) / APK(s) > Build APK(s)`

أو بعد تثبيت Android SDK وضبط متغيراته:

```bash
npm run android:build:debug
```

المسار المتوقع لملف الاختبار بعد نجاح البناء:
`android/app/build/outputs/apk/debug/app-debug.apk`

## تنبيهات قبل الإنتاج
- هذا الإعداد لا يعني أن APK بُني بالفعل؛ يجب إنشاء منصة Android وبناؤها في بيئة فيها Android SDK.
- لا تضع Supabase service_role key داخل التطبيق. استخدم anon/publishable key مع RLS وسياسات RPC.
- لم يتم تغيير معرف التطبيق الظاهر سابقاً؛ `net.safinet.app` هو معرف مقترح لهذا المشروع الجديد ويجب تثبيته قبل نشر أول نسخة عامة.
- يجب اختبار تسجيل الدخول، الرجوع، لوحة المفاتيح، safe areas، انقطاع الإنترنت، والطباعة على أجهزة فعلية.
- طابعة XP-P326B قد تستخدم Bluetooth Classic SPP. إعداد Capacitor الأساسي لا يوفر طباعة SPP مباشرة؛ يلزم Plugin Android أصلي مناسب للطابعة واختباره قبل ادعاء دعم الطباعة المباشرة.
- لا تنشر نسخة إنتاج قبل تشغيل جميع ترحيلات SQL على قاعدة اختبار، وفحص RLS، واختبار المعاملات المالية المتزامنة.

## إعدادات البناء والتوقيع
لا تحفظ keystore أو كلمات مروره في المستودع أو الحزمة. أنشئ مفتاح توقيع خاصاً واحتفظ بنسخة احتياطية آمنة خارجه، ثم أضف إعدادات التوقيع محلياً فقط عند إصدار نسخة الإنتاج.
