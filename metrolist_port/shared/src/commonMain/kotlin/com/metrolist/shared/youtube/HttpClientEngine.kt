package com.metrolist.shared.youtube

import io.ktor.client.engine.HttpClientEngineFactory

internal expect fun platformHttpClientEngine(): HttpClientEngineFactory<*>
