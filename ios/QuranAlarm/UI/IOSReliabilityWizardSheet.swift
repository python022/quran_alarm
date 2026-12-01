import SwiftUI

public struct IOSReliabilityWizardSheet: View {
    public let status: IOSDeviceReadinessStatus
    public let onRefresh: () -> Void

    @Environment(\.dismiss) private var dismiss
    @StateObject private var testAudioManager = SmartAlarmAudioManager()
    @State private var isTestingSound = false

    public init(status: IOSDeviceReadinessStatus, onRefresh: @escaping () -> Void) {
        self.status = status
        self.onRefresh = onRefresh
    }

    public var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("جهاز iPhone (نظام iOS)")
                            .font(QuranTypography.cairo(13, weight: .semibold))
                            .foregroundColor(QuranColors.goldBadgeText)
                        Text("يعتمد الرنين على شاشة القفل في iOS على الإشعارات الحساسة للوقت (Time-Sensitive) التي تخترق نمط التركيز، بينما يخضع صوت القفل لمفتاح الصامت الفيزيائي ومستوى صوت الرنين والتنبيهات في النظام.")
                            .font(QuranTypography.cairo(12, weight: .regular))
                            .foregroundColor(QuranColors.textSecondary)
                            .lineSpacing(3)
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(QuranColors.bgElevated)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .stroke(QuranColors.borderSubtle, lineWidth: 1)
                    )

                    Text("متطلبات التنبيه الموثوق على iOS")
                        .font(QuranTypography.cairo(13, weight: .bold))
                        .foregroundColor(QuranColors.activePillText)

                    stepRow(
                        title: "إذن الإشعارات",
                        statusText: status.isNotificationsAuthorized ? "مفعّل ✓" : "يتطلب تفعيل",
                        isOk: status.isNotificationsAuthorized,
                        actionLabel: "فتح الإعدادات"
                    ) {
                        IOSDeviceReadinessHelper.openAppNotificationSettings()
                    }

                    stepRow(
                        title: "تفعيل صوت الإشعارات",
                        statusText: status.isSoundEnabled ? "مفعّل ✓" : "يتطلب تفعيل",
                        isOk: status.isSoundEnabled,
                        actionLabel: "فتح الإعدادات"
                    ) {
                        IOSDeviceReadinessHelper.openAppNotificationSettings()
                    }

                    if status.isTimeSensitiveSupported {
                        stepRow(
                            title: "الإشعارات الحساسة للوقت (Time-Sensitive)",
                            statusText: status.isTimeSensitiveEnabled ? "مفعّل ✓" : "يتطلب تفعيل لتجاوز نمط التركيز",
                            isOk: status.isTimeSensitiveEnabled,
                            actionLabel: "فتح الإعدادات"
                        ) {
                            IOSDeviceReadinessHelper.openAppNotificationSettings()
                        }
                    } else {
                        stepRow(
                            title: "الإشعارات الحساسة للوقت (Time-Sensitive)",
                            statusText: "يتطلب توقيع التطبيق بملف Apple Developer يدعم Time-Sensitive على الجهاز الحقيقي",
                            isOk: false,
                            actionLabel: nil,
                            onAction: {}
                        )
                    }

                    stepRow(
                        title: "مستوى صوت الوسائط داخل التطبيق",
                        statusText: status.isOutputVolumeLow
                            ? "تنبيه: مستوى الصوت منخفض (< 25%)، ارفع صوت الآيفون وتأكد من رفع صوت الرنين والتنبيهات"
                            : "مناسب ✓",
                        isOk: !status.isOutputVolumeLow,
                        actionLabel: nil,
                        onAction: {}
                    )

                    Button {
                        if isTestingSound {
                            testAudioManager.stopAlarm()
                            isTestingSound = false
                        } else {
                            isTestingSound = true
                            testAudioManager.previewSound(
                                soundUriString: AlarmSoundPresets.uriQuranAlert,
                                volumeLevel: 100,
                                durationMs: 4_000,
                                onError: { isTestingSound = false },
                                onComplete: { isTestingSound = false }
                            )
                        }
                    } label: {
                        Text(isTestingSound ? "إيقاف اختبار الصوت ⏹" : "اختبار صوت المنبه الآن ▶")
                            .font(QuranTypography.cairo(13, weight: .semibold))
                            .foregroundColor(isTestingSound ? QuranColors.textPrimary : QuranColors.ctaText)
                            .frame(maxWidth: .infinity)
                            .frame(height: 42)
                            .background(isTestingSound ? QuranColors.dangerRed : QuranColors.ctaBg)
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        Text("إرشادات ضرورية لمستخدمي iPhone:")
                            .font(QuranTypography.cairo(13, weight: .semibold))
                            .foregroundColor(QuranColors.goldBadgeText)
                        Text("• أوقف الوضع الصامت الجانبي (Silent Mode) وارفع «الرنين والتنبيهات» من إعدادات الأصوات والحس اللمسي؛ لأن نظام iOS يكتم إشعارات شاشة القفل عند تفعيل المفتاح الصامت الفيزيائي.\n• داخل التطبيق يتجاوز الصوتُ الوضعَ الصامت تلقائياً عبر مسار الوسائط، وإذا تم الخروج للشاشة الرئيسية قبل إتمام الورد يرسل التطبيق تذكيرات متتابعة لإعادتك لإكمال القراءة.")
                            .font(QuranTypography.cairo(12, weight: .regular))
                            .foregroundColor(QuranColors.textSecondary)
                            .lineSpacing(4)
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(QuranColors.goldBadgeBg)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .stroke(QuranColors.goldBadgeBorder, lineWidth: 1)
                    )
                }
                .padding(16)
            }
            .background(QuranColors.bgPrimary.ignoresSafeArea())
            .navigationTitle("معالج موثوقية المنبه")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("تم") {
                        testAudioManager.stopAlarm()
                        isTestingSound = false
                        onRefresh()
                        dismiss()
                    }
                    .font(QuranTypography.cairo(14, weight: .semibold))
                    .foregroundColor(QuranColors.ctaBg)
                }
            }
        }
        .onAppear(perform: onRefresh)
        .onDisappear {
            testAudioManager.stopAlarm()
            isTestingSound = false
        }
    }

    private func stepRow(
        title: String,
        statusText: String,
        isOk: Bool,
        actionLabel: String?,
        onAction: @escaping () -> Void
    ) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(QuranTypography.cairo(13, weight: .medium))
                    .foregroundColor(QuranColors.textPrimary)
                Text(statusText)
                    .font(QuranTypography.cairo(11, weight: .regular))
                    .foregroundColor(isOk ? QuranColors.activePillText : QuranColors.warningOrange)
            }
            Spacer()
            if !isOk, let actionLabel {
                Button(actionLabel, action: onAction)
                    .font(QuranTypography.cairo(12, weight: .semibold))
                    .foregroundColor(QuranColors.activePillText)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(QuranColors.bgElevated)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(QuranColors.borderSubtle, lineWidth: 1)
        )
    }
}
