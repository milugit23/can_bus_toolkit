package com.ahmadhussain.can_bus_toolkit.logging

import com.ahmadhussain.can_bus_toolkit.model.NativeFrame
import com.ahmadhussain.can_bus_toolkit.pipeline.FilterSet
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.launch
import kotlinx.coroutines.withTimeoutOrNull
import java.util.concurrent.atomic.AtomicLong

/**
 * Writes frames to a candump file on [scope] (an I/O dispatcher), so file I/O never
 * blocks the USB RX thread. [offer] is non-blocking; if the writer falls behind by more
 * than [capacity] frames, frames are dropped and counted.
 */
class FrameLogger(
    private val writer: CandumpFileWriter,
    private val filters: FilterSet,
    scope: CoroutineScope,
    capacity: Int = 8192,
    private val flushIntervalMs: Long = 500,
) {
    private val queue = Channel<NativeFrame>(capacity)
    private val written = AtomicLong(0)
    private val dropped = AtomicLong(0)

    val framesWritten: Long get() = written.get()
    val framesDropped: Long get() = dropped.get()

    private val job = scope.launch {
        try {
            while (true) {
                val next = withTimeoutOrNull(flushIntervalMs) { queue.receiveCatching() }
                if (next == null) {
                    writer.flush()
                    continue
                }
                val frame = next.getOrNull() ?: break
                writer.write(frame)
                written.incrementAndGet()
            }
        } finally {
            runCatching { writer.flush() }
            runCatching { writer.close() }
        }
    }

    fun offer(frame: NativeFrame) {
        if (!filters.accepts(frame)) return
        if (!queue.trySend(frame).isSuccess) dropped.incrementAndGet()
    }

    /** Writes everything queued, then closes the file. */
    suspend fun close() {
        queue.close()
        job.join()
    }
}
