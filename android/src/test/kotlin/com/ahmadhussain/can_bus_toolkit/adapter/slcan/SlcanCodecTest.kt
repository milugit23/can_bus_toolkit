package com.ahmadhussain.can_bus_toolkit.adapter.slcan

import com.ahmadhussain.can_bus_toolkit.adapter.slcan.SlcanCodec.Event
import com.ahmadhussain.can_bus_toolkit.model.NativeFrame
import kotlin.test.Test
import kotlin.test.assertContentEquals
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith
import kotlin.test.assertIs
import kotlin.test.assertNull
import kotlin.test.assertTrue

internal class SlcanCodecTest {

    private fun feedAll(decoder: SlcanCodec.Decoder, text: String): List<Event> {
        val b = text.toByteArray(Charsets.ISO_8859_1)
        return decoder.feed(b, b.size)
    }

    private fun frameOf(text: String): NativeFrame = (SlcanCodec.parseLine(text) as Event.Frame).frame

    @Test
    fun bitrateCommands_matchReferenceTable() {
        val rates = listOf(10000, 20000, 50000, 100000, 125000, 250000, 500000, 800000, 1000000)
        assertEquals(rates.indices.map { "S$it\r" }, rates.map { SlcanCodec.bitrate(it) })
        assertFailsWith<IllegalArgumentException> { SlcanCodec.bitrate(83333) }
        assertEquals("O\r", SlcanCodec.OPEN)
        assertEquals("L\r", SlcanCodec.OPEN_LISTEN_ONLY)
        assertEquals("C\r", SlcanCodec.CLOSE)
        assertEquals("F\r", SlcanCodec.STATUS)
    }

    @Test
    fun encodeFrame_allKinds() {
        assertEquals("t1232DEAD\r", SlcanCodec.encodeFrame(NativeFrame(0x123, byteArrayOf(0xDE.toByte(), 0xAD.toByte()))))
        assertEquals("t0000\r", SlcanCodec.encodeFrame(NativeFrame(0, ByteArray(0))))
        assertEquals("T18DAF110102\r", SlcanCodec.encodeFrame(NativeFrame(0x18DAF110, byteArrayOf(0x02), isExtended = true)))
        assertEquals("r7DF8\r", SlcanCodec.encodeFrame(NativeFrame(0x7DF, ByteArray(0), dlc = 8, isRtr = true)))
        assertEquals("R000001232\r", SlcanCodec.encodeFrame(NativeFrame(0x123, ByteArray(0), dlc = 2, isExtended = true, isRtr = true)))
        assertFailsWith<IllegalArgumentException> { SlcanCodec.encodeFrame(NativeFrame(4, ByteArray(0), isError = true)) }
    }

    @Test
    fun parse_frames() {
        val t = SlcanCodec.parseLine("t7E80441")
        assertIs<Event.Malformed>(t)
        val obd = frameOf("t7E8303410C")
        assertContentEquals(byteArrayOf(0x03, 0x41, 0x0C), obd.data)
        val lower = frameOf("t7e82abcd")
        assertContentEquals(byteArrayOf(0xAB.toByte(), 0xCD.toByte()), lower.data)
        val ext = frameOf("T18DAF1102021A")
        assertTrue(ext.isExtended)
        assertEquals(0x18DAF110, ext.id)
        val rtr = frameOf("r1238")
        assertTrue(rtr.isRtr)
        assertEquals(8, rtr.dlc)
        assertEquals(0, rtr.data.size)
        assertTrue(frameOf("R123456782").isExtended)
    }

    @Test
    fun parse_optionalTimestamp() {
        val e = SlcanCodec.parseLine("t1231AAEA5F") as Event.Frame
        assertEquals(0xEA5F, e.timestampMs)
        assertContentEquals(byteArrayOf(0xAA.toByte()), e.frame.data)
        assertNull((SlcanCodec.parseLine("t1231AA") as Event.Frame).timestampMs)
        assertEquals(0x0010, (SlcanCodec.parseLine("r12300010") as Event.Frame).timestampMs)
    }

