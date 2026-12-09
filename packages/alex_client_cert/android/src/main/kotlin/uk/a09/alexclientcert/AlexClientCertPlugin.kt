package uk.a09.alexclientcert

import android.app.Activity
import android.content.Context
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.security.KeyChain
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.embedding.engine.plugins.activity.ActivityAware
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import okhttp3.Call
import okhttp3.Headers
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import java.io.InterruptedIOException
import java.net.ConnectException
import java.net.Socket
import java.net.SocketTimeoutException
import java.net.UnknownHostException
import java.security.KeyStore
import java.security.Principal
import java.security.PrivateKey
import java.security.cert.X509Certificate
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import javax.net.ssl.SSLContext
import javax.net.ssl.SSLEngine
import javax.net.ssl.SSLException
import javax.net.ssl.TrustManagerFactory
import javax.net.ssl.X509ExtendedKeyManager
import javax.net.ssl.X509TrustManager

/**
 * alex-hack: client certificates (mTLS) from the Android keychain (see
 * lib/alex_client_cert.dart).
 *
 * The key stays in Android's keystore: the app only ever holds a handle that
 * Android's TLS signs with. Access to an alias is granted once, through the
 * system picker ([choose]), and lasts until the certificate is removed, so
 * requests from the background engines work without an activity.
 */
