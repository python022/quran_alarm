package com.quran.alarm.alarm.receiver

import android.content.Intent

/**
 * Separate BroadcastReceiver that handles app updates and system clock/timezone changes.
 * Strictly accepts ONLY kernel-protected system broadcasts (`MY_PACKAGE_REPLACED`, `TIME_SET`,
 * `TIMEZONE_CHANGED`), rejecting boot/quickboot intents from third-party callers.
 */
class TimeAndPackageChangeReceiver : BootReceiver() {

    companion object {
        val PACKAGE_AND_TIME_ACTIONS = setOf(
            Intent.ACTION_MY_PACKAGE_REPLACED,
            Intent.ACTION_TIME_CHANGED,
            Intent.ACTION_TIMEZONE_CHANGED
        )
    }

    override val acceptedActions: Set<String>
        get() = PACKAGE_AND_TIME_ACTIONS
}
