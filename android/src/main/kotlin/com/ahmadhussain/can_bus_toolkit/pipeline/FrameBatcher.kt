package com.ahmadhussain.can_bus_toolkit.pipeline

import com.ahmadhussain.can_bus_toolkit.model.NativeFrame
import kotlinx.coroutines.CoroutineDispatcher
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

/** One batch for Dart. [dropped] is the total number of frames dropped since open. */
class FrameBatch(val busId: Long, val packed: ByteArray, val count: Int, val dropped: Long)

/**
 * Collects frames from any thread and delivers them in batches on [deliveryDispatcher]
 * (the main thread in production): after [maxFrames] frames, or [flushIntervalMs] after
 * the first frame of a batch, whichever comes first.
 *
 * If Dart falls behind and more than [maxPendingFrames] frames are waiting for delivery,
 * new frames are dropped and counted instead of growing memory without bound.
 */
class FrameBatcher(
    private val busId: Long,
    private val scope: CoroutineScope,
    private val deliveryDispatcher: CoroutineDispatcher,
    private val deliver: (FrameBatch) -> Unit,
    private val maxFrames: Int = 256,
    private val flushIntervalMs: Long = 10,
    private val maxPendingFrames: Int = 16384,
) {
    private val lock = Any()
    private var buffer = ByteArray(maxFrames * PackedFrames.RECORD_SIZE)
    private var count = 0
    private var pending = 0
    private var dropped = 0L
    private var timer: Job? = null
    private var closed = false

    val droppedFrames: Long get() = synchronized(lock) { dropped }

    fun add(frame: NativeFrame) {
        synchronized(lock) {
            if (closed) return
            if (pending + count >= maxPendingFrames) {
                dropped++
                return
            }
            PackedFrames.write(frame, buffer, count * PackedFrames.RECORD_SIZE)
            count++
            if (count >= maxFrames) {
                handOffLocked()
            } else if (count == 1) {
                timer = scope.launch(deliveryDispatcher) {
                    delay(flushIntervalMs)
                    flush()
                }
            }
        }
    }

    /** Delivers whatever is buffered now. */
    fun flush() {
        synchronized(lock) { if (count > 0) handOffLocked() }
    }

    /** Flushes and stops accepting frames. */
    fun close() {
        synchronized(lock) {
            if (count > 0) handOffLocked()
            closed = true
        }
    }

    private fun handOffLocked() {
        timer?.cancel()
        timer = null
        val batch = FrameBatch(busId, buffer.copyOf(count * PackedFrames.RECORD_SIZE), count, dropped)
        pending += count
        count = 0
        scope.launch(deliveryDispatcher) {
            try {
                deliver(batch)
            } finally {
                synchronized(lock) { pending -= batch.count }
            }
        }
    }
}
