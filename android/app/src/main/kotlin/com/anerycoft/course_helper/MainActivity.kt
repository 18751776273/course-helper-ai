package com.anerycoft.coursehelper

import android.os.Bundle
import android.content.Intent
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import io.flutter.plugin.common.MethodChannel
import java.security.KeyStore
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec
import java.io.File
import android.util.AtomicFile
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugins.GeneratedPluginRegistrant

class MainActivity: FlutterActivity() {
    private var picking: MethodChannel.Result? = null
    private val alias = "course_helper_deepseek"

    private fun deviceKey(): SecretKey {
        val store = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        (store.getKey(alias, null) as? SecretKey)?.let { return it }
        val generator = KeyGenerator.getInstance("AES", "AndroidKeyStore")
        generator.init(KeyGenParameterSpec.Builder(alias,
            KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
            .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
            .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE).build())
        return generator.generateKey()
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (requestCode != 48712) {
            super.onActivityResult(requestCode, resultCode, data)
            return
        }
        val reply = picking ?: return
        picking = null
        val uri = data?.data
        if (resultCode != RESULT_OK || uri == null) {
            reply.success(null)
            return
        }
        Thread {
            try {
                require(uri.scheme == "content")
                val csv = contentResolver.openInputStream(uri)!!.use { stream ->
                    val bytes = ByteArray(1024 * 1024 + 1)
                    var size = 0
                    while (size < bytes.size) {
                        val n = stream.read(bytes, size, bytes.size - size)
                        if (n <= 0) break
                        size += n
                    }
                    require(size < bytes.size)
                    String(bytes, 0, size, Charsets.UTF_8)
                }
                reply.success(csv)
            } catch (_: Exception) { reply.error("csv", "读取课表失败", null) }
        }.start()
    }
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // 同意百度定位 SDK 隐私政策
        try {
            val locationClientClass = Class.forName("com.baidu.location.LocationClient")
            val setAgreePrivacyMethod = locationClientClass.getMethod("setAgreePrivacy", Boolean::class.javaPrimitiveType)
            setAgreePrivacyMethod.invoke(null, true)
        } catch (e: Exception) {
            e.printStackTrace()
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        GeneratedPluginRegistrant.registerWith(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "course_helper/assistant")
            .setMethodCallHandler { call, reply ->
                val file = AtomicFile(File(noBackupFilesDir, "assistant.bin"))
                try {
                    when (call.method) {
                        "pick" -> {
                            if (picking != null) return@setMethodCallHandler reply.error("busy", null, null)
                            picking = reply
                            startActivityForResult(Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                                addCategory(Intent.CATEGORY_OPENABLE)
                                type = "*/*"
                            }, 48712)
                        }
                        "read" -> {
                            if (!file.baseFile.exists()) return@setMethodCallHandler reply.success("")
                            val data = file.readFully()
                            val cipher = Cipher.getInstance("AES/GCM/NoPadding")
                            cipher.init(Cipher.DECRYPT_MODE, deviceKey(), GCMParameterSpec(128, data, 0, 12))
                            reply.success(String(cipher.doFinal(data, 12, data.size - 12), Charsets.UTF_8))
                        }
                        "write" -> {
                            val value = call.arguments as String
                            if (value.isEmpty()) {
                                file.delete()
                            } else {
                                val cipher = Cipher.getInstance("AES/GCM/NoPadding")
                                cipher.init(Cipher.ENCRYPT_MODE, deviceKey())
                                val encrypted = cipher.iv + cipher.doFinal(value.toByteArray())
                                val out = file.startWrite()
                                try {
                                    out.write(encrypted)
                                    file.finishWrite(out)
                                } catch (e: Exception) {
                                    file.failWrite(out)
                                    throw e
                                }
                            }
                            reply.success(null)
                        }
                        else -> reply.notImplemented()
                    }
                } catch (_: Exception) {
                    if (call.method == "pick") picking = null
                    reply.error("storage", "无法访问本机存储", null)
                }
            }
    }
}
