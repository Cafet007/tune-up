package com.metrolist.shared

import kotlin.test.Test
import kotlin.test.assertEquals

class SharedGreetingTest {
    @Test
    fun messageIdentifiesSharedModule() {
        assertEquals("Metrolist shared module loaded", SharedGreeting().message())
    }
}
