package com.coffee.timer

import android.app.appfunctions.AppFunctionException
import android.app.appfunctions.AppFunctionManager
import android.app.appfunctions.ExecuteAppFunctionRequest
import android.app.appfunctions.ExecuteAppFunctionResponse
import android.app.appsearch.GenericDocument
import android.content.ComponentName
import android.os.CancellationSignal
import android.os.OutcomeReceiver
import androidx.appsearch.app.SearchSpec
import androidx.appsearch.platformstorage.PlatformStorage
import androidx.test.platform.app.InstrumentationRegistry
import org.junit.Assert.*
import org.junit.Test
import java.util.concurrent.CompletableFuture
import java.util.concurrent.TimeUnit

/** Run on a disposable Android 16 device after launching Timer.Coffee to index the seed. */
class CatalogAppFunctionsTest {
    private val context = InstrumentationRegistry.getInstrumentation().targetContext

    @Test fun functionAssetsAreRegisteredAtTheExpectedScopes() {
        val pm = context.packageManager
        val component = ComponentName(context, CatalogAppFunctions::class.java)
        val assets = listOf(
            pm.getProperty("android.app.appfunctions.schema", context.packageName).string,
            pm.getProperty("android.app.appfunctions", component).string,
            pm.getProperty("android.app.appfunctions.v2", component).string,
        )
        assertEquals(listOf("app_functions_schema.xsd", "catalog_functions_v1.xml", "catalog_functions.xml"), assets)
        assets.forEach { path -> context.assets.open(requireNotNull(path)).use { assertTrue(it.read() >= 0) } }
    }

    @Test fun platformIndexContainsActionableCatalogDocuments() {
        val database = PlatformStorage.SearchContext.Builder(context, "catalog").build()
        PlatformStorage.createSearchSessionAsync(database).get(15, TimeUnit.SECONDS).use { session ->
            val spec = SearchSpec.Builder().addFilterNamespaces("public_recipes")
                .setResultCountPerPage(100).build()
            session.search("V60", spec).use { results ->
                val documents = results.nextPageAsync.get(15, TimeUnit.SECONDS).map { it.genericDocument }
                val recipe = documents.single { it.id == "101" }
                assertEquals("timercoffee://catalog/search/101", recipe.getPropertyString("url"))
                assertEquals("v60", recipe.getPropertyString("methodId"))
                assertTrue(documents.all { it.id.matches(Regex("[0-9]{1,18}")) })
            }
            // On a prepared disposable device, verify what Flutter actually
            // published. An empty argument checks an opt-out or deletion.
            val expected = InstrumentationRegistry.getArguments().getString("personalRecipeIds")
            if (expected != null) {
                val personal = SearchSpec.Builder().addFilterNamespaces("personal_recipes")
                    .setResultCountPerPage(100).build()
                session.search("", personal).use { results ->
                    val rows = results.nextPageAsync.get(15, TimeUnit.SECONDS).map { it.genericDocument }
                    assertEquals(expected.split(",").filter { it.isNotBlank() }.toSet(), rows.map { it.id }.toSet())
                    for (row in rows) {
                        assertTrue(row.id.matches(Regex("p_[0-9a-f]{64}")))
                        assertEquals("timercoffee://catalog/search/" + row.id, row.getPropertyString("url"))
                        assertFalse(row.getPropertyString("name").isNullOrBlank())
                    }
                }
            }
        }
    }

    @Test fun findAndReadRecipeThroughSystem() {
        val matches = execute("findCatalogRecipes", "query", "Hoffmann V60")
        assertTrue(matches.size > 1)
        val match = matches.single { it.getPropertyString("recipeId") == "101" }
        val details = execute("getCatalogRecipeDetails", "recipeId", "101").single()
        assertEquals(match.getPropertyString("name"), details.getPropertyString("name"))
        assertEquals("v60", details.getPropertyString("methodId"))
        assertTrue(details.getPropertyDouble("coffeeGrams") > 0)
        assertTrue(details.getPropertyDouble("waterMilliliters") > 0)
        assertTrue(details.getPropertyDouble("temperatureCelsius") > 0)
        assertTrue(details.getPropertyLong("seconds") > 0)
        val scaled = execute("calculateBrewAmounts", "recipeId", "101", 15.0).single()
        assertEquals(15.0, scaled.getPropertyDouble("coffeeGrams"), 0.0)
        assertEquals(250.0, scaled.getPropertyDouble("waterMilliliters"), 0.0)
        assertEquals(0, execute("findCatalogRecipes", "query", "noSuchCoffeeRecipe").size)
    }

    private fun execute(function: String, key: String, value: String, dose: Double? = null): Array<GenericDocument> {
        val manager = checkNotNull(context.getSystemService(AppFunctionManager::class.java))
        val response = CompletableFuture<ExecuteAppFunctionResponse>()
        val arguments = GenericDocument.Builder<GenericDocument.Builder<*>>("", "", "")
            .setPropertyString(key, value)
            .apply { if (dose != null) setPropertyDouble("coffeeGrams", dose) }
            .build()
        val request = ExecuteAppFunctionRequest.Builder(context.packageName, function)
            .setParameters(arguments).build()
        manager.executeAppFunction(request, context.mainExecutor, CancellationSignal(),
            object : OutcomeReceiver<ExecuteAppFunctionResponse, AppFunctionException> {
                override fun onResult(result: ExecuteAppFunctionResponse) {
                    response.complete(result)
                }
                override fun onError(error: AppFunctionException) {
                    response.completeExceptionally(AssertionError("AppFunction error ${error.errorCode}", error))
                }
            })
        val result = response.get(20, TimeUnit.SECONDS).resultDocument
        return checkNotNull(result.getPropertyDocumentArray(ExecuteAppFunctionResponse.PROPERTY_RETURN_VALUE)) {
            "Missing document array for $function"
        }
    }
}
