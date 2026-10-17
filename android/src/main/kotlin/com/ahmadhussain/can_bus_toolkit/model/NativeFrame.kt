package com.ahmadhussain.can_bus_toolkit.model

/**
 * Classic CAN frame inside the native layer. [id] has no flag bits; for error frames it
 * holds SocketCAN error class bits ([CanErrors]). [timestampMicros] is relative to bus open.
 */
class NativeFrame(
    val id: Int,
    val data: ByteArray,
    val dlc: Int = data.size,
    val isExtended: Boolean = false,
    val isRtr: Boolean = false,
    val isError: Boolean = false,
    val isTx: Boolean = false,
    val timestampMicros: Long = 0,
) {
    init {
        require(data.size <= 8) { "At most 8 data bytes" }
        require(dlc in 0..8) { "DLC out of range: $dlc" }
        if (!isError) {
            val max = if (isExtended) 0x1FFFFFFF else 0x7FF
            require(id in 0..max) { "CAN ID 0x%X out of range".format(id) }
        }
    }

    fun copy(isTx: Boolean = this.isTx, timestampMicros: Long = this.timestampMicros) =
        NativeFrame(id, data, dlc, isExtended, isRtr, isError, isTx, timestampMicros)

    override fun equals(other: Any?): Boolean =
        other is NativeFrame && other.id == id && other.dlc == dlc && other.isExtended == isExtended &&
            other.isRtr == isRtr && other.isError == isError && other.isTx == isTx &&
            other.timestampMicros == timestampMicros && other.data.contentEquals(data)

    override fun hashCode(): Int = 31 * id + data.contentHashCode()

    override fun toString(): String {
        val idText = if (isExtended || isError) "%08X".format(id) else "%03X".format(id)
        val body = if (isRtr) "R$dlc" else data.joinToString("") { "%02X".format(it) }
        return "${if (isError) "ERR " else ""}$idText#$body"
    }
}

/** SocketCAN error frame layout (linux/can/error.h), used for all adapters. */
object CanErrors {
    const val CRTL = 0x004
    const val BUSOFF = 0x040
    const val CNT = 0x200
    const val CRTL_RX_OVERFLOW = 0x01
    const val CRTL_RX_WARNING = 0x04
    const val CRTL_TX_WARNING = 0x08
    const val CRTL_RX_PASSIVE = 0x10
    const val CRTL_TX_PASSIVE = 0x20
    const val CRTL_ACTIVE = 0x40

    fun rxOverflow(timestampMicros: Long) = NativeFrame(
        id = CRTL, data = byteArrayOf(0, CRTL_RX_OVERFLOW.toByte(), 0, 0, 0, 0, 0, 0),
        isError = true, timestampMicros = timestampMicros,
    )

    /** Error frame describing a transition to [state], with counters in data[6]/data[7]. */
    fun stateChange(state: BusState, counters: ErrorCounters?, timestampMicros: Long): NativeFrame {
        val tx = counters?.tx ?: 0
        val rx = counters?.rx ?: 0
        val txSide = tx >= rx
        val crtl = when (state) {
            BusState.ERROR_WARNING -> if (txSide) CRTL_TX_WARNING else CRTL_RX_WARNING
            BusState.ERROR_PASSIVE -> if (txSide) CRTL_TX_PASSIVE else CRTL_RX_PASSIVE
            BusState.ACTIVE -> CRTL_ACTIVE
            else -> 0
        }
        var id = if (state == BusState.BUS_OFF) BUSOFF else CRTL
        if (counters != null) id = id or CNT
        val data = byteArrayOf(0, crtl.toByte(), 0, 0, 0, 0, tx.coerceIn(0, 255).toByte(), rx.coerceIn(0, 255).toByte())
        return NativeFrame(id = id, data = data, isError = true, timestampMicros = timestampMicros)
    }
}
