package com.ahmadhussain.can_bus_toolkit.adapter.gsusb

/** Controller limits from gs_usb `bt_const` (all values in time quanta except fclk/brp). */
data class BitTimingConst(
    val fclk: Int,
    val tseg1Min: Int,
    val tseg1Max: Int,
    val tseg2Min: Int,
    val tseg2Max: Int,
    val sjwMax: Int,
    val brpMin: Int,
    val brpMax: Int,
    val brpInc: Int,
)

/** Bit timing in time quanta. tseg1 = propSeg + phaseSeg1. */
data class BitTiming(val propSeg: Int, val phaseSeg1: Int, val phaseSeg2: Int, val sjw: Int, val brp: Int) {
    val totalTq: Int get() = 1 + propSeg + phaseSeg1 + phaseSeg2
    val samplePointPermille: Int get() = (1 + propSeg + phaseSeg1) * 1000 / totalTq

    fun bitrate(fclk: Int): Double = fclk.toDouble() / (brp * totalTq)
}

/**
 * Picks bit timing for a bitrate. Prefers an exact bitrate, then the sample point closest
 * to the CiA 301 recommendation (87.5 % up to 500 kbit/s, 80 % at 800 kbit/s, 75 % at
 * 1 Mbit/s), then more time quanta. SJW is 1, like the PCAN-USB table.
 */
object BitTimingCalculator {

    fun samplePointTarget(bitrate: Int): Int = when {
        bitrate > 800000 -> 750
        bitrate > 500000 -> 800
        else -> 875
    }

    fun calculate(bitrate: Int, c: BitTimingConst): BitTiming? {
        require(bitrate > 0) { "bitrate must be positive" }
        val target = samplePointTarget(bitrate)
        var best: BitTiming? = null
        var bestScore = Long.MAX_VALUE
        val inc = c.brpInc.coerceAtLeast(1)
        var brp = c.brpMin.coerceAtLeast(1)
        val brpMax = minOf(c.brpMax, MAX_BRP)
        while (brp <= brpMax) {
            val total = Math.round(c.fclk.toDouble() / (brp.toDouble() * bitrate)).toInt()
            val tsegSum = total - 1
            if (tsegSum >= c.tseg1Min + c.tseg2Min && tsegSum <= c.tseg1Max + c.tseg2Max) {
                var tseg2 = Math.round(total * (1000 - target) / 1000.0).toInt()
                tseg2 = tseg2.coerceIn(c.tseg2Min, c.tseg2Max)
                var tseg1 = tsegSum - tseg2
                if (tseg1 > c.tseg1Max) {
                    tseg1 = c.tseg1Max
                    tseg2 = tsegSum - tseg1
                } else if (tseg1 < c.tseg1Min) {
                    tseg1 = c.tseg1Min
                    tseg2 = tsegSum - tseg1
                }
                if (tseg2 in c.tseg2Min..c.tseg2Max && tseg1 in c.tseg1Min..c.tseg1Max) {
                    val prop = tseg1 / 2
                    val timing = BitTiming(prop, tseg1 - prop, tseg2, sjw = 1, brp = brp)
                    val rateErrorPpm = Math.abs(timing.bitrate(c.fclk) - bitrate) * 1_000_000 / bitrate
                    val spError = Math.abs(timing.samplePointPermille - target)
                    // Bitrate error dominates, then sample point, then prefer more quanta.
                    val score = rateErrorPpm.toLong() * 1_000_000 + spError * 1000L + (1000 - total.coerceAtMost(999))
                    if (score < bestScore) {
                        bestScore = score
                        best = timing
                    }
                }
            }
            brp += inc
        }
        return best?.takeIf { Math.abs(it.bitrate(c.fclk) - bitrate) / bitrate < MAX_RATE_ERROR }
    }

    private const val MAX_BRP = 1024

    /** CAN allows roughly 0.5 % total oscillator tolerance; reject worse matches. */
    private const val MAX_RATE_ERROR = 0.005
}