    @Test
    fun parse_malformedFrames() {
        for (line in listOf(
            "t12", "t1239", "t12X1AA", "t1231A", "t1231AAB", "t1231ZZ", "t8001AA",
            "T2000000000", "T1234567", "t123", "t1232AABBCC", "t1231AAEA5G", "r12", "R12345678X",
        )) {
            assertIs<Event.Malformed>(SlcanCodec.parseLine(line), line)
        }
    }

    @Test
    fun parse_responses() {
        assertEquals(Event.Ok, SlcanCodec.parseLine(""))
        assertEquals(Event.TxAck, SlcanCodec.parseLine("z"))
        assertEquals(Event.TxAck, SlcanCodec.parseLine("Z"))
        assertEquals(Event.Other("zz"), SlcanCodec.parseLine("zz"))
        assertEquals(Event.Status(0x24), SlcanCodec.parseLine("F24"))
        assertIs<Event.Malformed>(SlcanCodec.parseLine("F2"))
        assertIs<Event.Malformed>(SlcanCodec.parseLine("F245"))
        assertIs<Event.Malformed>(SlcanCodec.parseLine("FXY"))
        assertEquals(Event.Other("V1013"), SlcanCodec.parseLine("V1013"))
    }

    @Test
    fun decoder_handlesLinesSplitAcrossReads() {
        val d = SlcanCodec.Decoder()
        val text = "t1232DEAD\rT00000001101\r\r"
        val events = mutableListOf<Event>()
        for (ch in text) events += feedAll(d, ch.toString())
        assertEquals(3, events.size)
        assertEquals(0x123, (events[0] as Event.Frame).frame.id)
        assertEquals(1, (events[1] as Event.Frame).frame.id)
        assertEquals(Event.Ok, events[2])
    }

    @Test
    fun decoder_multipleEventsInOneReadAndPartialTail() {
        val d = SlcanCodec.Decoder()
        val first = feedAll(d, "z\r\u0007t12")
        assertEquals(listOf(Event.TxAck, Event.Error), first.take(2))
        assertEquals(2, first.size)
        val second = feedAll(d, "31AA\r")
        assertEquals(0x123, (second.single() as Event.Frame).frame.id)
    }

    @Test
    fun decoder_ignoresLineFeedsAndBellResetsPartialLine() {
        val d = SlcanCodec.Decoder()
        assertEquals(Event.Ok, feedAll(d, "\n\r\n").single())
        val events = feedAll(d, "t12\u0007t1230\r")
        assertEquals(Event.Error, events[0])
        assertEquals(0x123, (events[1] as Event.Frame).frame.id)
    }

    @Test
    fun decoder_overlongLineIsMalformedThenRecovers() {
        val d = SlcanCodec.Decoder()
        val junk = "x".repeat(SlcanCodec.MAX_LINE + 10)
        val events = feedAll(d, "$junk\rt1230\r")
        assertIs<Event.Malformed>(events[0])
        assertEquals(SlcanCodec.MAX_LINE, (events[0] as Event.Malformed).line.length)
        assertIs<Event.Frame>(events[1])
    }

    @Test
    fun decoder_bellAfterOverflowClearsState() {
        val d = SlcanCodec.Decoder()
        val events = feedAll(d, "y".repeat(100) + "\u0007t1230\r")
        assertEquals(Event.Error, events[0])
        assertIs<Event.Frame>(events[1])
    }

    @Test
    fun decoder_randomBytesNeverThrow() {
        val rnd = java.util.Random(7)
        val d = SlcanCodec.Decoder()
        repeat(500) {
            val b = ByteArray(rnd.nextInt(80)).also { rnd.nextBytes(it) }
            d.feed(b, b.size)
        }
    }
}
