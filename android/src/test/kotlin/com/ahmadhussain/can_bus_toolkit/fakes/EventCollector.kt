package com.ahmadhussain.can_bus_toolkit.fakes

import com.ahmadhussain.can_bus_toolkit.adapter.AdapterEvent
import com.ahmadhussain.can_bus_toolkit.adapter.AdapterEventSink
import com.ahmadhussain.can_bus_toolkit.model.NativeFrame
import java.util.concurrent.CopyOnWriteArrayList
import kotlin.test.fail

/** Records adapter events from any thread and waits for expected ones. */
class EventCollector : AdapterEventSink {
    val events = CopyOnWriteArrayList<AdapterEvent>()

    override fun onEvent(event: AdapterEvent) {
        events += event
    }

    val frames: List<NativeFrame> get() = events.filterIsInstance<AdapterEvent.Frame>().map { it.frame }
    val states: List<AdapterEvent.State> get() = events.filterIsInstance<AdapterEvent.State>()
    val errors: List<AdapterEvent.Error> get() = events.filterIsInstance<AdapterEvent.Error>()

    fun awaitCount(timeoutMs: Long = 3000, predicate: () -> Boolean) {
        // Monotonic time, so a machine sleep during the test does not count as waiting.
        val deadline = System.nanoTime() + timeoutMs * 1_000_000
        while (!predicate()) {
            if (System.nanoTime() > deadline) fail("Timed out; events so far: $events")
            Thread.sleep(5)
        }
    }

    fun awaitFrames(n: Int, timeoutMs: Long = 3000): List<NativeFrame> {
        awaitCount(timeoutMs) { frames.size >= n }
        return frames
    }
}
