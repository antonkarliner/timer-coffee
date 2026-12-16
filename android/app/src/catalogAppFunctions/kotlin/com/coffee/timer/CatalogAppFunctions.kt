package com.coffee.timer

import android.annotation.TargetApi
import android.app.appfunctions.AppFunctionException
import android.app.appfunctions.AppFunctionService
import android.app.appfunctions.ExecuteAppFunctionRequest
import android.app.appfunctions.ExecuteAppFunctionResponse
import android.app.appsearch.GenericDocument
import android.content.pm.SigningInfo
import android.os.CancellationSignal
import android.os.OutcomeReceiver
import androidx.appsearch.app.SearchSpec
import androidx.appsearch.platformstorage.PlatformStorage
import java.util.concurrent.TimeUnit

/** Opt-in preview. The system enforces BIND_APP_FUNCTION_SERVICE. No UI or library access. */
@TargetApi(36)
class CatalogAppFunctions : AppFunctionService() {
    override fun onExecuteFunction(
        request: ExecuteAppFunctionRequest,
        callingPackage: String,
        callingPackageSigningInfo: SigningInfo,
        cancellationSignal: CancellationSignal,
        callback: OutcomeReceiver<ExecuteAppFunctionResponse, AppFunctionException>,
    ) {
        SystemDiscovery.indexWorker.execute {
            val result = try {
                cancellationSignal.throwIfCanceled()
                execute(request).also { cancellationSignal.throwIfCanceled() }
            } catch (error: Exception) {
                val code = when {
                    cancellationSignal.isCanceled -> AppFunctionException.ERROR_CANCELLED
                    error is AppFunctionException -> error.errorCode
                    error is IllegalArgumentException -> AppFunctionException.ERROR_INVALID_ARGUMENT
                    else -> AppFunctionException.ERROR_APP_UNKNOWN_ERROR
                }
                callback.onError(AppFunctionException(code, "Cannot return public recipes"))
                return@execute
            }
            callback.onResult(result)
        }
    }

    private fun execute(request: ExecuteAppFunctionRequest): ExecuteAppFunctionResponse {
        val params = request.parameters
        val response = GenericDocument.Builder<GenericDocument.Builder<*>>("", "", "")
        val key = ExecuteAppFunctionResponse.PROPERTY_RETURN_VALUE
        when (request.functionIdentifier) {
            "findCatalogRecipes" -> {
                val query = params.getPropertyString("query").orEmpty()
                val method = params.getPropertyString("methodId")
                require(query.length <= 256 && (method?.length ?: 0) <= 64)
                val matches = readCatalog().find(query, method)
                response.setPropertyDocument(key, *matches.map { it.document() }.toTypedArray())
            }
            "getCatalogRecipeDetails", "calculateBrewAmounts" -> {
                val id = requireNotNull(params.getPropertyString("recipeId"))
                require(DiscoveryLaunches.recipeId.matches(id))
                val recipe = requireNotNull(readCatalog().recipes[id])
                val details = if (request.functionIdentifier == "calculateBrewAmounts") {
                    recipe.scaled(params.getPropertyDouble("coffeeGrams"))
                } else recipe
                response.setPropertyDocument(key, details.document())
            }
            else -> throw AppFunctionException(AppFunctionException.ERROR_FUNCTION_NOT_FOUND, "Unknown function")
        }
        return ExecuteAppFunctionResponse(response.build())
    }

    // Reuse the published, localized public snapshot even if Flutter isn't running.
    // The catalog is deliberately empty before first launch and after a clear.
    private fun readCatalog(): DiscoveryCatalog {
        val context = PlatformStorage.SearchContext.Builder(this, RecipeIndex.DATABASE).build()
        val filter = SearchSpec.Builder()
            .addFilterNamespaces(RecipeIndex.NAMESPACE)
            .addFilterSchemas(RecipeIndex.TYPE)
            .build()
        val rows = sortedMapOf<String, CatalogRecipe>()
        var locale = ""
        PlatformStorage.createSearchSessionAsync(context).get(5, TimeUnit.SECONDS).use { session ->
            session.search("", filter).use { results ->
                while (true) {
                    val page = results.nextPageAsync.get(5, TimeUnit.SECONDS)
                    if (page.isEmpty()) break
                    for (result in page) {
                        val doc = result.genericDocument
                        locale = doc.getPropertyString("locale") ?: continue
                        rows[doc.id] = CatalogRecipe(
                            doc.id,
                            doc.getPropertyString("name") ?: continue,
                            doc.getPropertyString("methodId") ?: continue,
                            doc.getPropertyString("method") ?: continue,
                            doc.getPropertyDouble("coffeeGrams"),
                            doc.getPropertyDouble("waterMilliliters"),
                            doc.getPropertyDouble("temperatureCelsius"),
                            doc.getPropertyLong("seconds").toInt(),
                            doc.getPropertyStringArray("alternateNames").orEmpty().toList(),
                        )
                    }
                }
            }
        }
        return DiscoveryCatalog(locale, rows)
    }

    private fun CatalogRecipe.document() =
        GenericDocument.Builder<GenericDocument.Builder<*>>("", id, "com.coffee.timer.CatalogRecipe")
            .setPropertyString("recipeId", id)
            .setPropertyString("name", name)
            .setPropertyString("methodId", methodId)
            .setPropertyString("methodName", methodName)
            .setPropertyDouble("coffeeGrams", coffee)
            .setPropertyDouble("waterMilliliters", water)
            .setPropertyDouble("temperatureCelsius", temperature)
            .setPropertyLong("seconds", seconds.toLong())
            .build()
}
