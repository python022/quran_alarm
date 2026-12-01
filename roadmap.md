# خارطة طريق بناء نسخة الآيفون (iOS) — منبه القرآن الكريم

خارطة طريق مرحلية لبناء التطبيق الأصلي لنظام **iOS (iPhone)** بلغة **Swift 5 + SwiftUI** مع الحفاظ التام على نسخة الأندرويد الحالية، ومشاركة المصحف والخطوط والصوتيات دون تضخيم المستودع، والعمل دون اتصال بالإنترنت (100% Offline & Air-Gapped).

---

## نظرة عامة على المراحل

| المرحلة | الوصف | الحالة |
| :--- | :--- | :--- |
| المرحلة 1 | تأسيس مشروع iOS والهوية البصرية والخطوط والأصول المشتركة والصلاحيات | ✅ مكتملة |
| المرحلة 2 | طبقة البيانات وبنية المصحف الشريف ومحرك الصفحات والأسطر | ✅ مكتملة |
| المرحلة 3 | منطق المنبه والتخزين والجدولة والصوت لنظام iOS | ✅ مكتملة |
| المرحلة 4 | واجهات المستخدم الكاملة بلغة SwiftUI وإدارة الحالة | ✅ مكتملة |
| المرحلة 5 | الاختبارات الشاملة (`XCTest` & `XCUITest`) وخط أنابيب GitHub Actions لنظام iOS | ✅ مكتملة |
| المرحلة 6 | الرفع والاختبار الفعلي على GitHub Actions والتحقق من نجاح جميع الفحوصات | ✅ مكتملة |

---

## المرحلة 1: تأسيس مشروع iOS والهوية البصرية والخطوط والأصول المشتركة
- [x] تحديث `.gitignore` لاستبعاد ملفات Xcode المولدة (`ios/GeneratedResources/`، `ios/*.xcodeproj`، `ios/build/`، `ios/DerivedData/`) وعدم تكرار الأصول الثقيلة (160 ميجابايت) داخل Git.
- [x] إنشاء أيقونة التطبيق لنظام iOS بمقاس `1024×1024` (RGB بدون شفافية) في `ios/QuranAlarm/Assets.xcassets/AppIcon.appiconset/AppIcon.png`.
- [x] إنشاء `ios/QuranAlarm/Info.plist` (إعدادات العربية والوضع الداكن ولون شاشة الإقلاع `LaunchBackground` لمنع الوميض اللوني والخطوط المضمنة ومنع HTTP غير المشفر عبر `NSAllowsArbitraryLoads = false` دون تفعيل `UIBackgroundModes = audio` للالتزام بسياسات App Store)، وإضافة `ios/QuranAlarm/QuranAlarm.entitlements` لصلاحية `Time-Sensitive Notifications` (يتطلب تفعيلها الفعلي على جهاز آيفون حقيقي توقيعاً بـ Apple Developer Provisioning Profile)، وتحديث `ios/QuranAlarm/PrivacyInfo.xcprivacy` بسببي `CA92.1` (UserDefaults) و`C617.1` (FileTimestamp).
- [x] فرض العمل دون إنترنت في طبقة الكود والـ CI: حظر وإزالة إذن `INTERNET` على أندرويد (`tools:node="remove"` وفحص `merged_manifests`)، وفحص CI ساكن شامل لجميع واجهات الشبكة والروابط في iOS واستثناء الملفات المولدة من iCloud Backup.
- [x] إنشاء السكربتات التنفيذية (`ios/scripts/prepare_ios_resources.sh` لنسخ صفحات المصحف الـ 604 وقاعدة بيانات `ayahinfo.db` وخطوط Cairo وتحويل النغمات الـ 3 المدمجة وإنتاج ملفات `*_28s.caf` بتدرج خفوت ناعم لإشعارات iOS، و`ios/scripts/package_unsigned_ipa.sh` لتجميع `.ipa`).
- [x] إنشاء `ios/project.yml` لـ XcodeGen (أهداف `QuranAlarm`، `QuranAlarmTests`، `QuranAlarmUITests` مع ربط `CODE_SIGN_ENTITLEMENTS` ومخطط الاختبار المشترك).
- [x] بناء نظام التصميم الموحد في `ios/QuranAlarm/Theme/` (`QuranColors.swift`، `QuranTypography.swift` بالأسماء الدقيقة لخطوط Cairo، و`QuranComponents.swift` للكبسولات والبطاقات الذهبية والقوائم القابلة للطي).

## المرحلة 2: طبقة البيانات وبنية المصحف الشريف ومحرك الصفحات والأسطر
- [x] نقل بنية القرآن الكريم (`QuranStructure.swift`) كاملة: 114 سورة، 30 جزءاً، 60 حزباً، وحسابات التوقع للختمة والورد، ونظام الآيات داخل السورة الواحدة.
- [x] بناء نماذج الإحداثيات (`LineRect.swift`، `NormalizedLineRect.swift`) ومحرك التحويل (`CoordinateNormalizer.swift`) مع دعم FitCenter والتقاط السطر باللمس.
- [x] بناء محرك قاعدة البيانات المحلية (`AyahInfoDatabase.swift` عبر `SQLite3`) والمستودع (`LineBoundsRepository.swift` عبر Swift `actor` للإلغاء التعاوني) مع استعلام خفيف لسطر البسملة ومنع تكرار استعلامات الصفحة الواحدة.
- [x] بناء مدير صفحات المصحف (`QuranPageManager.swift`) لفك تشفير صور WebP عبر `ImageIO` و`NSCache` بميزانية 32 ميجابايت مع التحميل المسبق للصفحات المجاورة.
- [x] بناء شاشة عرض صفحة المصحف (`QuranPageView.swift`) بخلفية `#FFFDF5` وتخزين مؤقت لإسقاطات السطور وتظليل السطر المقروء وتجاهل عناوين السور.

