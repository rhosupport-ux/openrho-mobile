package ai.opencode.server

import java.io.InputStream
import java.io.OutputStream
import java.net.InetAddress
import java.net.Socket
import java.net.SocketAddress
import java.nio.channels.SocketChannel
import java.security.KeyStore
import javax.net.ssl.HandshakeCompletedListener
import javax.net.ssl.SSLParameters
import javax.net.ssl.SSLSession
import javax.net.ssl.SSLSocket
import javax.net.ssl.SSLSocketFactory
import javax.net.ssl.TrustManagerFactory
import javax.net.ssl.X509TrustManager
import okhttp3.OkHttpClient

/**
 * Our relay passes a phone to its computer only when the connection says [NAME] as its protocol, and nothing beside it.
 * A browser cannot say it, so no page can ever be opened there. OkHttp refuses names it does not know, so the greeting is
 * put on the socket underneath it, for the relay's names only; what is spoken inside is ordinary HTTP/1.1.
 */
object RelayGreeting {
    const val NAME = "rho/1"
    private const val DOMAIN = ".pair.sunsponge.tech"

    fun covers(host: String?) = host != null && host.trimEnd('.').endsWith(DOMAIN, ignoreCase = true)

    fun OkHttpClient.Builder.greetingTheRelay(): OkHttpClient.Builder {
        val trust = TrustManagerFactory.getInstance(TrustManagerFactory.getDefaultAlgorithm()).run {
            init(null as KeyStore?)
            trustManagers.filterIsInstance<X509TrustManager>().single()
        }
        return sslSocketFactory(Factory(SSLSocketFactory.getDefault() as SSLSocketFactory), trust)
    }

    private class Factory(private val real: SSLSocketFactory) : SSLSocketFactory() {
        private fun Socket.greeting(host: String?): Socket = if (covers(host)) Greeting(this as SSLSocket) else this

        // The one OkHttp uses: TLS over a connected socket, with the name it is for.
        override fun createSocket(s: Socket?, host: String?, port: Int, autoClose: Boolean): Socket =
            real.createSocket(s, host, port, autoClose).greeting(host)
        override fun createSocket(): Socket = real.createSocket()
        override fun createSocket(host: String?, port: Int): Socket = real.createSocket(host, port).greeting(host)
        override fun createSocket(host: String?, port: Int, localHost: InetAddress?, localPort: Int): Socket =
            real.createSocket(host, port, localHost, localPort).greeting(host)
        override fun createSocket(host: InetAddress?, port: Int): Socket = real.createSocket(host, port)
        override fun createSocket(address: InetAddress?, port: Int, localAddress: InetAddress?, localPort: Int): Socket =
            real.createSocket(address, port, localAddress, localPort)
        override fun getDefaultCipherSuites(): Array<String> = real.defaultCipherSuites
        override fun getSupportedCipherSuites(): Array<String> = real.supportedCipherSuites
    }

    /** The real socket, except that it always greets with [NAME]. OkHttp does not know this class, so it asks no protocol of it. */
    private class Greeting(private val s: SSLSocket) : SSLSocket() {
        private fun greet() {
            s.sslParameters = s.sslParameters.apply { applicationProtocols = arrayOf(NAME) }
        }

        override fun startHandshake() {
            greet()
            s.startHandshake()
        }
        override fun getApplicationProtocol(): String? = s.applicationProtocol
        override fun getHandshakeApplicationProtocol(): String? = s.handshakeApplicationProtocol
        override fun getSupportedCipherSuites(): Array<String> = s.supportedCipherSuites
        override fun getEnabledCipherSuites(): Array<String> = s.enabledCipherSuites
        override fun setEnabledCipherSuites(suites: Array<String>?) { s.enabledCipherSuites = suites }
        override fun getSupportedProtocols(): Array<String> = s.supportedProtocols
        override fun getEnabledProtocols(): Array<String> = s.enabledProtocols
        override fun setEnabledProtocols(protocols: Array<String>?) { s.enabledProtocols = protocols }
        override fun getSession(): SSLSession = s.session
        override fun getHandshakeSession(): SSLSession? = s.handshakeSession
        override fun addHandshakeCompletedListener(l: HandshakeCompletedListener?) = s.addHandshakeCompletedListener(l)
        override fun removeHandshakeCompletedListener(l: HandshakeCompletedListener?) = s.removeHandshakeCompletedListener(l)
        override fun setUseClientMode(mode: Boolean) { s.useClientMode = mode }
        override fun getUseClientMode() = s.useClientMode
        override fun setNeedClientAuth(need: Boolean) { s.needClientAuth = need }
        override fun getNeedClientAuth() = s.needClientAuth
        override fun setWantClientAuth(want: Boolean) { s.wantClientAuth = want }
        override fun getWantClientAuth() = s.wantClientAuth
        override fun setEnableSessionCreation(flag: Boolean) { s.enableSessionCreation = flag }
        override fun getEnableSessionCreation() = s.enableSessionCreation
        override fun getSSLParameters(): SSLParameters = s.sslParameters
        override fun setSSLParameters(p: SSLParameters?) { s.sslParameters = p }

        override fun connect(endpoint: SocketAddress?) = s.connect(endpoint)
        override fun connect(endpoint: SocketAddress?, timeout: Int) = s.connect(endpoint, timeout)
        override fun bind(point: SocketAddress?) = s.bind(point)
        override fun getInputStream(): InputStream = s.inputStream
        override fun getOutputStream(): OutputStream = s.outputStream
        override fun close() = s.close()
        override fun shutdownInput() = s.shutdownInput()
        override fun shutdownOutput() = s.shutdownOutput()
        override fun isConnected() = s.isConnected
        override fun isBound() = s.isBound
        override fun isClosed() = s.isClosed
        override fun isInputShutdown() = s.isInputShutdown
        override fun isOutputShutdown() = s.isOutputShutdown
        override fun getInetAddress(): InetAddress? = s.inetAddress
        override fun getLocalAddress(): InetAddress? = s.localAddress
        override fun getPort() = s.port
        override fun getLocalPort() = s.localPort
        override fun getRemoteSocketAddress(): SocketAddress? = s.remoteSocketAddress
        override fun getLocalSocketAddress(): SocketAddress? = s.localSocketAddress
        override fun getChannel(): SocketChannel? = s.channel
        override fun setTcpNoDelay(on: Boolean) { s.tcpNoDelay = on }
        override fun getTcpNoDelay() = s.tcpNoDelay
        override fun setSoLinger(on: Boolean, linger: Int) = s.setSoLinger(on, linger)
        override fun getSoLinger() = s.soLinger
        override fun sendUrgentData(data: Int) = s.sendUrgentData(data)
        override fun setSoTimeout(timeout: Int) { s.soTimeout = timeout }
        override fun getSoTimeout() = s.soTimeout
        override fun setSendBufferSize(size: Int) { s.sendBufferSize = size }
        override fun getSendBufferSize() = s.sendBufferSize
        override fun setReceiveBufferSize(size: Int) { s.receiveBufferSize = size }
        override fun getReceiveBufferSize() = s.receiveBufferSize
        override fun setKeepAlive(on: Boolean) { s.keepAlive = on }
        override fun getKeepAlive() = s.keepAlive
        override fun setTrafficClass(tc: Int) { s.trafficClass = tc }
        override fun getTrafficClass() = s.trafficClass
        override fun setReuseAddress(on: Boolean) { s.reuseAddress = on }
        override fun getReuseAddress() = s.reuseAddress
        override fun toString() = "$NAME over $s"
    }
}
