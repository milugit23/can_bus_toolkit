package com.ahmadhussain.can_bus_toolkit.pipeline

import com.ahmadhussain.can_bus_toolkit.model.NativeFrame
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.test.StandardTestDispatcher
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.advanceTimeBy
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertTrue

@OptIn(ExperimentalCoroutinesApi::class)
internal class FrameBatcherTest {
    private fun frame(i: Int) = NativeFrame(i and 0x7FF, byteArrayOf(i.toByte()))

    private fun TestScope.batcher(out: MutableList<FrameBatch>, maxPending: Int = 16384) =
        FrameBatcher(7, this, StandardTestDispatcher(testScheduler), { out += it }, maxFrames = 4, flushIntervalMs = 10, maxPendingFrames = maxPending)

    private fun ids(b: FrameBatch) = (0 until b.count).map { PackedFrames.read(b.packed, it * PackedFrames.RECORD_SIZE).id }

    @Test
    fun flushesAfterIntervalFromFirstFrame() = runTest {
        val out = mutableListOf<FrameBatch>()
        val b = batcher(out)
        b.add(frame(1))
        advanceTimeBy(5)
        b.add(frame(2))
        advanceTimeBy(4)
        runCurrent()
        assertTrue(out.isEmpty())
        advanceTimeBy(2)
        runCurrent()
        assertEquals(listOf(1, 2), ids(out.single()))
        assertEquals(7, out.single().busId)
    }

    @Test
    fun flushesImmediatelyWhenFull() = runTest {
        val out = mutableListOf<FrameBatch>()
        val b = batcher(out)
        repeat(9) { b.add(frame(it)) }
        runCurrent()
        assertEquals(listOf(listOf(0, 1, 2, 3), listOf(4, 5, 6, 7)), out.map(::ids))
        advanceTimeBy(11)
        runCurrent()
        assertEquals(listOf(8), ids(out.last()))
    }

    @Test
    fun dropsWhenDeliveryFallsBehind() = runTest {
        val out = mutableListOf<FrameBatch>()
        val b = batcher(out, maxPending = 6)
        repeat(10) { b.add(frame(it)) } // delivery not run yet: 4 + 2 accepted, 4 dropped
        assertEquals(4, b.droppedFrames)
        runCurrent()
        b.flush()
        runCurrent()
        assertEquals(6, out.sumOf { it.count })
        assertEquals(4, out.last().dropped)
        b.add(frame(20))
        b.close()
        b.add(frame(21))
        runCurrent()
        assertEquals(listOf(20), ids(out.last()))
    }

    @Test
    fun flushWithoutFramesIsNoOp() = runTest {
        val out = mutableListOf<FrameBatch>()
        val b = batcher(out)
        b.flush()
        b.close()
        runCurrent()
        assertTrue(out.isEmpty())
    }
}
