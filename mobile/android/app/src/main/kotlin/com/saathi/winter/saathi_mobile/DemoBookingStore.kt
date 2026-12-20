package com.saathi.winter.saathi_mobile

import android.content.ContentValues
import android.content.Context
import android.database.sqlite.SQLiteDatabase
import java.io.File

/** Private storage for exactly one fictional owner and provider. */
internal class DemoBookingStore(context: Context) {
    companion object {
        val lock = Any()
    }

    private val database = File(context.noBackupFilesDir, "saathi-demo-booking.sqlite3")

    private fun open() = SQLiteDatabase.openOrCreateDatabase(database, null).also { db ->
        try {
            db.execSQL(
                "CREATE TABLE IF NOT EXISTS demo_booking (" +
                    "owner TEXT PRIMARY KEY CHECK (owner = 'demo-owner'), " +
                    "snapshot TEXT NOT NULL CHECK (length(snapshot) BETWEEN 1 AND 4096))"
            )
        } catch (error: RuntimeException) {
            db.close()
            throw error
        }
    }

    private fun read(db: SQLiteDatabase): String? = db.query(
        "demo_booking", arrayOf("snapshot"), "owner = ?", arrayOf("demo-owner"),
        null, null, null,
    ).use { cursor -> if (cursor.moveToFirst()) cursor.getString(0) else null }

    fun read(): String? = synchronized(lock) { open().use { read(it) } }

    fun replace(expected: String?, updated: String): Boolean = synchronized(lock) {
        open().use { db ->
            db.beginTransaction()
            try {
                if (read(db) != expected) return@use false
                val values = ContentValues().apply {
                    put("owner", "demo-owner")
                    put("snapshot", updated)
                }
                db.insertWithOnConflict("demo_booking", null, values, SQLiteDatabase.CONFLICT_REPLACE)
                    .also { check(it != -1L) }
                db.setTransactionSuccessful()
                true
            } finally {
                db.endTransaction()
            }
        }
    }
}
