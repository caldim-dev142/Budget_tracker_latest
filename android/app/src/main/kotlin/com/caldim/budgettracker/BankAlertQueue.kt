package com.caldim.budgettracker

import android.content.Context
import org.json.JSONArray
import org.json.JSONObject

/**
 * Plain-Kotlin helpers for bank-alert capture. No Android UI types except
 * Context/SharedPreferences, so the rules stay easy to read and review.
 */
object BankAlertQueue {
    private const val PREFS = "bank_alert_queue"
    private const val KEY = "queue"
    private const val MAX_ITEMS = 100
    private const val MAX_TEXT = 600
    private const val DEDUPE_WINDOW_MS = 5 * 60 * 1000L

    /** Messaging apps: bank SMS arrive as notifications here. */
    private val smsApps = setOf(
        "com.google.android.apps.messaging",
        "com.samsung.android.messaging",
        "com.android.mms",
        "com.miui.mms",
        "com.oneplus.mms",
    )

    /** UPI / wallet apps. */
    private val upiApps = setOf(
        "com.google.android.apps.nbu.paisa.user",
        "com.phonepe.app",
        "net.one97.paytm",
        "in.org.npci.upiapp",
        "com.dreamplug.androidapp",
        "com.freecharge.android",
    )

    /** Bank apps: matched by name fragment, then the text filter below applies. */
    private val bankFragments = listOf(
        "sbi", "yono", "hdfc", "icici", "axis", "kotak", "canara", "pnb", "idfc",
        "indusind", "bankofbaroda", "bob", "unionbank", "yesbank", "federal", "iob",
        "bank",
    )

    private val moneyRe = Regex("(?i)(rs\\.?|inr|₹)\\s*[0-9]")
    private val moveRe = Regex(
        "(?i)\\b(debited|debit|credited|credit|spent|paid|sent|received|withdrawn|purchase|deducted|refund(ed)?)\\b"
    )
    private val otpRe = Regex("(?i)\\b(otp|one[\\s-]?time|verification code)\\b")

    fun isCandidatePackage(pkg: String, ownPackage: String): Boolean {
        if (pkg == ownPackage) return false
        if (pkg in smsApps || pkg in upiApps) return true
        val p = pkg.lowercase()
        return bankFragments.any { p.contains(it) }
    }

    /** Only money-movement messages: has an amount and a debit/credit word, and is not an OTP. */
    fun looksLikeMoneyAlert(text: String): Boolean =
        moneyRe.containsMatchIn(text) && moveRe.containsMatchIn(text) && !otpRe.containsMatchIn(text)

    @Synchronized
    fun add(context: Context, text: String, pkg: String, postedAtMs: Long): Boolean {
        val clean = text.replace(Regex("\\s+"), " ").trim().take(MAX_TEXT)
        if (clean.isEmpty()) return false
        val prefs = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        val arr = JSONArray(prefs.getString(KEY, "[]") ?: "[]")
        // The same alert is often posted twice (SMS app + bank app): keep one.
        for (i in 0 until arr.length()) {
            val o = arr.getJSONObject(i)
            if (o.optString("text") == clean && Math.abs(postedAtMs - o.optLong("at")) < DEDUPE_WINDOW_MS) return false
        }
        arr.put(JSONObject().put("text", clean).put("pkg", pkg).put("at", postedAtMs))
        val trimmed = JSONArray()
        val from = maxOf(0, arr.length() - MAX_ITEMS)
        for (i in from until arr.length()) trimmed.put(arr.get(i))
        prefs.edit().putString(KEY, trimmed.toString()).apply()
        return true
    }

    /** Returns everything queued and empties the queue. */
    @Synchronized
    fun drain(context: Context): String {
        val prefs = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        val out = prefs.getString(KEY, "[]") ?: "[]"
        prefs.edit().remove(KEY).apply()
        return out
    }
}
