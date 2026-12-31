package com.caldim.budgettracker

import android.app.Notification
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.service.notification.NotificationListenerService
import android.service.notification.StatusBarNotification
import android.util.Log

/**
 * Reads notifications ONLY from messaging, UPI and bank apps, and keeps only
 * messages that look like a debit/credit. The text is saved on this phone
 * (never sent anywhere) until the user opens CalBudget and decides.
 * Works only while the user has switched on "Notification access" for CalBudget.
 *
 * Messaging apps (Google Messages, RCS chats) put the text in a message list
 * rather than in the single text field, so every message in the notification is
 * read, each with its own time so a re-posted thread is not counted twice.
 *
 * Android may hide the text of some notifications from other apps (for example
 * messages it treats as sensitive). Nothing can be read from those; the log line
 * below records only the app and sizes, never the message.
 */
class BankAlertListener : NotificationListenerService() {
    private val handler = Handler(Looper.getMainLooper())

    /** When the service (re)connects, read what is already in the shade. */
    override fun onListenerConnected() {
        super.onListenerConnected()
        scanActive("connected")
    }

    override fun onNotificationPosted(sbn: StatusBarNotification?) {
        val n = sbn ?: return
        val hidden = handle(n, "posted")
        // Android sometimes hands us a hidden-looking copy first. Look again a moment
        // later in case the readable text is available from the active list.
        if (hidden) handler.postDelayed({ scanActive("retry") }, 1500)
    }

    private fun scanActive(source: String) {
        try {
            val list = activeNotifications ?: return
            for (n in list) handle(n, source)
        } catch (_: Throwable) {
            // Never crash the system's notification pipeline.
        }
    }

    /** Returns true when the text looked hidden by Android. */
    private fun handle(n: StatusBarNotification, source: String): Boolean {
        try {
            if (!BankAlertQueue.isCandidatePackage(n.packageName, packageName)) return false
            if (n.notification.flags and Notification.FLAG_GROUP_SUMMARY != 0) return false
            val extras = n.notification.extras ?: return false

            val found = mutableListOf<Pair<String, Long>>()
            fun addText(t: CharSequence?, at: Long) {
                val s = t?.toString()?.trim()
                if (!s.isNullOrEmpty()) found.add(s to at)
            }

            addText(extras.getCharSequence(Notification.EXTRA_BIG_TEXT), n.postTime)
            addText(extras.getCharSequence(Notification.EXTRA_TEXT), n.postTime)
            extras.getCharSequenceArray(Notification.EXTRA_TEXT_LINES)?.forEach { addText(it, n.postTime) }
            @Suppress("DEPRECATION")
            extras.getParcelableArray(Notification.EXTRA_MESSAGES)?.forEach { m ->
                val b = m as? Bundle ?: return@forEach
                addText(b.getCharSequence("text"), b.getLong("time", n.postTime))
            }

            var kept = 0
            for ((text, at) in found.distinctBy { it.first }) {
                if (!BankAlertQueue.looksLikeMoneyAlert(text)) continue
                if (BankAlertQueue.add(applicationContext, text, n.packageName, at)) kept++
            }

            // UPI apps (for example Google Pay) put the amount in the TITLE and only
            // "Tap to view." in the body, so the body alone has no money in it. If nothing
            // was kept, try the title together with each body line.
            val title = (extras.getCharSequence(Notification.EXTRA_TITLE_BIG)
                ?: extras.getCharSequence(Notification.EXTRA_TITLE))?.toString()?.trim().orEmpty()
            if (kept == 0 && title.isNotEmpty()) {
                val bodies = found.map { it.first }.distinct().ifEmpty { listOf("") }
                for (body in bodies) {
                    val combined = if (body.isEmpty()) title else "$title. $body"
                    if (!BankAlertQueue.looksLikeMoneyAlert(combined)) continue
                    if (BankAlertQueue.add(applicationContext, combined, n.packageName, n.postTime)) {
                        kept++
                        break
                    }
                }
            }

            // Content-free diagnostics: sizes only, never the message itself.
            val sizes = found.map { it.first.length }.joinToString(",")
            val hiddenLooking = found.any {
                val l = it.first.lowercase()
                l.contains("sensitive") || l.contains("hidden")
            }
            Log.d(TAG, "src=$source pkg=${n.packageName} texts=${found.size} lens=[$sizes] titleLen=${title.length} hiddenLooking=$hiddenLooking kept=$kept")
            return hiddenLooking && kept == 0
        } catch (_: Throwable) {
            // Never crash the system's notification pipeline.
            return false
        }
    }

    companion object {
        private const val TAG = "CalBudgetAlerts"
    }
}
