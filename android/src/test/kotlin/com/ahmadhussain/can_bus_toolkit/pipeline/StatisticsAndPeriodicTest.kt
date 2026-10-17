package com.ahmadhussain.can_bus_toolkit.pipeline

import com.ahmadhussain.can_bus_toolkit.model.ErrorCode
import com.ahmadhussain.can_bus_toolkit.model.NativeFrame
import com.ahmadhussain.can_bus_toolkit.model.ToolkitException
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.delay
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.advanceTimeBy
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith
import kotlin.test.assertFalse
import kotlin.test.assertTrue

internal class StatisticsCollectorTest {
    @Test
    fun windowRatesTotalsAndPerId() {
        val s = StatisticsCollector(3, 500_000, startNanos = 0)
        repeat(4) { s.record(NativeFrame(0x100, ByteArray(8))) }
        s.record(NativeFrame(0x100, ByteArray(0), isExtended = true, isTx = true))
        s.record(NativeFrame(4, ByteArray(8), isError = true))
        val snap = s.snapshot(nowNanos = 500_000_000, dropped = 2)
        assertEquals(3, snap.busId)
        assertEquals(500, snap.intervalMs)
        assertEquals(12.0, snap.framesPerSecond)
        assertEquals(4, snap.rxFrames)
        assertEquals(1, snap.txFrames)
        assertEquals(1, snap.errorFrames)
        assertEquals(2, snap.dropped)
        assertEquals(mapOf(0x100L to 8.0, (0x100L or StatisticsCollector.EXTENDED_KEY) to 2.0), snap.perIdRates)
        assertEquals((4 * 135 + 80 + 55) / 250_000.0 * 100, snap.busLoadPercent, 1e-9)
        val next = s.snapshot(nowNanos = 1_500_000_000, dropped = 2)
        assertEquals(0.0, next.framesPerSecond)
        assertTrue(next.perIdRates.isEmpty())
        assertEquals(4, next.rxFrames)
        assertEquals(0.0, s.snapshot(1_500_000_000, 0).framesPerSecond)
    }
}

@OptIn(ExperimentalCoroutinesApi::class)
internal class PeriodicSenderTest {
    private fun TestScope.sender(sent: MutableList<Pair<Long, Int>>, fail: () -> Boolean = { false }, latencyMs: Long = 0) =
        PeriodicSender(this, { testScheduler.currentTime * 1_000_000 }) { f ->
            if (latencyMs > 0) delay(latencyMs)
            if (fail()) throw ToolkitException(ErrorCode.IO, "x")
            sent += testScheduler.currentTime to f.id
        }

    @Test
    fun sendsOnScheduleUntilStopped() = runTest {
        val sent = mutableListOf<Pair<Long, Int>>()
        val p = sender(sent)
        val id = p.start(NativeFrame(0x10, ByteArray(0)), periodMicros = 100_000)
        advanceTimeBy(350)
        runCurrent()
        assertEquals(listOf(100L, 200L, 300L), sent.map { it.first })
        assertTrue(p.stop(id))
        assertFalse(p.stop(id))
        advanceTimeBy(1000)
        assertEquals(3, sent.size)
    }

    @Test
    fun latencyDoesNotCauseDrift() = runTest {
        val sent = mutableListOf<Pair<Long, Int>>()
        val p = sender(sent, latencyMs = 30)
        p.start(NativeFrame(1, ByteArray(0)), 100_000)
        advanceTimeBy(1000)
        runCurrent()
        assertEquals((1..9).map { it * 100L + 30 }, sent.map { it.first }.take(9))
        p.stopAll()
    }

    @Test
    fun slowSendSkipsMissedSlots() = runTest {
        val sent = mutableListOf<Pair<Long, Int>>()
        val p = sender(sent, latencyMs = 350)
        p.start(NativeFrame(1, ByteArray(0)), 100_000)
        advanceTimeBy(1600)
        runCurrent()
        assertTrue(sent.size <= 4, "burst after slow send: $sent")
        p.stopAll()
    }

    @Test
    fun failuresKeepTheSchedule() = runTest {
        val sent = mutableListOf<Pair<Long, Int>>()
        var failing = true
        val p = sender(sent, fail = { failing })
        p.start(NativeFrame(1, ByteArray(0)), 10_000)
        advanceTimeBy(35)
        failing = false
        advanceTimeBy(20)
        runCurrent()
        assertEquals(listOf(40L, 50L), sent.map { it.first })
        p.stopAll()
    }

    @Test
    fun pauseKeepsTasksAndResumeRestartsThem() = runTest {
        val sent = mutableListOf<Pair<Long, Int>>()
        val p = sender(sent)
        val a = p.start(NativeFrame(1, ByteArray(0)), 10_000)
        p.pauseAll()
        val b = p.start(NativeFrame(2, ByteArray(0)), 10_000)
        advanceTimeBy(100)
        assertTrue(sent.isEmpty())
        assertEquals(setOf(a, b), p.activeTaskIds())
        p.resumeAll()
        advanceTimeBy(15)
        runCurrent()
        assertEquals(setOf(1, 2), sent.map { it.second }.toSet())
        p.stopAll()
        assertTrue(p.activeTaskIds().isEmpty())
    }

    @Test
    fun rejectsPeriodsBelowOneMillisecond() = runTest {
        val p = sender(mutableListOf())
        assertEquals(ErrorCode.CONFIG, assertFailsWith<ToolkitException> { p.start(NativeFrame(1, ByteArray(0)), 999) }.code)
    }
}
