package com.ahmadhussain.can_bus_toolkit.usb

import com.ahmadhussain.can_bus_toolkit.model.AdapterType
import com.ahmadhussain.can_bus_toolkit.model.ErrorCode
import com.ahmadhussain.can_bus_toolkit.model.ToolkitException
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith
import kotlin.test.assertFalse
import kotlin.test.assertNull
import kotlin.test.assertTrue

internal class DeviceTableTest {
    @Test
    fun defaults_containExpectedAdapters() {
        val table = DeviceTable()
        assertEquals(AdapterType.PCAN_USB, table.lookup(0x0C72, 0x000C)?.type)
        assertEquals(AdapterType.SLCAN, table.lookup(0x16D0, 0x117E)?.type)
        assertEquals(AdapterType.SLCAN, table.lookup(0x0483, 0x5740)?.type)
        assertEquals(AdapterType.GS_USB, table.lookup(0x1D50, 0x606F)?.type)
        assertEquals(4, table.all().size)
    }

    @Test
    fun otherPeakProducts_areNotMatched() {
        val table = DeviceTable()
        for (pid in listOf(0x000D, 0x0011, 0x0012, 0x0014)) assertNull(table.lookup(0x0C72, pid))
    }

    @Test
    fun register_addsAndReplaces() {
        val table = DeviceTable(emptyList())
        table.register(0x1234, 0x5678, AdapterType.SLCAN, "Clone")
        assertEquals("Clone", table.lookup(0x1234, 0x5678)?.name)
        table.register(0x1234, 0x5678, AdapterType.GS_USB, "Clone gs")
        assertEquals(AdapterType.GS_USB, table.lookup(0x1234, 0x5678)?.type)
        assertEquals(1, table.all().size)
    }

    @Test
    fun register_validatesInput() {
        val table = DeviceTable(emptyList())
        for ((vid, pid) in listOf(-1 to 0, 0x10000 to 0, 0 to -1, 0 to 0x10000)) {
            val e = assertFailsWith<ToolkitException> { table.register(vid, pid, AdapterType.SLCAN, "x") }
            assertEquals(ErrorCode.CONFIG, e.code)
        }
        assertFailsWith<ToolkitException> { table.register(1, 1, AdapterType.SLCAN, "  ") }
        table.register(0xFFFF, 0xFFFF, AdapterType.SLCAN, "edge")
        assertTrue(table.lookup(0xFFFF, 0xFFFF) != null)
    }

    @Test
    fun all_isSortedAndKeysDoNotCollide() {
        val table = DeviceTable(emptyList())
        table.register(0x0002, 0x0001, AdapterType.SLCAN, "b")
        table.register(0x0001, 0x0002, AdapterType.SLCAN, "a")
        assertEquals(listOf("a", "b"), table.all().map { it.name })
        assertFalse(table.lookup(0x0001, 0x0001) != null)
    }

    @Test
    fun adapterType_experimentalFlags() {
        assertFalse(AdapterType.PCAN_USB.isExperimental)
        assertTrue(AdapterType.SLCAN.isExperimental)
        assertTrue(AdapterType.GS_USB.isExperimental)
    }
}
