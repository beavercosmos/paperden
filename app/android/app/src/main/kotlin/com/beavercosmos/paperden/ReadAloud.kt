package com.beavercosmos.paperden

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.media.AudioAttributes
import android.media.AudioFocusRequest
import android.media.AudioManager
import android.media.MediaMetadata
import android.media.session.MediaSession
import android.media.session.PlaybackState
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.speech.tts.TextToSpeech
import android.speech.tts.UtteranceProgressListener
import android.speech.tts.Voice
import java.util.Locale

/** One sentence. [id] is chosen by the screen and comes back in every event. */
class Sentence(val id: String, val text: String, val language: String)

/**
 * Reads sentences one after the other until the list ends or somebody stops it.
 *
 * It lives apart from the screen, so it goes on when the screen is off. Only
 * voices that are stored on the phone are used: a network voice would send the
 * text of the document away.
 */
object ReadAloud {
    private const val AHEAD = 2

    private lateinit var app: Context
    private val main = Handler(Looper.getMainLooper())
    private var engine: TextToSpeech? = null
    private var ready = false
    private var whenReady: (() -> Unit)? = null

    private val sentences = ArrayList<Sentence>()
    private var current = 0
    private var queued = 0
    private var round = 0
    private var failures = 0
    private var rate = 1f
    private var title = ""

    var playing = false
        private set
    private var pausedByOtherSound = false
    private var focus: AudioFocusRequest? = null
    var session: MediaSession? = null
        private set

    /** The screen listens here. Always called on the main thread. */
    var onEvent: ((Map<String, Any?>) -> Unit)? = null

