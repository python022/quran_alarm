import SwiftUI
import UniformTypeIdentifiers

public struct AddEditAlarmView: View {
    public let onDismiss: () -> Void
    public let onSave: (AlarmItem) -> Void
    public let onDelete: ((Int) -> Void)?
    public let onPreviewAlarm: (PreviewAlarmConfiguration) -> Void

    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var viewModel: AddEditAlarmViewModel
    @StateObject private var audioManager = SmartAlarmAudioManager()

    @State private var isSoundSectionExpanded = false
    @State private var isRepeatSectionExpanded = false
    @State private var isLabelSectionExpanded = false

    @State private var showStartSurahPicker = false
    @State private var showEndSurahPicker = false
    @State private var showStartPageInputDialog = false
    @State private var showEndPageInputDialog = false
    @State private var showFileImporter = false

    @State private var showSaveConfirmDialog = false
    @State private var showDeleteConfirmDialog = false
    @State private var isPlayingPreview = false

    private let daysList: [(Int, String)] = [
        (AlarmItem.saturday, "السبت"),
        (AlarmItem.sunday, "الأحد"),
        (AlarmItem.monday, "الاثنين"),
        (AlarmItem.tuesday, "الثلاثاء"),
        (AlarmItem.wednesday, "الأربعاء"),
        (AlarmItem.thursday, "الخميس"),
        (AlarmItem.friday, "الجمعة")
    ]

    public init(
        alarmToEdit: AlarmItem? = nil,
        existingAlarmIds: Set<Int> = [],
        onDismiss: @escaping () -> Void,
        onSave: @escaping (AlarmItem) -> Void,
        onDelete: ((Int) -> Void)? = nil,
        onPreviewAlarm: @escaping (PreviewAlarmConfiguration) -> Void
    ) {
        self.onDismiss = onDismiss
        self.onSave = onSave
        self.onDelete = onDelete
        self.onPreviewAlarm = onPreviewAlarm
        _viewModel = StateObject(
            wrappedValue: AddEditAlarmViewModel(
                alarmToEdit: alarmToEdit,
                existingAlarmIds: existingAlarmIds
            )
        )
    }

