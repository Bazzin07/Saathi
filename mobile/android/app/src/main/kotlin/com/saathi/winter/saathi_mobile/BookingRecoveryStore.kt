package com.saathi.winter.saathi_mobile

import android.util.AtomicFile
import io.flutter.plugin.common.MethodCall
import java.io.File
import java.io.FileNotFoundException
import java.io.FileOutputStream

/** One opaque provider-ledger operation handle. No profile, quote or chat data. */
internal class BookingRecoveryStore(directory: File) {
    private val file = AtomicFile(File(directory, "booking-recovery"))

    fun read(): Map<String, String>? {
        val lines = try {
            file.readFully().also { check(it.size == 101) }.decodeToString().split('\n')
        } catch (_: FileNotFoundException) {
            if (file.baseFile.exists()) error("Cannot read booking recovery")
            return null
        }
        check(lines.size == 2)
        return checked(lines[0], lines[1])
    }

    fun reserve(call: MethodCall): Boolean {
        val next = operation(call)
        if (read() != null) return false
        var stream: FileOutputStream? = null
        try {
            stream = file.startWrite()
            stream.write("${next["id"]}\n${next["scope"]}".encodeToByteArray())
            stream.fd.sync()
            file.finishWrite(stream)
            return true
        } catch (error: Exception) {
            stream?.let(file::failWrite)
            throw error
        }
    }

    fun clear(call: MethodCall) {
        if (read() == operation(call)) {
            file.delete()
            check(!file.baseFile.exists())
        }
    }

    private fun operation(call: MethodCall): Map<String, String> =
        checked(call.argument<String>("id"), call.argument<String>("scope"))

    private fun checked(id: String?, scope: String?): Map<String, String> {
        require(id != null && id.matches(UUID) && scope != null && scope.matches(SCOPE))
        return mapOf("id" to id, "scope" to scope)
    }

    companion object {
        private val UUID = Regex("[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}")
        private val SCOPE = Regex("[0-9a-f]{64}")
    }
}
