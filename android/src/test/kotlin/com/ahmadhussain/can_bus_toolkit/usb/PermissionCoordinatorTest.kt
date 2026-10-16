package com.ahmadhussain.can_bus_toolkit.usb

import kotlinx.coroutines.async
import kotlinx.coroutines.test.runTest
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertTrue

internal class PermissionCoordinatorTest {
    @Test
    fun concurrentRequestsShareOneDialog() = runTest {
        val c = PermissionCoordinator()
        val first = c.begin("/dev/bus/usb/001/002")
        val second = c.begin("/dev/bus/usb/001/002")
        assertTrue(first.isNew)
        assertFalse(second.isNew)
        val a = async { first.result.await() }
        val b = async { second.result.await() }
        assertTrue(c.complete("/dev/bus/usb/001/002", granted = true))
        assertTrue(a.await())
        assertTrue(b.await())
        assertFalse(c.hasPending)
    }

    @Test
    fun separateDevicesAreIndependent() = runTest {
        val c = PermissionCoordinator()
        val one = c.begin("a")
        val two = c.begin("b")
        assertEquals(setOf("a", "b"), c.pendingDevices())
        c.complete("a", granted = false)
        assertFalse(one.result.await())
        assertEquals(setOf("b"), c.pendingDevices())
        assertFalse(two.result.isCompleted)
    }

    @Test
    fun completeWithoutPendingReturnsFalse() {
        assertFalse(PermissionCoordinator().complete("x", granted = true))
    }

    @Test
    fun cancelAllDeniesEverything() = runTest {
        val c = PermissionCoordinator()
        val one = c.begin("a")
        val two = c.begin("b")
        c.cancelAll()
        assertFalse(one.result.await())
        assertFalse(two.result.await())
        assertFalse(c.hasPending)
        assertTrue(c.begin("a").isNew)
    }
}
