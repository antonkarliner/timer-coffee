package com.coffee.timer

import android.annotation.TargetApi
import android.content.Context
import android.os.Build
import androidx.appsearch.app.AppSearchSchema
import androidx.appsearch.app.AppSearchSession
import androidx.appsearch.app.AppSearchSchema.StringPropertyConfig
import androidx.appsearch.app.GenericDocument
import androidx.appsearch.app.PutDocumentsRequest
import androidx.appsearch.app.SearchSpec
import androidx.appsearch.app.SetSchemaRequest
import androidx.appsearch.platformstorage.PlatformStorage
import java.util.concurrent.TimeUnit

/** System search only. No package grants or usage signals. */
@TargetApi(Build.VERSION_CODES.S)
internal object RecipeIndex {
    const val DATABASE = "catalog"
    const val NAMESPACE = "public_recipes"
    const val PERSONAL_NAMESPACE = "personal_recipes"
    const val TYPE = "TimerCoffeeRecipe"

    private fun field(name: String, repeated: Boolean = false): StringPropertyConfig {
        val cardinality = if (repeated) AppSearchSchema.PropertyConfig.CARDINALITY_REPEATED
            else AppSearchSchema.PropertyConfig.CARDINALITY_REQUIRED
        return StringPropertyConfig.Builder(name)
            .setCardinality(cardinality)
            .setIndexingType(StringPropertyConfig.INDEXING_TYPE_PREFIXES)
            .setTokenizerType(StringPropertyConfig.TOKENIZER_TYPE_PLAIN)
            .build()
    }

    private val schema = AppSearchSchema.Builder(TYPE)
        .addProperty(field("name"))
        .addProperty(field("method"))
        .addProperty(field("alternateNames", repeated = true))
        .addProperty(StringPropertyConfig.Builder("url").build())
        .addProperty(StringPropertyConfig.Builder("methodId").build())
        .addProperty(StringPropertyConfig.Builder("locale").build())
        .addProperty(AppSearchSchema.DoublePropertyConfig.Builder("coffeeGrams").build())
        .addProperty(AppSearchSchema.DoublePropertyConfig.Builder("waterMilliliters").build())
        .addProperty(AppSearchSchema.DoublePropertyConfig.Builder("temperatureCelsius").build())
        .addProperty(AppSearchSchema.LongPropertyConfig.Builder("seconds").build())
        .build()

    fun database(context: Context) = PlatformStorage.SearchContext.Builder(context, DATABASE).build()

    // A replacement is a complete snapshot, including when personalRecipes
    // was omitted. A standalone purge never rewrites the public documents.
    fun replace(database: PlatformStorage.SearchContext, catalog: DiscoveryCatalog) {
        PlatformStorage.createSearchSessionAsync(database).get(15, TimeUnit.SECONDS).use { session ->
            val request = SetSchemaRequest.Builder()
                .addSchemas(schema)
                .setSchemaTypeDisplayedBySystem(TYPE, true)
                .build()
            session.setSchemaAsync(request).get(15, TimeUnit.SECONDS)
            val filter = SearchSpec.Builder().addFilterNamespaces(NAMESPACE, PERSONAL_NAMESPACE).build()
            session.removeAsync("", filter).get(15, TimeUnit.SECONDS)
            put(session, NAMESPACE, catalog.recipes.values, catalog.locale)
            put(session, PERSONAL_NAMESPACE, catalog.personalRecipes.values, catalog.locale)
            session.requestFlushAsync().get(15, TimeUnit.SECONDS)
        }
    }

    fun clearPersonal(database: PlatformStorage.SearchContext) {
        PlatformStorage.createSearchSessionAsync(database).get(15, TimeUnit.SECONDS).use { session ->
            val filter = SearchSpec.Builder().addFilterNamespaces(PERSONAL_NAMESPACE).build()
            session.removeAsync("", filter).get(15, TimeUnit.SECONDS)
            session.requestFlushAsync().get(15, TimeUnit.SECONDS)
        }
    }

    private fun put(
        session: AppSearchSession,
        namespace: String,
        recipes: Collection<CatalogRecipe>,
        locale: String,
    ) {
        // A personal library can be much larger than the bundled catalog.
        for (batch in recipes.chunked(64)) {
            val documents = batch.map { recipe ->
                val document = GenericDocument.Builder<GenericDocument.Builder<*>>(namespace, recipe.id, TYPE)
                    .setPropertyString("name", recipe.name)
                    .setPropertyString("method", recipe.methodName)
                    .setPropertyString("alternateNames", *(recipe.aliases + recipe.methodId).toTypedArray())
                    .setPropertyString("url", DiscoveryLaunches.SEARCH + recipe.id)
                // Only public results need details for the AppFunctions experiment.
                if (namespace == NAMESPACE) {
                    document.setPropertyString("methodId", recipe.methodId)
                        .setPropertyString("locale", locale)
                        .setPropertyDouble("coffeeGrams", recipe.coffee)
                        .setPropertyDouble("waterMilliliters", recipe.water)
                        .setPropertyDouble("temperatureCelsius", recipe.temperature)
                        .setPropertyLong("seconds", recipe.seconds.toLong())
                }
                document.build()
            }
            val put = PutDocumentsRequest.Builder().addGenericDocuments(documents).build()
            check(session.putAsync(put).get(15, TimeUnit.SECONDS).isSuccess)
        }
    }
}
