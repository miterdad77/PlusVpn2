package com.follow.clash.service.aether

import java.io.DataInputStream
import java.io.IOException
import java.io.InputStream
import java.io.OutputStream
import java.net.InetAddress
import java.net.InetSocketAddress
import java.net.ServerSocket
import java.net.Socket
import java.net.SocketException
import java.security.MessageDigest
import java.security.SecureRandom
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicBoolean

/**
 * A loopback-only SOCKS5 CONNECT bridge whose outbound TCP sockets are excluded from Android's
 * VPN before connect(). Aether can use it as --upstream while the existing VpnService owns TUN.
 *
 * UDP ASSOCIATE is deliberately not implemented. Pair this bridge with Aether's --masque --h2
 * mode, which carries its outer connection over TCP.
 */
internal class ProtectedSocksProxy(
    private val protectSocket: (Socket) -> Boolean,
    private val resolveHost: (String) -> Array<InetAddress> = InetAddress::getAllByName,
    private val onFailure: (Throwable) -> Unit = {},
) : AutoCloseable {
    private val running = AtomicBoolean(false)
    private val closed = AtomicBoolean(false)
    private val username = randomCredential()
    private val password = randomCredential()
    private val activeSockets = ConcurrentHashMap.newKeySet<Socket>()
    private val workers: ExecutorService = Executors.newCachedThreadPool { task ->
        Thread(task, "aether-protected-socks-worker").apply { isDaemon = true }
    }
    @Volatile
    private var server: ServerSocket? = null
    private var acceptThread: Thread? = null

    val port: Int
        get() = server?.localPort ?: 0

    /** Credentials are random per instance so other local apps cannot use this bypass proxy. */
    val upstreamUrl: String
        get() {
            check(port != 0) { "protected SOCKS proxy is not running" }
            return "socks5h://$username:$password@127.0.0.1:$port"
        }

    @Synchronized
    fun start(): Int {
        check(!closed.get()) { "protected SOCKS proxy is closed" }
        check(!running.get()) { "protected SOCKS proxy is already running" }
        val listener = ServerSocket().apply {
            reuseAddress = false
            bind(InetSocketAddress(InetAddress.getByName("127.0.0.1"), 0), 32)
        }
        server = listener
        running.set(true)
        acceptThread = Thread({ acceptLoop(listener) }, "aether-protected-socks-accept").apply {
            isDaemon = true
            start()
        }
        return listener.localPort
    }

    private fun acceptLoop(listener: ServerSocket) {
        while (running.get()) {
            try {
                val client = listener.accept()
                if (!registerActive(client)) {
                    client.close()
                    continue
                }
                workers.execute {
                    try {
                        handle(client)
                    } catch (error: Throwable) {
                        if (running.get()) onFailure(error)
                    } finally {
                        activeSockets.remove(client)
                        runCatching { client.close() }
                    }
                }
            } catch (_: SocketException) {
                if (running.get()) onFailure(IOException("SOCKS listener stopped unexpectedly"))
                return
            } catch (error: IOException) {
                if (running.get()) onFailure(error)
                return
            }
        }
    }

    private fun handle(client: Socket) {
        client.use { socket ->
            socket.soTimeout = HANDSHAKE_TIMEOUT_MS
            val input = DataInputStream(socket.getInputStream())
            val output = socket.getOutputStream()

            if (input.readUnsignedByte() != SOCKS_VERSION) return
            val methodCount = input.readUnsignedByte()
            val methods = ByteArray(methodCount)
            input.readFully(methods)
            if (methods.none { (it.toInt() and 0xff) == USER_PASSWORD }) {
                output.write(byteArrayOf(SOCKS_VERSION.toByte(), NO_ACCEPTABLE_METHOD.toByte()))
                return
            }
            output.write(byteArrayOf(SOCKS_VERSION.toByte(), USER_PASSWORD.toByte()))

            if (input.readUnsignedByte() != AUTH_VERSION) return
            val userLength = input.readUnsignedByte()
            val suppliedUser = ByteArray(userLength).also { input.readFully(it) }
            val passwordLength = input.readUnsignedByte()
            val suppliedPassword = ByteArray(passwordLength).also { input.readFully(it) }
            val userMatches = MessageDigest.isEqual(suppliedUser, username.toByteArray(Charsets.US_ASCII))
            val passwordMatches = MessageDigest.isEqual(
                suppliedPassword,
                password.toByteArray(Charsets.US_ASCII),
            )
            if (!userMatches || !passwordMatches) {
                output.write(byteArrayOf(AUTH_VERSION.toByte(), AUTH_FAILED.toByte()))
                return
            }
            output.write(byteArrayOf(AUTH_VERSION.toByte(), AUTH_SUCCEEDED.toByte()))

            if (input.readUnsignedByte() != SOCKS_VERSION) return
            val command = input.readUnsignedByte()
            input.readUnsignedByte() // Reserved.
            val addressType = input.readUnsignedByte()
            val host = when (addressType) {
                IPV4 -> InetAddress.getByAddress(ByteArray(4).also { input.readFully(it) }).hostAddress
                IPV6 -> InetAddress.getByAddress(ByteArray(16).also { input.readFully(it) }).hostAddress
                DOMAIN -> {
                    val length = input.readUnsignedByte()
                    require(length > 0) { "SOCKS domain name is empty" }
                    ByteArray(length).also { input.readFully(it) }.toString(Charsets.US_ASCII)
                }
                else -> {
                    writeReply(output, ADDRESS_TYPE_NOT_SUPPORTED)
                    return
                }
            }
            val destinationPort = input.readUnsignedShort()
            if (command != CONNECT) {
                writeReply(output, COMMAND_NOT_SUPPORTED)
                return
            }

            val remote = connectProtected(host, destinationPort)
            if (remote == null) {
                writeReply(output, HOST_UNREACHABLE)
                return
            }

            remote.use { upstream ->
                activeSockets.add(upstream)
                try {
                    socket.soTimeout = 0
                    writeReply(output, SUCCEEDED)
                    relay(socket, upstream)
                } finally {
                    activeSockets.remove(upstream)
                }
            }
        }
    }

    private fun connectProtected(host: String, destinationPort: Int): Socket? {
        val addresses = runCatching {
            host.toIpAddress()?.let { arrayOf(it) } ?: resolveHost(host)
        }.getOrElse {
            onFailure(it)
            return null
        }
        var lastFailure: IOException? = null
        for (address in addresses) {
            val candidate = Socket()
            try {
                // protect() must run before connect(), while the socket is still unconnected.
                if (!protectSocket(candidate)) {
                    throw IOException("VpnService.protect() rejected the outbound socket")
                }
                candidate.tcpNoDelay = true
                candidate.connect(InetSocketAddress(address, destinationPort), CONNECT_TIMEOUT_MS)
                if (!registerActive(candidate)) {
                    candidate.close()
                    return null
                }
                return candidate
            } catch (error: IOException) {
                lastFailure = error
                runCatching { candidate.close() }
            }
        }
        lastFailure?.let(onFailure)
        return null
    }

    private fun relay(client: Socket, remote: Socket) {
        val clientToRemote = Thread({
            copyAndHalfClose(client.getInputStream(), remote.getOutputStream(), remote)
        }, "aether-socks-client-to-remote").apply { isDaemon = true }
        val remoteToClient = Thread({
            copyAndHalfClose(remote.getInputStream(), client.getOutputStream(), client)
        }, "aether-socks-remote-to-client").apply { isDaemon = true }

        clientToRemote.start()
        remoteToClient.start()
        try {
            clientToRemote.join()
            remoteToClient.join()
        } catch (_: InterruptedException) {
            Thread.currentThread().interrupt()
        }
    }

    private fun copyAndHalfClose(input: InputStream, output: OutputStream, destination: Socket) {
        try {
            val buffer = ByteArray(COPY_BUFFER_SIZE)
            while (true) {
                val count = input.read(buffer)
                if (count < 0) break
                output.write(buffer, 0, count)
                output.flush()
            }
        } catch (_: IOException) {
            // The peer closed or reset the stream.
        } finally {
            runCatching { destination.shutdownOutput() }
        }
    }

    private fun writeReply(output: OutputStream, reply: Int) {
        output.write(
            byteArrayOf(
                SOCKS_VERSION.toByte(),
                reply.toByte(),
                0,
                IPV4.toByte(),
                0, 0, 0, 0,
                0, 0,
            ),
        )
        output.flush()
    }

    @Synchronized
    override fun close() {
        if (!closed.compareAndSet(false, true)) return
        running.set(false)
        runCatching { server?.close() }
        server = null
        activeSockets.toList().forEach { socket -> runCatching { socket.close() } }
        activeSockets.clear()
        workers.shutdownNow()
        try {
            acceptThread?.join(500)
        } catch (_: InterruptedException) {
            Thread.currentThread().interrupt()
        }
        acceptThread = null
    }

    private fun registerActive(socket: Socket): Boolean {
        if (!running.get()) return false
        activeSockets.add(socket)
        if (!running.get()) {
            activeSockets.remove(socket)
            runCatching { socket.close() }
            return false
        }
        return true
    }

    private fun String.toIpAddress(): InetAddress? {
        val ipv4 = split('.')
        if (ipv4.size == 4) {
            val octets = ipv4.map { it.toIntOrNull()?.takeIf { value -> value in 0..255 } ?: return null }
            return InetAddress.getByAddress(octets.map { it.toByte() }.toByteArray())
        }
        // A colon makes this an IPv6 literal; getByName does not perform hostname DNS in this case.
        return if (contains(':')) runCatching { InetAddress.getByName(this) }.getOrNull() else null
    }

    private fun randomCredential(): String {
        val bytes = ByteArray(24)
        SecureRandom().nextBytes(bytes)
        return bytes.joinToString("") { "%02x".format(it) }
    }

    private companion object {
        const val SOCKS_VERSION = 5
        const val USER_PASSWORD = 2
        const val AUTH_VERSION = 1
        const val AUTH_FAILED = 1
        const val AUTH_SUCCEEDED = 0
        const val NO_ACCEPTABLE_METHOD = 0xff
        const val CONNECT = 1
        const val IPV4 = 1
        const val DOMAIN = 3
        const val IPV6 = 4
        const val SUCCEEDED = 0
        const val HOST_UNREACHABLE = 4
        const val COMMAND_NOT_SUPPORTED = 7
        const val ADDRESS_TYPE_NOT_SUPPORTED = 8
        const val HANDSHAKE_TIMEOUT_MS = 10_000
        const val CONNECT_TIMEOUT_MS = 10_000
        const val COPY_BUFFER_SIZE = 8 * 1024
    }
}