    public var body: some View {
        let activeSessions = viewModel.activeDailySessionsCount
        let forecast = QuranStructure.calculateKhatmaForecast(
            startPage: viewModel.startPage,
            dailyPages: viewModel.calculatedPageCount * activeSessions
        )

        ZStack {
            QuranColors.bgPrimary.ignoresSafeArea()

            VStack(spacing: 0) {
                topBar

                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        Text(
                            viewModel.isMultiTimeGroup
                                ? "وقت الموعد المحدد (\(viewModel.selectedSlotIndex + 1) من \(viewModel.dailySlots.count))"
                                : "وقت المنبه"
                        )
                            .font(QuranTypography.cairo(15, weight: .semibold))
                            .foregroundColor(QuranColors.textPrimary)

                        ModernIslamicTimePickerCard(
                            hour12: Binding(
                                get: { viewModel.hour12 },
                                set: { viewModel.setWheelHour12($0) }
                            ),
                            minute: Binding(
                                get: { viewModel.minute },
                                set: { viewModel.setWheelMinute($0) }
                            ),
                            isAm: Binding(
                                get: { viewModel.isAm },
                                set: { viewModel.setWheelIsAm($0) }
                            )
                        )

                        countdownText

                        DailyTimeGroupSection(
                            dailySlots: viewModel.dailySlots,
                            selectedSlotIndex: viewModel.selectedSlotIndex,
                            selectedSlotLabel: viewModel.selectedSlotLabel,
                            onSelectSlot: { viewModel.selectDailySlot($0) },
                            onAddSlot: {
                                if !viewModel.addDailySlot() {
                                    viewModel.validationBannerMessage = "الحد الأقصى 12 موعداً في اليوم الواحد"
                                } else {
                                    viewModel.validationBannerMessage = nil
                                }
                            },
                            onRemoveSlot: { viewModel.removeDailySlot($0) },
                            onToggleSlotEnabled: { idx in
                                if !viewModel.toggleDailySlotEnabled(idx) {
                                    viewModel.validationBannerMessage = "يجب إبقاء وقت واحد مفعّل على الأقل، أو أوقف المنبه بالكامل من القائمة"
                                } else {
                                    viewModel.validationBannerMessage = nil
                                }
                            },
                            onSlotLabelChanged: { viewModel.updateSelectedSlotLabel($0) },
                            onApplyPreset: { viewModel.applyDailySchedulePreset($0) },
                            onGenerateEveryFourHours: { viewModel.generateIntervalSlots(intervalHours: 4, count: 4) },
                            onResetSingleTime: { viewModel.resetToSingleTime() }
                        )

                        WirdConfigurationSection(
                            selectionMode: viewModel.selectionMode,
                            selectedStartSurah: viewModel.selectedStartSurah,
                            selectedEndSurah: viewModel.selectedEndSurah,
                            selectedStartHizb: viewModel.selectedStartHizb,
                            selectedEndHizb: viewModel.selectedEndHizb,
                            selectedStartJuz: viewModel.selectedStartJuz,
                            selectedEndJuz: viewModel.selectedEndJuz,
                            startPage: viewModel.startPage,
                            endPage: viewModel.effectiveEndPage,
                            useAyahCount: viewModel.useAyahCount,
                            startAyahInput: viewModel.startAyahInput,
                            dailyAyahCountInput: viewModel.dailyAyahCountInput,
                            isAyahModeActive: viewModel.isAyahModeActive,
                            isSequential: viewModel.isSequential,
                            calculatedPageCount: viewModel.calculatedPageCount,
                            activeDailySessionsCount: activeSessions,
                            forecast: forecast,
                            onSelectMode: viewModel.syncPagesToMode,
                            onStartSurahSelected: viewModel.selectStartSurah,
                            onEndSurahSelected: viewModel.selectEndSurah,
                            onOpenStartSurahPicker: { showStartSurahPicker = true },
                            onOpenEndSurahPicker: { showEndSurahPicker = true },
                            onOpenStartPageInput: { showStartPageInputDialog = true },
                            onOpenEndPageInput: { showEndPageInputDialog = true },
                            onStartHizbSelected: viewModel.selectStartHizb,
                            onEndHizbSelected: viewModel.selectEndHizb,
                            onStartJuzSelected: viewModel.selectStartJuz,
                            onEndJuzSelected: viewModel.selectEndJuz,
                            onStartPageSelected: viewModel.selectStartPage,
                            onEndPageSelected: viewModel.selectEndPage,
                            onQuickPortionSelected: viewModel.selectQuickPortion,
                            onToggleAyahCount: viewModel.toggleAyahCount,
                            onStartAyahChanged: { viewModel.startAyahInput = $0 },
                            onDailyAyahCountChanged: { viewModel.dailyAyahCountInput = $0 },
                            onSequentialChanged: { viewModel.isSequential = $0 }
                        )

                        let soundSummary = "\(AlarmUiFormatters.formatCompactSoundTitle(viewModel.selectedSoundTitle)) • \(Int(viewModel.volumeLevel))%\(viewModel.isVibrate ? " • اهتزاز" : "")"
                        CollapsibleSettingCard(
                            title: "النغمة والصوت",
                            summary: soundSummary,
                            isExpanded: isSoundSectionExpanded,
                            accessibilityId: "section_sound",
                            onToggle: { withAnimation { isSoundSectionExpanded.toggle() } }
                        ) {
                            AlarmAudioAndSoundSection(
                                volumeLevel: $viewModel.volumeLevel,
                                isVibrate: $viewModel.isVibrate,
                                selectedSoundUri: viewModel.selectedSoundUri,
                                selectedSoundTitle: viewModel.selectedSoundTitle,
                                isPlayingPreview: isPlayingPreview,
                                onVolumeChanged: { newVol in
                                    if isPlayingPreview {
                                        audioManager.updateVolume(Int(newVol))
                                    }
                                },
                                onVolumeEditingChanged: { editing in
                                    if !editing && !isPlayingPreview {
                                        playPreview(uriStr: viewModel.selectedSoundUri, isShort: true)
                                    }
                                },
                                onTogglePreview: {
                                    if isPlayingPreview { stopPreview() } else { playPreview(uriStr: viewModel.selectedSoundUri) }
                                },
                                onSelectPreset: { uriStr, title in
                                    viewModel.selectedSoundUri = uriStr
                                    viewModel.selectedSoundTitle = AlarmUiFormatters.formatCompactSoundTitle(title)
                                    playPreview(uriStr: uriStr)
                                },
                                onOpenFileImporter: { showFileImporter = true }
                            )
                        }

                        CollapsibleSettingCard(
                            title: "التكرار",
                            summary: AlarmUiFormatters.formatRepeatDays(viewModel.repeatDays),
                            isExpanded: isRepeatSectionExpanded,
                            accessibilityId: "section_repeat",
                            onToggle: { withAnimation { isRepeatSectionExpanded.toggle() } }
                        ) {
                            RepeatSelectionContent(daysList: daysList, repeatDays: $viewModel.repeatDays)
                        }

                        CollapsibleSettingCard(
                            title: "تسمية المنبه",
                            summary: viewModel.label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "ورد القرآن الكريم" : viewModel.label,
                            isExpanded: isLabelSectionExpanded,
                            accessibilityId: "section_label",
                            onToggle: { withAnimation { isLabelSectionExpanded.toggle() } }
                        ) {
                            LabelSelectionContent(label: $viewModel.label) { preset in
                                viewModel.applyLabelPreset(preset)
                            }
                        }

                        if viewModel.isEditMode, onDelete != nil, viewModel.alarmToEdit != nil {
                            Button {
                                showDeleteConfirmDialog = true
                            } label: {
                                HStack(spacing: 8) {
                                    Image(systemName: "trash.fill")
                                        .font(.system(size: 16))
                                    Text("حذف المنبه")
                                        .font(QuranTypography.cairo(15, weight: .semibold))
                                }
                                .foregroundColor(QuranColors.dangerRed)
                                .frame(maxWidth: .infinity)
                                .frame(height: 48)
                                .overlay(
                                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                                        .stroke(QuranColors.dangerRed.opacity(0.65), lineWidth: 1)
                                )
                            }
                            .accessibilityIdentifier("delete_alarm_button")
                            .padding(.top, 4)
                        }

                        if let err = viewModel.validationBannerMessage {
                            Text(err)
                                .font(QuranTypography.cairo(12, weight: .semibold))
                                .foregroundColor(QuranColors.dangerRed)
                                .frame(maxWidth: .infinity, alignment: .center)
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 14)
                    .padding(.bottom, 28)
                }
                .accessibilityIdentifier("add_edit_scroll_view")

                bottomBar
            }

            if showStartPageInputDialog {
                PageDirectInputModal(
                    title: "إدخال صفحة البداية",
                    initialPage: viewModel.startPage,
                    minAllowedPage: 1,
                    onDismiss: { showStartPageInputDialog = false },
                    onConfirmPage: { entered in
                        viewModel.selectStartPage(entered)
                    }
                )
            }

            if showEndPageInputDialog {
                PageDirectInputModal(
                    title: "إدخال صفحة الانتهاء",
                    initialPage: viewModel.effectiveEndPage,
                    minAllowedPage: viewModel.startPage,
                    onDismiss: { showEndPageInputDialog = false },
                    onConfirmPage: { entered in
                        viewModel.selectEndPage(entered)
                    }
                )
            }

            if showSaveConfirmDialog {
                saveConfirmationModal
            }

            if showDeleteConfirmDialog, let editAlarm = viewModel.alarmToEdit {
                deleteConfirmationModal(for: editAlarm)
            }
        }
        .task(id: "\(viewModel.selectionMode.rawValue)_\(viewModel.selectedStartSurah)_\(viewModel.selectedEndSurah)_\(viewModel.useAyahCount)_\(viewModel.startAyahInput)_\(viewModel.dailyAyahCountInput)") {
            await viewModel.syncAyahPagesIfActive()
        }
        .sheet(isPresented: $showStartSurahPicker) {
            SurahSearchPickerSheet(title: "اختر سورة البداية") { surah in
                viewModel.selectStartSurah(surah.number)
            }
            .environment(\.layoutDirection, .rightToLeft)
            .preferredColorScheme(.dark)
        }
        .sheet(isPresented: $showEndSurahPicker) {
            SurahSearchPickerSheet(title: "اختر سورة الانتهاء") { surah in
                viewModel.selectEndSurah(surah.number)
            }
            .environment(\.layoutDirection, .rightToLeft)
            .preferredColorScheme(.dark)
        }
        .fileImporter(
            isPresented: $showFileImporter,
            allowedContentTypes: [.audio],
            allowsMultipleSelection: false
        ) { result in
            if case .success(let urls) = result, let pickedURL = urls.first {
                Task.detached(priority: .userInitiated) {
                    let imported = CustomSoundStorage.importAudio(from: pickedURL)
                    await MainActor.run {
                        if let imported {
                            if let copied = imported.copiedURL {
                                viewModel.pendingCopiedURLs.append(copied)
                            }
                            viewModel.selectedSoundUri = imported.uriString
                            viewModel.selectedSoundTitle = AlarmUiFormatters.formatCompactSoundTitle(imported.displayName)
                            viewModel.validationBannerMessage = nil
                            playPreview(uriStr: imported.uriString)
                        } else {
                            viewModel.validationBannerMessage = "تعذر فتح الملف. اختر ملفاً صوتياً بحجم يقل عن 15 ميجابايت"
                        }
                    }
                }
            }
        }
        .onChange(of: scenePhase) { phase in
            if phase == .background {
                stopPreview()
            }
        }
        .onDisappear {
            stopPreview()
            let keptPath = viewModel.isAlarmSaved
                ? viewModel.selectedSoundUri.flatMap { CustomSoundStorage.resolveSafeCustomSoundURL(uriString: $0)?.path }
                : nil
            for url in viewModel.pendingCopiedURLs where url.path != keptPath {
                CustomSoundStorage.deleteIfUnused(uriString: url.absoluteString, stillReferenced: false)
            }
        }
    }

    private var topBar: some View {
        HStack(spacing: 8) {
            Button {
                stopPreview()
                onDismiss()
            } label: {
                Image(systemName: "arrow.forward")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundColor(QuranColors.textPrimary)
                    .padding(6)
            }
            .accessibilityLabel("رجوع")

            Text(viewModel.isEditMode ? "تعديل المنبه" : "منبه جديد")
                .font(QuranTypography.cairo(18, weight: .bold))
                .foregroundColor(QuranColors.textPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.85)

            Spacer()

            Button {
                stopPreview()
                onPreviewAlarm(viewModel.buildPreviewConfiguration())
            } label: {
                Text("معاينة")
                    .font(QuranTypography.cairo(12, weight: .semibold))
                    .foregroundColor(QuranColors.activePillText)
                    .padding(.horizontal, 12)
                    .frame(height: 34)
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .stroke(QuranColors.activePillBorder, lineWidth: 1)
                    )
            }
            .accessibilityIdentifier("preview_alarm_button")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(QuranColors.bgElevated)
    }

    private var countdownText: some View {
        let normalizedSlots = AlarmItem.normalizeDailyTimes(viewModel.dailySlots)
        let primarySlot = normalizedSlots.first(where: \.isEnabled) ?? normalizedSlots.first
        let current24 = primarySlot?.hour ?? AlarmUiFormatters.toHour24(hour12: viewModel.hour12, isAm: viewModel.isAm)
        let currentMin = primarySlot?.minute ?? viewModel.minute
        let previewAlarm = AlarmItem(
            id: 0,
            hour: current24,
            minute: currentMin,
            repeatDays: viewModel.repeatDays,
            dailyTimes: normalizedSlots.count > 1 ? normalizedSlots : []
        )
        let trigger = previewAlarm.getNextTriggerMillis()
        let dayName: String? = (1...6).contains(viewModel.repeatDays.count)
            ? AlarmUiFormatters.getDayName(
                AlarmItem.gregorianCalendar().component(.weekday, from: Date(timeIntervalSince1970: Double(trigger) / 1000.0))
            )
            : nil
        let text = "⏰ " + AlarmUiFormatters.formatNextAlarmCountdown(
            triggerMillis: trigger,
            targetDayName: dayName
        )

        return Text(text)
            .font(QuranTypography.cairo(13, weight: .medium))
            .foregroundColor(QuranColors.activePillText)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
    }

    private var bottomBar: some View {
        HStack(spacing: 10) {
            Button {
                if viewModel.isCurrentRangeInverted {
                    viewModel.validationBannerMessage = "يجب أن تكون البداية قبل النهاية أو مساوية لها"
                } else {
                    viewModel.validationBannerMessage = nil
                    showSaveConfirmDialog = true
                }
            } label: {
                Text(viewModel.isEditMode ? "حفظ التعديلات" : "حفظ المنبه")
                    .font(QuranTypography.cairo(16, weight: .semibold))
                    .foregroundColor(QuranColors.ctaText)
                    .frame(maxWidth: .infinity)
                    .frame(height: 52)
                    .background(QuranColors.ctaBg)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
            .disabled(viewModel.isSaving)
            .accessibilityIdentifier("save_alarm_button")

            Button {
                stopPreview()
                onDismiss()
            } label: {
                Text("إلغاء")
                    .font(QuranTypography.cairo(15, weight: .semibold))
                    .foregroundColor(QuranColors.textSecondary)
                    .frame(width: 106, height: 52)
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .stroke(QuranColors.borderSubtle, lineWidth: 1)
                    )
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(QuranColors.bgCard)
        .overlay(
            Rectangle()
                .frame(height: 1)
                .foregroundColor(QuranColors.borderSubtle),
            alignment: .top
        )
    }

    private var saveConfirmationModal: some View {
        let count = viewModel.calculatedPageCount
        let isVeryLarge = count > 20
        let isModeratelyLarge = (11...20).contains(count)
        let rangeText: String = {
            if viewModel.isAyahModeActive {
                let surah = QuranStructure.getSurahByNumber(viewModel.selectedStartSurah)
                let safeStart = min(max(viewModel.startAyahInput, 1), surah.ayahCount)
                let safeDaily = min(max(viewModel.dailyAyahCountInput, 1), surah.ayahCount)
                let safeEnd = QuranStructure.computeEndAyah(
                    surahNumber: viewModel.selectedStartSurah,
                    startAyah: safeStart,
                    dailyAyahCount: safeDaily
                ) ?? safeStart
                return "سورة \(surah.nameArabic) • من آية \(safeStart) إلى آية \(safeEnd) (\(AlarmUiFormatters.formatAyahsCount(safeDaily)))"
            }
            return AlarmUiFormatters.formatPageRangeSummary(startPage: viewModel.startPage, endPage: viewModel.effectiveEndPage)
        }()
        let estimatedTime: String = {
            if viewModel.isAyahModeActive {
                let surah = QuranStructure.getSurahByNumber(viewModel.selectedStartSurah)
                return AlarmUiFormatters.formatEstimatedReadingTime(
                    pageCount: count,
                    ayahCount: min(max(viewModel.dailyAyahCountInput, 1), surah.ayahCount),
                    surahTotalAyahs: surah.ayahCount
                )
            }
            return AlarmUiFormatters.formatEstimatedReadingTime(pageCount: count)
        }()

        return ZStack {
            Color.black.opacity(0.65).ignoresSafeArea()
            VStack(alignment: .leading, spacing: 12) {
                Text("تأكيد حجم الورد")
                    .font(QuranTypography.cairo(18, weight: .bold))
                    .foregroundColor(QuranColors.textPrimary)

                VStack(alignment: .leading, spacing: 4) {
                    Text("النطاق المختار: \(rangeText)")
                        .font(QuranTypography.cairo(14, weight: .semibold))
                        .foregroundColor(QuranColors.textPrimary)
                    Text(
                        viewModel.activeDailySessionsCount > 1
                            ? "في كل موعد: \(AlarmUiFormatters.formatPagesCount(count)) • مجموع اليوم (\(viewModel.activeDailySessionsCount) مواقيت): \(AlarmUiFormatters.formatPagesCount(count * viewModel.activeDailySessionsCount))"
                            : "عدد الصفحات: \(AlarmUiFormatters.formatPagesCount(count))"
                    )
                        .font(QuranTypography.cairo(13, weight: .medium))
                        .foregroundColor(QuranColors.activePillText)
                    Text("وقت القراءة في كل موعد: \(estimatedTime)")
                        .font(QuranTypography.cairo(13, weight: .medium))
                        .foregroundColor(QuranColors.goldBadgeText)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
                .background(QuranColors.bgElevated)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .stroke(QuranColors.borderSubtle, lineWidth: 1)
                )

                if isVeryLarge || isModeratelyLarge {
                    let warnColor = isVeryLarge ? QuranColors.dangerRed : QuranColors.warningOrange
                    let warnBg = isVeryLarge ? QuranColors.dangerRedBg : QuranColors.warningOrangeBg
                    let warnMsg = isVeryLarge
                        ? "الورد طويل (\(AlarmUiFormatters.formatPagesCount(count)))، ولن يُغلق المنبه حتى تكمل قراءته."
                        : "الورد طويل (\(AlarmUiFormatters.formatPagesCount(count)))، راجعه قبل الحفظ."
                    Text(warnMsg)
                        .font(QuranTypography.cairo(13, weight: .semibold))
                        .foregroundColor(warnColor)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(12)
                        .background(warnBg)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .stroke(warnColor, lineWidth: 1)
                        )
                }

                HStack(spacing: 10) {
                    Button {
                        showSaveConfirmDialog = false
                        persistAndSave()
                    } label: {
                        Text("موافق وحفظ")
                            .font(QuranTypography.cairo(14, weight: .semibold))
                            .foregroundColor(isVeryLarge ? QuranColors.textPrimary : QuranColors.ctaText)
                            .frame(maxWidth: .infinity)
                            .frame(height: 44)
                            .background(isVeryLarge ? QuranColors.dangerRed : QuranColors.ctaBg)
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                    .disabled(viewModel.isSaving)
                    .accessibilityIdentifier("confirm_save_wird_button")

                    Button {
                        showSaveConfirmDialog = false
                    } label: {
                        Text("تعديل")
                            .font(QuranTypography.cairo(14, weight: .semibold))
                            .foregroundColor(QuranColors.textSecondary)
                            .padding(.horizontal, 18)
                            .frame(height: 44)
                            .overlay(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .stroke(QuranColors.borderSubtle, lineWidth: 1)
                            )
                    }
                }
            }
            .padding(20)
            .background(QuranColors.bgCard)
            .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .stroke(QuranColors.borderSubtle, lineWidth: 1)
            )
            .padding(.horizontal, 24)
        }
    }

    private func deleteConfirmationModal(for editAlarm: AlarmItem) -> some View {
        ZStack {
            Color.black.opacity(0.65).ignoresSafeArea()
            VStack(alignment: .leading, spacing: 14) {
                Text("تأكيد حذف المنبه")
                    .font(QuranTypography.cairo(18, weight: .bold))
                    .foregroundColor(QuranColors.textPrimary)

                Text("هل تريد حذف منبه (\(editAlarm.label)) الساعة \(AlarmUiFormatters.formatTime12Hour(hour: editAlarm.hour, minute: editAlarm.minute))؟")
                    .font(QuranTypography.cairo(14, weight: .regular))
                    .foregroundColor(QuranColors.textSecondary)

                HStack(spacing: 10) {
                    Button {
                        showDeleteConfirmDialog = false
                        stopPreview()
                        onDelete?(editAlarm.id)
                    } label: {
                        Text("حذف")
                            .font(QuranTypography.cairo(14, weight: .semibold))
                            .foregroundColor(QuranColors.textPrimary)
                            .frame(maxWidth: .infinity)
                            .frame(height: 44)
                            .background(QuranColors.dangerRed)
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                    .accessibilityIdentifier("confirm_delete_alarm_button")

                    Button {
                        showDeleteConfirmDialog = false
                    } label: {
                        Text("إلغاء")
                            .font(QuranTypography.cairo(14, weight: .semibold))
                            .foregroundColor(QuranColors.textSecondary)
                            .padding(.horizontal, 18)
                            .frame(height: 44)
                            .overlay(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .stroke(QuranColors.borderSubtle, lineWidth: 1)
                            )
                    }
                }
            }
            .padding(20)
            .background(QuranColors.bgCard)
            .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .stroke(QuranColors.borderSubtle, lineWidth: 1)
            )
            .padding(.horizontal, 24)
        }
    }

    private func stopPreview() {
        audioManager.stopAlarm()
        isPlayingPreview = false
    }

    private func playPreview(uriStr: String?, isShort: Bool = false) {
        stopPreview()
        isPlayingPreview = true
        audioManager.previewSound(
            soundUriString: uriStr,
            volumeLevel: Int(viewModel.volumeLevel),
            durationMs: isShort ? 2000 : nil,
            onError: {
                viewModel.validationBannerMessage = "تعذر تشغيل النغمة المختارة"
            },
            onComplete: {
                isPlayingPreview = false
            }
        )
    }

    private func persistAndSave() {
        guard !viewModel.isSaving else { return }
        viewModel.isSaving = true
        stopPreview()

        Task {
            defer { viewModel.isSaving = false }
            if let savedAlarm = await viewModel.buildAlarmForSave() {
                viewModel.isAlarmSaved = true
                onSave(savedAlarm)
            }
        }
    }
}

