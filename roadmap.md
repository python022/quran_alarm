# خارطة طريق نسخة الآيفون (iOS) لتطبيق منبه القرآن الكريم

توضح هذه الخارطة مراحل بناء النسخة الأصلية لنظام iOS بلغة Swift 5 و SwiftUI مع الحفاظ على نسخة أندرويد، ومشاركة صفحات المصحف والخطوط والصوتيات من مصدر واحد، والعمل الكامل دون اتصال بالإنترنت.

## ملخص المراحل

| المرحلة | الوصف | الحالة |
| :--- | :--- | :--- |
| المرحلة 1 | تأسيس مشروع iOS والهوية البصرية والخطوط والأصول المشتركة والصلاحيات | مكتملة |
| المرحلة 2 | طبقة البيانات وبنية المصحف ومحرك الصفحات والأسطر | مكتملة |
| المرحلة 3 | منطق المنبه ومجموعات مواقيت اليوم والتخزين والجدولة والصوت لنظام iOS | مكتملة |
| المرحلة 4 | واجهات SwiftUI وإدارة الجلسة والحالة | مكتملة |
| المرحلة 5 | اختبارات `XCTest` و `XCUITest` ومسار GitHub Actions لنظام iOS | مكتملة |
| المرحلة 6 | الرفع والتحقق الفعلي على GitHub Actions | مكتملة |

## المرحلة 1: تأسيس مشروع iOS والهوية البصرية والأصول المشتركة
- [x] تحديث `.gitignore` لاستبعاد ملفات Xcode المولدة (`ios/GeneratedResources/`، `ios/*.xcodeproj`، `ios/build/`، `ios/DerivedData/`) وتجنب تكرار الأصول الثنائية (160 ميجابايت) داخل Git.
- [x] إنشاء أيقونة iOS بمقاس `1024×1024` بصيغة RGB دون شفافية في `ios/QuranAlarm/Assets.xcassets/AppIcon.appiconset/AppIcon.png`.
- [x] إعداد `ios/QuranAlarm/Info.plist` باللغة العربية والوضع الداكن والخطوط المضمنة ومنع HTTP غير المشفر (`NSAllowsArbitraryLoads = false`)، وإضافة `ios/QuranAlarm/QuranAlarm.entitlements` لصلاحية `Time-Sensitive Notifications`، وتحديث `ios/QuranAlarm/PrivacyInfo.xcprivacy` بسببي `CA92.1` (UserDefaults) و `C617.1` (FileTimestamp).
- [x] منع الاتصال بالشبكة في الكود وفحوصات CI عبر حظر إذن `INTERNET` على أندرويد وفحص ملفات Swift على iOS من أي واجهات أو روابط شبكية.
- [x] كتابة سكربت `ios/scripts/prepare_ios_resources.sh` لنسخ صفحات المصحف الـ 604 وقاعدة بيانات `ayahinfo.db` وخطوط Cairo وتحويل النغمات وإنتاج ملفات `*_28s.caf` لإشعارات شاشة القفل، وسكربت `ios/scripts/package_unsigned_ipa.sh` لتجميع حزمة `.ipa`.
- [x] إعداد `ios/project.yml` لأداة XcodeGen بأهداف `QuranAlarm` و `QuranAlarmTests` و `QuranAlarmUITests`.
- [x] بناء نظام التصميم في `ios/QuranAlarm/Theme/` (`QuranColors.swift`، `QuranTypography.swift`، `QuranComponents.swift`).

## المرحلة 2: طبقة البيانات وبنية المصحف ومحرك الصفحات والأسطر
- [x] نقل بنية المصحف (`QuranStructure.swift`) لـ 114 سورة و 30 جزءاً و 60 حزباً، وحسابات التقدم للختمة والآيات داخل السورة الواحدة.
- [x] بناء نماذج الإحداثيات (`LineRect.swift`، `NormalizedLineRect.swift`) ومحرك التحويل (`CoordinateNormalizer.swift`) مع دعم FitCenter والتقاط السطر باللمس.
- [x] بناء قارئ قاعدة البيانات (`AyahInfoDatabase.swift` عبر `SQLite3`) والمستودع (`LineBoundsRepository.swift` عبر Swift `actor`).
- [x] بناء مدير صفحات المصحف (`QuranPageManager.swift`) لفك صور WebP عبر `ImageIO` وذاكرة `NSCache` بسعة 32 ميجابايت مع التحميل المسبق للصفحات المجاورة.
- [x] بناء شاشة عرض صفحة المصحف (`QuranPageView.swift`) بخلفية `#FFFDF5` وتظليل السطر المقروء وتجاهل عناوين السور.

