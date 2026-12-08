package com.mikimiki.app

/**
 * The mpv engines (`mpv_handle` addresses) the Dart side has open, per Flutter engine — numbered within this process.
 * An mpv engine lives outside Dart: when an activity finishes and takes its Flutter engine (and isolate) along while
 * the process stays, nobody disposes its players. FFmpeg writes every engine's log to the first mpv engine of the
 * process, whose wakeup callback then calls into the dead isolate: the process went down at the first log line of
 * the next video. A new Flutter engine asks for these orphans at start and closes them (Dart `MpvEngines.sweep`).
 * Process-wide on purpose: it outlives activities and their engines.
 */
object MpvEngines {
    private val live = HashSet<Int>()
    private val handles = HashMap<Long, Int>()
    private var last = 0

    /** A Flutter engine starts: its number */
    @Synchronized
    fun start(): Int {
        last += 1
        live.add(last)
        return last
    }

    /** A Flutter engine goes: what it left open becomes orphans */
    @Synchronized
    fun stop(engine: Int) {
        live.remove(engine)
    }

    @Synchronized
    fun opened(handle: Long, engine: Int) {
        handles[handle] = engine
    }

    @Synchronized
    fun closed(handle: Long) {
        handles.remove(handle)
    }

    /** The engines left by Flutter engines that are gone, given once: the caller closes them */
    @Synchronized
    fun orphans(): List<Long> {
        val gone = handles.filterValues { it !in live }.keys.toList()
        gone.forEach { handles.remove(it) }
        return gone
    }
}
