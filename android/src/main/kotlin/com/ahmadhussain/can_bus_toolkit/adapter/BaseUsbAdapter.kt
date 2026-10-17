package com.ahmadhussain.can_bus_toolkit.adapter

import com.ahmadhussain.can_bus_toolkit.model.ErrorCode
import com.ahmadhussain.can_bus_toolkit.model.NativeConfig
import com.ahmadhussain.can_bus_toolkit.model.NativeFrame
import com.ahmadhussain.can_bus_toolkit.model.ToolkitException
import com.ahmadhussain.can_bus_toolkit.usb.UsbIo
import kotlinx.coroutines.CoroutineDispatcher
import kotlinx.coroutines.CoroutineExceptionHandler
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import java.util.concurrent.atomic.AtomicBoolean

/** Monotonic clock in nanoseconds; injectable for tests. */
fun interface MonotonicClock {
    fun nanos(): Long

    companion object {
        val SYSTEM = MonotonicClock { System.nanoTime() }
    }
}

/**
 * Shared lifecycle for USB adapters: open/close guards, a blocking RX loop on [dispatcher],
 * a TX mutex and host timestamps relative to open.
 */
abstract class BaseUsbAdapter(
    protected val io: UsbIo,
    protected val sink: AdapterEventSink,
    protected val clock: MonotonicClock,
    private val dispatcher: CoroutineDispatcher = Dispatchers.IO,
) : CanAdapter {

    // Helper coroutines (SLCAN status polling) must never crash the process.
    private val scope = CoroutineScope(
        SupervisorJob() + dispatcher + CoroutineExceptionHandler { _, e ->
            sink.onEvent(AdapterEvent.Error(e, fatal = false))
        },
    )
    private val opened = AtomicBoolean(false)
    private val closed = AtomicBoolean(false)
    private var rxJob: Job? = null
    protected val txLock = Mutex()
    private var openNanos = 0L

    protected val isClosed: Boolean get() = closed.get()

    /** Microseconds since [open] started, from the host clock. */
    protected fun hostMicros(): Long = (clock.nanos() - openNanos) / 1000

    protected fun hostNanos(): Long = clock.nanos() - openNanos

    final override suspend fun open(config: NativeConfig) {
        if (closed.get()) throw ToolkitException(ErrorCode.CLOSED, "Adapter is closed")
        if (!opened.compareAndSet(false, true)) throw ToolkitException(ErrorCode.ALREADY_OPEN, "Adapter already open")
        openNanos = clock.nanos()
        try {
            withContext(dispatcher) { configure(config) }
        } catch (e: Throwable) {
            close()
            throw e
        }
        rxJob = scope.launch { rxLoop() }
        onStarted()
    }

    final override suspend fun send(frame: NativeFrame) {
        if (!opened.get() || closed.get()) throw ToolkitException(ErrorCode.CLOSED, "Adapter is not open")
        withContext(dispatcher) { txLock.withLock { transmit(frame) } }
    }

    final override suspend fun close() {
        if (!closed.compareAndSet(false, true)) return
        // Non-cancellable: once `closed` is set, the connection must be released even if
        // the caller is cancelled. The RX loop exits within one read timeout; waiting for
        // it and taking the TX lock keeps the connection from closing under a transfer.
        withContext(NonCancellable + dispatcher) {
            rxJob?.join()
            txLock.withLock {
                runCatching { if (opened.get()) shutdown() }
                io.close()
            }
        }
        scope.coroutineContext[Job]?.cancel()
    }

    /** Blocking controller setup on [dispatcher]. */
    protected abstract fun configure(config: NativeConfig)

    /** Called after the RX loop started. */
    protected open fun onStarted() {}

    /** Blocking transmit, called with [txLock] held. */
    protected abstract fun transmit(frame: NativeFrame)

    /** Best-effort controller stop before the connection closes. Must not throw for a gone device. */
    protected abstract fun shutdown()

    /** Reads one USB transfer into [buffer]; returns bytes or a negative value. */
    protected abstract fun readOnce(buffer: ByteArray): Int

    /** Decodes [length] bytes and emits events. */
    protected abstract fun onData(buffer: ByteArray, length: Int)

    protected abstract val rxBufferSize: Int

    protected open val readTimeoutMs: Int get() = READ_TIMEOUT_MS

    /** Launches a helper coroutine tied to the adapter lifetime. */
    protected fun launchHelper(block: suspend CoroutineScope.() -> Unit): Job = scope.launch(block = block)

    private suspend fun rxLoop() {
        val buffer = ByteArray(rxBufferSize)
        var fastFailures = 0
        while (scope.isActive && !closed.get()) {
            val started = System.nanoTime()
            val n = try {
                readOnce(buffer)
            } catch (e: Throwable) {
                if (closed.get()) return
                -1
            }
            if (n > 0) {
                fastFailures = 0
                try {
                    onData(buffer, n)
                } catch (e: Throwable) {
                    sink.onEvent(AdapterEvent.Error(e, fatal = false))
                }
                continue
            }
            // UsbDeviceConnection reports timeouts and errors alike. A read that fails much
            // faster than its timeout, many times in a row, means the device is gone. Real
            // elapsed time is used here, not the injectable frame clock.
            val elapsedMs = (System.nanoTime() - started) / 1_000_000
            fastFailures = if (elapsedMs < readTimeoutMs / 2) fastFailures + 1 else 0
            if (fastFailures >= FAST_FAILURE_LIMIT) {
                if (!closed.get()) {
                    sink.onEvent(
                        AdapterEvent.Error(ToolkitException(ErrorCode.DISCONNECTED, "USB reads keep failing"), fatal = true),
                    )
                }
                return
            }
        }
    }

    companion object {
        const val READ_TIMEOUT_MS = 100
        const val FAST_FAILURE_LIMIT = 50
    }
}
