package com.coffee.timer

import android.annotation.TargetApi
import android.content.Context
import android.content.Intent
import android.content.pm.ShortcutInfo
import android.content.pm.ShortcutManager
import android.graphics.drawable.Icon
import android.os.Build

@TargetApi(Build.VERSION_CODES.O)
internal class RecipePins(private val context: Context) {
    private val manager = context.getSystemService(ShortcutManager::class.java)

    fun supported() = manager?.isRequestPinShortcutSupported == true

    fun request(recipe: CatalogRecipe): Boolean {
        if (!supported()) return false
        return manager.requestPinShortcut(shortcut(recipe), null)
    }

    fun reconcile(catalog: DiscoveryCatalog) {
        val pinned = manager.pinnedShortcuts.filter { it.id.startsWith(CatalogRecipe.PIN_PREFIX) }
        val stale = pinned.filter { it.isEnabled && catalog.forShortcut(it.id) == null }
        if (stale.isNotEmpty()) manager.disableShortcuts(stale.map { it.id })

        val restored = pinned.filter { !it.isEnabled && catalog.forShortcut(it.id) != null }
        if (restored.isNotEmpty()) manager.enableShortcuts(restored.map { it.id })

        val updates = pinned.mapNotNull { old ->
            val recipe = catalog.forShortcut(old.id) ?: return@mapNotNull null
            val updated = shortcut(recipe)
            updated.takeIf {
                !old.isEnabled || old.shortLabel?.toString() != recipe.name ||
                    old.activity != updated.activity || old.intent?.action != DiscoveryLaunches.PIN
            }
        }
        if (updates.isNotEmpty()) manager.updateShortcuts(updates)
    }

    private fun shortcut(recipe: CatalogRecipe): ShortcutInfo {
        val pm = context.packageManager
        // Associate with the enabled launcher alias, but target the stable activity
        // so an already pinned recipe still opens after an app icon change.
        val launcher = checkNotNull(pm.getLaunchIntentForPackage(context.packageName)?.component)
        val icon = pm.getActivityInfo(launcher, 0).iconResource
        val tap = Intent(DiscoveryLaunches.PIN)
            .setClassName(context.packageName, "com.coffee.timer.MainActivity")
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP)
            .putExtra(DiscoveryLaunches.ID, recipe.id)
        return ShortcutInfo.Builder(context, recipe.pinId)
            .setActivity(launcher)
            .setShortLabel(recipe.name)
            .setLongLabel(recipe.name)
            .setIcon(Icon.createWithResource(context, icon))
            .setIntent(tap)
            .build()
    }
}
