package com.ahmadhussain.can_bus_toolkit.adapter.gsusb

import com.ahmadhussain.can_bus_toolkit.adapter.AdapterEvent
import com.ahmadhussain.can_bus_toolkit.adapter.AdapterEventSink
import com.ahmadhussain.can_bus_toolkit.adapter.BaseUsbAdapter
import com.ahmadhussain.can_bus_toolkit.adapter.MonotonicClock
import com.ahmadhussain.can_bus_toolkit.model.AdapterType
import com.ahmadhussain.can_bus_toolkit.model.BusState
import com.ahmadhussain.can_bus_toolkit.model.CanErrors
import com.ahmadhussain.can_bus_toolkit.model.Capabilities
import com.ahmadhussain.can_bus_toolkit.model.ErrorCode
import com.ahmadhussain.can_bus_toolkit.model.NativeConfig
import com.ahmadhussain.can_bus_toolkit.model.NativeFrame
import com.ahmadhussain.can_bus_toolkit.model.ToolkitException
import com.ahmadhussain.can_bus_toolkit.usb.EndpointType
import com.ahmadhussain.can_bus_toolkit.usb.UsbIo
import kotlinx.coroutines.CoroutineDispatcher
import kotlinx.coroutines.Dispatchers

/**
 * gs_usb / candleLight adapter, channel 0 (EXPERIMENTAL).
 *
 * Open: host format, device config, bt_const, mode reset, bit timing calculated from
 * bt_const, mode start with listen-only / loopback / hardware-timestamp flags as
 * supported. TX frames are reported when the device echoes their echo ID back.
 */
