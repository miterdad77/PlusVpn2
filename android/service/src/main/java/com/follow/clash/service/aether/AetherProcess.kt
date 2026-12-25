package com.follow.clash.service.aether

import java.io.File
import java.io.DataInputStream
import java.io.IOException
import java.net.InetSocketAddress
import java.net.Socket
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean

/**
 * Owns one Aether CLI process without taking ownership of Android's VPN/TUN lifecycle.
 *
 * Aether is an auxiliary proxy core: the app's existing VPN service remains responsible for
 * establishing the system tunnel and routing traffic to the local listener it exposes.
 */
class AetherProcess(
    private val onOutput: (String) -> Unit = {},
) : AutoCloseable {
    private val lock = Any()
    private var process: Process? = null
    private var outputThread: Thread? = null
    private val stopping = AtomicBoolean(false)

    val isRunning: Boolean
        get() = synchronized(lock) { process?.isAlive == true }

    /**
     * Starts the packaged executable with explicit argv (never shell-concatenated) and a private
     * working directory. Returns the child process for readiness checks and diagnostics.
     */
    @Throws(IOException::class)
    fun start(
        executable: File,
        workingDirectory: File,
        arguments: List<String>,
        environment: Map<String, String> = emptyMap(),
    ): Process = synchronized(lock) {
        reapExitedProcess()
        check(process?.isAlive != true) { "Aether process is already running" }
        require(executable.isFile) { "Aether executable is missing" }
        require(workingDirectory.isDirectory || workingDirectory.mkdirs()) {
            "Aether working directory could not be created"
        }
        require(executable.canExecute()) { "Aether executable is not executable" }

        stopping.set(false)
        val child = ProcessBuilder(listOf(executable.absolutePath) + arguments)
            .directory(workingDirectory)
            .redirectErrorStream(true)
            .apply { this.environment().putAll(environment) }
            .start()
        process = child
        outputThread = Thread({
            try {
                child.inputStream.bufferedReader().useLines { lines ->
                    lines.forEach { line ->
                        if (!stopping.get()) onOutput(line)
                    }
                }
            } catch (_: IOException) {
                // Closing the child stream during stop is expected.
            }
        }, "aether-output").apply {
            isDaemon = true
            start()
        }
        child
    }

    /**
     * Releases bookkeeping for a child that exited without an explicit stop request.
     *
     * Aether can fail during initialization (for example, due to a bad config). In that case the
     * next start must not inherit the previous process/output-reader references.
     */
    private fun reapExitedProcess() {
        val child = process ?: return
        if (child.isAlive) return

        process = null
        outputThread?.join(500)
        outputThread = null
    }

    /**
     * Waits for the local proxy listener to accept TCP connections.
     *
     * This proves listener readiness only; it does not prove that the proxy can carry traffic
     * through the Android VPN or reach the Internet.
     */
    fun awaitListenerReady(
        host: String = "127.0.0.1",
        port: Int = 1819,
        timeoutMillis: Long = 10_000,
        probeTimeoutMillis: Int = 200,
        pollIntervalMillis: Long = 50,
    ): Boolean {
        require(port in 1..65_535) { "port must be between 1 and 65535" }
        require(timeoutMillis >= 0) { "timeoutMillis must be non-negative" }
        require(probeTimeoutMillis > 0) { "probeTimeoutMillis must be positive" }
        require(pollIntervalMillis > 0) { "pollIntervalMillis must be positive" }

        val child = synchronized(lock) { process } ?: return false
        val address = InetSocketAddress(host, port)
        val deadline = System.nanoTime() + TimeUnit.MILLISECONDS.toNanos(timeoutMillis)

        while (child.isAlive && System.nanoTime() < deadline) {
            val remainingMillis = TimeUnit.NANOSECONDS.toMillis(deadline - System.nanoTime())
                .coerceAtLeast(1)
            val connectTimeout = minOf(probeTimeoutMillis.toLong(), remainingMillis).toInt()
            try {
                Socket().use { socket ->
                    socket.soTimeout = connectTimeout
                    socket.connect(address, connectTimeout)
                    // A completed TCP handshake can sit in the kernel backlog before Aether is
                    // actually accepting SOCKS clients. Require a SOCKS5 greeting response too.
                    socket.getOutputStream().write(byteArrayOf(5, 1, 0))
                    socket.getOutputStream().flush()
                    val greeting = ByteArray(2)
                    DataInputStream(socket.getInputStream()).readFully(greeting)
                    if (greeting[0].toInt() != 5 || greeting[1].toInt() != 0) {
                        throw IOException("SOCKS5 listener did not accept the no-auth greeting")
                    }
                }
                return child.isAlive
            } catch (_: IOException) {
                val sleepMillis = minOf(pollIntervalMillis, remainingMillis)
                try {
                    Thread.sleep(sleepMillis)
                } catch (_: InterruptedException) {
                    Thread.currentThread().interrupt()
                    return false
                }
            }
        }
        return false
    }

    /** Stops the child gracefully first, then forcefully if it ignores the shutdown signal. */
    fun stop(timeoutMillis: Long = 2_000): Int? {
        require(timeoutMillis >= 0) { "timeoutMillis must be non-negative" }
        // Keep ownership locked until the old child is actually gone. Clearing process before
        // shutdown completes would let a concurrent start launch a second child during teardown.
        return synchronized(lock) {
            val child = process ?: return@synchronized null
            stopping.set(true)
            if (child.isAlive) {
                child.destroy()
                if (!child.waitFor(timeoutMillis, TimeUnit.MILLISECONDS)) {
                    child.destroyForcibly()
                    child.waitFor()
                }
            }
            process = null
            outputThread?.join(500)
            outputThread = null
            child.exitValue()
        }
    }

    override fun close() {
        stop()
    }
}
