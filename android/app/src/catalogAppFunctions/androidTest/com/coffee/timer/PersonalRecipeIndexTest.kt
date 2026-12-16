package com.coffee.timer

import androidx.appsearch.app.SearchSpec
import androidx.appsearch.platformstorage.PlatformStorage
import androidx.test.platform.app.InstrumentationRegistry
import org.junit.Assert.*
import org.junit.Test
import java.util.concurrent.TimeUnit

class PersonalRecipeIndexTest {
    private val context = InstrumentationRegistry.getInstrumentation().targetContext
    private val database = PlatformStorage.SearchContext.Builder(context, "recipeIndexTest").build()

    private fun documents(namespace: String, query: String = "") =
        PlatformStorage.createSearchSessionAsync(database).get(15, TimeUnit.SECONDS).use { session ->
            val spec = SearchSpec.Builder().addFilterNamespaces(namespace).setResultCountPerPage(100).build()
            session.search(query, spec).use { results ->
                results.nextPageAsync.get(15, TimeUnit.SECONDS).map { it.genericDocument }
            }
        }

    @Test fun personalSearchReplacesStaleResultsAndClearsIndependently() {
        val recipe = CatalogRecipe("101", "Public", "v60", "V60", 15.0, 250.0, 95.0, 145, emptyList())
        val catalog = DiscoveryCatalog("en", mapOf(recipe.id to recipe))
        val personal = (1..65).map {
            recipe.copy(id = "p_" + it.toString(16).padStart(64, '0'), name = "Personal $it")
        }.associateBy { it.id }
        val snapshot = catalog.copy(personalRecipes = personal)
        try {
            RecipeIndex.clearPersonal(database)
            RecipeIndex.replace(database, snapshot)
            assertTrue(documents("public_recipes", "Personal").isEmpty())
            val matches = documents("personal_recipes", "Personal")
            assertEquals(personal.keys, matches.map { it.id }.toSet())
            for (document in matches) {
                assertEquals("timercoffee://catalog/search/" + document.id, document.getPropertyString("url"))
                assertEquals(0.0, document.getPropertyDouble("coffeeGrams"), 0.0)
                assertNull(document.getPropertyString("locale"))
            }

            val updated = personal.values.first().copy(name = "Renamed")
            RecipeIndex.replace(database, catalog.copy(personalRecipes = mapOf(updated.id to updated)))
            assertTrue(documents("personal_recipes", "Personal").isEmpty())
            assertEquals(updated.id, documents("personal_recipes", "Renamed").single().id)

            RecipeIndex.clearPersonal(database)
            assertTrue(documents("personal_recipes").isEmpty())
            assertEquals(15.0, documents("public_recipes").single().getPropertyDouble("coffeeGrams"), 0.0)

            RecipeIndex.replace(database, snapshot)
            RecipeIndex.replace(database, catalog)
            assertTrue(documents("personal_recipes").isEmpty())
            assertEquals("101", documents("public_recipes").single().id)
        } finally {
            RecipeIndex.replace(database, DiscoveryCatalog("en", emptyMap()))
        }
    }
}
