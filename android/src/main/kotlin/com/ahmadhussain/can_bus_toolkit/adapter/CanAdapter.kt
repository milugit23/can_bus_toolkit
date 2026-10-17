package com.ahmadhussain.can_bus_toolkit.adapter

import com.ahmadhussain.can_bus_toolkit.model.AdapterType
import com.ahmadhussain.can_bus_toolkit.model.Capabilities
import com.ahmadhussain.can_bus_toolkit.model.NativeConfig
import com.ahmadhussain.can_bus_toolkit.model.NativeFrame

/**
 * One USB CAN adapter. Implementations own their `UsbIo` and close it in [close].
 * Events go to the [AdapterEventSink] given at construction.
 */
interface CanAdapter {
    val type: AdapterType

    /** Final after [open] returns (gs_usb reads them from the device). */
    val capabilities: Capabilities

    /** Configures the controller and starts receiving. Throws ToolkitException. Call once. */
    suspend fun open(config: NativeConfig)

    /** Queues [frame] for transmission. Throws ToolkitException (CLOSED, IO, TIMEOUT, CONFIG). */
    suspend fun send(frame: NativeFrame)

    /** Stops the controller and releases USB resources. Idempotent. */
    suspend fun close()
}
