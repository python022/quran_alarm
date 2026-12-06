import SwiftUI

public struct IOSReliabilityWizardSheet: View {
    public let status: IOSDeviceReadinessStatus
    public let onRefresh: () -> Void

    @Environment(\.dismiss) private var dismiss

    public init(status: IOSDeviceReadinessStatus, onRefresh: @escaping () -> Void) {
        self.status = status
        self.onRefresh = onRefresh
    }

    public var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("إعدادات iPhone")
                            .font(QuranTypography.cairo(13, weight: .semibold))
                            .foregroundColor(QuranColors.goldBadgeText)
                        Text("يرن المنبه على شاشة القفل عبر الإشعارات الحساسة للوقت (Time-Sensitive)، ويتبع مستوى الصوت في جهازك.")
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

                    Text("الإعدادات المطلوبة")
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
                            statusText: status.isTimeSensitiveEnabled ? "مفعّل ✓" : "يتطلب تفعيل",
                            isOk: status.isTimeSensitiveEnabled,
                            actionLabel: "فتح الإعدادات"
                        ) {
                            IOSDeviceReadinessHelper.openAppNotificationSettings()
                        }
                    } else {
                        stepRow(
                            title: "الإشعارات الحساسة للوقت (Time-Sensitive)",
                            statusText: "يتطلب تفعيل صلاحية Time-Sensitive في ملف التوقيع",
                            isOk: false,
                            actionLabel: nil,
                            onAction: {}
                        )
                    }

                    if status.isOutputVolumeLow {
                        stepRow(
                            title: "مستوى صوت الوسائط في الآيفون",
                            statusText: "صوت الآيفون منخفض حالياً؛ ارفعه ليُسمع المنبه بوضوح",
                            isOk: false,
                            actionLabel: nil,
                            onAction: {}
                        )
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        Text("تنبيهات مفيدة")
                            .font(QuranTypography.cairo(13, weight: .semibold))
                            .foregroundColor(QuranColors.goldBadgeText)
                        Text("أوقف الوضع الصامت ليصل صوت الإشعار على شاشة القفل، وارفع صوت الوسائط في الجهاز لأن شريط الصوت يضبط النسبة داخل التطبيق. عند فتح شاشة المنبه يعمل الصوت مباشرة، ويتوقف فور ضغط «بدء قراءة الورد».")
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
            .navigationTitle("إعدادات عمل المنبه")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("تم") {
                        onRefresh()
                        dismiss()
                    }
                    .font(QuranTypography.cairo(14, weight: .semibold))
                    .foregroundColor(QuranColors.ctaBg)
                }
            }
        }
        .onAppear(perform: onRefresh)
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
