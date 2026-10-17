package com.ahmadhussain.can_bus_toolkit.adapter

import com.ahmadhussain.can_bus_toolkit.adapter.gsusb.GsUsbAdapter
import com.ahmadhussain.can_bus_toolkit.adapter.pcan.PcanUsbAdapter
import com.ahmadhussain.can_bus_toolkit.adapter.slcan.SlcanAdapter
import com.ahmadhussain.can_bus_toolkit.model.AdapterType
import com.ahmadhussain.can_bus_toolkit.usb.UsbIo

object AdapterFactory {
    /**
     * @param deviceVersion `UsbDevice.getVersion()` ("major.minor" from bcdDevice), used
     *   for the PCAN-USB firmware check.
     */
    fun create(type: AdapterType, io: UsbIo, sink: AdapterEventSink, deviceVersion: String?): CanAdapter = when (type) {
        AdapterType.PCAN_USB -> PcanUsbAdapter(io, sink, deviceRevision = majorVersion(deviceVersion))
        AdapterType.SLCAN -> SlcanAdapter(io, sink)
        AdapterType.GS_USB -> GsUsbAdapter(io, sink)
    }

    fun majorVersion(version: String?): Int? = version?.substringBefore('.')?.trim()?.toIntOrNull()
}
