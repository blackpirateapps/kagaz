package app.blackpirate.kagaz

import android.content.Context
import android.view.Window
import android.view.WindowManager

internal object ScreenshotSettings {
    private fun preferences(context: Context) =
        context.getSharedPreferences("kagaz.screenshots", Context.MODE_PRIVATE)

    fun allowed(context: Context): Boolean = preferences(context).getBoolean("allowed", false)

    fun save(context: Context, allowed: Boolean): Boolean =
        preferences(context).edit().putBoolean("allowed", allowed).commit()

    fun apply(window: Window, allowed: Boolean) {
        val secure = WindowManager.LayoutParams.FLAG_SECURE
        window.setFlags(if (allowed) 0 else secure, secure)
    }
}
