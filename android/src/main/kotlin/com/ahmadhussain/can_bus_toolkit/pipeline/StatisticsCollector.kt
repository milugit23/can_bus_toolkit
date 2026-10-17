package com.ahmadhussain.can_bus_toolkit.pipeline

import com.ahmadhussain.can_bus_toolkit.model.NativeFrame

data class BusStatistics(
    val busId: Long,
    val intervalMs: Long,
    val framesPerSecond: Double,
    val busLoadPercent: Double,
    val rxFrames: Long,
    val txFrames: Long,
    val errorFrames: Long,
    val dropped: Long,
    /** Key: id | (1 shl 31 for extended), value: frames per second. */
    val perIdRates: Map<Long, Double>,
)

/**
 * Thread-safe traffic counters. Counts all bus traffic, including frames removed by
 * filters, because bus load describes the bus, not the subscription.
 */
class StatisticsCollector(private val busId: Long, private val bitrate: Int, startNanos: Long) {
    private var rx = 0L
    private var tx = 0L
    private var errors = 0L
    private var windowFrames = 0L
    private var windowBits = 0L
    private var windowStart = startNanos
    private val perId = HashMap<Long, Int>()

    @Synchronized
    fun record(frame: NativeFrame) {
        when {
            frame.isError -> errors++
            frame.isTx -> tx++
            else -> rx++
        }
        windowFrames++
        windowBits += BusLoadEstimator.frameBits(frame)
        if (!frame.isError) {
            val key = frame.id.toLong() or (if (frame.isExtended) EXTENDED_KEY else 0)
            perId[key] = (perId[key] ?: 0) + 1
        }
    }

    @Synchronized
    fun snapshot(nowNanos: Long, dropped: Long): BusStatistics {
        val window = (nowNanos - windowStart).coerceAtLeast(0)
        val seconds = window / 1e9
        fun rate(n: Long) = if (seconds > 0) n / seconds else 0.0
        val stats = BusStatistics(
            busId = busId,
            intervalMs = window / 1_000_000,
            framesPerSecond = rate(windowFrames),
            busLoadPercent = BusLoadEstimator.percent(windowBits, bitrate, window),
            rxFrames = rx,
            txFrames = tx,
            errorFrames = errors,
            dropped = dropped,
            perIdRates = perId.mapValues { rate(it.value.toLong()) },
        )
        windowStart = nowNanos
        windowFrames = 0
        windowBits = 0
        perId.clear()
        return stats
    }

    companion object {
        const val EXTENDED_KEY = 1L shl 31
    }
}
