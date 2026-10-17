package com.ahmadhussain.can_bus_toolkit.usb

import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.advanceTimeBy
import kotlinx.coroutines.test.advanceUntilIdle
import kotlinx.coroutines.test.currentTime
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertTrue

internal class AttachPermissionWatcherTest {
    private val dev = "/dev/bus/usb/002/002"

    private class Probe(scope: TestScope) {
        var permitted = false
        var checks = 0
        val granted = mutableListOf<Pair<String, Long>>()
        val watcher = AttachPermissionWatcher(
            scope,
            hasPermission = { checks++; permitted },
            onGranted = { granted += it to scope.currentTime },
            delaysMs = listOf(100, 250, 500),
        )
    }

    @Test
    fun reportsSystemGrantAtTheNextCheck() = runTest {
        val p = Probe(this)
        p.watcher.watch(dev)
        advanceTimeBy(150)
        runCurrent()
        p.permitted = true // Android grants after the attach broadcast ("always open").
        advanceUntilIdle()
        assertEquals(listOf(dev to 350L), p.granted)
        assertEquals(2, p.checks)
        assertTrue(p.watcher.watching().isEmpty())
    }

    @Test
    fun givesUpAfterTheSchedule() = runTest {
        val p = Probe(this)
        p.watcher.watch(dev)
        advanceUntilIdle()
        assertTrue(p.granted.isEmpty())
        assertEquals(3, p.checks)
        assertTrue(p.watcher.watching().isEmpty())
    }

    @Test
    fun detachCancelsTheWatch() = runTest {
        val p = Probe(this)
        p.permitted = true
        p.watcher.watch(dev)
        p.watcher.cancel(dev)
        advanceUntilIdle()
        assertTrue(p.granted.isEmpty())
        assertEquals(0, p.checks)
    }

    @Test
    fun reattachRestartsInsteadOfDoubleReporting() = runTest {
        val p = Probe(this)
        p.watcher.watch(dev)
        advanceTimeBy(50)
        p.watcher.watch(dev)
        p.permitted = true
        advanceUntilIdle()
        assertEquals(listOf(dev to 150L), p.granted)
        assertTrue(p.watcher.watching().isEmpty())
    }
}
