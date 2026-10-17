package com.ahmadhussain.can_bus_toolkit.adapter.slcan

import com.ahmadhussain.can_bus_toolkit.adapter.AdapterEvent
import com.ahmadhussain.can_bus_toolkit.adapter.AdapterEventSink
import com.ahmadhussain.can_bus_toolkit.adapter.BaseUsbAdapter
import com.ahmadhussain.can_bus_toolkit.adapter.MonotonicClock
import com.ahmadhussain.can_bus_toolkit.model.AdapterType
import com.ahmadhussain.can_bus_toolkit.model.BusState
import com.ahmadhussain.can_bus_toolkit.model.Capabilities
import com.ahmadhussain.can_bus_toolkit.model.ErrorCode
import com.ahmadhussain.can_bus_toolkit.model.NativeConfig
import com.ahmadhussain.can_bus_toolkit.model.NativeFrame
import com.ahmadhussain.can_bus_toolkit.model.ToolkitException
import com.ahmadhussain.can_bus_toolkit.usb.CdcAcmPort
import com.ahmadhussain.can_bus_toolkit.usb.UsbIo
import kotlinx.coroutines.CoroutineDispatcher
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.delay
import kotlinx.coroutines.isActive
import kotlinx.coroutines.sync.withLock
import java.util.concurrent.LinkedBlockingQueue
import java.util.concurrent.TimeUnit

/**
 * SLCAN adapter over CDC-ACM (EXPERIMENTAL).
 *
 * Open: CDC-ACM at 115200 8N1, `C` (closes a channel left open, response ignored), `Sn`,
 * then `O` or `L`. A BEL response fails the open; no response within the timeout is
 * accepted because some firmwares do not acknowledge commands. Status flags are polled
 * with `F` once per second if the first poll is answered.
 */
class SlcanAdapter(
    io: UsbIo,
    sink: AdapterEventSink,
    clock: MonotonicClock = MonotonicClock.SYSTEM,
    dispatcher: CoroutineDispatcher = Dispatchers.IO,
    private val responseTimeoutMs: Long = 500,
    private val statusPollMs: Long = 1000,
) : BaseUsbAdapter(io, sink, clock, dispatcher) {

    override val type = AdapterType.SLCAN
    override val capabilities: Capabilities = Capabilities.forType(AdapterType.SLCAN)
    override val rxBufferSize = 256

    private lateinit var port: CdcAcmPort
    private val decoder = SlcanCodec.Decoder()
    private val responses = LinkedBlockingQueue<SlcanCodec.Event>()
    @Volatile private var awaitingResponse = false
    @Volatile private var state = BusState.ACTIVE
    private var config = NativeConfig(500000)

    override fun configure(config: NativeConfig) {
        capabilities.check(config)
        this.config = config
        port = CdcAcmPort.open(io)
        // The RX loop is not running yet, so responses are read inline here.
        write(SlcanCodec.CLOSE)
        drain(timeoutMs = 50)
        expectOk(SlcanCodec.bitrate(config.bitrate), "bitrate")
        expectOk(if (config.listenOnly) SlcanCodec.OPEN_LISTEN_ONLY else SlcanCodec.OPEN, "open")
    }

    override fun onStarted() {
        sink.onEvent(AdapterEvent.State(BusState.ACTIVE, null))
        if (statusPollMs > 0) launchHelper { pollStatus() }
    }

    override fun transmit(frame: NativeFrame) {
        if (config.listenOnly) throw ToolkitException(ErrorCode.CONFIG, "Bus is listen-only")
        write(SlcanCodec.encodeFrame(frame))
        sink.onEvent(AdapterEvent.Frame(frame.copy(isTx = true, timestampMicros = hostMicros())))
    }

    override fun shutdown() {
        if (::port.isInitialized) runCatching { write(SlcanCodec.CLOSE) }
    }

    override fun readOnce(buffer: ByteArray): Int = port.read(buffer, readTimeoutMs)

    override fun onData(buffer: ByteArray, length: Int) {
        val ts = hostMicros()
        for (event in decoder.feed(buffer, length)) dispatch(event, ts)
    }

    private fun dispatch(event: SlcanCodec.Event, ts: Long) {
        when (event) {
            is SlcanCodec.Event.Frame -> sink.onEvent(AdapterEvent.Frame(event.frame.copy(timestampMicros = ts)))
            is SlcanCodec.Event.Status, SlcanCodec.Event.Ok, SlcanCodec.Event.Error ->
                if (awaitingResponse) {
                    responses.offer(event)
                } else if (event == SlcanCodec.Event.Error) {
                    sink.onEvent(
                        AdapterEvent.Error(ToolkitException(ErrorCode.IO, "SLCAN adapter rejected a command"), fatal = false),
                    )
                }
            is SlcanCodec.Event.Malformed ->
                sink.onEvent(AdapterEvent.Error(ToolkitException(ErrorCode.IO, "Malformed SLCAN line"), fatal = false))
            SlcanCodec.Event.TxAck, is SlcanCodec.Event.Other -> Unit
        }
    }

    private suspend fun pollStatus() {
        var supported: Boolean? = null
        while (currentCoroutineContext().isActive && !isClosed && supported != false) {
            val reply = txLock.withLock {
                responses.clear()
                awaitingResponse = true
                try {
                    write(SlcanCodec.STATUS)
                    awaitResponse { it is SlcanCodec.Event.Status || it == SlcanCodec.Event.Error }
                } catch (e: ToolkitException) {
                    null
                } finally {
                    awaitingResponse = false
                }
            }
            if (reply is SlcanCodec.Event.Status) {
                supported = true
                updateState(reply.flags)
            } else if (supported == null) {
                supported = false
            }
            delay(statusPollMs)
        }
    }

    private fun updateState(flags: Int) {
        val next = when {
            flags and SlcanCodec.STATUS_ERROR_PASSIVE != 0 -> BusState.ERROR_PASSIVE
            flags and SlcanCodec.STATUS_ERROR_WARNING != 0 -> BusState.ERROR_WARNING
            else -> BusState.ACTIVE
        }
        if (next != state) {
            state = next
            sink.onEvent(AdapterEvent.State(next, null))
        }
    }

    private fun expectOk(command: String, what: String) {
        write(command)
        val deadline = System.nanoTime() + responseTimeoutMs * 1_000_000
        val buf = ByteArray(rxBufferSize)
        while (System.nanoTime() < deadline) {
            val n = port.read(buf, 20)
            if (n <= 0) continue
            for (event in decoder.feed(buf, n)) {
                when (event) {
                    SlcanCodec.Event.Ok -> return
                    SlcanCodec.Event.Error -> throw ToolkitException(ErrorCode.CONFIG, "SLCAN adapter rejected $what")
                    else -> Unit
                }
            }
        }
    }

    private fun drain(timeoutMs: Int) {
        val buf = ByteArray(rxBufferSize)
        while (true) {
            val n = port.read(buf, timeoutMs)
            if (n <= 0) return
            decoder.feed(buf, n)
        }
    }

    private fun awaitResponse(accept: (SlcanCodec.Event) -> Boolean): SlcanCodec.Event? {
        val deadline = System.nanoTime() + responseTimeoutMs * 1_000_000
        while (true) {
            val remaining = (deadline - System.nanoTime()) / 1_000_000
            if (remaining <= 0) return null
            val e = responses.poll(remaining, TimeUnit.MILLISECONDS) ?: return null
            if (accept(e)) return e
        }
    }

    private fun write(text: String) = port.write(text.toByteArray(Charsets.US_ASCII))
}
