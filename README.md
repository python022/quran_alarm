# منبه القرآن الكريم (Quran Alarm) لنظامي Android و iOS

تطبيق مفتوح المصدر لنظامي Android و iOS يربط إيقاف المنبه بقراءة الورد المحدد من القرآن الكريم. يعمل التطبيق بالكامل دون اتصال بالإنترنت، ولا يتضمن إعلانات أو أدوات تتبع.

## الميزات

يعرض التطبيق مصحف المدينة المنورة كاملاً (604 صفحات) بصور WebP عالية الدقة وبنفس تقسيم المصحف الورقي (15 سطراً في الصفحة عدا صفحتي الفاتحة وأول البقرة)، مع قاعدة بيانات SQLite مدمجة (`ayahinfo.db`) لتحديد إحداثيات السطور وتظليل السطر المقروء أثناء التلاوة.

يمكن تحديد الورد بالسور (مع البحث بالاسم أو الرقم)، أو بالأحزاب (60 حزباً)، أو بالأجزاء (30 جزءاً)، أو بنطاق الصفحات، أو بعدد الآيات داخل السورة الواحدة. ويدعم التطبيق الورد المتسلسل الذي ينتقل تلقائياً إلى الموضع التالي بعد إتمام القراءة، والورد الثابت لمن يقرأ السورة نفسها كل يوم.

يدعم المنبه إضافة عدة مواقيت في اليوم الواحد ضمن مجموعة منبه واحدة تشترك في نفس الورد المتسلسل (مثل ضبط مواقيت مع الصلوات الخمس أو صباحاً ومساءً أو كل بضع ساعات)، بحيث يكمل المستخدم ورده من حيث توقف في الموعد السابق داخل اليوم نفسه، مع إمكانية تشغيل المجموعة كاملة أو إيقاف موعد مفرد منها.

تُضبط الساعة بعجلات تمرير بنظام 12 ساعة (ص/م) مع عرض الوقت المتبقي للموعد القادم. وتتوفر أربع نغمات مدمجة (`أذان الفجر`، `تكبيرات العيد`، `نغمة هادئة`، `تنبيه قرآني`) إلى جانب اختيار ملف صوتي محلي من الجهاز، مع خيار التأجيل لمدة 5 دقائق وكتم الصوت والاهتزاز فور بدء القراءة.

## الخصوصية والموثوقية دون إنترنت

لا يطلب التطبيق إذن `INTERNET` على أندرويد، وتتحقق فحوصات CI الساكنة على iOS وأندرويد من خلو الكود المصدري وملفات البناء من أي واجهات شبكية، مع تعطيل HTTP غير المشفر (`NSAllowsArbitraryLoads = false`) وتضمين ملف `PrivacyInfo.xcprivacy`.

تعتمد الجدولة في أندرويد على `AlarmManager.setAlarmClock()` مع إعادة الجدولة بعد تشغيل الجهاز ودعم `Direct Boot` وإعدادات الشركات المصنعة. وفي iOS يستخدم التطبيق الإشعارات الحساسة للوقت (`Time-Sensitive Notifications` عبر `QuranAlarm.entitlements`) ضمن سقف آمن يقل عن حد 64 إشعاراً محلياً، مع نغمات `*_28s.caf` المدمجة وتحويل أول 28 ثانية من النغمات المخصصة إلى `.caf` في `Library/Sounds` وتشغيل الصوت عبر `AVAudioSession (.playback)` وإبقاء الشاشة مضاءة أثناء التلاوة.

## نسخة الآيفون (iOS): البنية والتشغيل

تشارك نسخة iOS صفحات المصحف الـ 604 وقاعدة بيانات `ayahinfo.db` وخطوط `Cairo` والنغمات الصوتية مباشرة من مجلدات أندرويد عبر سكربت التحضير، حتى لا تتكرر الملفات الثنائية في المستودع.

يتطلب البناء على macOS وجود Xcode 15 أو أحدث مع محاكي iOS، وأداة [XcodeGen](https://github.com/yonaskool/XcodeGen) (`brew install xcodegen`)، وأداة [FFmpeg](https://ffmpeg.org/) (`brew install ffmpeg`).

1. تحضير الأصول المشتركة وتوليد مشروع Xcode:
   ```bash
   chmod +x ios/scripts/*.sh
   ./ios/scripts/prepare_ios_resources.sh
   (cd ios && xcodegen generate)
   ```

2. تشغيل اختبارات الوحدة (`XCTest`) وواجهة المستخدم (`XCUITest`) على محاكي iPhone:
   ```bash
   xcodebuild test \
     -project ios/QuranAlarm.xcodeproj \
     -scheme QuranAlarm \
     -destination 'platform=iOS Simulator,name=iPhone 16'
   ```

3. بناء حزمة IPA غير موقعة لأجهزة iOS:
   ```bash
   xcodebuild build \
     -project ios/QuranAlarm.xcodeproj \
     -scheme QuranAlarm \
     -configuration Release \
     -sdk iphoneos \
     -derivedDataPath ios/DerivedData \
     CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY=""
   ./ios/scripts/package_unsigned_ipa.sh \
     ios/DerivedData/Build/Products/Release-iphoneos/QuranAlarm.app \
     ios/build/QuranAlarm-unsigned.ipa
   ```

## نسخة أندرويد (Android): البناء والاختبار

كُتبت نسخة أندرويد بلغة Kotlin مع Jetpack Compose و Material 3 للأجهزة العاملة بنظام Android 8.0 (API 26) حتى Android 15 (API 35)، وتتطلب حزمة JDK 17 و Android SDK (API 35).

1. تشغيل اختبارات الوحدة:
   ```bash
   ./gradlew testDebugUnitTest
   ```

2. بناء نسخة Debug (يُحفظ الناتج في `app/build/outputs/apk/debug/app-debug.apk`):
   ```bash
   ./gradlew assembleDebug
   ```

3. فحص Lint والبناء الكامل:
   ```bash
   ./gradlew check
   ```

4. بناء نسخة Release موقعة محلياً:
   أنشئ ملف `keystore.properties` في جذر المشروع (مستبعد في `.gitignore`):
   ```properties
   storeFile=your-release-key.jks
   storePassword=YOUR_STORE_PASSWORD
   keyAlias=YOUR_KEY_ALIAS
   keyPassword=YOUR_KEY_PASSWORD
   ```
   ثم نفّذ أمر البناء ليحفظ الملف في `app/build/outputs/apk/release/app-release.apk`:
   ```bash
   ./gradlew assembleRelease
   ```

## خارطة الطريق والترخيص

يعرض ملف [roadmap.md](roadmap.md) مراحل بناء نسخة iOS واختباراتها. يخضع المشروع لرخصة [MIT License](LICENSE).
