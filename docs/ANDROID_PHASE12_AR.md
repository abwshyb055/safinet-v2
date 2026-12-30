# صافي نت — المرحلة 12: مسار بناء Android قابل لإعادة الإنتاج

## ما أضيف
- فحص تمهيدي لإعدادات Capacitor والملفات الأساسية ومؤشرات وجود أسرار في إعدادات العميل.
- سكربت بناء محلي `android-build.sh` يتحقق من npm وJava وAndroid SDK ثم يزامن منصة Android ويبني APK تجريبياً.
- سير عمل GitHub Actions يدوي أو عند دفع وسم إصدار `v*`، وينتج APK تجريبياً كـ Artifact لمدة 14 يوماً.
- لا تُضمّن مفاتيح توقيع أو كلمات مرور أو Service Role Key في المستودع.

## البناء محلياً
المتطلبات: Node.js 22، JDK 21، Android SDK، قبول تراخيص Android SDK، واتصال إنترنت لتنزيل الحزم.

```bash
chmod +x android-build.sh
./android-build.sh
```

المخرج المتوقع بعد نجاح البناء:
`android/app/build/outputs/apk/debug/app-debug.apk`

هذا APK تجريبي موقّع بمفتاح debug تلقائياً، وليس إصدار توزيع رسمي.

## البناء عبر GitHub Actions
1. ارفع المشروع إلى مستودع GitHub خاص أو عام بعد التأكد من عدم وجود أسرار أو بيانات حقيقية.
2. افتح تبويب Actions.
3. شغّل `SafiNet Android debug APK` بواسطة Run workflow.
4. بعد نجاح المهمة، نزّل Artifact باسم `safinet-debug-apk`.

## إصدار Release موقّع
لم نُنشئ keystore ولم نضع بيانات توقيع داخل المشروع. قبل التوزيع الرسمي:
- أنشئ keystore محفوظاً خارج المستودع وفي مكان آمن.
- خزّن `ANDROID_KEYSTORE_BASE64` و`ANDROID_KEYSTORE_PASSWORD` و`ANDROID_KEY_ALIAS` و`ANDROID_KEY_PASSWORD` في GitHub Actions Secrets.
- أضف إعداد signing إلى Gradle محلياً/ضمن workflow محمي، ولا ترفع keystore أو `key.properties` إلى Git.
- احتفظ بنسخة احتياطية آمنة من keystore؛ فقدان مفتاح التوقيع قد يمنع تحديث التطبيق المنشور.

## حدود التحقق
نجاح preflight أو workflow لا يثبت سلامة منطق الأعمال. يلزم اختبار APK على أجهزة Android فعلية، وتسجيل الدخول، والعودة من الخلفية، وانقطاع الإنترنت، وأذونات الإشعارات والطباعة، واختبارات Supabase/RLS قبل الإنتاج.
