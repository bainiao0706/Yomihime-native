package xyz.nulldev.androidcompat.io.sharedprefs

/*
 * Copyright (C) Contributors to the Suwayomi project
 *
 * This Source Code Form is subject to the terms of the Mozilla Public
 * License, v. 2.0. If a copy of the MPL was not distributed with this
 * file, You can obtain one at https://mozilla.org/MPL/2.0/. */

import android.content.SharedPreferences
import com.russhwolf.settings.ExperimentalSettingsApi
import com.russhwolf.settings.PropertiesSettings
import com.russhwolf.settings.serialization.decodeValue
import com.russhwolf.settings.serialization.decodeValueOrNull
import com.russhwolf.settings.serialization.encodeValue
import io.github.oshai.kotlinlogging.KotlinLogging
import kotlinx.coroutines.DelicateCoroutinesApi
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.GlobalScope
import kotlinx.coroutines.launch
import kotlinx.serialization.ExperimentalSerializationApi
import kotlinx.serialization.SerializationException
import kotlinx.serialization.builtins.SetSerializer
import kotlinx.serialization.builtins.serializer
import xyz.nulldev.androidcompat.util.SafePath
import xyz.nulldev.ts.config.ApplicationRootDir
import java.io.ByteArrayOutputStream
import java.lang.ref.WeakReference
import java.nio.ByteBuffer
import java.nio.channels.FileChannel
import java.nio.file.AtomicMoveNotSupportedException
import java.nio.file.Files
import java.nio.file.StandardCopyOption
import java.nio.file.StandardOpenOption
import java.util.Properties
import java.util.concurrent.CopyOnWriteArrayList
import kotlin.concurrent.atomics.AtomicBoolean
import kotlin.concurrent.atomics.ExperimentalAtomicApi
import kotlin.io.path.Path
import kotlin.io.path.createParentDirectories
import kotlin.io.path.deleteIfExists
import kotlin.io.path.exists
import kotlin.io.path.inputStream
import kotlin.io.path.name

