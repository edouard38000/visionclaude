package com.claudevision.android.core

import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive

/** runCatching for work that can be cancelled: a failure is a result, but after a cancel the work ends here. */
suspend inline fun <T> attempt(block: () -> T): Result<T> = runCatching(block).also { currentCoroutineContext().ensureActive() }
