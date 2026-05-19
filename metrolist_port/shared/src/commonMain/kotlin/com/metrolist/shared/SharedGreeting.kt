package com.metrolist.shared

class SharedGreeting {
    fun message(): String = "Metrolist shared module loaded"
}

object SharedBuildInfo {
    fun phase(): String = "Phase 0"
}
