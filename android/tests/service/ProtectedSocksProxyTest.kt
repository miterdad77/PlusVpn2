package com.follow.clash.service.aether

import java.io.DataInputStream
import java.net.InetAddress
import java.net.ServerSocket
import java.net.Socket
import java.util.concurrent.atomic.AtomicInteger
import java.util.concurrent.atomic.AtomicReference
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class ProtectedSocksProxyTest {
    @Test
    fun connectsThroughAuthenticatedLoopbackSocksAndProtectsSocketBeforeConnect() {
        val loopback = InetAddress.getByName("127.0.0.1")
        val target = ServerSocket(0, 1, loopback)
        val serverFailure = AtomicReference<Throwable?>()
        val targetThread = Thread {
            try {
                target.accept().use { accepted ->
                    val payload = ByteArray(5)
                    DataInputStream(accepted.getInputStream()).readFully(payload)
                    accepted.getOutputStream().write(payload)
                    accepted.getOutputStream().flush()
                }
            } catch (error: Throwable) {
                serverFailure.set(error)
            }
        }.apply { start() }

        val protectCalls = AtomicInteger()
        val proxy = ProtectedSocksProxy(
            protectSocket = { socket ->
                assertFalse("protect must run before connect", socket.isConnected)
                protectCalls.incrementAndGet()
                true
            },
            resolveHost = { host ->
                assertEquals("localhost", host)
                arrayOf(loopback)
            },
        )

        try {
            val proxyPort = proxy.start()
            Socket(loopback, proxyPort).use { client ->
                client.soTimeout = 3_000
                val output = client.getOutputStream()
                val input = DataInputStream(client.getInputStream())

                output.write(byteArrayOf(5, 1, 2))
                output.flush()
                assertArrayEquals(byteArrayOf(5, 2), ByteArray(2).also { input.readFully(it) })

                val credentials = proxy.upstreamUrl.substringAfter("://").substringBefore('@')
                val userBytes = credentials.substringBefore(':').toByteArray(Charsets.US_ASCII)
                val passwordBytes = credentials.substringAfter(':').toByteArray(Charsets.US_ASCII)
                output.write(byteArrayOf(1, userBytes.size.toByte()))
                output.write(userBytes)
                output.write(passwordBytes.size)
                output.write(passwordBytes)
                output.flush()
                assertArrayEquals(byteArrayOf(1, 0), ByteArray(2).also { input.readFully(it) })

                val domain = "localhost".toByteArray(Charsets.US_ASCII)
                output.write(byteArrayOf(5, 1, 0, 3, domain.size.toByte()))
                output.write(domain)
                output.write((target.localPort ushr 8) and 0xff)
                output.write(target.localPort and 0xff)
                output.flush()

                val reply = ByteArray(10).also { input.readFully(it) }
                assertEquals("SOCKS CONNECT should succeed", 0, reply[1].toInt())
                output.write("hello".toByteArray(Charsets.US_ASCII))
                output.flush()

                val echoed = ByteArray(5).also { input.readFully(it) }
                assertArrayEquals("hello".toByteArray(Charsets.US_ASCII), echoed)
            }

            targetThread.join(3_000)
            assertFalse("target server did not finish", targetThread.isAlive)
            assertEquals(null, serverFailure.get())
            assertEquals("exactly one outbound socket should be protected", 1, protectCalls.get())
            assertTrue("SOCKS listener must bind to loopback", proxy.port > 0)
            assertTrue("upstream URL must include per-instance credentials", proxy.upstreamUrl.contains('@'))
        } finally {
            proxy.close()
            target.close()
            targetThread.join(500)
        }
    }

    @Test
    fun rejectsWrongCredentialsBeforeOpeningAnOutboundSocket() {
        val protectCalls = AtomicInteger()
        val proxy = ProtectedSocksProxy(
            protectSocket = {
                protectCalls.incrementAndGet()
                true
            },
            resolveHost = InetAddress::getAllByName,
        )
        try {
            val loopback = InetAddress.getByName("127.0.0.1")
            Socket(loopback, proxy.start()).use { client ->
                client.soTimeout = 2_000
                val input = DataInputStream(client.getInputStream())
                val output = client.getOutputStream()
                output.write(byteArrayOf(5, 1, 2))
                output.flush()
                assertArrayEquals(byteArrayOf(5, 2), ByteArray(2).also { input.readFully(it) })
                val wrongUser = "wrong".toByteArray(Charsets.US_ASCII)
                output.write(byteArrayOf(1, wrongUser.size.toByte()))
                output.write(wrongUser)
                output.write(byteArrayOf(1, 0))
                output.flush()
                assertArrayEquals(byteArrayOf(1, 1), ByteArray(2).also { input.readFully(it) })
            }
            assertEquals("invalid credentials must not create outbound sockets", 0, protectCalls.get())
        } finally {
            proxy.close()
        }
    }

    @Test
    fun refusesUdpAssociateBecauseTheBridgeIsTcpOnly() {
        val proxy = ProtectedSocksProxy(
            protectSocket = { true },
            resolveHost = InetAddress::getAllByName,
        )
        try {
            val loopback = InetAddress.getByName("127.0.0.1")
            Socket(loopback, proxy.start()).use { client ->
                client.soTimeout = 2_000
                val input = DataInputStream(client.getInputStream())
                val output = client.getOutputStream()
                output.write(byteArrayOf(5, 1, 2))
                output.flush()
                assertArrayEquals(byteArrayOf(5, 2), ByteArray(2).also { input.readFully(it) })

                val credentials = proxy.upstreamUrl.substringAfter("://").substringBefore('@')
                val userBytes = credentials.substringBefore(':').toByteArray(Charsets.US_ASCII)
                val passwordBytes = credentials.substringAfter(':').toByteArray(Charsets.US_ASCII)
                output.write(byteArrayOf(1, userBytes.size.toByte()))
                output.write(userBytes)
                output.write(passwordBytes.size)
                output.write(passwordBytes)
                output.flush()
                assertArrayEquals(byteArrayOf(1, 0), ByteArray(2).also { input.readFully(it) })

                output.write(byteArrayOf(5, 3, 0, 1, 0, 0, 0, 0, 0, 0))
                output.flush()
                val reply = ByteArray(10).also { input.readFully(it) }
                assertEquals("UDP ASSOCIATE must be explicitly rejected", 7, reply[1].toInt())
            }
        } finally {
            proxy.close()
        }
    }
}
