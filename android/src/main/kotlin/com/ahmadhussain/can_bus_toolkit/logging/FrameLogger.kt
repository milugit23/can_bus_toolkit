package com.ahmadhussain.can_bus_toolkit.logging

import com.ahmadhussain.can_bus_toolkit.model.NativeFrame
import com.ahmadhussain.can_bus_toolkit.pipeline.FilterSet
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.launch
import java.util.concurrent.atomic.AtomicLong

/**
 * Writes frames to a candump file on [scope] (an I/O dispatcher), so file I/O never
 * blocks the USB RX thread. [offer] is non-blocking; if the writer falls behind by more
 * than [capacity] frames, frames are dropped and counted.
 *
 * The writer is flushed whenever the queue runs empty. A write error (for example a
 * full disk) stops the logger and is reported through [onFailure]; it never escapes the
 * coroutine.
 */
class FrameLogger(
    private val writer: CandumpFileWriter,
    private val filters: FilterSet,
    scope: CoroutineScope,
    capacity: Int = 8192,
    private val onFailure: (Throwable) -> Unit = {},
) {
    private val queue = Channel<NativeFrame>(capacity)
    private val written = AtomicLong(0)
    private val dropped = AtomicLong(0)

    @Volatile var failure: Throwable? = null
        private set

    val framesWritten: Long get() = written.get()
    val framesDropped: Long get() = dropped.get()

    private val job = scope.launch {
        try {
            while (true) {
                // tryReceive never loses an element; flush only when the queue is empty.
                var frame = queue.tryReceive().getOrNull()
                if (frame == null) {
                    writer.flush()
                    frame = queue.receiveCatching().getOrNull() ?: break
                }
                writer.write(frame)
                written.incrementAndGet()
            }
        } catch (e: CancellationException) {
            throw e
        } catch (e: Throwable) {
            failure = e
            queue.close()
            onFailure(e)
        } finally {
            runCatching { writer.flush() }
            runCatching { writer.close() }
        }
    }

    fun offer(frame: NativeFrame) {
        if (failure != null || !filters.accepts(frame)) return
        if (!queue.trySend(frame).isSuccess) dropped.incrementAndGet()
    }

    /** Writes everything queued, then closes the file. */
    suspend fun close() {
        queue.close()
        job.join()
    }
}
