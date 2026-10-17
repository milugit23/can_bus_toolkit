package com.ahmadhussain.can_bus_toolkit.pipeline

import com.ahmadhussain.can_bus_toolkit.model.ErrorCode
import com.ahmadhussain.can_bus_toolkit.model.NativeFrame
import com.ahmadhussain.can_bus_toolkit.model.ToolkitException
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import java.util.concurrent.atomic.AtomicLong

/**
 * Periodic transmissions, one coroutine per task on [scope]. Timing is anchored to the
 * task start (no drift from send latency); if sending falls more than one period behind,
 * missed slots are skipped rather than sent in a burst. Send failures do not stop a task.
 *
 * [pauseAll] keeps the task definitions (used while waiting for a re-attached adapter);
 * [resumeAll] restarts them with their original IDs.
 */
class PeriodicSender(
    private val scope: CoroutineScope,
    private val nanoTime: () -> Long,
    private val send: suspend (NativeFrame) -> Unit,
) {
    private class Task(val frame: NativeFrame, val periodNanos: Long, var job: Job?)

    private val tasks = HashMap<Long, Task>()
    private val ids = AtomicLong(0)
    private var paused = false
    private var stopped = false

    @Synchronized
    fun start(frame: NativeFrame, periodMicros: Long): Long {
        if (periodMicros < MIN_PERIOD_MICROS) {
            throw ToolkitException(ErrorCode.CONFIG, "Period must be at least 1 ms")
        }
        if (stopped) throw ToolkitException(ErrorCode.CLOSED, "Bus is closed")
        val id = ids.incrementAndGet()
        val task = Task(frame, periodMicros * 1000, null)
        tasks[id] = task
        if (!paused) task.job = launch(task)
        return id
    }

    @Synchronized
    fun stop(taskId: Long): Boolean {
        val task = tasks.remove(taskId) ?: return false
        task.job?.cancel()
        return true
    }

    @Synchronized
    fun pauseAll() {
        paused = true
        tasks.values.forEach { it.job?.cancel(); it.job = null }
    }

    @Synchronized
    fun resumeAll() {
        paused = false
        tasks.values.forEach { if (it.job == null) it.job = launch(it) }
    }

    /** Stops every task; later [start] calls fail with CLOSED. */
    @Synchronized
    fun stopAll() {
        stopped = true
        tasks.values.forEach { it.job?.cancel() }
        tasks.clear()
    }

    @Synchronized
    fun activeTaskIds(): Set<Long> = tasks.keys.toSet()

    private fun launch(task: Task): Job = scope.launch {
        var next = nanoTime() + task.periodNanos
        while (isActive) {
            val wait = next - nanoTime()
            if (wait > 0) delay((wait + 999_999) / 1_000_000)
            try {
                send(task.frame)
            } catch (e: CancellationException) {
                throw e
            } catch (_: Throwable) {
                // Bus-off, a full TX queue or a gone device: keep the schedule.
            }
            next += task.periodNanos
            val now = nanoTime()
            if (now - next > task.periodNanos) next = now + task.periodNanos
        }
    }

    companion object {
        const val MIN_PERIOD_MICROS = 1000L
    }
}