## المرحلة 3: منطق المنبه والتخزين والجدولة والصوت لنظام iOS
- [x] نقل نموذج المنبه (`AlarmItem.swift` مع `sanitized()` و`validated(...)`) ومنطق الورد المتسلسل والثابت وحساب الموعد القادم باستخدام التقويم الميلادي (`Calendar(identifier: .gregorian)`).
- [x] بناء إعدادات النغمات المدمجة (`AlarmSoundPresets.swift`) ومحرك استيراد الملفات الصوتية المحلية (`CustomSoundStorage.swift`) مع حدود الحجم 15 ميجابايت وتحويل أول 28 ثانية إلى `.caf` داخل `Library/Sounds` لتشغيلها على شاشة القفل.
- [x] بناء مستودع المنبهات (`AlarmRepository.swift`) ومخزن استئناف الجلسة (`AlarmSessionStore.swift`) فوق `UserDefaults`.
- [x] بناء مدير الصوت والاهتزاز (`SmartAlarmAudioManager.swift`) عبر `AVAudioSession (.playback)` و`AVAudioPlayer` مع كتم الصوت فوراً عند بدء القراءة أو إغلاق المعاينة بالخلفية.
- [x] بناء مجدول إشعارات iOS الحساسة للوقت (`IOSAlarmScheduler.swift` بإلغاء متزامن حتمي خالٍ من سباقات التزامن، والحفاظ على الجدول الأسبوعي عند التأجيل، واحترام حد 60 طلباً أقل من سقف Apple البالغ 64، وتجديد التتابعات مع حماية نافذة 95 ثانية) وفاحص الجاهزية (`IOSDeviceReadinessHelper.swift`).

## المرحلة 4: واجهات المستخدم الكاملة بلغة SwiftUI وإدارة الحالة
- [x] نقل منسقات النصوص العربية والأرقام (`AlarmUiFormatters.swift`) مع دعم تطبيع الأرقام العربية الشرقية (`٠-٩`) إلى ASCII والحفاظ على أرقام الساعة الإنجليزية (`en_US_POSIX`).
- [x] عزل منطق الإضافة والتعديل في `AddEditAlarmViewModel.swift` (iOS) و`AddEditAlarmStateHolder.kt` (Android) مع حفظ عدد صفحات الورد المتسلسل الملتف بعد الصفحة 604 وتمرير الورد المختار للمعاينة الحية.
- [x] بناء منسق الجلسة وإدارة الحالة (`AlarmViewModel.swift`، `AlarmAlertViewModel.swift`، `AlarmSessionCoordinator.swift`) مع فرض التلاوة المتسلسلة للأسطر (`allowDirectJump = false`)، وكتم المتابعات عند بدء القراءة أو إتمام المنبه، ومراقبة `scenePhase` وتغيّر الوقت والمنطقة الزمنية.
- [x] بناء واجهات SwiftUI كاملة باتجاه RTL والوضع الداكن باستخدام عجلات `Cairo` الأصلية (`CairoWheelPicker`):
  - `AlarmListView.swift` و`AlarmCardView.swift` و`IOSReliabilityWizardSheet.swift`.
  - `TimeWheelPickerView.swift` و`SurahSearchPickerSheet.swift`.
  - `AddEditAlarmView.swift` و`AddEditAlarmSections.swift` و`AlarmAlertView.swift`.
  - `QuranAlarmApp.swift` مع دعم أعلام الاختبار `-UITestResetState` و`-UITestMode`.

## المرحلة 5: الاختبارات الشاملة (`XCTest` & `XCUITest`) وخط أنابيب GitHub Actions لنظام iOS
- [x] كتابة اختبارات الوحدة (`QuranAlarmTests`):
  - `DesignSystemAndGuardsTests.swift`
  - `QuranStructureAndWirdTests.swift`
  - `AyahInfoDatabaseTests.swift` (اختبار جميع الصفحات الـ 604 بدون تداخل)
  - `CoordinateNormalizerTests.swift`
  - `QuranPageManagerTests.swift`
  - `AlarmFormattersAndRecurrenceTests.swift`
  - `AlarmAlertViewModelTests.swift` (تشمل فرض القراءة المتسلسلة وإلغاء منبه المرة الواحدة)
  - `AudioAssetsIntegrityTests.swift`
  - `IOSAlarmSchedulerTests.swift`
  - `CustomSoundStorageTests.swift`
  - `AlarmSessionCoordinatorTests.swift`
  - `AddEditAndAlarmViewModelTests.swift`
- [x] كتابة اختبارات واجهة المستخدم على محاكي iPhone (`QuranAlarmUITests.swift`).
- [x] تحديث ملفات `.github/workflows/ios-ci.yml` و`.github/workflows/ci.yml` بفلاتر `paths` والتحقق الموسّع من الخصوصية والـ Entitlements والـ Privacy Manifest.
- [x] تحديث `README.md` لتوثيق نسخة iOS بجانب نسخة أندرويد.

## المرحلة 6: الرفع والاختبار الفعلي على GitHub Actions والتحقق من نجاح جميع الفحوصات
- [x] مراجعة النظافة والملفات المرفوعة عبر `git status` للتأكد من خلو المستودع من الملفات المولدة الثقيلة.
- [x] التحقق المحلي من اختبارات الوحدة والـ Lint لنسخة أندرويد.
- [x] الرفع إلى `main` والتحقق من نجاح مساري `Android CI & Quality Gates` و`iOS CI & Simulator Quality Gates` على GitHub Actions.
