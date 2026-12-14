package com.tuneup.shared

import kotlin.test.Test
import kotlin.test.assertEquals

class SharedGreetingTest {
    @Test
    fun messageIdentifiesSharedModule() {
        assertEquals("TuneUp shared module loaded", SharedGreeting().message())
    }
}
