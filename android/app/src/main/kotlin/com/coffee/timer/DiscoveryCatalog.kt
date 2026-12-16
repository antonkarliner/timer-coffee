package com.coffee.timer

import java.text.Normalizer
import kotlin.math.roundToLong

internal data class CatalogRecipe(
    val id: String,
    val name: String,
    val methodId: String,
    val methodName: String,
    val coffee: Double,
    val water: Double,
    val temperature: Double,
    val seconds: Int,
    val aliases: List<String>,
) {
    val pinId get() = PIN_PREFIX + id

    fun scaled(dose: Double): CatalogRecipe {
        require(dose in 0.1..1000.0 && coffee > 0)
        val scaled = dose * (water / coffee)
        return copy(coffee = dose, water = (scaled * 10).roundToLong() / 10.0)
    }

    companion object {
        const val PIN_PREFIX = "catalog_recipe_"
        private val method = Regex("[a-z0-9_-]{1,64}")

        fun fromMap(raw: Map<*, *>, idPattern: Regex): CatalogRecipe {
            fun number(key: String) = (raw[key] as Number).toDouble().also {
                require(it.isFinite() && it >= 0)
            }
            fun label(key: String) = (raw[key] as String).also { require(it.isNotBlank()) }

            return CatalogRecipe(
                label("id").also { require(idPattern.matches(it)) },
                label("name"),
                label("methodId").also { require(method.matches(it)) },
                label("methodName"),
                number("coffee").also { require(it > 0) },
                number("water").also { require(it > 0) },
                number("temperature"),
                (raw["seconds"] as Int).also { require(it >= 0) },
                (raw["aliases"] as List<*>).map { it as String },
            )
        }
    }
}

internal data class DiscoveryCatalog(
    val locale: String,
    val recipes: Map<String, CatalogRecipe>,
    val personalRecipes: Map<String, CatalogRecipe> = emptyMap(),
) {
    // Keep every matching variant. Only an exact stable ID resolves a single recipe.
    fun find(query: String, methodId: String? = null): List<CatalogRecipe> {
        val terms = words(query)
        return recipes.values.filter { recipe ->
            if (!methodId.isNullOrBlank() && recipe.methodId != methodId) return@filter false
            val fields = listOf(recipe.name, recipe.methodName, recipe.methodId) + recipe.aliases
            val text = words(fields.joinToString(" ")).joinToString(" ")
            terms.all { text.contains(it) }
        }
    }

    private fun words(value: String): List<String> =
        Normalizer.normalize(value, Normalizer.Form.NFKD).lowercase()
            .replace(Regex("""\p{M}+"""), "")
            .split(Regex("""[^\p{L}\p{N}]+"""))
            .filter { it.isNotEmpty() }

    fun forShortcut(pinId: String): CatalogRecipe? {
        if (!pinId.startsWith(CatalogRecipe.PIN_PREFIX)) return null
        return recipes[pinId.removePrefix(CatalogRecipe.PIN_PREFIX)]
    }

    fun forPin(arguments: Any?): CatalogRecipe? {
        val id = (arguments as? Map<*, *>)?.get("id") as? String ?: return null
        // Never trust a label or an intent supplied by the caller.
        return recipes[id]
    }

    companion object {
        fun decode(arguments: Any?): DiscoveryCatalog {
            val data = arguments as Map<*, *>
            fun decodeRows(rows: List<*>, idPattern: Regex): Map<String, CatalogRecipe> {
                val recipes = rows.map { CatalogRecipe.fromMap(it as Map<*, *>, idPattern) }
                    .associateBy { it.id }
                require(recipes.size == rows.size)
                return recipes
            }
            return DiscoveryCatalog(
                (data["locale"] as String).also { require(it.isNotBlank()) },
                decodeRows(data["recipes"] as List<*>, DiscoveryLaunches.recipeId),
                decodeRows((data["personalRecipes"] ?: emptyList<Any>()) as List<*>, DiscoveryLaunches.personalId),
            )
        }
    }
}
