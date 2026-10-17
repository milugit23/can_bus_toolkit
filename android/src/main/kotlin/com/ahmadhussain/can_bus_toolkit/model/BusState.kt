package com.ahmadhussain.can_bus_toolkit.model

enum class BusState { CONNECTING, ACTIVE, ERROR_WARNING, ERROR_PASSIVE, BUS_OFF, DISCONNECTED }

data class ErrorCounters(val tx: Int, val rx: Int)
