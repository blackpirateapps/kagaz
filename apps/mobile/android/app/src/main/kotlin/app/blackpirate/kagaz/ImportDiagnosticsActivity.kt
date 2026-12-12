package app.blackpirate.kagaz

import android.app.Activity
import android.content.Context
import android.graphics.Typeface
import android.os.BatteryManager
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.os.PowerManager
import android.os.Process
import android.text.format.DateFormat
import android.util.TypedValue
import android.view.WindowInsets
import android.view.WindowManager
import android.widget.Button
import android.widget.LinearLayout
import android.widget.ScrollView
import android.widget.Switch
import android.widget.TextView
import java.util.Date
import java.util.concurrent.Executors

/** This separate, full-screen window only displays a redacted report. */
class ImportDiagnosticsActivity : Activity() {
    private val io = Executors.newSingleThreadExecutor()
    private val handler = Handler(Looper.getMainLooper())
    private lateinit var screenshots: Switch
    private lateinit var report: TextView
    private var diagnosticsVisible = false
    private var reportGeneration = 0
    private val refresh = object : Runnable {
        override fun run() {
            if (!diagnosticsVisible) return
            val generation = reportGeneration
            io.execute {
                val value = runCatching { diagnosticReport(applicationContext) }
                    .getOrDefault("Diagnostic report unavailable. Wait a moment and refresh.")
                runOnUiThread {
                    if (diagnosticsVisible && generation == reportGeneration && !isFinishing) {
                        if (report.text.toString() != value) report.text = value
                        handler.postDelayed(this, 2000)
                    }
                }
            }
        }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        val dark = intent.getBooleanExtra(DARK_MODE, false)
        setTheme(if (dark) android.R.style.Theme_Material_NoActionBar else android.R.style.Theme_Material_Light_NoActionBar)
        window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
        super.onCreate(savedInstanceState)
        if (Build.VERSION.SDK_INT >= 33) setRecentsScreenshotEnabled(false)

        val margin = dp(16)
        val contents = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(margin, margin, margin, margin)
            addView(Button(context).apply {
                text = "Back"
                isAllCaps = false
                setOnClickListener { finish() }
            })
            addView(TextView(context).apply {
                text = "Import diagnostics"
                textSize = 25f
                setTypeface(null, Typeface.BOLD)
                isAccessibilityHeading = true
                setPadding(0, dp(12), 0, dp(8))
            })
            addView(TextView(context).apply {
                text = "The report updates while this screen is open. It includes counts, statuses, and error codes."
                textSize = 15f
            })
            screenshots = Switch(context).apply {
                text = "Allow screenshots"
                textSize = 16f
                minimumHeight = dp(52)
                isSaveEnabled = false
                setOnCheckedChangeListener { _, checked ->
                    if (diagnosticsVisible && checked) window.clearFlags(WindowManager.LayoutParams.FLAG_SECURE)
                    else window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
                }
            }
            addView(screenshots)
            addView(TextView(context).apply {
                text = "Applies to this diagnostics screen until you leave it."
                textSize = 14f
            })
            report = TextView(context).apply {
                text = "Loading diagnostics…"
                textSize = 14f
                typeface = Typeface.MONOSPACE
                setTextIsSelectable(true)
                setPadding(0, dp(18), 0, 0)
            }
            addView(report)
        }
        val scroller = ScrollView(this).apply {
            isFillViewport = true
            addView(contents)
        }
        if (Build.VERSION.SDK_INT >= 35) {
            scroller.setOnApplyWindowInsetsListener { view, insets ->
                val edges = insets.getInsets(WindowInsets.Type.systemBars() or WindowInsets.Type.displayCutout())
                view.setPadding(edges.left, edges.top, edges.right, edges.bottom)
                WindowInsets.CONSUMED
            }
        }
        setContentView(scroller)
    }

    override fun onResume() {
        super.onResume()
        diagnosticsVisible = true
        handler.post(refresh)
    }

    override fun onPause() {
        diagnosticsVisible = false
        reportGeneration++
        handler.removeCallbacks(refresh)
        window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
        screenshots.isChecked = false
        super.onPause()
    }

    override fun onDestroy() {
        io.shutdownNow()
        super.onDestroy()
    }

    private fun dp(value: Int): Int =
        TypedValue.applyDimension(TypedValue.COMPLEX_UNIT_DIP, value.toFloat(), resources.displayMetrics).toInt()

    companion object {
        const val DARK_MODE = "darkMode"
    }
}

