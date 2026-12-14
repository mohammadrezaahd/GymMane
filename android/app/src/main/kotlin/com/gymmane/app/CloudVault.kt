package com.gymmane.app

import android.content.Context
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import io.flutter.plugin.common.MethodChannel
import java.security.KeyStore
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

/** Account credentials and sync baseline encrypted with a non-exportable
 * Android Keystore key. Never log the plaintext or platform exception details. */
object CloudVault {
    const val CHANNEL = "coahos/cloud_vault"
    private const val ALIAS = "coahos.cloud.binding.v1"
    private const val FIELD = "encrypted_binding"
    private const val AAD = "coahos-cloud-binding-v1"

    private fun key(create: Boolean): SecretKey {
        val ks = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        val existing = ks.getKey(ALIAS, null) as? SecretKey
        if (existing != null) return existing
        check(create) { "Vault key unavailable" }
        return KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore").apply {
            init(KeyGenParameterSpec.Builder(ALIAS,
                KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                .setKeySize(256)
                .build())
        }.generateKey()
    }

    private fun encode(bytes: ByteArray) = Base64.encodeToString(bytes, Base64.NO_WRAP)
    private fun decode(text: String) = Base64.decode(text, Base64.NO_WRAP)

    fun attach(context: Context, channel: MethodChannel) {
        val prefs = context.getSharedPreferences("coahos_cloud_vault", Context.MODE_PRIVATE)
        channel.setMethodCallHandler { call, result ->
            try {
                when (call.method) {
                    "read" -> {
                        val record = prefs.getString(FIELD, null)
                        if (record == null) {
                            result.success(null)
                        } else {
                            val parts = record.split('.', limit = 2)
                            check(parts.size == 2 && record.length <= 8192)
                            val iv = decode(parts[0])
                            check(iv.size == 12)
                            val cipher = Cipher.getInstance("AES/GCM/NoPadding")
                            cipher.init(Cipher.DECRYPT_MODE, key(false), GCMParameterSpec(128, iv))
                            cipher.updateAAD(AAD.toByteArray(Charsets.UTF_8))
                            result.success(cipher.doFinal(decode(parts[1])).toString(Charsets.UTF_8))
                        }
                    }
                    "write" -> {
                        val value = call.argument<String>("value") ?: error("Missing binding")
                        check(value.length in 1..4096)
                        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
                        cipher.init(Cipher.ENCRYPT_MODE, key(true))
                        cipher.updateAAD(AAD.toByteArray(Charsets.UTF_8))
                        val record = encode(cipher.iv) + "." +
                            encode(cipher.doFinal(value.toByteArray(Charsets.UTF_8)))
                        check(prefs.edit().putString(FIELD, record).commit())
                        result.success(null)
                    }
                    "clear" -> {
                        check(prefs.edit().remove(FIELD).commit())
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            } catch (_: Exception) {
                result.error("cloud-vault", "Secure account storage is unavailable.", null)
            }
        }
    }
}
