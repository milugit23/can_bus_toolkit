package com.ahmadhussain.can_bus_toolkit.adapter.gsusb

import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith
import kotlin.test.assertNotNull
import kotlin.test.assertNull
import kotlin.test.assertTrue

internal class BitTimingCalculatorTest {
    private val rates = listOf(10000, 20000, 50000, 100000, 125000, 250000, 500000, 800000, 1000000)

    @Test
    fun candleLight48MHz_allRatesExactWithTargetSamplePoint() {
        for (rate in rates) {
            val t = assertNotNull(BitTimingCalculator.calculate(rate, CANDLELIGHT_TIMING), "$rate")
            assertEquals(rate.toDouble(), t.bitrate(48_000_000), 1e-6, "$rate")
            val target = BitTimingCalculator.samplePointTarget(rate)
            assertTrue(Math.abs(t.samplePointPermille - target) <= 25, "$rate sp=${t.samplePointPermille}")
            assertEquals(1, t.sjw)
            assertTrue(t.propSeg + t.phaseSeg1 in 1..16 && t.phaseSeg2 in 1..8)
        }
    }

    @Test
    fun knownValues() {
        assertEquals(BitTiming(propSeg = 6, phaseSeg1 = 7, phaseSeg2 = 2, sjw = 1, brp = 6),
            BitTimingCalculator.calculate(500000, CANDLELIGHT_TIMING))
        val oneMeg = BitTimingCalculator.calculate(1000000, CANDLELIGHT_TIMING)!!
        assertEquals(750, oneMeg.samplePointPermille)
        assertEquals(16, oneMeg.totalTq)
    }

    @Test
    fun samplePointTargets() {
        assertEquals(875, BitTimingCalculator.samplePointTarget(500000))
        assertEquals(800, BitTimingCalculator.samplePointTarget(800000))
        assertEquals(750, BitTimingCalculator.samplePointTarget(1000000))
    }

    @Test
    fun otherClocks() {
        val c80 = CANDLELIGHT_TIMING.copy(fclk = 80_000_000, tseg1Max = 256, tseg2Max = 128, brpMax = 512)
        for (rate in rates) assertNotNull(BitTimingCalculator.calculate(rate, c80), "$rate")
        val evenBrp = CANDLELIGHT_TIMING.copy(brpMin = 2, brpInc = 2)
        assertEquals(0, BitTimingCalculator.calculate(500000, evenBrp)!!.brp % 2)
    }

    @Test
    fun impossibleCombinationsReturnNull() {
        val slow = CANDLELIGHT_TIMING.copy(fclk = 1_000_000)
        assertNull(BitTimingCalculator.calculate(1000000, slow))
        val tightBrp = CANDLELIGHT_TIMING.copy(brpMax = 1)
        assertNull(BitTimingCalculator.calculate(10000, tightBrp))
        // 7.5 MHz cannot hit 1 Mbit/s within 0.5 % (7.5 quanta per bit).
        assertNull(BitTimingCalculator.calculate(1000000, CANDLELIGHT_TIMING.copy(fclk = 7_500_000)))
        assertFailsWith<IllegalArgumentException> { BitTimingCalculator.calculate(0, CANDLELIGHT_TIMING) }
    }

    @Test
    fun tseg1ClampedToLimits() {
        val narrow = CANDLELIGHT_TIMING.copy(tseg1Max = 4, tseg2Max = 4)
        val t = BitTimingCalculator.calculate(1000000, narrow)
        assertNotNull(t)
        assertTrue(t.propSeg + t.phaseSeg1 <= 4 && t.phaseSeg2 <= 4)
        val wideTseg2Min = CANDLELIGHT_TIMING.copy(tseg1Min = 12)
        assertNotNull(BitTimingCalculator.calculate(500000, wideTseg2Min))
    }
}
