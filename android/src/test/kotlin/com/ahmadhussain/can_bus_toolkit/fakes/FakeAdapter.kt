package com.ahmadhussain.can_bus_toolkit.fakes

import com.ahmadhussain.can_bus_toolkit.adapter.AdapterEvent
import com.ahmadhussain.can_bus_toolkit.adapter.AdapterEventSink
import com.ahmadhussain.can_bus_toolkit.adapter.CanAdapter
import com.ahmadhussain.can_bus_toolkit.model.AdapterType
import com.ahmadhussain.can_bus_toolkit.model.BusState
import com.ahmadhussain.can_bus_toolkit.model.Capabilities
import com.ahmadhussain.can_bus_toolkit.model.ErrorCode
import com.ahmadhussain.can_bus_toolkit.model.NativeConfig
import com.ahmadhussain.can_bus_toolkit.model.NativeFrame
import com.ahmadhussain.can_bus_toolkit.model.ToolkitException
import com.ahmadhussain.can_bus_toolkit.pipeline.AdapterConnector

class FakeAdapter(val deviceName: String, val sink: AdapterEventSink, override val type: AdapterType) : CanAdapter {
    override val capabilities = Capabilities.forType(type)
    var openConfig: NativeConfig? = null
    var openError: Throwable? = null
    var sendError: Throwable? = null
    var closed = false
    val sent = mutableListOf<NativeFrame>()

    override suspend fun open(config: NativeConfig) {
        openError?.let { throw it }
        openConfig = config
        sink.onEvent(AdapterEvent.State(BusState.ACTIVE, null))
    }

    override suspend fun send(frame: NativeFrame) {
        if (closed) throw ToolkitException(ErrorCode.CLOSED, "closed")
        sendError?.let { throw it }
        sent += frame
        sink.onEvent(AdapterEvent.Frame(frame.copy(isTx = true)))
    }

    override suspend fun close() {
        closed = true
    }

    fun receive(frame: NativeFrame) = sink.onEvent(AdapterEvent.Frame(frame))

    fun failFatally() = sink.onEvent(AdapterEvent.Error(ToolkitException(ErrorCode.DISCONNECTED, "USB reads keep failing"), fatal = true))
}

class FakeConnector : AdapterConnector {
    val created = mutableListOf<FakeAdapter>()
    var connectError: Throwable? = null
    var openError: Throwable? = null

    override fun connect(deviceName: String, type: AdapterType, sink: AdapterEventSink): FakeAdapter {
        connectError?.let { throw it }
        return FakeAdapter(deviceName, sink, type).also { it.openError = openError; created += it }
    }

    val last: FakeAdapter get() = created.last()
}
