package com.ahmadhussain.can_bus_toolkit.pipeline

import com.ahmadhussain.can_bus_toolkit.model.DeviceEvent
import com.ahmadhussain.can_bus_toolkit.model.DeviceEventType
import com.ahmadhussain.can_bus_toolkit.model.ErrorCode
import com.ahmadhussain.can_bus_toolkit.model.NativeConfig
import com.ahmadhussain.can_bus_toolkit.model.ToolkitException
import com.ahmadhussain.can_bus_toolkit.model.UsbDeviceInfo
import com.ahmadhussain.can_bus_toolkit.model.Capabilities
import kotlinx.coroutines.CoroutineDispatcher
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.atomic.AtomicLong

/**
 * Process-wide registry of open buses, shared by every Flutter engine and the background
 * logging service. One session per device; a second Dart open of the same device fails
 * with ALREADY_OPEN, background logging attaches to an existing session.
 */
class BusRegistry(
    private val scope: CoroutineScope,
    private val deliveryDispatcher: CoroutineDispatcher,
    private val connector: AdapterConnector,
    private val listener: SessionListener,
    private val sessionFactory: SessionFactory = SessionFactory.DEFAULT,
) {
    fun interface SessionFactory {
        fun create(
            busId: Long, device: UsbDeviceInfo, config: NativeConfig, autoReconnect: Boolean,
            connector: AdapterConnector, listener: SessionListener, scope: CoroutineScope,
            deliveryDispatcher: CoroutineDispatcher, onTerminated: (CanBusSession) -> Unit,
        ): CanBusSession

        companion object {
            val DEFAULT = SessionFactory { id, d, cfg, auto, conn, l, s, dispatcher, term ->
                CanBusSession(
                    busId = id, initialDeviceName = d.deviceName,
                    identity = DeviceIdentity(d.vendorId, d.productId, d.serialNumber), type = d.adapterType,
                    config = cfg, autoReconnect = auto, connector = conn, listener = l, scope = s,
                    deliveryDispatcher = dispatcher, onTerminated = term,
                )
            }
        }
    }

    private val sessions = ConcurrentHashMap<Long, CanBusSession>()
    private val ids = AtomicLong(0)
    private val openLock = Mutex()
    private val terminationListeners = mutableListOf<(CanBusSession) -> Unit>()

    fun addTerminationListener(l: (CanBusSession) -> Unit) = synchronized(terminationListeners) { terminationListeners += l }

    suspend fun open(device: UsbDeviceInfo, config: NativeConfig, autoReconnect: Boolean, owner: SessionOwner): CanBusSession =
        openLock.withLock {
            if (!device.hasPermission) {
                throw ToolkitException(ErrorCode.PERMISSION_DENIED, "No USB permission for ${device.deviceName}")
            }
            val existing = sessions.values.firstOrNull {
                !it.isClosed && (
                    it.deviceName == device.deviceName ||
                        (it.isWaitingForDevice && it.identity.matches(device.vendorId, device.productId, device.serialNumber))
                    )
            }
            if (existing != null) {
                if (existing.hasOwner(owner) || (owner is SessionOwner.Engine && existing.hasEngineOwner())) {
                    throw ToolkitException(ErrorCode.ALREADY_OPEN, "${device.displayName} is already open")
                }
                if (existing.config != config) {
                    throw ToolkitException(
                        ErrorCode.ALREADY_OPEN,
                        "${device.displayName} is in use with a different configuration (${existing.config})",
                    )
                }
                if (existing.tryRetain(owner)) return@withLock existing
                // It is closing (its last owner just left): finish that, then open fresh.
                existing.close()
            }
            Capabilities.forType(device.adapterType).check(config)
            val id = ids.incrementAndGet()
            val session = sessionFactory.create(
                id, device, config, autoReconnect, connector, listener, scope, deliveryDispatcher, ::onTerminated,
            )
            session.retain(owner)
            sessions[id] = session
            try {
                session.start()
            } catch (e: Throwable) {
                sessions.remove(id)
                throw e
            }
            session
        }

    fun get(busId: Long): CanBusSession =
        sessions[busId]?.takeUnless { it.isClosed }
            ?: throw ToolkitException(ErrorCode.CLOSED, "Bus $busId is not open")

    fun findByDevice(deviceName: String): CanBusSession? =
        sessions.values.firstOrNull { it.deviceName == deviceName && !it.isClosed }

    fun all(): List<CanBusSession> = sessions.values.toList()

    /** Releases [owner] on every session, e.g. when a Flutter engine detaches or hot-restarts. */
    suspend fun releaseAll(owner: SessionOwner) {
        for (s in sessions.values) if (s.hasOwner(owner)) s.release(owner)
    }

    fun onDeviceEvent(event: DeviceEvent) {
        val d = event.device
        when (event.type) {
            DeviceEventType.DETACHED -> sessions.values.forEach { it.onDeviceDetached(d.deviceName) }
            DeviceEventType.ATTACHED, DeviceEventType.PERMISSION_GRANTED -> sessions.values.forEach {
                it.onDeviceAvailable(d.deviceName, d.vendorId, d.productId, d.serialNumber, d.hasPermission)
            }
            DeviceEventType.PERMISSION_DENIED -> Unit
        }
    }

    private fun onTerminated(session: CanBusSession) {
        sessions.remove(session.busId)
        val listeners = synchronized(terminationListeners) { terminationListeners.toList() }
        listeners.forEach { it(session) }
    }
}
