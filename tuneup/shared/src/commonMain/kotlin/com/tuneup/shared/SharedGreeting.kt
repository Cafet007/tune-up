package com.tuneup.shared

class SharedGreeting {
    fun message(): String = "TuneUp shared module loaded"
}

object SharedBuildInfo {
    fun phase(): String = "Phase 0"
}
