package com.follow.clash.service.aether

import java.io.File
import java.nio.file.Files
import java.io.DataInputStream
import java.net.InetAddress
import java.net.InetSocketAddress
import java.net.ServerSocket
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import org.junit.After
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Test

class AetherProcessTest {
    private var runner: AetherProcess? = null

    @After
    fun tearDown() {
        runner?.close()
        runner = null
    }

    @Test
    fun launchesWithArgumentListAndRelaysOutput() {
        val outputReady = CountDownLatch(1)
        runner = AetherProcess { line ->
            if (line == "aether-test-ready") outputReady.countDown()
        }
        val workDir = Files.createTempDirectory("aether-process-test").toFile()

        val child = runner!!.start(
            executable = File("/bin/sh"),
            workingDirectory = workDir,
            arguments = listOf("-c", "printf 'aether-test-ready\\n'; sleep 5"),
        )

        assertNotNull(child)
        assertTrue("child output was not observed", outputReady.await(2, TimeUnit.SECONDS))
        assertTrue(runner!!.isRunning)
        runner!!.stop(timeoutMillis = 100)
        assertFalse(runner!!.isRunning)
        workDir.deleteRecursively()
    }

    @Test(expected = IllegalStateException::class)
    fun refusesSecondConcurrentProcess() {
        runner = AetherProcess()
        val workDir = Files.createTempDirectory("aether-process-test").toFile()
        runner!!.start(
            executable = File("/bin/sh"),
            workingDirectory = workDir,
            arguments = listOf("-c", "sleep 5"),
        )
        runner!!.start(
            executable = File("/bin/sh"),
            workingDirectory = workDir,
            arguments = listOf("-c", "exit 0"),
        )
    }


    @Test
    fun reportsReadyWhenTheLocalListenerAcceptsConnections() {
        runner = AetherProcess()
        val workDir = Files.createTempDirectory("aether-process-test").toFile()
        val listener = ServerSocket().apply {
            bind(InetSocketAddress(InetAddress.getLoopbackAddress(), 0))
        }
        val listenerThread = Thread {
            listener.accept().use { client ->
                val greeting = ByteArray(3)
                DataInputStream(client.getInputStream()).readFully(greeting)
                client.getOutputStream().write(byteArrayOf(5, 0))
                client.getOutputStream().flush()
            }
        }.apply { start() }
        try {
            runner!!.start(
                executable = File("/bin/sh"),
                workingDirectory = workDir,
                arguments = listOf("-c", "sleep 5"),
            )
            assertTrue(
                "SOCKS5 listener did not accept a greeting",
                runner!!.awaitListenerReady(
                    host = InetAddress.getLoopbackAddress().hostAddress,
                    port = listener.localPort,
                    timeoutMillis = 1_000,
                ),
            )
        } finally {
            listener.close()
            listenerThread.join(500)
            workDir.deleteRecursively()
        }
    }


    @Test
    fun listenerReadinessTimesOutWhenNoSocketIsListening() {
        runner = AetherProcess()
        val workDir = Files.createTempDirectory("aether-process-test").toFile()
        val unusedPort = ServerSocket(0).use { it.localPort }
        runner!!.start(
            executable = File("/bin/sh"),
            workingDirectory = workDir,
            arguments = listOf("-c", "sleep 5"),
        )
        assertFalse(
            "readiness must time out when no listener appears",
            runner!!.awaitListenerReady(port = unusedPort, timeoutMillis = 100),
        )
        workDir.deleteRecursively()
    }

    @Test
    fun listenerReadinessFailsWhenTheChildExitsBeforeBinding() {
        runner = AetherProcess()
        val workDir = Files.createTempDirectory("aether-process-test").toFile()
        val unusedPort = ServerSocket(0).use { it.localPort }
        runner!!.start(
            executable = File("/bin/sh"),
            workingDirectory = workDir,
            arguments = listOf("-c", "exit 7"),
        )
        assertFalse(
            "readiness must fail when the owned process has exited",
            runner!!.awaitListenerReady(port = unusedPort, timeoutMillis = 1_000),
        )
        workDir.deleteRecursively()
    }

    @Test
    fun allowsRestartAfterUnexpectedChildExit() {
        val exitedOutput = CountDownLatch(1)
        runner = AetherProcess { line ->
            if (line == "aether-test-exiting") exitedOutput.countDown()
        }
        val workDir = Files.createTempDirectory("aether-process-test").toFile()

        runner!!.start(
            executable = File("/bin/sh"),
            workingDirectory = workDir,
            arguments = listOf("-c", "printf 'aether-test-exiting\\n'; exit 7"),
        )

        assertTrue("child did not emit its exit marker", exitedOutput.await(2, TimeUnit.SECONDS))
        val deadline = System.nanoTime() + TimeUnit.SECONDS.toNanos(2)
        while (runner!!.isRunning && System.nanoTime() < deadline) {
            Thread.sleep(10)
        }
        assertFalse("unexpectedly exited child is still reported as running", runner!!.isRunning)

        val restarted = runner!!.start(
            executable = File("/bin/sh"),
            workingDirectory = workDir,
            arguments = listOf("-c", "sleep 5"),
        )
        assertTrue("replacement child was not started", restarted.isAlive)
        runner!!.stop(timeoutMillis = 100)
        workDir.deleteRecursively()
    }
}
