package com.coffee.timer

// Main-thread only. Cold taps can arrive before Flutter registers its listener.
internal class DiscoveryLaunches {
    private val pending = ArrayDeque<Map<String, String>>()

    fun enqueue(id: String?, replay: Boolean, search: Boolean = false): Boolean {
        if (replay || id == null) return false
        // Cold search taps precede the catalog. Dart rechecks the active library
        // and opt-out before opening a personal result.
        if (!recipeId.matches(id) && !(search && personalId.matches(id))) return false
        if (pending.size == 16) pending.removeFirst()
        val source = if (search) "android_search" else "android_pin"
        pending.addLast(mapOf("action" to "recipe", "id" to id, "source" to source))
        return true
    }

    fun take() = pending.removeFirstOrNull()

    companion object {
        const val SEARCH = "timercoffee://catalog/search/"
        const val PIN = "com.coffee.timer.OPEN_PINNED_RECIPE"
        const val ID = "com.coffee.timer.recipe_id"
        val recipeId = Regex("[0-9]{1,18}")
        val personalId = Regex("p_[0-9a-f]{64}")
    }
}
