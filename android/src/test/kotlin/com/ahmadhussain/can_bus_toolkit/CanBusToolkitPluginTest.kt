package com.ahmadhussain.can_bus_toolkit

import io.flutter.embedding.engine.plugins.FlutterPlugin
import kotlin.test.Test
import kotlin.test.assertIs

internal class CanBusToolkitPluginTest {
    @Test
    fun plugin_isAFlutterPlugin() {
        assertIs<FlutterPlugin>(CanBusToolkitPlugin())
    }
}