private struct PageDirectInputModal: View {
    let title: String
    let initialPage: Int
    let minAllowedPage: Int
    let onDismiss: () -> Void
    let onConfirmPage: (Int) -> Void

    @State private var inputText: String
    @State private var errorMessage: String?

    init(
        title: String,
        initialPage: Int,
        minAllowedPage: Int,
        onDismiss: @escaping () -> Void,
        onConfirmPage: @escaping (Int) -> Void
    ) {
        self.title = title
        self.initialPage = initialPage
        self.minAllowedPage = minAllowedPage
        self.onDismiss = onDismiss
        self.onConfirmPage = onConfirmPage
        _inputText = State(initialValue: String(initialPage))
    }

    var body: some View {
        ZStack {
            Color.black.opacity(0.65).ignoresSafeArea()
            VStack(alignment: .leading, spacing: 10) {
                Text(title)
                    .font(QuranTypography.cairo(18, weight: .bold))
                    .foregroundColor(QuranColors.textPrimary)

                Text("أدخل رقم الصفحة (من \(minAllowedPage) إلى \(QuranStructure.totalPages)):")
                    .font(QuranTypography.cairo(13, weight: .regular))
                    .foregroundColor(QuranColors.textSecondary)

                TextField("مثال: 293", text: Binding(
                    get: { inputText },
                    set: { raw in
                        let asciiDigits = AlarmUiFormatters.normalizeDigitsToASCII(raw)
                            .filter { $0 >= "0" && $0 <= "9" }
                        inputText = String(asciiDigits.prefix(3))
                        errorMessage = nil
                    }
                ))
                .keyboardType(.numberPad)
                .font(QuranTypography.cairo(15, weight: .semibold))
                .foregroundColor(QuranColors.textPrimary)
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .background(QuranColors.bgElevated)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .stroke(QuranColors.activePillBorder, lineWidth: 1)
                )

                if let errorMessage {
                    Text(errorMessage)
                        .font(QuranTypography.cairo(12, weight: .regular))
                        .foregroundColor(QuranColors.dangerRed)
                }

                HStack(spacing: 10) {
                    Button {
                        let normalized = AlarmUiFormatters.normalizeDigitsToASCII(inputText)
                        guard let parsed = Int(normalized), (1...QuranStructure.totalPages).contains(parsed) else {
                            errorMessage = "أدخل رقم صفحة بين 1 و \(QuranStructure.totalPages)"
                            return
                        }
                        guard parsed >= minAllowedPage else {
                            errorMessage = "يجب أن تكون صفحة النهاية (\(parsed)) بعد صفحة البداية (\(minAllowedPage)) أو مساوية لها"
                            return
                        }
                        onConfirmPage(parsed)
                        onDismiss()
                    } label: {
                        Text("تطبيق")
                            .font(QuranTypography.cairo(14, weight: .semibold))
                            .foregroundColor(QuranColors.ctaText)
                            .frame(maxWidth: .infinity)
                            .frame(height: 44)
                            .background(QuranColors.ctaBg)
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }

                    Button {
                        onDismiss()
                    } label: {
                        Text("إلغاء")
                            .font(QuranTypography.cairo(14, weight: .semibold))
                            .foregroundColor(QuranColors.textSecondary)
                            .padding(.horizontal, 18)
                            .frame(height: 44)
                    }
                }
            }
            .padding(20)
            .background(QuranColors.bgCard)
            .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .stroke(QuranColors.borderSubtle, lineWidth: 1)
            )
            .padding(.horizontal, 24)
        }
    }
}
