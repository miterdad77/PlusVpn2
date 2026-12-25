package com.follow.clash.service.aether

import java.io.File
import java.nio.file.Files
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
}
