package com.ahmadhussain.can_bus_toolkit.pipeline

import com.ahmadhussain.can_bus_toolkit.adapter.AdapterEvent
import com.ahmadhussain.can_bus_toolkit.adapter.AdapterEventSink
import com.ahmadhussain.can_bus_toolkit.adapter.CanAdapter
import com.ahmadhussain.can_bus_toolkit.model.AdapterType
import com.ahmadhussain.can_bus_toolkit.model.BusState
import com.ahmadhussain.can_bus_toolkit.model.Capabilities
import com.ahmadhussain.can_bus_toolkit.model.ErrorCode
import com.ahmadhussain.can_bus_toolkit.model.ErrorCounters
import com.ahmadhussain.can_bus_toolkit.model.NativeConfig
import com.ahmadhussain.can_bus_toolkit.model.NativeFrame
import com.ahmadhussain.can_bus_toolkit.model.ToolkitException
import kotlinx.coroutines.CoroutineDispatcher
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import java.util.concurrent.atomic.AtomicInteger

/** Creates (but does not open) an adapter for the device currently at [deviceName]. */
fun interface AdapterConnector {
    fun connect(deviceName: String, type: AdapterType, sink: AdapterEventSink): CanAdapter
}

data class BusStateEvent(val busId: Long, val state: BusState, val counters: ErrorCounters?, val reason: String?)

/** Receives session output on the delivery (main) dispatcher. */
interface SessionListener {
    fun onFrames(batch: FrameBatch)
    fun onState(event: BusStateEvent)
    fun onStatistics(stats: BusStatistics)
}

/**
 * Who keeps a session open. The session closes when the last owner releases it. Each
 * Flutter engine (plugin instance) is its own owner, so one engine detaching never
 * closes buses another engine opened.
 */
sealed class SessionOwner {
    /** Background logging. */
    object Logging : SessionOwner()

    /** One Flutter engine. */
    class Engine : SessionOwner()
}

/** Identifies "the same adapter" across re-plugging (the device path changes). */
data class DeviceIdentity(val vendorId: Int, val productId: Int, val serialNumber: String?) {
    fun matches(vendorId: Int, productId: Int, serialNumber: String?): Boolean =
        vendorId == this.vendorId && productId == this.productId &&
            (this.serialNumber == null || serialNumber == null || serialNumber == this.serialNumber)
}

/**
 * One open bus: adapter connection, filters, batching, periodic tasks, statistics and the
 * connection state machine.
 *
 * States: CONNECTING -> ACTIVE/ERROR_* (from the adapter) -> DISCONNECTED (closed, or lost
 * without auto-reconnect). With [autoReconnect], losing the device goes back to CONNECTING,
 * periodic tasks pause, and the same adapter (VID/PID, serial when known) is reopened with
 * the same config, filters and tasks when it is attached again with permission.
 *
 * Frame timestamps are microseconds since the session started, also across reconnects.
 * Lifecycle changes are serialised by a mutex; adapter callbacks from older connections
 * are ignored by generation number.
 */