class AlexClientCertPlugin : FlutterPlugin, ActivityAware, MethodChannel.MethodCallHandler {
    private var context: Context? = null
    private var activity: Activity? = null
    private var channel: MethodChannel? = null
    private val mainHandler = Handler(Looper.getMainLooper())

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        context = binding.applicationContext
        channel = MethodChannel(binding.binaryMessenger, "uk.a09.alexclientcert").also {
            it.setMethodCallHandler(this)
        }
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        channel?.setMethodCallHandler(null)
        channel = null
        context = null
    }

    override fun onAttachedToActivity(binding: ActivityPluginBinding) {
        activity = binding.activity
    }

    override fun onDetachedFromActivityForConfigChanges() {
        activity = null
    }

    override fun onReattachedToActivityForConfigChanges(binding: ActivityPluginBinding) {
        activity = binding.activity
    }

    override fun onDetachedFromActivity() {
        activity = null
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "choose" -> choose(call, result)
            "describe" -> describe(call, result)
            "request" -> request(call, result)
            "cancel" -> {
                call.argument<Number>("id")?.toLong()?.let { calls.remove(it)?.cancel() }
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }

    /**
     * Shows Android's certificate picker (certificates installed under
     * Settings > Security > Encryption & credentials) and answers with the
     * chosen alias, or null if cancelled. Choosing grants this app use of
     * the key.
     */
    private fun choose(call: MethodCall, result: MethodChannel.Result) {
        val act = activity
        if (act == null) {
            result.error("NO_ACTIVITY", "The certificate picker needs the app open", null)
            return
        }
        val url = call.argument<String>("url")
        val uri = url?.let { runCatching { Uri.parse(it) }.getOrNull() }
        KeyChain.choosePrivateKeyAlias(
            act,
            { alias -> mainHandler.post { result.success(alias) } },
            null,
            null,
            uri,
            call.argument<String>("alias"),
        )
    }

    /** Subject, issuer and expiry of [alias]'s certificate, for the settings. */
    private fun describe(call: MethodCall, result: MethodChannel.Result) {
        val ctx = context ?: return result.error("UNAVAILABLE", "Not attached", null)
        val alias = call.argument<String>("alias")
            ?: return result.error("ARGS", "No alias", null)
        executor.execute {
            val answer: Any? = try {
                val cert = KeyChain.getCertificateChain(ctx, alias)?.firstOrNull()
                cert?.let {
                    mapOf(
                        "subject" to it.subjectX500Principal.name,
                        "issuer" to it.issuerX500Principal.name,
                        "notAfterMs" to it.notAfter.time,
                    )
                }
            } catch (e: Exception) {
                null
            }
            mainHandler.post { result.success(answer) }
        }
    }

    /**
     * One HTTP request presenting [alias]'s certificate. Answers with status,
     * headers and body, or an error code the Dart side turns into the
     * matching DioException.
     */
    private fun request(call: MethodCall, result: MethodChannel.Result) {
        val ctx = context ?: return result.error("UNAVAILABLE", "Not attached", null)
        val id = call.argument<Number>("id")?.toLong() ?: 0L
        val alias = call.argument<String>("alias")
            ?: return result.error("ARGS", "No alias", null)
        val url = call.argument<String>("url") ?: return result.error("ARGS", "No url", null)
        val method = (call.argument<String>("method") ?: "GET").uppercase()
        val body = call.argument<ByteArray>("body")
        @Suppress("UNCHECKED_CAST")
        val headers = call.argument<Map<String, List<String>>>("headers") ?: emptyMap()

        val client = try {
            clientFor(ctx, alias).newBuilder()
                .connectTimeout(call.ms("connectTimeoutMs"), TimeUnit.MILLISECONDS)
                .readTimeout(call.ms("receiveTimeoutMs"), TimeUnit.MILLISECONDS)
                .writeTimeout(call.ms("sendTimeoutMs"), TimeUnit.MILLISECONDS)
                .followRedirects(call.argument<Boolean>("followRedirects") ?: true)
                .build()
        } catch (e: Exception) {
            return result.error("SETUP", e.message ?: e.toString(), null)
        }

        val requestBody = when {
            method == "GET" || method == "HEAD" -> null
            body != null -> body.toRequestBody(null)
            method in METHODS_NEEDING_BODY -> ByteArray(0).toRequestBody(null)
            else -> null
        }
        val headerBuilder = Headers.Builder()
        for ((name, values) in headers) {
            // OkHttp sets these itself from the body and the URL.
            if (name.equals("content-length", true) || name.equals("host", true)) continue
            for (value in values) headerBuilder.add(name, value)
        }
        val request = try {
            Request.Builder().url(url).headers(headerBuilder.build()).method(method, requestBody).build()
        } catch (e: Exception) {
            return result.error("ARGS", e.message ?: e.toString(), null)
        }

        val okCall = client.newCall(request)
        calls[id] = okCall
        executor.execute {
            var success: Map<String, Any?>? = null
            var errorCode = ""
            var errorMessage = ""
            try {
                okCall.execute().use { response ->
                    success = mapOf(
                        "status" to response.code,
                        "message" to response.message,
                        "headers" to response.headers.toMultimap(),
                        "body" to (response.body?.bytes() ?: ByteArray(0)),
                        "redirected" to (response.priorResponse != null),
                    )
                }
            } catch (e: Exception) {
                errorCode = errorCode(okCall, e, keyManagers[alias])
                errorMessage = keyManagers[alias]?.failure?.takeIf { errorCode == "KEY" }
                    ?: e.message ?: e.javaClass.simpleName
            } finally {
                calls.remove(id)
            }
            val ok = success
            mainHandler.post {
                if (ok != null) result.success(ok) else result.error(errorCode, errorMessage, null)
            }
        }
    }

    private fun MethodCall.ms(key: String): Long = argument<Number>(key)?.toLong() ?: 0L

    private fun errorCode(call: Call, e: Exception, keyManager: KeyChainKeyManager?): String {
        if (call.isCanceled()) return "CANCELLED"
        if (e is SSLException && keyManager?.failure != null) return "KEY"
        return when (e) {
            is SocketTimeoutException ->
                if (e.message?.contains("connect", ignoreCase = true) == true) "TIMEOUT_CONNECT"
                else "TIMEOUT_RECEIVE"
            is InterruptedIOException -> "TIMEOUT_RECEIVE"
            is UnknownHostException, is ConnectException -> "CONNECTION"
            is SSLException -> "TLS"
            else -> "CONNECTION"
        }
    }

    /**
     * Offers [alias]'s certificate whenever the server asks for one. The key
     * and chain are read from the keychain on the first handshake (not on the
     * main thread, which KeyChain forbids) and kept.
     */
    private class KeyChainKeyManager(
        private val context: Context,
        private val alias: String,
    ) : X509ExtendedKeyManager() {
        @Volatile private var key: PrivateKey? = null
        @Volatile private var chain: Array<X509Certificate>? = null

        /**
         * Why the key couldn't be read on the last attempt (removed from the
         * keychain, or access withdrawn), else null. Not thrown: an exception
         * from a key manager can come out of the handshake as an unrelated
         * TLS error, so it returns nothing and the request reports this.
         */
        @Volatile var failure: String? = null
            private set

        private fun load() {
            if (key != null && chain != null) return
            val k = try {
                KeyChain.getPrivateKey(context, alias)
            } catch (e: Exception) {
                null
            }
            val c = try {
                KeyChain.getCertificateChain(context, alias)
            } catch (e: Exception) {
                null
            }
            if (k == null || c.isNullOrEmpty()) {
                failure = "Client certificate '$alias' isn't available: choose it again in Settings"
                return
            }
            key = k
            chain = c
            failure = null
        }

        override fun chooseClientAlias(
            keyType: Array<out String>?,
            issuers: Array<out Principal>?,
            socket: Socket?,
        ): String = alias

        override fun chooseEngineClientAlias(
            keyType: Array<out String>?,
            issuers: Array<out Principal>?,
            engine: SSLEngine?,
        ): String = alias

        override fun getCertificateChain(alias: String?): Array<X509Certificate>? {
            load()
            return chain
        }

        override fun getPrivateKey(alias: String?): PrivateKey? {
            load()
            return key
        }

        override fun getClientAliases(keyType: String?, issuers: Array<out Principal>?) = arrayOf(alias)
        override fun getServerAliases(keyType: String?, issuers: Array<out Principal>?) = null
        override fun chooseServerAlias(keyType: String?, issuers: Array<out Principal>?, socket: Socket?) = null
    }

    private companion object {
        val executor = Executors.newCachedThreadPool()
        val calls = ConcurrentHashMap<Long, Call>()
        val clients = ConcurrentHashMap<String, OkHttpClient>()
        val keyManagers = ConcurrentHashMap<String, KeyChainKeyManager>()
        val METHODS_NEEDING_BODY = setOf("POST", "PUT", "PATCH")

        /**
         * One client per alias, so connections are reused. Server
         * certificates are checked as Android checks them for this app
         * (its network security config: system and user CAs).
         */
        fun clientFor(context: Context, alias: String): OkHttpClient =
            clients.getOrPut(alias) {
                val tmf = TrustManagerFactory.getInstance(TrustManagerFactory.getDefaultAlgorithm())
                tmf.init(null as KeyStore?)
                val trust = tmf.trustManagers.filterIsInstance<X509TrustManager>().first()
                val ssl = SSLContext.getInstance("TLS")
                val keyManager = KeyChainKeyManager(context.applicationContext, alias)
                keyManagers[alias] = keyManager
                ssl.init(arrayOf(keyManager), arrayOf(trust), null)
                OkHttpClient.Builder()
                    .sslSocketFactory(ssl.socketFactory, trust)
                    .build()
            }
    }
}
