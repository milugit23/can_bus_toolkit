package com.ahmadhussain.can_bus_toolkit.adapter.pcan

import com.ahmadhussain.can_bus_toolkit.adapter.AdapterEvent
import com.ahmadhussain.can_bus_toolkit.adapter.AdapterEventSink
import com.ahmadhussain.can_bus_toolkit.adapter.BaseUsbAdapter
import com.ahmadhussain.can_bus_toolkit.adapter.MonotonicClock
import com.ahmadhussain.can_bus_toolkit.model.AdapterType
import com.ahmadhussain.can_bus_toolkit.model.BusState
import com.ahmadhussain.can_bus_toolkit.model.CanErrors
import com.ahmadhussain.can_bus_toolkit.model.Capabilities
import com.ahmadhussain.can_bus_toolkit.model.ErrorCode
import com.ahmadhussain.can_bus_toolkit.model.ErrorCounters
import com.ahmadhussain.can_bus_toolkit.model.NativeConfig
import com.ahmadhussain.can_bus_toolkit.model.NativeFrame
import com.ahmadhussain.can_bus_toolkit.model.ToolkitException
import com.ahmadhussain.can_bus_toolkit.usb.UsbIo
import kotlinx.coroutines.CoroutineDispatcher
import kotlinx.coroutines.Dispatchers

/**
 * PEAK PCAN-USB adapter.
 *
 * Init sequence from the reference app: bitrate, 10 ms, external VCC off, error-counter
 * reporting (0x06), bus on, 10 ms. Listen-only (silent mode) is set right before bus on
 * on firmware revision > 3; older firmware rejects listen-only with CONFIG.
 *
 * @param deviceRevision major firmware revision from the USB descriptor (bcdDevice high
 *   byte), or null if unknown.
 */
