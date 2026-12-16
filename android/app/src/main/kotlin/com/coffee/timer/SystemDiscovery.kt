package com.coffee.timer

import android.content.Context
import android.content.Intent
import android.content.pm.ShortcutManager
import android.os.Build
import android.util.Log
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.Executors

internal class SystemDiscovery {
    // Pin requests can block for seconds. Serial execution also preserves the
    // ordering of setCatalog and pinRecipe across Flutter engine restarts.
    companion object {
        private val worker = Executors.newSingleThreadExecutor()
        // Device indexing may be slow at first boot. Keep pin requests responsive.
        val indexWorker = Executors.newSingleThreadExecutor()
    }

    private var catalog: DiscoveryCatalog? = null
    private val launches = DiscoveryLaunches()
    private var channel: MethodChannel? = null

    fun capture(intent: Intent, restored: Boolean = false) {
        val search = intent.action == Intent.ACTION_VIEW &&
            intent.dataString?.startsWith(DiscoveryLaunches.SEARCH) == true
        if (!search && intent.action != DiscoveryLaunches.PIN) return
        val id = try {
            if (search) intent.dataString?.removePrefix(DiscoveryLaunches.SEARCH)
            else intent.getStringExtra(DiscoveryLaunches.ID)
        } catch (_: RuntimeException) {
            null
        }
        // Never allow a single tap to double as a deep link or quick_actions event.
        intent.replaceExtras(null as android.os.Bundle?)
        intent.data = null
        val replay = restored || intent.flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY != 0
        if (launches.enqueue(id, replay, search)) channel?.invokeMethod("launchAvailable", null)
    }

    fun attach(messenger: BinaryMessenger, context: Context) {
        channel = MethodChannel(messenger, "com.coffee.timer/system_discovery").apply {
            setMethodCallHandler { call, result ->
                when (call.method) {
                    "takeLaunch" -> result.success(launches.take())
                    "shortcutLimit" -> worker.execute {
                        val limit = try {
                            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N_MR1) {
                                context.getSystemService(ShortcutManager::class.java).maxShortcutCountPerActivity
                            } else 0
                        } catch (_: RuntimeException) {
                            0
                        }
                        result.success(limit)
                    }
                    "setCatalog" -> worker.execute {
                        val next = try {
                            DiscoveryCatalog.decode(call.arguments)
                        } catch (_: RuntimeException) {
                            result.error("invalid_catalog", "Invalid recipe catalog", null)
                            return@execute
                        }
                        // Retain only public metadata for the lifetime of the launcher.
                        val publicCatalog = next.copy(personalRecipes = emptyMap())
                        catalog = publicCatalog
                        updateIndex(context, result, next)
                        refreshPins(context, publicCatalog)
                    }
                    "clearPersonal" -> worker.execute {
                        updateIndex(context, result, null)
                    }
                    "canPin", "pinRecipe" -> worker.execute {
                        val accepted = try {
                            if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) false
                            else {
                                val pins = RecipePins(context)
                                if (call.method == "canPin") pins.supported()
                                else catalog?.forPin(call.arguments)?.let(pins::request) ?: false
                            }
                        } catch (_: RuntimeException) {
                            // Unsupported launcher, locked profile or no foreground activity.
                            false
                        }
                        result.success(accepted)
                    }
                    else -> result.notImplemented()
                }
            }
        }
    }

    // Enqueue both mutations from the same worker so a slow decode cannot
    // repopulate the index after a later opt-out or account change.
    private fun updateIndex(context: Context, result: MethodChannel.Result, next: DiscoveryCatalog?) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.S) {
            result.success(null)
            return
        }
        indexWorker.execute {
            try {
                val database = RecipeIndex.database(context)
                if (next == null) RecipeIndex.clearPersonal(database)
                else RecipeIndex.replace(database, next)
                result.success(null)
            } catch (error: Exception) {
                // Permit retries on the next foreground refresh.
                Log.w("SystemDiscovery", "Index failed: ${error.javaClass.simpleName}")
                result.error("index_unavailable", "Catalog indexing unavailable", null)
            }
        }
    }

    fun iconChanged(context: Context) {
        worker.execute { catalog?.let { refreshPins(context, it) } }
    }

    private fun refreshPins(context: Context, next: DiscoveryCatalog) {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            try {
                RecipePins(context).reconcile(next)
            } catch (_: RuntimeException) {
                Log.w("SystemDiscovery", "Pinned shortcut refresh unavailable")
            }
        }
    }

    fun detach() {
        channel?.setMethodCallHandler(null)
        channel = null
    }
}