class CanBusSession(
    val busId: Long,
    initialDeviceName: String,
    val identity: DeviceIdentity,
    val type: AdapterType,
    val config: NativeConfig,
    val autoReconnect: Boolean,
    private val connector: AdapterConnector,
    private val listener: SessionListener,
    private val scope: CoroutineScope,
    private val deliveryDispatcher: CoroutineDispatcher,
    private val nanoTime: () -> Long = System::nanoTime,
    private val epochMicros: () -> Long = { System.currentTimeMillis() * 1000 },
    private val statisticsIntervalMs: Long = 1000,
    private val onTerminated: (CanBusSession) -> Unit = {},
) {
    private val lifecycle = Mutex()
    private val generation = AtomicInteger(0)
    private val startNanos = nanoTime()

    /** Wall-clock time of timestamp 0, for log files. */
    val startEpochMicros: Long = epochMicros()

    @Volatile var deviceName: String = initialDeviceName
        private set

    @Volatile private var adapter: CanAdapter? = null
    @Volatile private var offsetMicros = 0L
    @Volatile private var filters = FilterSet.ACCEPT_ALL
    @Volatile private var waitingForDevice = false
    @Volatile private var closed = false
    @Volatile private var permissionHintSent = false
    @Volatile var capabilities: Capabilities = Capabilities.forType(type)
        private set
    @Volatile private var lastEmitted: BusStateEvent? = null

    /** Most recent state; CONNECTING until the first event. */
    val currentState: BusStateEvent get() = lastEmitted ?: BusStateEvent(busId, BusState.CONNECTING, null, null)

    /** Receives every frame (before Dart filters), e.g. for background logging. Any thread. */
    @Volatile var frameTap: ((NativeFrame) -> Unit)? = null

    private val owners = HashSet<SessionOwner>()
    private var closing = false
    private val statistics = StatisticsCollector(busId, config.bitrate, startNanos)
    private val batcher = FrameBatcher(busId, scope, deliveryDispatcher, listener::onFrames)
    private val periodic = PeriodicSender(scope, nanoTime) { send(it) }
    @Volatile private var statisticsJob: Job? = null

    val isClosed: Boolean get() = closed

    /** Waiting for the adapter to be attached again (auto-reconnect). */
    val isWaitingForDevice: Boolean get() = waitingForDevice

    /** Connects and opens the adapter. On failure the session is terminated and the error rethrown. */
    suspend fun start() {
        lifecycle.withLock {
            try {
                connectLocked()
            } catch (e: Throwable) {
                terminateLocked(BusState.DISCONNECTED, e.message)
                throw e
            }
            // Inside the lock so a termination racing with start always sees the job.
            if (!closed) {
                statisticsJob = scope.launch {
                    while (isActive) {
                        delay(statisticsIntervalMs)
                        val snapshot = statistics.snapshot(nanoTime(), batcher.droppedFrames)
                        withContext(deliveryDispatcher) { listener.onStatistics(snapshot) }
                    }
                }
            }
        }
    }

    @Synchronized fun retain(owner: SessionOwner) {
        owners += owner
    }

    /** Adds [owner] unless the session is closing or closed. */
    @Synchronized fun tryRetain(owner: SessionOwner): Boolean {
        if (closing || closed) return false
        owners += owner
        return true
    }

    @Synchronized fun hasOwner(owner: SessionOwner) = owner in owners

    @Synchronized fun hasEngineOwner() = owners.any { it is SessionOwner.Engine }

    /** Releases [owner]; closes the session when no owner is left. */
    suspend fun release(owner: SessionOwner) {
        val last = synchronized(this) {
            owners -= owner
            if (owners.isEmpty()) closing = true
            closing
        }
        if (last) close()
    }

    suspend fun send(frame: NativeFrame) {
        if (closed) throw ToolkitException(ErrorCode.CLOSED, "Bus $busId is closed")
        if (config.listenOnly) throw ToolkitException(ErrorCode.CONFIG, "Bus $busId is listen-only")
        val a = adapter ?: throw ToolkitException(ErrorCode.DISCONNECTED, "Bus $busId is waiting for its device")
        val gen = generation.get()
        try {
            a.send(frame)
        } catch (e: ToolkitException) {
            if (gen != generation.get() || adapter == null) {
                throw ToolkitException(ErrorCode.DISCONNECTED, "Device disconnected while sending", e)
            }
            throw e
        }
    }

    fun startPeriodic(frame: NativeFrame, periodMicros: Long): Long {
        if (closed) throw ToolkitException(ErrorCode.CLOSED, "Bus $busId is closed")
        if (config.listenOnly) throw ToolkitException(ErrorCode.CONFIG, "Bus $busId is listen-only")
        return periodic.start(frame, periodMicros)
    }

    fun stopPeriodic(taskId: Long) {
        periodic.stop(taskId)
    }

    fun setFilters(list: List<NativeFilter>) {
        if (closed) throw ToolkitException(ErrorCode.CLOSED, "Bus $busId is closed")
        filters = FilterSet.of(list)
    }

    /** The device at [name] was unplugged. */
    fun onDeviceDetached(name: String) {
        if (name == deviceName && !closed) {
            val gen = generation.get()
            scope.launch { connectionLost(gen, "device detached") }
        }
    }

    /** A device was attached or got permission; reconnects if it is ours. */
    fun onDeviceAvailable(name: String, vendorId: Int, productId: Int, serialNumber: String?, hasPermission: Boolean) {
        if (!waitingForDevice || closed || !identity.matches(vendorId, productId, serialNumber)) return
        if (!hasPermission) {
            if (!permissionHintSent) {
                permissionHintSent = true
                emitState(BusState.CONNECTING, null, "device re-attached; USB permission required")
            }
            return
        }
        scope.launch { reconnect(name) }
    }

    suspend fun close() {
        lifecycle.withLock {
            if (closed) return
            generation.incrementAndGet()
            val a = adapter
            adapter = null
            runCatching { a?.close() }
            terminateLocked(BusState.DISCONNECTED, "closed")
        }
    }

    private suspend fun reconnect(name: String) {
        lifecycle.withLock {
            if (!waitingForDevice || closed) return
            deviceName = name
            try {
                connectLocked()
                waitingForDevice = false
                permissionHintSent = false
                periodic.resumeAll()
            } catch (e: Throwable) {
                emitState(BusState.CONNECTING, null, "reconnect failed: ${e.message}")
            }
        }
    }

    private suspend fun connectLocked() {
        emitState(BusState.CONNECTING, null, null)
        val gen = generation.incrementAndGet()
        val a = connector.connect(deviceName, type, sinkFor(gen))
        offsetMicros = if (gen == 1) 0 else (nanoTime() - startNanos) / 1000
        try {
            a.open(config)
        } catch (e: Throwable) {
            generation.incrementAndGet()
            runCatching { a.close() }
            throw e
        }
        capabilities = a.capabilities
        adapter = a
    }

    private suspend fun connectionLost(gen: Int, reason: String) {
        lifecycle.withLock {
            if (closed || gen != generation.get() || adapter == null) return
            generation.incrementAndGet()
            val a = adapter
            adapter = null
            periodic.pauseAll()
            runCatching { a?.close() }
            batcher.flush()
            if (autoReconnect) {
                waitingForDevice = true
                emitState(BusState.CONNECTING, null, "$reason; waiting for the adapter to be attached again")
            } else {
                terminateLocked(BusState.DISCONNECTED, reason)
            }
        }
    }

    private fun terminateLocked(state: BusState, reason: String?) {
        closed = true
        waitingForDevice = false
        periodic.stopAll()
        statisticsJob?.cancel()
        batcher.close()
        emitState(state, null, reason)
        onTerminated(this)
    }

    private fun sinkFor(gen: Int) = AdapterEventSink { event ->
        if (gen != generation.get()) return@AdapterEventSink
        when (event) {
            is AdapterEvent.Frame -> onFrame(event.frame)
            is AdapterEvent.State -> emitState(event.state, event.counters, null)
            is AdapterEvent.Error -> if (event.fatal) {
                scope.launch { connectionLost(gen, event.error.message ?: "adapter failed") }
            }
        }
    }

    private fun onFrame(raw: NativeFrame) {
        val frame = if (offsetMicros == 0L) raw else raw.copy(timestampMicros = raw.timestampMicros + offsetMicros)
        statistics.record(frame)
        frameTap?.invoke(frame)
        if (filters.accepts(frame)) batcher.add(frame)
    }

    private fun emitState(state: BusState, counters: ErrorCounters?, reason: String?) {
        val event = BusStateEvent(busId, state, counters, reason)
        synchronized(this) {
            if (event == lastEmitted) return
            lastEmitted = event
            // Launched under the lock: delivery order (FIFO dispatcher) matches emit order.
            scope.launch(deliveryDispatcher) { listener.onState(event) }
        }
    }
}
