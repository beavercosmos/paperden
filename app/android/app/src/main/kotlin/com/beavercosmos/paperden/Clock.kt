package com.beavercosmos.paperden

import android.os.SystemClock
import android.util.Log

/** Writes how long the steps of a job took. Silent, until a computer says `adb shell setprop log.tag.PaperdenClock DEBUG`. */
class Clock(private val job: String) {
    private val on = Log.isLoggable("PaperdenClock", Log.DEBUG)
    private var last = SystemClock.elapsedRealtime()

    fun step(name: String) {
        if (!on) return
        val now = SystemClock.elapsedRealtime()
        Log.d("PaperdenClock", "$job $name ${now - last}")
        last = now
    }
}