@OptIn(ExperimentalSerializationApi::class, ExperimentalSettingsApi::class)
class JavaSharedPreferences(
    private val key: String,
) : SharedPreferences {
    companion object {
        private val logger = KotlinLogging.logger {}
    }

    sealed class Action {
        data class Add(
            val key: String,
            val value: Any,
        ) : Action()

        data class Remove(
            val key: String,
        ) : Action()

        data object Clear : Action()
    }

    private val file =
        Path(
            ApplicationRootDir,
            "settings",
            "${SafePath.buildValidFilename(key)}.xml",
        )
    private val properties =
        Properties().also { properties ->
            try {
                if (file.exists()) {
                    file.inputStream().use { properties.loadFromXML(it) }
                }
            } catch (e: Exception) {
                logger.error(e) { "Error loading settings from $key" }
            }
        }
    private val preferences = PropertiesSettings(properties)

    private val listeners = CopyOnWriteArrayList<WeakReference<SharedPreferences.OnSharedPreferenceChangeListener>>()

    // TODO: 2021-05-29 Need to find a way to get this working with all pref types
    override fun getAll(): MutableMap<String, *> =
        synchronized(properties) {
            preferences.keys.associateWith { preferences.getStringOrNull(it) }.toMutableMap()
        }

    override fun getString(
        key: String,
        defValue: String?,
    ): String? =
        synchronized(properties) {
            if (defValue != null) {
                preferences.getString(key, defValue)
            } else {
                preferences.getStringOrNull(key)
            }
        }

    override fun getStringSet(
        key: String,
        defValues: Set<String>?,
    ): Set<String>? =
        synchronized(properties) {
            try {
                if (defValues != null) {
                    preferences.decodeValue(SetSerializer(String.serializer()), key, defValues)
                } else {
                    preferences.decodeValueOrNull(SetSerializer(String.serializer()), key)
                }
            } catch (_: SerializationException) {
                throw ClassCastException("$key was not a StringSet")
            }
        }

    override fun getInt(
        key: String,
        defValue: Int,
    ): Int = synchronized(properties) { preferences.getInt(key, defValue) }

    override fun getLong(
        key: String,
        defValue: Long,
    ): Long = synchronized(properties) { preferences.getLong(key, defValue) }

    override fun getFloat(
        key: String,
        defValue: Float,
    ): Float = synchronized(properties) { preferences.getFloat(key, defValue) }

    override fun getBoolean(
        key: String,
        defValue: Boolean,
    ): Boolean = synchronized(properties) { preferences.getBoolean(key, defValue) }

    override fun contains(key: String): Boolean =
        synchronized(properties) {
            key in preferences.keys || "$key.size" in preferences.keys
        }

    private fun notify(key: String) {
        val stale = mutableListOf<WeakReference<SharedPreferences.OnSharedPreferenceChangeListener>>()
        for (ref in listeners) {
            val listener = ref.get()
            if (listener == null) {
                stale.add(ref)
            } else {
                listener.onSharedPreferenceChanged(this, key)
            }
        }
        if (stale.isNotEmpty()) {
            listeners.removeAll(stale.toSet())
        }
    }

    private fun isStringSetSubKey(
        baseKey: String,
        candidateKey: String,
    ): Boolean {
        val prefix = "$baseKey."
        if (!candidateKey.startsWith(prefix)) return false
        val suffix = candidateKey.substring(prefix.length)
        return suffix == "size" || (suffix.isNotEmpty() && suffix.all { it in '0'..'9' })
    }

    private fun removeStringSetSubKeys(baseKey: String) {
        preferences.keys.toList().forEach { key ->
            if (isStringSetSubKey(baseKey, key)) {
                preferences.remove(key)
            }
        }
    }

    private fun saveAction(
        action: Action,
        notifiedKeys: MutableList<String>,
        shouldNotify: Boolean = true,
    ) {
        when (action) {
            is Action.Add -> {
                when (val value = action.value) {
                    is Set<*> -> {
                        saveAction(Action.Remove(action.key), notifiedKeys, shouldNotify = false)
                        @Suppress("UNCHECKED_CAST")
                        preferences.encodeValue(SetSerializer(String.serializer()), action.key, value as Set<String>)
                    }

                    is String -> {
                        removeStringSetSubKeys(action.key)
                        preferences.putString(action.key, value)
                    }

                    is Int -> {
                        removeStringSetSubKeys(action.key)
                        preferences.putInt(action.key, value)
                    }

                    is Long -> {
                        removeStringSetSubKeys(action.key)
                        preferences.putLong(action.key, value)
                    }

                    is Float -> {
                        removeStringSetSubKeys(action.key)
                        preferences.putFloat(action.key, value)
                    }

                    is Double -> {
                        removeStringSetSubKeys(action.key)
                        preferences.putDouble(action.key, value)
                    }

                    is Boolean -> {
                        removeStringSetSubKeys(action.key)
                        preferences.putBoolean(action.key, value)
                    }
                }

                if (shouldNotify) notifiedKeys.add(action.key)
            }

            is Action.Remove -> {
                preferences.remove(action.key)
                /*
                 Set<String> are stored like
                 key.0 = value1
                 key.1 = value2
                 key.size = 2
                 */
                preferences.keys.toList().forEach { key ->
                    if (isStringSetSubKey(action.key, key)) {
                        preferences.remove(key)
                    }
                }

                if (shouldNotify) notifiedKeys.add(action.key)
            }

            Action.Clear -> {
                val keys = preferences.keys.toList()

                preferences.clear()

                keys.forEach { key ->
                    notifiedKeys.add(key)

                    val isSetKey = key.endsWith(".size")
                    if (isSetKey) {
                        notifiedKeys.add(key.removeSuffix(".size"))
                    }
                }
            }
        }
    }

    private fun saveActions(actions: List<Action>) {
        val notifiedKeys = mutableListOf<String>()
        synchronized(properties) {
            actions.forEach { saveAction(it, notifiedKeys) }
        }
        notifiedKeys.forEach(::notify)
    }

    private fun getSnapshot(): Properties =
        synchronized(properties) {
            Properties().apply { putAll(properties) }
        }

    @OptIn(ExperimentalAtomicApi::class)
    private var dirty = AtomicBoolean(false)

    @OptIn(ExperimentalAtomicApi::class)
    private var pendingAsyncSave = AtomicBoolean(false)

    private fun saveCurrentSnapshot(): Boolean =
        synchronized(file) {
            var tempFile: java.nio.file.Path? = null
            try {
                val snapshot = getSnapshot()
                if (snapshot.isEmpty) {
                    file.deleteIfExists()
                } else {
                    file.createParentDirectories()

                    val xmlBytes =
                        ByteArrayOutputStream().use { out ->
                            snapshot.storeToXML(out, null)
                            out.toByteArray()
                        }

                    tempFile = Files.createTempFile(file.parent, "${file.name}.", ".tmp")
                    FileChannel.open(
                        tempFile,
                        StandardOpenOption.WRITE,
                        StandardOpenOption.TRUNCATE_EXISTING,
                    ).use { channel ->
                        val buf = ByteBuffer.wrap(xmlBytes)
                        while (buf.hasRemaining()) {
                            channel.write(buf)
                        }
                        channel.force(true)
                    }

                    try {
                        Files.move(
                            tempFile,
                            file,
                            StandardCopyOption.REPLACE_EXISTING,
                            StandardCopyOption.ATOMIC_MOVE,
                        )
                    } catch (_: AtomicMoveNotSupportedException) {
                        Files.move(
                            tempFile,
                            file,
                            StandardCopyOption.REPLACE_EXISTING,
                        )
                    }
                    tempFile = null
                }

                return true
            } catch (e: Exception) {
                logger.error(e) { "Error saving settings $key" }
                return false
            } finally {
                if (tempFile != null) {
                    runCatching { Files.deleteIfExists(tempFile) }
                }
            }
        }

    private fun save(actions: List<Action>): Boolean {
        saveActions(actions)
        return saveCurrentSnapshot()
    }

    private fun save(): Boolean = saveCurrentSnapshot()

    @OptIn(DelicateCoroutinesApi::class, ExperimentalAtomicApi::class)
    private fun startAsyncSaver() {
        if (!pendingAsyncSave.compareAndSet(false, true)) {
            return
        }

        GlobalScope.launch(Dispatchers.IO) {
            while (true) {
                dirty.store(false)

                saveCurrentSnapshot()

                if (!dirty.load()) {
                    pendingAsyncSave.store(false)

                    if (dirty.load() && pendingAsyncSave.compareAndSet(false, true)) {
                        continue
                    }

                    break
                }
            }
        }
    }

    @OptIn(ExperimentalAtomicApi::class)
    private fun saveAsync(actions: List<Action>) {
        saveActions(actions)

        dirty.store(true)

        startAsyncSaver()
    }

    override fun edit(): SharedPreferences.Editor = Editor(::save, ::saveAsync)

    class Editor(
        private val save: (actions: List<Action>) -> Boolean,
        private val saveAsync: (actions: List<Action>) -> Unit,
    ) : SharedPreferences.Editor {
        private val actions = mutableListOf<Action>()

        override fun putString(
            key: String,
            value: String?,
        ): SharedPreferences.Editor =
            synchronized(actions) {
                actions +=
                    if (value != null) {
                        Action.Add(key, value)
                    } else {
                        Action.Remove(key)
                    }
                this
            }

        override fun putStringSet(
            key: String,
            values: MutableSet<String>?,
        ): SharedPreferences.Editor =
            synchronized(actions) {
                actions +=
                    if (values != null) {
                        Action.Add(key, values.toSet())
                    } else {
                        Action.Remove(key)
                    }
                this
            }

        override fun putInt(
            key: String,
            value: Int,
        ): SharedPreferences.Editor =
            synchronized(actions) {
                actions += Action.Add(key, value)
                this
            }

        override fun putLong(
            key: String,
            value: Long,
        ): SharedPreferences.Editor =
            synchronized(actions) {
                actions += Action.Add(key, value)
                this
            }

        override fun putFloat(
            key: String,
            value: Float,
        ): SharedPreferences.Editor =
            synchronized(actions) {
                actions += Action.Add(key, value)
                this
            }

        override fun putBoolean(
            key: String,
            value: Boolean,
        ): SharedPreferences.Editor =
            synchronized(actions) {
                actions += Action.Add(key, value)
                this
            }

        override fun remove(key: String): SharedPreferences.Editor =
            synchronized(actions) {
                actions += Action.Remove(key)
                this
            }

        override fun clear(): SharedPreferences.Editor =
            synchronized(actions) {
                actions.add(Action.Clear)
                this
            }

        private fun drainActions(): List<Action> =
            synchronized(actions) {
                val snapshot = actions.toList()
                actions.clear()
                snapshot
            }

        override fun commit(): Boolean = save(drainActions())

        override fun apply() {
            saveAsync(drainActions())
        }
    }

    override fun registerOnSharedPreferenceChangeListener(listener: SharedPreferences.OnSharedPreferenceChangeListener) {
        listeners.removeIf { it.get() == null || it.get() === listener }
        listeners.add(WeakReference(listener))
    }

    override fun unregisterOnSharedPreferenceChangeListener(listener: SharedPreferences.OnSharedPreferenceChangeListener) {
        listeners.removeIf { it.get() == null || it.get() === listener }
    }

    fun deleteAll(): Boolean {
        save(listOf(Action.Clear))
        return true
    }
}
