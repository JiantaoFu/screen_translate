package com.lomoware.screen_translate

import org.junit.Assert.assertEquals
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.shadows.ShadowLooper

/**
 * Thin text appearing on a plain screen, entirely between the points of the
 * 32x32 change-detection grid. Arabic on a white page was invisible to the
 * grid on the emulator: 0 of its 1024 points changed when the page's text
 * was drawn. So when the stable frame delivered was the harness's window
 * before its text was drawn (its process starting cold), the text arriving
 * was never seen, nor the next page after it, and neither was translated
 * (emulator regression `reread ar`).
 */
@RunWith(RobolectricTestRunner::class)
class FrameStabilizerThinTextTest {
    private val w = 200
    private val h = 400

    private class Task(val at: Long, val block: () -> Unit) { var cancelled = false }

    private var now = 0L
    private val tasks = mutableListOf<Task>()
    private var motions = 0
    private val delivered = mutableListOf<ByteArray>()
    private lateinit var stabilizer: FrameStabilizer

    @Before
    fun setUp() {
        stabilizer = FrameStabilizer(
            w, h, 0,
            ownWindows = { emptyList() },
            textBoxes = { emptyList() },
            windowsVersion = { 1L },
            windowsChanged = { { } },
            clock = { now },
            schedule = { delay, block ->
                val task = Task(now + delay, block)
                tasks += task
                ({ task.cancelled = true })
            },
        ) { motions++ }
    }

    // The grid's points sit at the centres of 32x32 cells: here
    // x = 3, 9, 15, ... and y = 6, 18, 31, 43, ...
    private val gridYs = (0 until 32).map { h * (2 * it + 1) / 64 }.toSet()

    /**
     * White, with [lines] thin dark strokes; stroke k is 6 px tall, in the
     * gap between two rows of grid points, and its pattern depends on
     * [page] so two pages differ only where there is text.
     */
    private fun frame(page: Int, lines: Int): ByteArray {
        val bytes = ByteArray(w * h * 3 / 2) { 0xFF.toByte() }
        for (k in 0 until lines) {
            val top = 8 + k * 25 // between grid rows 6 and 18, 31 and 43, ...
            for (y in top until top + 6) {
                check(y !in gridYs)
                for (x in 20 until 180) {
                    if ((x / 5 + page) % 3 != 0) bytes[y * w + x] = 20
                }
            }
        }
        return bytes
    }

    private fun feed(page: Int, lines: Int, at: Long) {
        now = at
        stabilizer.onNewFrame(frame(page, lines), at) { delivered += it }
    }

    /** Lets time pass with no new frame, running whatever was scheduled. */
    private fun idle(until: Long) {
        while (true) {
            val next = tasks.filter { !it.cancelled && it.at <= until }.minByOrNull { it.at } ?: break
            tasks.remove(next)
            now = next.at
            next.block()
        }
        now = until
        // The stabilization timer is a real Timer that posts to the main looper.
        Thread.sleep(500)
        ShadowLooper.idleMainLooper()
    }

    @Test
    fun thinTextDrawnOnABlankScreenIsDelivered() {
        feed(0, 0, 1_000)       // the app's window before its text is drawn
        idle(1_500)
        assertEquals(1, delivered.size)

        feed(0, 6, 2_000)       // the text
        idle(2_500)
        assertEquals("text arriving is a content change", 1, motions)
        assertEquals(2, delivered.size)
        assertEquals(20, delivered.last()[10 * w + 21].toInt()) // the frame with the text
    }

    @Test
    fun theNextPageOfThinTextIsDelivered() {
        feed(0, 6, 1_000)
        idle(1_500)
        feed(1, 6, 2_000)       // same layout, different text
        idle(2_500)
        assertEquals(1, motions)
        assertEquals(2, delivered.size)
    }

    @Test
    fun aStaticScreenIsDeliveredOnce() {
        feed(0, 6, 1_000)
        idle(1_500)
        var t = 1_500L
        repeat(10) { feed(0, 6, t); t += 1_000 } // e.g. the status bar's timer ticking
        idle(t + 500)
        assertEquals(0, motions)
        assertEquals(1, delivered.size)
    }
}
