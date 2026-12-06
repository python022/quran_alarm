package com.quran.alarm.ui.components

import android.app.Activity
import android.content.Context
import android.content.ContextWrapper
import android.content.Intent
import android.media.RingtoneManager
import android.net.Uri
import android.os.Build
import android.widget.Toast
import androidx.activity.compose.BackHandler
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawing
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.ArrowForward
import androidx.compose.material.icons.filled.Delete
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TopAppBar
import androidx.compose.material3.TopAppBarDefaults
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.core.content.ContextCompat
import com.quran.alarm.alarm.audio.SmartAlarmAudioManager
import com.quran.alarm.alarm.data.storage.CustomSoundStorage
import com.quran.alarm.alarm.domain.model.AlarmItem
import com.quran.alarm.alarm.domain.model.DailySchedulePreset
import com.quran.alarm.alarm.domain.model.QuranStructure
import com.quran.alarm.alarm.service.AlarmAlertIntentFactory
import com.quran.alarm.alarm.service.AlarmForegroundService
import com.quran.alarm.alarm.ui.viewmodel.AddEditAlarmStateHolder
import com.quran.alarm.quran.data.AyahInfoDatabase
import com.quran.alarm.ui.AlarmUiFormatters
import com.quran.alarm.ui.theme.QuranColors
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.io.File
import java.util.Calendar

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun AddEditAlarmScreen(
    alarmToEdit: AlarmItem? = null,
    existingAlarmIds: Set<Int> = emptySet(),
    onDismiss: () -> Unit,
    onSave: (AlarmItem) -> Unit,
    onDelete: ((Int) -> Unit)? = null
) {
    val context = LocalContext.current
    val screenKey = alarmToEdit?.id ?: -1

    val holder = rememberSaveable(
        screenKey,
        saver = AddEditAlarmStateHolder.saver(alarmToEdit, existingAlarmIds)
    ) {
        AddEditAlarmStateHolder(alarmToEdit = alarmToEdit, existingAlarmIds = existingAlarmIds)
    }

    var showStartSurahPicker by rememberSaveable(screenKey) { mutableStateOf(false) }
    var showEndSurahPicker by rememberSaveable(screenKey) { mutableStateOf(false) }
    var showStartPageInputDialog by rememberSaveable(screenKey) { mutableStateOf(false) }
    var showEndPageInputDialog by rememberSaveable(screenKey) { mutableStateOf(false) }

    // Progressive disclosure collapsed states
    var isSoundSectionExpanded by rememberSaveable(screenKey) { mutableStateOf(false) }
    var isRepeatSectionExpanded by rememberSaveable(screenKey) { mutableStateOf(false) }
    var isLabelSectionExpanded by rememberSaveable(screenKey) { mutableStateOf(false) }

    // Confirmation dialogs
    var showSaveConfirmDialog by rememberSaveable(screenKey) { mutableStateOf(false) }
    var showDeleteConfirmDialog by rememberSaveable(screenKey) { mutableStateOf(false) }

    LaunchedEffect(
        holder.selectionMode,
        holder.selectedStartSurah,
        holder.selectedEndSurah,
        holder.useAyahCount,
        holder.startAyahInput,
        holder.dailyAyahCountInput
    ) {
        if (holder.isAyahModeActive) {
            val surah = QuranStructure.getSurahByNumber(holder.selectedStartSurah)
            val safeStart = holder.startAyahInput.coerceIn(1, surah.ayahCount)
            val safeEnd = QuranStructure.computeEndAyah(
                holder.selectedStartSurah,
                safeStart,
                holder.dailyAyahCountInput
            ) ?: safeStart
            val range = withContext(Dispatchers.IO) {
                runCatching {
                    AyahInfoDatabase.getInstanceAsync(context)
                        .getAyahRangeInfo(holder.selectedStartSurah, safeStart, safeEnd)
                }.getOrNull()
            }
            if (range != null) {
                holder.updateAyahPagesFromRange(range.startPage, range.endPage)
            }
        }
    }

    val audioManager = remember { SmartAlarmAudioManager(context) }
    var isPlayingPreview by remember { mutableStateOf(false) }
    val screenScope = rememberCoroutineScope()
    var isAlarmSaved by remember { mutableStateOf(false) }
    var isSaving by remember { mutableStateOf(false) }

    fun stopPreview() {
        audioManager.stopAlarm()
        isPlayingPreview = false
    }

    fun playPreview(uriStr: String?, isShort: Boolean = false) {
        stopPreview()
        isPlayingPreview = true
        audioManager.previewSound(
            soundUriString = uriStr,
            volumeLevel = holder.volumeLevel.toInt(),
            durationMs = if (isShort) 2000L else null,
            onError = {
                Toast.makeText(context, "تعذر تشغيل النغمة المختارة", Toast.LENGTH_SHORT).show()
            }
        ) {
            isPlayingPreview = false
        }
    }

    BackHandler(enabled = !showSaveConfirmDialog && !showDeleteConfirmDialog) {
        stopPreview()
        onDismiss()
    }

    DisposableEffect(Unit) {
        onDispose {
            stopPreview()
            audioManager.destroy()
            val isConfigChange = context.findActivity()?.isChangingConfigurations == true
            if (!isConfigChange) {
                val keptPath = if (isAlarmSaved) {
                    holder.selectedSoundUri?.let { runCatching { Uri.parse(it).path }.getOrNull() }
                } else {
                    null
                }
                holder.pendingCopiedPaths.forEach { path ->
                    if (path != keptPath) {
                        val file = File(path)
                        if (file.exists()) {
                            runCatching { file.delete() }
                        }
                    }
                }
            }
        }
    }

    val documentPickerLauncher = rememberLauncherForActivityResult(
        contract = ActivityResultContracts.OpenDocument()
    ) { uri: Uri? ->
        if (uri != null) {
            runCatching {
                context.contentResolver.takePersistableUriPermission(uri, Intent.FLAG_GRANT_READ_URI_PERMISSION)
            }
            screenScope.launch {
                val imported = withContext(Dispatchers.IO) {
                    CustomSoundStorage.importAudioFromUri(context, uri)
                }
                if (imported != null) {
                    imported.copiedFile?.let { file ->
                        holder.pendingCopiedPaths = holder.pendingCopiedPaths + file.absolutePath
                    }
                    holder.selectedSoundUri = imported.uriString
                    holder.selectedSoundTitle = AlarmUiFormatters.formatCompactSoundTitle(imported.displayName)
                    playPreview(imported.uriString)
                } else {
                    Toast.makeText(
                        context,
                        "تعذر فتح الملف. اختر ملفاً صوتياً بحجم يقل عن 15 ميجابايت",
                        Toast.LENGTH_SHORT
                    ).show()
                }
            }
        }
    }

    val ringtonePickerLauncher = rememberLauncherForActivityResult(
        contract = ActivityResultContracts.StartActivityForResult()
    ) { result ->
        if (result.resultCode == Activity.RESULT_OK) {
            val uri: Uri? = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                result.data?.getParcelableExtra(RingtoneManager.EXTRA_RINGTONE_PICKED_URI, Uri::class.java)
            } else {
                @Suppress("DEPRECATION")
                result.data?.getParcelableExtra(RingtoneManager.EXTRA_RINGTONE_PICKED_URI)
            }
            if (uri != null) {
                screenScope.launch {
                    val validated = withContext(Dispatchers.IO) {
                        CustomSoundStorage.validateRingtoneUri(context, uri)
                    }
                    if (validated != null) {
                        validated.copiedFile?.let { file ->
                            holder.pendingCopiedPaths = holder.pendingCopiedPaths + file.absolutePath
                        }
                        holder.selectedSoundUri = validated.uriString
                        holder.selectedSoundTitle = AlarmUiFormatters.formatCompactSoundTitle(validated.displayName)
                        playPreview(validated.uriString)
                    } else {
                        Toast.makeText(
                            context,
                            "تعذر التحقق من النغمة المختارة",
                            Toast.LENGTH_SHORT
                        ).show()
                    }
                }
            }
        }
    }

    val daysList = remember {
        listOf(
            Calendar.SATURDAY to "السبت",
            Calendar.SUNDAY to "الأحد",
            Calendar.MONDAY to "الاثنين",
            Calendar.TUESDAY to "الثلاثاء",
            Calendar.WEDNESDAY to "الأربعاء",
            Calendar.THURSDAY to "الخميس",
            Calendar.FRIDAY to "الجمعة"
        )
    }

    val calculatedPageCount = holder.calculatedPageCount
    val effectiveEndPage = holder.effectiveEndPage
    val activeDailySessions = holder.activeDailySessionsCount
    val forecast = QuranStructure.calculateKhatmaForecast(
        startPage = holder.startPage,
        dailyPages = calculatedPageCount * activeDailySessions
    )

    fun persistAndSave() {
        if (isSaving) return
        if (holder.isCurrentRangeInverted) {
            Toast.makeText(
                context,
                "يجب أن تكون البداية قبل النهاية أو مساوية لها",
                Toast.LENGTH_SHORT
            ).show()
            return
        }
        isSaving = true
        stopPreview()
        screenScope.launch {
            try {
                var resolvedStartPage: Int? = null
                var resolvedEndPage: Int? = null

                if (holder.isAyahModeActive) {
                    val surahNum = holder.selectedStartSurah
                    val maxAyahs = QuranStructure.getSurahByNumber(surahNum).ayahCount
                    val safeStartAyah = holder.startAyahInput.coerceIn(1, maxAyahs)
                    val safeDaily = holder.dailyAyahCountInput.coerceIn(1, maxAyahs)
                    val savedEndAyah = QuranStructure.computeEndAyah(surahNum, safeStartAyah, safeDaily) ?: safeStartAyah
                    val range = withContext(Dispatchers.IO) {
                        runCatching {
                            AyahInfoDatabase.getInstanceAsync(context)
                                .getAyahRangeInfo(surahNum, safeStartAyah, savedEndAyah)
                        }.getOrNull()
                    }
                    if (range != null) {
                        resolvedStartPage = range.startPage
                        resolvedEndPage = range.endPage
                    }
                }

                val savedAlarm = holder.buildAlarmItem(
                    ayahResolvedStartPage = resolvedStartPage,
                    ayahResolvedEndPage = resolvedEndPage
                )
                if (savedAlarm == null) {
                    Toast.makeText(
                        context,
                        "يجب أن تكون البداية قبل النهاية أو مساوية لها",
                        Toast.LENGTH_SHORT
                    ).show()
                    return@launch
                }
                isAlarmSaved = true
                onSave(savedAlarm)
            } finally {
                isSaving = false
            }
        }
    }

    Scaffold(
        containerColor = QuranColors.BgPrimary,
        contentWindowInsets = WindowInsets.safeDrawing,
        topBar = {
            TopAppBar(
                colors = TopAppBarDefaults.topAppBarColors(
                    containerColor = QuranColors.BgElevated
                ),
                navigationIcon = {
                    IconButton(onClick = {
                        stopPreview()
                        onDismiss()
                    }) {
                        Icon(
                            imageVector = Icons.Default.ArrowForward,
                            contentDescription = "رجوع",
                            tint = QuranColors.TextPrimary
                        )
                    }
                },
                title = {
                    Text(
                        text = if (holder.isEditMode) "تعديل المنبه" else "منبه جديد",
                        color = QuranColors.TextPrimary,
                        fontWeight = FontWeight.Bold,
                        fontSize = 18.sp,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis
                    )
                },
                actions = {
                    OutlinedButton(
                        onClick = {
                            stopPreview()
                            val preview = holder.buildPreviewPayload()
                            val previewAlertIntent = AlarmAlertIntentFactory.buildAlertIntent(
                                context = context,
                                alarmId = AlarmAlertIntentFactory.PREVIEW_ALARM_ID,
                                label = "معاينة منبه الورد القرآني",
                                targetPage = preview.startPage,
                                startPage = preview.startPage,
                                pageCount = preview.pageCount,
                                isSnoozeEnabled = true,
                                isFreshTrigger = true,
                                wirdSurahNumber = preview.wirdSurahNumber,
                                startAyah = preview.startAyah,
                                dailyAyahCount = preview.dailyAyahCount
                            ).apply {
                                putExtra(AlarmForegroundService.EXTRA_VOLUME_LEVEL, preview.volumeLevel)
                                putExtra(AlarmForegroundService.EXTRA_IS_VIBRATE, preview.isVibrate)
                                putExtra(AlarmForegroundService.EXTRA_SOUND_URI, preview.soundUri)
                            }
                            val activityLaunched = runCatching {
                                context.startActivity(previewAlertIntent)
                            }.isSuccess

                            if (activityLaunched) {
                                val previewServiceIntent = AlarmAlertIntentFactory.buildStartServiceIntent(
                                    context = context,
                                    alarmId = AlarmAlertIntentFactory.PREVIEW_ALARM_ID,
                                    label = "معاينة منبه الورد القرآني",
                                    targetPage = preview.startPage,
                                    startPage = preview.startPage,
                                    pageCount = preview.pageCount,
                                    volumeLevel = preview.volumeLevel,
                                    isVibrate = preview.isVibrate,
                                    soundUri = preview.soundUri,
                                    wirdSurahNumber = preview.wirdSurahNumber,
                                    startAyah = preview.startAyah,
                                    dailyAyahCount = preview.dailyAyahCount
                                )
                                runCatching {
                                    ContextCompat.startForegroundService(context, previewServiceIntent)
                                }
                            }
                        },
                        shape = RoundedCornerShape(10.dp),
                        border = BorderStroke(1.dp, QuranColors.ActivePillBorder),
                        contentPadding = PaddingValues(horizontal = 12.dp, vertical = 4.dp),
                        modifier = Modifier
                            .padding(end = 8.dp)
                            .height(34.dp)
                    ) {
                        Text(
                            text = "معاينة",
                            color = QuranColors.ActivePillText,
                            fontSize = 12.sp,
                            fontWeight = FontWeight.SemiBold
                        )
                    }
                }
            )
        },
        bottomBar = {
            Surface(
                color = QuranColors.BgCard,
                border = BorderStroke(1.dp, QuranColors.BorderSubtle)
            ) {
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .navigationBarsPadding()
                        .imePadding()
                        .padding(horizontal = 16.dp, vertical = 12.dp),
                    horizontalArrangement = Arrangement.spacedBy(10.dp),
                    verticalAlignment = Alignment.CenterVertically
                ) {
                    Button(
                        enabled = !isSaving,
                        onClick = {
                            if (holder.isCurrentRangeInverted) {
                                Toast.makeText(
                                    context,
                                    "يجب أن تكون البداية قبل النهاية أو مساوية لها",
                                    Toast.LENGTH_SHORT
                                ).show()
                            } else {
                                showSaveConfirmDialog = true
                            }
                        },
                        shape = RoundedCornerShape(14.dp),
                        colors = ButtonDefaults.buttonColors(
                            containerColor = QuranColors.CtaBg,
                            contentColor = QuranColors.CtaText
                        ),
                        modifier = Modifier
                            .weight(0.68f)
                            .height(52.dp)
                    ) {
                        Text(
                            text = if (holder.isEditMode) "حفظ التعديلات" else "حفظ المنبه",
                            fontSize = 16.sp,
                            fontWeight = FontWeight.SemiBold,
                            maxLines = 1
                        )
                    }

                    OutlinedButton(
                        onClick = {
                            stopPreview()
                            onDismiss()
                        },
                        shape = RoundedCornerShape(14.dp),
                        border = BorderStroke(1.dp, QuranColors.BorderSubtle),
                        colors = ButtonDefaults.outlinedButtonColors(
                            contentColor = QuranColors.TextSecondary
                        ),
                        modifier = Modifier
                            .weight(0.32f)
                            .height(52.dp)
                    ) {
                        Text(
                            text = "إلغاء",
                            fontSize = 15.sp,
                            fontWeight = FontWeight.SemiBold,
                            maxLines = 1
                        )
                    }
                }
            }
        }
    ) { innerPadding ->
        Column(
            modifier = Modifier
                .fillMaxSize()
                .padding(innerPadding)
                .verticalScroll(rememberScrollState())
                .padding(horizontal = 16.dp, vertical = 14.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp)
        ) {
            Text(
                text = if (holder.isMultiTimeGroup) {
                    "وقت الموعد المحدد (${holder.selectedSlotIndex + 1} من ${holder.dailySlots.size})"
                } else {
                    "وقت المنبه"
                },
                fontSize = 15.sp,
                fontWeight = FontWeight.SemiBold,
                color = QuranColors.TextPrimary
            )

            ModernIslamicTimePickerCard(
                hour12 = holder.hour12,
                minute = holder.minute,
                isAm = holder.isAm,
                onHourChange = { holder.hour12 = it },
                onMinuteChange = { holder.minute = it },
                onAmPmToggle = { holder.isAm = it }
            )

            val (nextTriggerMillis, targetDayName) = remember(
                holder.hour12,
                holder.minute,
                holder.isAm,
                holder.repeatDays,
                holder.dailySlots
            ) {
                val normalizedSlots = AlarmItem.normalizeDailyTimes(holder.dailySlots)
                val primarySlot = normalizedSlots.firstOrNull { it.isEnabled } ?: normalizedSlots.firstOrNull()
                val current24 = primarySlot?.hour ?: AlarmUiFormatters.toHour24(holder.hour12, holder.isAm)
                val currentMin = primarySlot?.minute ?: holder.minute
                val previewAlarm = AlarmItem(
                    id = 0,
                    hour = current24,
                    minute = currentMin,
                    repeatDays = holder.repeatDays,
                    dailyTimes = if (normalizedSlots.size > 1) normalizedSlots else emptyList()
                )
                val trigger = previewAlarm.getNextTriggerMillis()
                val dayName = if (holder.repeatDays.isNotEmpty() && holder.repeatDays.size < 7) {
                    val targetCal = Calendar.getInstance().apply { timeInMillis = trigger }
                    AlarmUiFormatters.getDayName(targetCal.get(Calendar.DAY_OF_WEEK))
                } else {
                    null
                }
                trigger to dayName
            }
            Text(
                text = "⏰ " + AlarmUiFormatters.formatNextAlarmCountdown(
                    triggerMillis = nextTriggerMillis,
                    targetDayName = targetDayName
                ),
                fontSize = 13.sp,
                fontWeight = FontWeight.Medium,
                color = QuranColors.ActivePillText,
                textAlign = TextAlign.Center,
                modifier = Modifier.fillMaxWidth()
            )

            DailyTimeGroupSection(
                dailySlots = holder.dailySlots,
                selectedSlotIndex = holder.selectedSlotIndex,
                selectedSlotLabel = holder.selectedSlotLabel,
                onSelectSlot = holder::selectDailySlot,
                onAddSlot = {
                    if (!holder.addDailySlot()) {
                        Toast.makeText(
                            context,
                            "الحد الأقصى 12 موعداً في اليوم الواحد",
                            Toast.LENGTH_SHORT
                        ).show()
                    }
                },
                onRemoveSlot = holder::removeDailySlot,
                onToggleSlotEnabled = { idx ->
                    if (!holder.toggleDailySlotEnabled(idx)) {
                        Toast.makeText(
                            context,
                            "يجب إبقاء وقت واحد مفعّل على الأقل، أو أوقف المنبه بالكامل من القائمة",
                            Toast.LENGTH_SHORT
                        ).show()
                    }
                },
                onSlotLabelChanged = holder::updateSelectedSlotLabel,
                onApplyPreset = holder::applyDailySchedulePreset,
                onGenerateEveryFourHours = { holder.generateIntervalSlots(intervalHours = 4, count = 4) },
                onResetSingleTime = holder::resetToSingleTime
            )

            WirdConfigurationSection(
                selectionMode = holder.selectionMode,
                selectedStartSurah = holder.selectedStartSurah,
                selectedEndSurah = holder.selectedEndSurah,
                selectedStartHizb = holder.selectedStartHizb,
                selectedEndHizb = holder.selectedEndHizb,
                selectedStartJuz = holder.selectedStartJuz,
                selectedEndJuz = holder.selectedEndJuz,
                startPage = holder.startPage,
                endPage = effectiveEndPage,
                useAyahCount = holder.useAyahCount,
                startAyahInput = holder.startAyahInput,
                dailyAyahCountInput = holder.dailyAyahCountInput,
                isAyahModeActive = holder.isAyahModeActive,
                isSequential = holder.isSequential,
                calculatedPageCount = calculatedPageCount,
                activeDailySessionsCount = activeDailySessions,
                forecast = forecast,
                onSelectMode = holder::syncPagesToMode,
                onStartSurahSelected = holder::selectStartSurah,
                onEndSurahSelected = holder::selectEndSurah,
                onOpenStartSurahPicker = { showStartSurahPicker = true },
                onOpenEndSurahPicker = { showEndSurahPicker = true },
                onOpenStartPageInput = { showStartPageInputDialog = true },
                onOpenEndPageInput = { showEndPageInputDialog = true },
                onStartHizbSelected = holder::selectStartHizb,
                onEndHizbSelected = holder::selectEndHizb,
                onStartJuzSelected = holder::selectStartJuz,
                onEndJuzSelected = holder::selectEndJuz,
                onStartPageSelected = holder::selectStartPage,
                onEndPageSelected = holder::selectEndPage,
                onQuickPortionSelected = holder::selectQuickPortion,
                onToggleAyahCount = holder::toggleAyahCount,
                onStartAyahChanged = { holder.startAyahInput = it },
                onDailyAyahCountChanged = { holder.dailyAyahCountInput = it },
                onSequentialChanged = { holder.isSequential = it }
            )

            val soundSummary = "${AlarmUiFormatters.formatCompactSoundTitle(holder.selectedSoundTitle)} • ${holder.volumeLevel.toInt()}%${if (holder.isVibrate) " • اهتزاز" else ""}"
            CollapsibleSettingCard(
                title = "النغمة والصوت",
                summary = soundSummary,
                isExpanded = isSoundSectionExpanded,
                onToggle = { isSoundSectionExpanded = !isSoundSectionExpanded }
            ) {
                AlarmAudioAndSoundSection(
                    volumeLevel = holder.volumeLevel,
                    isVibrate = holder.isVibrate,
                    selectedSoundUri = holder.selectedSoundUri,
                    selectedSoundTitle = holder.selectedSoundTitle,
                    isPlayingPreview = isPlayingPreview,
                    onVolumeChange = { newVol ->
                        holder.volumeLevel = newVol
                        if (isPlayingPreview) {
                            audioManager.updateVolume(newVol.toInt())
                        }
                    },
                    onVolumeChangeFinished = {
                        if (!isPlayingPreview) {
                            playPreview(holder.selectedSoundUri, isShort = true)
                        }
                    },
                    onVibrateChange = { holder.isVibrate = it },
                    onTogglePreview = {
                        if (isPlayingPreview) stopPreview() else playPreview(holder.selectedSoundUri)
                    },
                    onSelectPreset = { uriStr, title ->
                        holder.selectedSoundUri = uriStr
                        holder.selectedSoundTitle = AlarmUiFormatters.formatCompactSoundTitle(title)
                        playPreview(uriStr)
                    },
                    onLaunchDocumentPicker = {
                        runCatching { documentPickerLauncher.launch(arrayOf("audio/*")) }
                    },
                    onLaunchRingtonePicker = {
                        runCatching {
                            ringtonePickerLauncher.launch(buildRingtonePickerIntent(holder.selectedSoundUri))
                        }
                    }
                )
            }

            CollapsibleSettingCard(
                title = "التكرار",
                summary = AlarmUiFormatters.formatRepeatDays(holder.repeatDays),
                isExpanded = isRepeatSectionExpanded,
                onToggle = { isRepeatSectionExpanded = !isRepeatSectionExpanded }
            ) {
                RepeatSelectionContent(
                    daysList = daysList,
                    repeatDays = holder.repeatDays,
                    onRepeatDaysChanged = { holder.repeatDays = it }
                )
            }

            CollapsibleSettingCard(
                title = "تسمية المنبه",
                summary = holder.label.ifBlank { "ورد القرآن الكريم" },
                isExpanded = isLabelSectionExpanded,
                onToggle = { isLabelSectionExpanded = !isLabelSectionExpanded }
            ) {
                LabelSelectionContent(
                    label = holder.label,
                    onLabelChanged = { holder.label = it },
                    onPresetSelected = holder::applyLabelPreset
                )
            }

            if (holder.isEditMode && onDelete != null && alarmToEdit != null) {
                Spacer(modifier = Modifier.height(4.dp))
                OutlinedButton(
                    onClick = { showDeleteConfirmDialog = true },
                    shape = RoundedCornerShape(14.dp),
                    border = BorderStroke(1.dp, QuranColors.DangerRed.copy(alpha = 0.65f)),
                    colors = ButtonDefaults.outlinedButtonColors(
                        contentColor = QuranColors.DangerRed
                    ),
                    modifier = Modifier
                        .fillMaxWidth()
                        .height(48.dp)
                ) {
                    Icon(
                        imageVector = Icons.Default.Delete,
                        contentDescription = null,
                        modifier = Modifier.size(18.dp)
                    )
                    Spacer(modifier = Modifier.width(8.dp))
                    Text(
                        text = "حذف المنبه",
                        fontSize = 15.sp,
                        fontWeight = FontWeight.SemiBold
                    )
                }
            }

            Spacer(modifier = Modifier.height(12.dp))
        }
    }

    if (showStartSurahPicker) {
        SurahSearchPickerBottomSheet(
            title = "اختر سورة البداية",
            onDismiss = { showStartSurahPicker = false },
            onSelectSurah = { surah -> holder.selectStartSurah(surah.number) }
        )
    }

    if (showEndSurahPicker) {
        SurahSearchPickerBottomSheet(
            title = "اختر سورة الانتهاء",
            onDismiss = { showEndSurahPicker = false },
            onSelectSurah = { surah -> holder.selectEndSurah(surah.number) }
        )
    }

    if (showStartPageInputDialog) {
        PageDirectInputDialog(
            title = "إدخال صفحة البداية",
            initialPage = holder.startPage,
            minAllowedPage = 1,
            onDismiss = { showStartPageInputDialog = false },
            onConfirmPage = { entered -> holder.selectStartPage(entered) }
        )
    }

    if (showEndPageInputDialog) {
        PageDirectInputDialog(
            title = "إدخال صفحة الانتهاء",
            initialPage = effectiveEndPage,
            minAllowedPage = holder.startPage,
            onDismiss = { showEndPageInputDialog = false },
            onConfirmPage = { entered -> holder.selectEndPage(entered) }
        )
    }

    if (showSaveConfirmDialog) {
        val isVeryLarge = calculatedPageCount > 20
        val isModeratelyLarge = calculatedPageCount in 11..20
        val rangeText = if (holder.isAyahModeActive) {
            val surah = QuranStructure.getSurahByNumber(holder.selectedStartSurah)
            val safeStart = holder.startAyahInput.coerceIn(1, surah.ayahCount)
            val safeDaily = holder.dailyAyahCountInput.coerceIn(1, surah.ayahCount)
            val safeEnd = QuranStructure.computeEndAyah(holder.selectedStartSurah, safeStart, safeDaily) ?: safeStart
            "سورة ${surah.nameArabic} • من آية $safeStart إلى آية $safeEnd (${AlarmUiFormatters.formatAyahsCount(safeDaily)})"
        } else {
            AlarmUiFormatters.formatPageRangeSummary(holder.startPage, effectiveEndPage)
        }
        val estimatedTime = if (holder.isAyahModeActive) {
            val surah = QuranStructure.getSurahByNumber(holder.selectedStartSurah)
            AlarmUiFormatters.formatEstimatedReadingTime(
                pageCount = calculatedPageCount,
                ayahCount = holder.dailyAyahCountInput.coerceIn(1, surah.ayahCount),
                surahTotalAyahs = surah.ayahCount
            )
        } else {
            AlarmUiFormatters.formatEstimatedReadingTime(calculatedPageCount)
        }

        AlertDialog(
            onDismissRequest = { showSaveConfirmDialog = false },
            containerColor = QuranColors.BgCard,
            title = {
                CompositionLocalProvider(LocalLayoutDirection provides LayoutDirection.Rtl) {
                    Text(
                        text = "تأكيد حجم الورد",
                        color = QuranColors.TextPrimary,
                        fontWeight = FontWeight.Bold,
                        fontSize = 18.sp
                    )
                }
            },
            text = {
                CompositionLocalProvider(LocalLayoutDirection provides LayoutDirection.Rtl) {
                    Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                        Surface(
                            shape = RoundedCornerShape(12.dp),
                            color = QuranColors.BgElevated,
                            border = BorderStroke(1.dp, QuranColors.BorderSubtle),
                            modifier = Modifier.fillMaxWidth()
                        ) {
                            Column(
                                modifier = Modifier.padding(12.dp),
                                verticalArrangement = Arrangement.spacedBy(4.dp)
                            ) {
                                Text(
                                    text = "النطاق المختار: $rangeText",
                                    color = QuranColors.TextPrimary,
                                    fontSize = 14.sp,
                                    fontWeight = FontWeight.SemiBold,
                                    lineHeight = 20.sp
                                )
                                Text(
                                    text = if (activeDailySessions > 1) {
                                        "في كل موعد: ${AlarmUiFormatters.formatPagesCount(calculatedPageCount)} • مجموع اليوم ($activeDailySessions مواقيت): ${AlarmUiFormatters.formatPagesCount(calculatedPageCount * activeDailySessions)}"
                                    } else {
                                        "عدد الصفحات: ${AlarmUiFormatters.formatPagesCount(calculatedPageCount)}"
                                    },
                                    color = QuranColors.ActivePillText,
                                    fontSize = 13.sp,
                                    fontWeight = FontWeight.Medium
                                )
                                Text(
                                    text = "وقت القراءة في كل موعد: $estimatedTime",
                                    color = QuranColors.GoldBadgeText,
                                    fontSize = 13.sp,
                                    fontWeight = FontWeight.Medium
                                )
                            }
                        }

                        if (isVeryLarge || isModeratelyLarge) {
                            val warnColor = if (isVeryLarge) QuranColors.DangerRed else QuranColors.WarningOrange
                            val warnBg = if (isVeryLarge) QuranColors.DangerRedBg else QuranColors.WarningOrangeBg
                            val warnMsg = if (isVeryLarge) {
                                "الورد طويل (${AlarmUiFormatters.formatPagesCount(calculatedPageCount)})، ولن يُغلق المنبه حتى تكمل قراءته."
                            } else {
                                "الورد طويل (${AlarmUiFormatters.formatPagesCount(calculatedPageCount)})، راجعه قبل الحفظ."
                            }
                            Surface(
                                shape = RoundedCornerShape(12.dp),
                                color = warnBg,
                                border = BorderStroke(1.dp, warnColor),
                                modifier = Modifier.fillMaxWidth()
                            ) {
                                Text(
                                    text = warnMsg,
                                    color = warnColor,
                                    fontSize = 13.sp,
                                    fontWeight = FontWeight.SemiBold,
                                    lineHeight = 19.sp,
                                    modifier = Modifier.padding(12.dp)
                                )
                            }
                        }
                    }
                }
            },
            confirmButton = {
                Button(
                    enabled = !isSaving,
                    onClick = {
                        showSaveConfirmDialog = false
                        persistAndSave()
                    },
                    colors = ButtonDefaults.buttonColors(
                        containerColor = if (isVeryLarge) QuranColors.DangerRed else QuranColors.CtaBg,
                        contentColor = if (isVeryLarge) QuranColors.TextPrimary else QuranColors.CtaText
                    ),
                    shape = RoundedCornerShape(10.dp)
                ) {
                    Text(
                        text = "موافق وحفظ",
                        fontWeight = FontWeight.SemiBold,
                        fontSize = 14.sp
                    )
                }
            },
            dismissButton = {
                OutlinedButton(
                    onClick = { showSaveConfirmDialog = false },
                    border = BorderStroke(1.dp, QuranColors.BorderSubtle),
                    shape = RoundedCornerShape(10.dp)
                ) {
                    Text(
                        text = "تعديل",
                        color = QuranColors.TextSecondary,
                        fontWeight = FontWeight.SemiBold,
                        fontSize = 14.sp
                    )
                }
            }
        )
    }

    if (showDeleteConfirmDialog && alarmToEdit != null && onDelete != null) {
        AlertDialog(
            onDismissRequest = { showDeleteConfirmDialog = false },
            containerColor = QuranColors.BgCard,
            title = {
                CompositionLocalProvider(LocalLayoutDirection provides LayoutDirection.Rtl) {
                    Text(
                        text = "تأكيد حذف المنبه",
                        color = QuranColors.TextPrimary,
                        fontWeight = FontWeight.Bold,
                        fontSize = 18.sp
                    )
                }
            },
            text = {
                CompositionLocalProvider(LocalLayoutDirection provides LayoutDirection.Rtl) {
                    Text(
                        text = "هل تريد حذف منبه (${alarmToEdit.label}) الساعة ${AlarmUiFormatters.formatTime12Hour(alarmToEdit.hour, alarmToEdit.minute)}؟",
                        color = QuranColors.TextSecondary,
                        fontSize = 14.sp,
                        lineHeight = 20.sp
                    )
                }
            },
            confirmButton = {
                Button(
                    onClick = {
                        showDeleteConfirmDialog = false
                        stopPreview()
                        onDelete(alarmToEdit.id)
                    },
                    colors = ButtonDefaults.buttonColors(
                        containerColor = QuranColors.DangerRed,
                        contentColor = QuranColors.TextPrimary
                    ),
                    shape = RoundedCornerShape(10.dp)
                ) {
                    Text("حذف", fontWeight = FontWeight.SemiBold)
                }
            },
            dismissButton = {
                TextButton(onClick = { showDeleteConfirmDialog = false }) {
                    Text("إلغاء", color = QuranColors.TextSecondary)
                }
            }
        )
    }
}

@Composable
fun AddAlarmDialog(
    alarmToEdit: AlarmItem? = null,
    existingAlarmIds: Set<Int> = emptySet(),
    onDismiss: () -> Unit,
    onSave: (AlarmItem) -> Unit,
    onDelete: ((Int) -> Unit)? = null
) {
    AddEditAlarmScreen(
        alarmToEdit = alarmToEdit,
        existingAlarmIds = existingAlarmIds,
        onDismiss = onDismiss,
        onSave = onSave,
        onDelete = onDelete
    )
}

private tailrec fun Context.findActivity(): Activity? = when (this) {
    is Activity -> this
    is ContextWrapper -> baseContext.findActivity()
    else -> null
}