    private val headphonesPulled = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) = pause()
    }
    private var listeningForHeadphones = false

    fun start(context: Context, name: String, items: List<Sentence>, speed: Float) {
        app = context.applicationContext
        title = name
        rate = speed
        sentences.clear()
        sentences.addAll(items)
        current = 0
        failures = 0
        withEngine { play() }
    }

    fun append(items: List<Sentence>) {
        val waiting = playing && queued >= sentences.size
        sentences.addAll(items)
        if (waiting) fill()
    }

    fun setRate(speed: Float) {
        rate = speed
        if (playing) play()
    }

    fun toggle() = if (playing) pause() else if (sentences.isNotEmpty()) withEngine { play() } else Unit

    fun skip(step: Int) {
        if (sentences.isEmpty()) return
        current = (current + step).coerceIn(0, sentences.size - 1)
        if (playing) play() else report("paused")
    }

    fun pause() {
        if (!playing) return
        playing = false
        round++
        engine?.stop()
        report("paused")
        showState()
    }

    fun stop() {
        playing = false
        round++
        engine?.stop()
        sentences.clear()
        focus?.let { app.getSystemService(AudioManager::class.java).abandonAudioFocusRequest(it) }
        focus = null
        if (listeningForHeadphones) {
            app.unregisterReceiver(headphonesPulled)
            listeningForHeadphones = false
        }
        session?.release()
        session = null
        if (::app.isInitialized) app.stopService(Intent(app, ReadAloudService::class.java))
        onEvent?.invoke(mapOf("state" to "stopped"))
    }

    /** Languages that have a voice stored on this phone, for example ["en", "ur"]. */
    fun languages(context: Context, answer: (List<String>) -> Unit) {
        app = context.applicationContext
        withEngine { answer(offlineVoices().map { it.locale.language }.distinct()) }
    }

    private fun withEngine(then: () -> Unit) {
        if (ready) return then()
        whenReady = then
        if (engine != null) return
        engine = TextToSpeech(app) { status ->
            main.post {
                if (status == TextToSpeech.SUCCESS) {
                    engine?.setAudioAttributes(sound)
                    engine?.setOnUtteranceProgressListener(progress)
                    untilVoices(SystemClock.elapsedRealtime() + 8_000)
                } else {
                    engine = null
                    whenReady = null
                    onEvent?.invoke(mapOf("state" to "failed", "reason" to "noEngine"))
                }
            }
        }
    }

    /** After the phone was switched on the engine first says that it has no voices. They come a few seconds later. */
    private fun untilVoices(end: Long) {
        if (offlineVoices().isEmpty() && SystemClock.elapsedRealtime() < end) {
            main.postDelayed({ untilVoices(end) }, 250)
            return
        }
        ready = true
        whenReady?.invoke()
        whenReady = null
    }

    private val sound = AudioAttributes.Builder()
        .setUsage(AudioAttributes.USAGE_MEDIA)
        .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH)
        .build()

    private fun offlineVoices(): List<Voice> = engine?.voices.orEmpty().filter {
        !it.isNetworkConnectionRequired && TextToSpeech.Engine.KEY_FEATURE_NOT_INSTALLED !in it.features
    }

    private fun voiceFor(language: String): Voice? {
        val home = Locale.getDefault().country
        return offlineVoices().filter { it.locale.language == language }
            .maxWithOrNull(compareBy({ it.locale.country == home }, { it.quality }))
    }

    private fun play() {
        val sentence = sentences.getOrNull(current) ?: return
        if (voiceFor(sentence.language) == null) {
            playing = false
            onEvent?.invoke(mapOf("state" to "failed", "reason" to "noVoice", "language" to sentence.language))
            return
        }
        if (!takeSound()) {
            onEvent?.invoke(mapOf("state" to "failed", "reason" to "busy"))
            return
        }
        playing = true
        pausedByOtherSound = false
        round++
        queued = current
        engine?.stop()
        openSession()
        app.startForegroundService(Intent(app, ReadAloudService::class.java))
        fill()
        showState()
    }

    /** Keeps a few sentences waiting in the engine, so there is no gap between them. */
    private fun fill() {
        while (playing && queued < sentences.size && queued <= current + AHEAD) {
            val sentence = sentences[queued]
            engine?.apply {
                voiceFor(sentence.language)?.let { voice = it }
                setSpeechRate(rate)
                speak(sentence.text, TextToSpeech.QUEUE_ADD, null, "$round:$queued")
            }
            queued++
        }
    }

    private val progress = object : UtteranceProgressListener() {
        override fun onStart(id: String) = onMain(id) { index ->
            current = index
            failures = 0
            report("playing")
            showState()
            fill()
        }

        override fun onDone(id: String) = onMain(id) { index ->
            if (index >= sentences.size - 1) {
                current = index
                onEvent?.invoke(mapOf("state" to "finished", "id" to sentences[index].id))
                if (index >= sentences.size - 1) pause()
            } else fill()
        }

        @Deprecated("Needed by Android")
        override fun onError(id: String) = onError(id, 0)

        override fun onError(id: String, code: Int) = onMain(id) { index ->
            failures++
            current = index
            if (failures <= 2) play()
            else if (index < sentences.size - 1 && failures <= 5) {
                current = index + 1
                play()
            } else {
                pause()
                onEvent?.invoke(mapOf("state" to "failed", "reason" to "engine"))
            }
        }

        /** Late news from sentences of an earlier round is ignored. */
        private fun onMain(id: String, then: (Int) -> Unit) {
            main.post {
                val (itsRound, index) = id.split(":").map { it.toInt() }
                if (itsRound == round && playing) then(index)
            }
        }
    }

    private fun report(state: String) {
        onEvent?.invoke(mapOf("state" to state, "id" to sentences.getOrNull(current)?.id))
    }

    private fun takeSound(): Boolean {
        if (focus != null) return true
        val request = AudioFocusRequest.Builder(AudioManager.AUDIOFOCUS_GAIN)
            .setAudioAttributes(sound)
            .setOnAudioFocusChangeListener({ change ->
                when (change) {
                    AudioManager.AUDIOFOCUS_LOSS -> {
                        focus = null
                        pause()
                    }
                    AudioManager.AUDIOFOCUS_LOSS_TRANSIENT, AudioManager.AUDIOFOCUS_LOSS_TRANSIENT_CAN_DUCK ->
                        if (playing) {
                            pause()
                            pausedByOtherSound = true
                        }
                    AudioManager.AUDIOFOCUS_GAIN -> if (pausedByOtherSound) play()
                }
            }, main)
            .build()
        val given = app.getSystemService(AudioManager::class.java).requestAudioFocus(request)
        if (given != AudioManager.AUDIOFOCUS_REQUEST_GRANTED) return false
        focus = request
        return true
    }

    private fun openSession() {
        if (!listeningForHeadphones) {
            app.registerReceiver(headphonesPulled, IntentFilter(AudioManager.ACTION_AUDIO_BECOMING_NOISY))
            listeningForHeadphones = true
        }
        if (session != null) return
        session = MediaSession(app, "Paperden").apply {
            setCallback(object : MediaSession.Callback() {
                override fun onPlay() = withEngine { play() }
                override fun onPause() = pause()
                override fun onSkipToNext() = skip(1)
                override fun onSkipToPrevious() = skip(-1)
                override fun onStop() = stop()
            }, main)
            setMetadata(MediaMetadata.Builder().putString(MediaMetadata.METADATA_KEY_TITLE, title).build())
            isActive = true
        }
    }

    private fun showState() {
        session?.setPlaybackState(
            PlaybackState.Builder()
                .setActions(
                    PlaybackState.ACTION_PLAY or PlaybackState.ACTION_PAUSE or PlaybackState.ACTION_PLAY_PAUSE or
                        PlaybackState.ACTION_SKIP_TO_NEXT or PlaybackState.ACTION_SKIP_TO_PREVIOUS or
                        PlaybackState.ACTION_STOP,
                )
                .setState(
                    if (playing) PlaybackState.STATE_PLAYING else PlaybackState.STATE_PAUSED,
                    PlaybackState.PLAYBACK_POSITION_UNKNOWN, rate,
                )
                .build(),
        )
        ReadAloudService.refresh(app)
    }

    fun titleNow(): String = title
}
