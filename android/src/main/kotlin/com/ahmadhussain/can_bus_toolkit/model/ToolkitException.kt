package com.ahmadhussain.can_bus_toolkit.model

/** Error categories that cross the platform boundary; mirrors Dart's exception types. */
enum class ErrorCode(val wireName: String) {
    PERMISSION_DENIED("permissionDenied"),
    DISCONNECTED("disconnected"),
    TIMEOUT("timeout"),
    CONFIG("config"),
    ALREADY_OPEN("alreadyOpen"),
    CLOSED("closed"),
    IO("io"),
    UNSUPPORTED("unsupported"),
}

/** Exception used throughout the native layer; mapped to a Pigeon error at the boundary. */
class ToolkitException(
    val code: ErrorCode,
    message: String,
    cause: Throwable? = null,
) : Exception(message, cause)