class PcanUsbAdapter(
    io: UsbIo,
    sink: AdapterEventSink,
    private val deviceRevision: Int?,
    clock: MonotonicClock = MonotonicClock.SYSTEM,
    dispatcher: CoroutineDispatcher = Dispatchers.IO,
    private val sleep: (Long) -> Unit = { Thread.sleep(it) },
) : BaseUsbAdapter(io, sink, clock, dispatcher) {

    override val type = AdapterType.PCAN_USB
    override val capabilities: Capabilities = Capabilities.forType(AdapterType.PCAN_USB)
    override val rxBufferSize = PcanUsbCodec.RX_PACKET_SIZE

    private var txCounter = 0
    private val timestamps = PcanTimestampTracker()
    private var hwOffsetMicros: Long? = null
    @Volatile private var state = BusState.ACTIVE
    @Volatile private var counters = ErrorCounters(0, 0)

    override fun configure(config: NativeConfig) {
        capabilities.check(config)
        val silentSupported = deviceRevision == null || deviceRevision > 3
        if (config.listenOnly && !silentSupported) {
            throw ToolkitException(ErrorCode.CONFIG, "Listen-only needs PCAN-USB firmware revision 4 or later")
        }
        val iface = io.interfaces.firstOrNull { d -> d.endpoints.any { it.address == PcanUsbCodec.EP_MSG_IN } }
            ?: throw ToolkitException(ErrorCode.UNSUPPORTED, "PCAN-USB endpoints not found")
        val addresses = iface.endpoints.map { it.address }.toSet()
        if (!addresses.containsAll(listOf(PcanUsbCodec.EP_CMD_OUT, PcanUsbCodec.EP_MSG_OUT, PcanUsbCodec.EP_MSG_IN))) {
            throw ToolkitException(ErrorCode.UNSUPPORTED, "PCAN-USB endpoints 0x01/0x02/0x82 not found")
        }
        if (!io.claim(iface.id)) throw ToolkitException(ErrorCode.IO, "claimInterface(${iface.id}) failed")

        command(PcanUsbCodec.bitrateCommand(config.bitrate))
        sleep(10)
        command(PcanUsbCodec.extVccCommand(on = false))
        command(PcanUsbCodec.errorReportCommand())
        if (silentSupported) command(PcanUsbCodec.silentCommand(config.listenOnly))
        command(PcanUsbCodec.busCommand(on = true))
        sleep(10)
    }

    override fun onStarted() {
        sink.onEvent(AdapterEvent.State(BusState.ACTIVE, counters))
    }

    override fun transmit(frame: NativeFrame) {
        val packet = PcanUsbCodec.encodeTx(frame, txCounter)
        txCounter = (txCounter + 1) and 0xFF
        val n = io.bulkTransfer(PcanUsbCodec.EP_MSG_OUT, packet, 0, packet.size, USB_TIMEOUT_MS)
        if (n <= 0) throw ToolkitException(ErrorCode.IO, "PCAN-USB TX failed ($n)")
        sink.onEvent(AdapterEvent.Frame(frame.copy(isTx = true, timestampMicros = hostMicros())))
    }

    override fun shutdown() {
        io.bulkTransfer(
            PcanUsbCodec.EP_CMD_OUT, PcanUsbCodec.busCommand(on = false), 0, PcanUsbCodec.CMD_LEN, USB_TIMEOUT_MS,
        )
    }

    override fun readOnce(buffer: ByteArray): Int =
        io.bulkTransfer(PcanUsbCodec.EP_MSG_IN, buffer, 0, buffer.size, readTimeoutMs)

    override fun onData(buffer: ByteArray, length: Int) {
        if (length <= 2) return
        val hostNanos = hostNanos()
        val packet = PcanUsbCodec.decodeRx(buffer, length)
        for (record in packet.records) handle(record, hostNanos)
        if (packet.truncated) {
            sink.onEvent(AdapterEvent.Error(ToolkitException(ErrorCode.IO, "Truncated PCAN-USB packet"), fatal = false))
        }
    }

    private fun handle(record: PcanUsbCodec.Record, hostNanos: Long) {
        when (record) {
            is PcanUsbCodec.Record.Data -> sink.onEvent(
                AdapterEvent.Frame(
                    NativeFrame(
                        id = record.id, data = record.data, dlc = record.dlc, isExtended = record.isExtended,
                        isRtr = record.isRtr, timestampMicros = timestamp(record.ts16, hostNanos),
                    ),
                ),
            )
            is PcanUsbCodec.Record.Error -> onErrorStatus(record.flags, timestamp(record.ts16, hostNanos))
            is PcanUsbCodec.Record.BusEvent -> {
                val updated = ErrorCounters(tx = record.txErrors, rx = record.rxErrors)
                if (updated != counters) {
                    counters = updated
                    sink.onEvent(AdapterEvent.State(state, counters))
                }
            }
            is PcanUsbCodec.Record.TimeSync -> timestamp(record.ts16, hostNanos)
            is PcanUsbCodec.Record.BusLoad, is PcanUsbCodec.Record.Other -> Unit
        }
    }

    private fun onErrorStatus(flags: Int, ts: Long) {
        if (flags == PcanUsbCodec.ERROR_QOVR) return
        if (flags and PcanUsbCodec.ERROR_RXQOVR != 0) sink.onEvent(AdapterEvent.Frame(CanErrors.rxOverflow(ts)))
        val next = when {
            flags and PcanUsbCodec.ERROR_BUS_OFF != 0 -> BusState.BUS_OFF
            flags and PcanUsbCodec.ERROR_BUS_HEAVY != 0 ->
                if (counters.tx >= 128 || counters.rx >= 128) BusState.ERROR_PASSIVE else BusState.ERROR_WARNING
            else -> BusState.ACTIVE
        }
        if (next == state) return
        state = next
        sink.onEvent(AdapterEvent.Frame(CanErrors.stateChange(next, counters, ts)))
        sink.onEvent(AdapterEvent.State(next, counters))
    }

    /** Hardware time anchored to the host clock at the first timestamp after open. */
    private fun timestamp(ts16: Int?, hostNanos: Long): Long {
        val hostUs = hostNanos / 1000
        if (ts16 == null) return hostUs
        val hw = timestamps.toMicros(ts16, hostNanos)
        val offset = hwOffsetMicros ?: (hostUs - hw).also { hwOffsetMicros = it }
        return hw + offset
    }

    private fun command(packet: ByteArray) {
        val n = io.bulkTransfer(PcanUsbCodec.EP_CMD_OUT, packet, 0, packet.size, USB_TIMEOUT_MS)
        if (n <= 0) {
            throw ToolkitException(ErrorCode.IO, "PCAN-USB command %02X/%02X failed ($n)".format(packet[0], packet[1]))
        }
    }

    companion object {
        const val USB_TIMEOUT_MS = 1000
    }
}