class GsUsbAdapter(
    io: UsbIo,
    sink: AdapterEventSink,
    clock: MonotonicClock = MonotonicClock.SYSTEM,
    dispatcher: CoroutineDispatcher = Dispatchers.IO,
    private val echoTimeoutMs: Long = 1000,
    private val sleep: (Long) -> Unit = { Thread.sleep(it) },
) : BaseUsbAdapter(io, sink, clock, dispatcher) {

    override val type = AdapterType.GS_USB

    @Volatile
    override var capabilities: Capabilities = Capabilities.forType(AdapterType.GS_USB)
        private set

    override val rxBufferSize = 512

    private var interfaceId = 0
    private var hwTimestamps = false
    private lateinit var assembler: GsUsbCodec.FrameAssembler
    private val echoIds = GsUsbCodec.EchoIdPool()
    private val wrap = WrappingMicros()
    private var hwOffsetMicros: Long? = null
    @Volatile private var state = BusState.ACTIVE
    private var listenOnly = false

    override fun configure(config: NativeConfig) {
        config.validate()
        val iface = io.interfaces.firstOrNull { d ->
            d.endpoints.any { it.address == GsUsbCodec.EP_IN && it.type == EndpointType.BULK } &&
                d.endpoints.any { it.address == GsUsbCodec.EP_OUT && it.type == EndpointType.BULK }
        } ?: throw ToolkitException(ErrorCode.UNSUPPORTED, "gs_usb endpoints 0x81/0x02 not found")
        interfaceId = iface.id
        if (!io.claim(interfaceId)) throw ToolkitException(ErrorCode.IO, "claimInterface($interfaceId) failed")

        controlOut(GsUsbCodec.BREQ_HOST_FORMAT, value = 1, data = GsUsbCodec.hostConfig())
        // Read for completeness; channel 0 always exists (icount is the channel count - 1).
        GsUsbCodec.parseDeviceConfig(
            controlIn(GsUsbCodec.BREQ_DEVICE_CONFIG, value = 1, length = GsUsbCodec.DEVICE_CONFIG_SIZE),
        )
        val bt = GsUsbCodec.parseBtConst(controlIn(GsUsbCodec.BREQ_BT_CONST, value = 0, length = GsUsbCodec.BT_CONST_SIZE))
        capabilities = Capabilities(
            listenOnly = bt.features and GsUsbCodec.FEATURE_LISTEN_ONLY != 0,
            loopback = bt.features and GsUsbCodec.FEATURE_LOOP_BACK != 0,
            errorCounters = true,
            hardwareTimestamps = bt.features and GsUsbCodec.FEATURE_HW_TIMESTAMP != 0,
            busState = true,
            bitrates = NativeConfig.SUPPORTED_BITRATES.filter { BitTimingCalculator.calculate(it, bt.timing) != null },
            isExperimental = true,
        )
        capabilities.check(config)
        val timing = BitTimingCalculator.calculate(config.bitrate, bt.timing)
            ?: throw ToolkitException(ErrorCode.CONFIG, "No bit timing for ${config.bitrate} at fclk ${bt.timing.fclk}")

        controlOut(GsUsbCodec.BREQ_MODE, value = 0, data = GsUsbCodec.mode(GsUsbCodec.MODE_RESET, 0))
        controlOut(GsUsbCodec.BREQ_BITTIMING, value = 0, data = GsUsbCodec.bitTiming(timing))
        var flags = 0
        if (config.listenOnly) flags = flags or GsUsbCodec.FEATURE_LISTEN_ONLY
        if (config.loopback) flags = flags or GsUsbCodec.FEATURE_LOOP_BACK
        hwTimestamps = capabilities.hardwareTimestamps
        if (hwTimestamps) flags = flags or GsUsbCodec.FEATURE_HW_TIMESTAMP
        listenOnly = config.listenOnly
        assembler = GsUsbCodec.FrameAssembler(if (hwTimestamps) GsUsbCodec.FRAME_SIZE_TS else GsUsbCodec.FRAME_SIZE)
        controlOut(GsUsbCodec.BREQ_MODE, value = 0, data = GsUsbCodec.mode(GsUsbCodec.MODE_START, flags))
    }

    override fun onStarted() {
        sink.onEvent(AdapterEvent.State(BusState.ACTIVE, null))
    }

    override fun transmit(frame: NativeFrame) {
        if (listenOnly) throw ToolkitException(ErrorCode.CONFIG, "Bus is listen-only")
        val deadline = clock.nanos() + echoTimeoutMs * 1_000_000
        var echoId = echoIds.acquire(frame)
        while (echoId == null) {
            if (isClosed) throw ToolkitException(ErrorCode.CLOSED, "Adapter is closed")
            if (clock.nanos() >= deadline) {
                throw ToolkitException(ErrorCode.TIMEOUT, "No TX echo slot free; frames are not being acknowledged")
            }
            sleep(1)
            echoId = echoIds.acquire(frame)
        }
        val packet = GsUsbCodec.encodeFrame(frame, echoId)
        val n = io.bulkTransfer(GsUsbCodec.EP_OUT, packet, 0, packet.size, USB_TIMEOUT_MS)
        if (n <= 0) {
            echoIds.release(echoId)
            throw ToolkitException(ErrorCode.IO, "gs_usb TX failed ($n)")
        }
    }

    override fun shutdown() {
        controlOutQuiet(GsUsbCodec.BREQ_MODE, 0, GsUsbCodec.mode(GsUsbCodec.MODE_RESET, 0))
        echoIds.clear()
    }

    override fun readOnce(buffer: ByteArray): Int =
        io.bulkTransfer(GsUsbCodec.EP_IN, buffer, 0, buffer.size, readTimeoutMs)

    override fun onData(buffer: ByteArray, length: Int) {
        assembler.feed(buffer, length) { buf, offset -> onHostFrame(GsUsbCodec.decodeFrame(buf, offset, hwTimestamps)) }
    }

    private fun onHostFrame(f: GsUsbCodec.HostFrame) {
        val ts = timestamp(f.timestampUs)
        if (f.echoId != GsUsbCodec.ECHO_ID_RX) {
            val sent = echoIds.release(f.echoId) ?: return
            sink.onEvent(AdapterEvent.Frame(sent.copy(isTx = true, timestampMicros = ts)))
            return
        }
        if (f.flags and GsUsbCodec.FLAG_OVERFLOW != 0) sink.onEvent(AdapterEvent.Frame(CanErrors.rxOverflow(ts)))
        val frame = GsUsbCodec.toNative(f, ts) ?: return
        sink.onEvent(AdapterEvent.Frame(frame))
        GsUsbCodec.stateFromError(frame)?.let { (next, counters) ->
            if (next != state || counters != null) {
                state = next
                sink.onEvent(AdapterEvent.State(next, counters))
            }
        }
    }

    private fun timestamp(hwUs: Long?): Long {
        val hostUs = hostMicros()
        if (hwUs == null) return hostUs
        val hw = wrap.extend(hwUs)
        val offset = hwOffsetMicros ?: (hostUs - hw).also { hwOffsetMicros = it }
        return hw + offset
    }

    private fun controlOut(request: Int, value: Int, data: ByteArray) {
        val n = io.controlTransfer(GsUsbCodec.REQUEST_OUT, request, value, interfaceId, data, data.size, USB_TIMEOUT_MS)
        if (n < 0) throw ToolkitException(ErrorCode.IO, "gs_usb request $request failed ($n)")
    }

    private fun controlOutQuiet(request: Int, value: Int, data: ByteArray) {
        runCatching { io.controlTransfer(GsUsbCodec.REQUEST_OUT, request, value, interfaceId, data, data.size, USB_TIMEOUT_MS) }
    }

    private fun controlIn(request: Int, value: Int, length: Int): ByteArray {
        val buf = ByteArray(length)
        val n = io.controlTransfer(GsUsbCodec.REQUEST_IN, request, value, interfaceId, buf, length, USB_TIMEOUT_MS)
        if (n < length) throw ToolkitException(ErrorCode.IO, "gs_usb request $request returned $n of $length bytes")
        return buf
    }

    companion object {
        const val USB_TIMEOUT_MS = 1000
    }
}