## المرحلة 3: منطق المنبه والتخزين والجدولة والصوت
- [x] بناء نموذج المنبه (`AlarmItem.swift`) مع دعم مجموعات المواقيت اليومية (`DailyAlarmTime`) والورد المتسلسل والثابت وحساب الموعد القادم بالتقويم الميلادي (`Calendar(identifier: .gregorian)`).
- [x] إعداد النغمات المدمجة (`AlarmSoundPresets.swift`) واستيراد الملفات الصوتية المحلية (`CustomSoundStorage.swift`) بحد أقصى 15 ميجابايت مع تحويل أول 28 ثانية إلى `.caf` في `Library/Sounds`.
- [x] بناء مستودع المنبهات (`AlarmRepository.swift`) ومخزن استئناف الجلسة (`AlarmSessionStore.swift`) فوق `UserDefaults`.
- [x] بناء مدير الصوت والاهتزاز (`SmartAlarmAudioManager.swift`) عبر `AVAudioSession (.playback)` و `AVAudioPlayer` مع كتم الصوت عند بدء التلاوة.
- [x] بناء مجدول إشعارات iOS الحساسة للوقت (`IOSAlarmScheduler.swift`) ضمن سقف 60 إشعاراً محلياً، وفاحص جاهزية الجهاز (`IOSDeviceReadinessHelper.swift`).

## المرحلة 4: واجهات المستخدم وإدارة الجلسة
- [x] نقل منسقات النصوص والأرقام (`AlarmUiFormatters.swift`) مع تحويل الأرقام العربية الشرقية (`٠-٩`) إلى ASCII.
- [x] بناء منطق الإضافة والتعديل في `AddEditAlarmViewModel.swift` و `AddEditAlarmStateHolder.kt` مع دعم مجموعات مواقيت اليوم وحفظ نطاق الورد الملتف بعد الصفحة 604.
- [x] بناء إدارة الحالة والمنسق (`AlarmViewModel.swift`، `AlarmAlertViewModel.swift`، `AlarmSessionCoordinator.swift`) مع فرض القراءة المتسلسلة للأسطر ومراقبة تغير الوقت والمنطقة الزمنية.
- [x] بناء واجهات SwiftUI باتجاه RTL والوضع الداكن (`AlarmListView.swift`، `AlarmCardView.swift`، `IOSReliabilityWizardSheet.swift`، `TimeWheelPickerView.swift`، `SurahSearchPickerSheet.swift`، `AddEditAlarmView.swift`، `AddEditAlarmSections.swift`، `AlarmAlertView.swift`، `QuranAlarmApp.swift`).

## المرحلة 5: الاختبارات وخط أنابيب GitHub Actions
- [x] كتابة اختبارات الوحدة في `QuranAlarmTests` لجميع الطبقات (قاعدة البيانات، الإحداثيات، الجدولة، مجموعات المواقيت اليومية، تقدم الورد، الصوتيات، إدارة الجلسة).
- [x] كتابة اختبارات واجهة المستخدم على محاكي iPhone (`QuranAlarmUITests.swift`).
- [x] إعداد `.github/workflows/ios-ci.yml` و `.github/workflows/ci.yml` للتحقق من العزل الشبكي والخصوصية والبناء والاختبارات الآلية.

## المرحلة 6: الرفع والتحقق على GitHub Actions
- [x] مراجعة نظافة المستودع عبر `git status`.
- [x] تشغيل اختبارات الوحدة وفحص Lint وبناء Release لنسخة أندرويد محلياً.
- [x] الرفع إلى الفرع `main` والتحقق من نجاح مساري Android CI و iOS CI على GitHub Actions.
