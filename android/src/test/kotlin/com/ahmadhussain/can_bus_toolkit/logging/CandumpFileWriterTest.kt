package com.ahmadhussain.can_bus_toolkit.logging

import com.ahmadhussain.can_bus_toolkit.model.NativeFrame
import com.ahmadhussain.can_bus_toolkit.pipeline.FilterSet
import com.ahmadhussain.can_bus_toolkit.pipeline.NativeFilter
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.CoroutineScope
import java.io.File
import java.io.StringWriter
import java.util.Calendar
import java.util.TimeZone
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertTrue

internal class CandumpFileWriterTest {
    private val start = 1436509052249713L

    @Test
    fun formatsLikeTheSharedFixture() {
        // Lines taken from test/fixtures/candump_sample.log (shared with the Dart reader tests).
        val fixture = File("../test/fixtures/candump_sample.log").takeIf { it.exists() }
            ?: File("../../test/fixtures/candump_sample.log")
        val lines = fixture.readLines()
        val out = StringWriter()
        val w = CandumpFileWriter(out, start)
        w.write(NativeFrame(0x7DF, byteArrayOf(2, 1, 0, 0, 0, 0, 0, 0)))
        w.write(NativeFrame(0x18DAF110, byteArrayOf(0x03, 0x22, 0xF1.toByte(), 0x90.toByte()), isExtended = true, timestampMicros = 50787))
        w.write(NativeFrame(0x123, ByteArray(0), dlc = 8, isRtr = true, timestampMicros = 52287))
        w.write(NativeFrame(4, byteArrayOf(0, 4, 0, 0, 0, 0, 0, 0), isError = true, timestampMicros = 53287))
        w.flush()
        val written = out.toString().trimEnd().lines()
        assertTrue(lines.contains(written[0]), written[0])
        assertTrue(lines.contains(written[1]), written[1])
        assertTrue(lines.contains(written[2]), written[2])
        assertTrue(lines.contains(written[3]), written[3])
    }

    @Test
    fun remoteWithoutDlcAndPadding() {
        assertEquals("(1.000005) vcan1 001#R", CandumpFileWriter.format(NativeFrame(1, ByteArray(0), isRtr = true, timestampMicros = 5), 1_000_000, "vcan1"))
        assertEquals("(2.000000) can0 7FF#", CandumpFileWriter.format(NativeFrame(0x7FF, ByteArray(0)), 2_000_000, "can0"))
    }
}

internal class FrameLoggerTest {
    @Test
    fun writesFilteredFramesAndFlushesOnClose() = runBlocking {
        val out = StringWriter()
        val logger = FrameLogger(
            CandumpFileWriter(out, 0), FilterSet.of(listOf(NativeFilter(0x100, 0x7FF, false))),
            CoroutineScope(Dispatchers.IO), capacity = 4,
        )
        logger.offer(NativeFrame(0x100, byteArrayOf(1)))
        logger.offer(NativeFrame(0x200, byteArrayOf(2)))
        logger.offer(NativeFrame(0x300, byteArrayOf(3), isTx = true))
        logger.close()
        assertEquals(listOf("(0.000000) can0 100#01", "(0.000000) can0 300#03"), out.toString().trimEnd().lines())
        assertEquals(2, logger.framesWritten)
    }

    @Test
    fun dropsWhenQueueIsFull() = runBlocking {
        val gate = Object()
        val slow = object : java.io.Writer() {
            override fun write(cbuf: CharArray, off: Int, len: Int) { synchronized(gate) { } ; Thread.sleep(2) }
            override fun flush() = Unit
            override fun close() = Unit
        }
        val logger = FrameLogger(CandumpFileWriter(slow, 0), FilterSet.ACCEPT_ALL, CoroutineScope(Dispatchers.IO), capacity = 2)
        repeat(200) { logger.offer(NativeFrame(1, ByteArray(0))) }
        assertTrue(logger.framesDropped > 0)
        logger.close()
        assertEquals(200, logger.framesWritten + logger.framesDropped)
    }

    @Test
    fun sanitizeFileName() {
        val cal = Calendar.getInstance(TimeZone.getDefault()).apply { set(2026, 9, 17, 8, 5, 9) }
        assertEquals("can_20261017_080509.log", BackgroundLogging.sanitizeFileName(null, cal.time))
        assertEquals("can_20261017_080509.log", BackgroundLogging.sanitizeFileName("  ", cal.time))
        assertEquals("trip.log", BackgroundLogging.sanitizeFileName("trip"))
        assertEquals("trip.log", BackgroundLogging.sanitizeFileName("trip.log"))
        assertEquals("passwd.log", BackgroundLogging.sanitizeFileName("../../etc/passwd"))
        assertEquals("evil.log", BackgroundLogging.sanitizeFileName("..\\evil"))
        assertEquals("my_log_1_.log", BackgroundLogging.sanitizeFileName("my log 1?"))
        assertEquals("hidden.log", BackgroundLogging.sanitizeFileName(".hidden"))
    }

    @Test
    fun discardIfEmptyRemovesOnlyEmptyRuns() {
        val dir = kotlin.io.path.createTempDirectory("can_logs").toFile()
        val empty = File(dir, "empty.log").apply { createNewFile() }
        assertTrue(BackgroundLogging.discardIfEmpty(empty, framesWritten = 0))
        assertFalse(empty.exists())

        val written = File(dir, "written.log").apply { writeText("(1.000000) can0 123#00\n") }
        assertFalse(BackgroundLogging.discardIfEmpty(written, framesWritten = 1))
        assertTrue(written.exists())

        // Appending to an existing log with a custom name and logging nothing keeps it.
        val previous = File(dir, "previous.log").apply { writeText("(1.000000) can0 123#00\n") }
        assertFalse(BackgroundLogging.discardIfEmpty(previous, framesWritten = 0))
        assertTrue(previous.exists())

        assertFalse(BackgroundLogging.discardIfEmpty(File(dir, "missing.log"), framesWritten = 0))
    }
}