private fun diagnosticReport(context: Context): String = ImportStore(context).use { store ->
    val prefs = store.preferences()
    val queue = store.queueCounts()
    val phaseName = store.get("diagnostic_phase")
    val phase = ImportPhase.entries.firstOrNull { it.name == phaseName }
    val events = ImportDiagnostics.events(store.get("diagnostic_events")).asReversed()
    val lastIssue = events.firstOrNull { it.code !in listOf("started", "complete") }
    val timeFormat = DateFormat.getTimeFormat(context)
    fun timestamp(time: Long?): String = if (time == null) "—" else timeFormat.format(Date(time))
    fun eventLine(event: ImportDiagnostics.Event): String =
        "${timestamp(event.time)} ${event.phase.label}: ${event.code}" + (event.status?.let { " (HTTP $it)" } ?: "")

    val version = context.packageManager.getPackageInfo(context.packageName, 0)
    val supportedAbis = if (Process.is64Bit()) Build.SUPPORTED_64_BIT_ABIS else Build.SUPPORTED_32_BIT_ABIS
    val folderCounts = store.db.rawQuery(
        "SELECT COUNT(*), SUM(paused), SUM(denied) FROM folders", null
    ).use { rows ->
        rows.moveToFirst()
        Triple(rows.getInt(0), rows.getInt(1), rows.getInt(2))
    }
    val battery = context.getSystemService(BatteryManager::class.java)?.getIntProperty(BatteryManager.BATTERY_PROPERTY_CAPACITY)
    val powerSaver = context.getSystemService(PowerManager::class.java)?.isPowerSaveMode == true
    val ready = runCatching { if (store.credentialReady()) "ready" else "reconnect needed" }
        .getOrDefault("credential storage unavailable")
    val work = runCatching { ImportWork.diagnosticJobs(context) }
        .getOrDefault(listOf("Worker status" to "unavailable"))

    buildString {
        appendLine("Kagaz ${version.versionName} (${version.longVersionCode})")
        appendLine("Android API ${Build.VERSION.SDK_INT} · ${supportedAbis.firstOrNull() ?: "unknown ABI"}")
        appendLine("Last step: ${phase?.label ?: "—"}")
        appendLine("Last issue: ${lastIssue?.let(::eventLine) ?: "—"}")
        appendLine("Credential: $ready")
        appendLine()
        appendLine("Queue")
        appendLine("Waiting ${queue["waiting"] ?: 0} · Encrypted ${queue["encrypted"] ?: 0}")
        appendLine("Retrying ${queue["retry"] ?: 0} · Failed ${queue["failed"] ?: 0}")
        appendLine("Uploaded ${queue["uploaded"] ?: 0} · Skipped ${queue["baseline"] ?: 0}")
        appendLine("Ready now: ${store.readyUploadCount(System.currentTimeMillis())}")
        appendLine("Next eligible: ${timestamp(store.nextUploadAt())}")
        appendLine("Last scan: ${timestamp(store.get("lastScan")?.toLongOrNull())}")
        appendLine("Last upload: ${timestamp(store.get("lastUpload")?.toLongOrNull())}")
        appendLine()
        appendLine("Conditions")
        appendLine("Folders ${folderCounts.first} · Paused ${folderCounts.second} · Access lost ${folderCounts.third}")
        appendLine("Automatic: ${if (prefs.optBoolean("enabled")) "on" else "off"}")
        appendLine("Network: ${if (ImportWork.connected(context, false)) "connected" else "waiting"}")
        appendLine("Unmetered Wi-Fi: ${if (ImportWork.connected(context, true)) "available" else "unavailable"}")
        appendLine("Wi-Fi only: ${if (prefs.optBoolean("wifi", true)) "on" else "off"}")
        if (battery != null && battery in 0..100) appendLine("Battery: $battery%")
        appendLine("Battery saver: ${if (powerSaver) "on" else "off"}")
        appendLine()
        appendLine("WorkManager")
        for ((name, status) in work) appendLine("$name: $status")
        appendLine()
        appendLine("Recent events")
        if (events.isEmpty()) appendLine("Run Sync Now to record an attempt.")
        for (event in events) appendLine(eventLine(event))
    }.trimEnd()
}
