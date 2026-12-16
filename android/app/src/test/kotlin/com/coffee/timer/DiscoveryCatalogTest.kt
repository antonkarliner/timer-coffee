package com.coffee.timer

import org.junit.Assert.*
import org.junit.Test

class DiscoveryCatalogTest {
    private val recipe = mapOf(
        "id" to "101", "name" to "My V60", "methodId" to "v60", "methodName" to "V60",
        "coffee" to 15.0, "water" to 250.0, "temperature" to 95.0,
        "seconds" to 150, "aliases" to listOf("pour over"),
    )

    private fun catalog(vararg rows: Map<String, Any>) =
        DiscoveryCatalog.decode(mapOf("locale" to "en", "recipes" to rows.toList()))

    @Test fun personalRowsStayOutOfPublicSearchAndPins() {
        val token = "p_" + "0123456789abcdef".repeat(4)
        val personal = recipe + mapOf("id" to token, "name" to "Private")
        val data = mapOf("locale" to "en", "recipes" to listOf(recipe), "personalRecipes" to listOf(personal))
        val snapshot = DiscoveryCatalog.decode(data)
        assertEquals("Private", snapshot.personalRecipes.getValue(token).name)
        assertNull(snapshot.recipes[token])
        assertTrue(snapshot.find("Private").isEmpty())
        assertNull(snapshot.forPin(mapOf("id" to token)))
        assertNull(snapshot.forShortcut("catalog_recipe_" + token))
        assertEquals("101", snapshot.forPin(mapOf("id" to "101"))?.id)
        assertTrue(catalog(recipe).personalRecipes.isEmpty())
        assertThrows(IllegalArgumentException::class.java) { catalog(personal) }
        assertThrows(IllegalArgumentException::class.java) {
            DiscoveryCatalog.decode(data + ("personalRecipes" to listOf(personal, personal)))
        }
        for (invalid in listOf("101", "user-recipe", token.dropLast(1), token.uppercase())) {
            assertThrows(IllegalArgumentException::class.java) {
                DiscoveryCatalog.decode(data + ("personalRecipes" to listOf(personal + ("id" to invalid))))
            }
        }
    }

    @Test fun onlyCurrentCatalogRecordsArePinnable() {
        val args = mapOf("id" to "101", "name" to "Caller changed the name")
        val item = catalog(recipe).forPin(args)!!
        assertEquals("My V60", item.name)
        assertEquals("catalog_recipe_101", item.pinId)
        assertEquals(item.pinId, catalog(recipe + ("name" to "New label")).forPin(args)?.pinId)
        assertNull(catalog().forPin(args))
        assertNull(catalog(recipe).forPin(mapOf("id" to "102")))
        assertNull(catalog(recipe).forPin(mapOf("id" to 101)))
    }

    @Test fun refreshOnlyOurPinsAndDropStaleIds() {
        val catalog = catalog(recipe)
        assertNull(catalog.forShortcut("diary"))
        assertNull(catalog.forShortcut("101"))
        assertNull(catalog.forShortcut("catalog_recipe_102"))
        assertNull(catalog().forShortcut("catalog_recipe_101"))
        assertEquals("My V60", catalog.forShortcut("catalog_recipe_101")?.name)
    }

    @Test fun searchKeepsAmbiguousMatchesAndSupportsAliasesAndLocales() {
        val first = recipe + ("name" to "Hoffmann Café")
        val second = first + mapOf("id" to "102", "name" to "Hoffmann iced")
        val catalog = catalog(first, second)
        assertEquals(listOf("101", "102"), catalog.find("Ｖ６０ Hoffmann").map { it.id })
        assertEquals(listOf("101"), catalog.find("CAFE pour-over").map { it.id })
        assertEquals(2, catalog.find("", "v60").size)
        assertTrue(catalog.find("Hoffmann", "aeropress").isEmpty())
        assertTrue(catalog.find("unknown").isEmpty())
    }

    @Test fun detailsResolveOnlyExactIdsWithOriginalUnits() {
        val catalog = catalog(recipe)
        val details = catalog.recipes.getValue("101")
        assertEquals(15.0, details.coffee, 0.0)
        assertEquals(250.0, details.water, 0.0)
        assertEquals(95.0, details.temperature, 0.0)
        assertEquals(150, details.seconds)
        assertNull(catalog.recipes["My V60"])
    }

    @Test fun doseScalesWaterOnceAndPreservesOriginalRecipe() {
        val original = catalog(recipe).recipes.getValue("101")
        assertEquals(166.7, original.scaled(10.0).water, 0.0)
        assertEquals(250.0, original.water, 0.0)
        assertEquals(1.7, original.scaled(0.1).water, 0.0)
        assertEquals(16666.7, original.scaled(1000.0).water, 0.0)
        for (invalid in listOf(0.0, 1000.1, Double.NaN, Double.POSITIVE_INFINITY)) {
            assertThrows(IllegalArgumentException::class.java) { original.scaled(invalid) }
        }
    }

    @Test fun rejectPartialOrAmbiguousSnapshots() {
        assertThrows(IllegalArgumentException::class.java) { catalog(recipe, recipe) }
        assertThrows(IllegalArgumentException::class.java) { catalog(recipe + ("id" to "private")) }
        assertThrows(IllegalArgumentException::class.java) { catalog(recipe + ("coffee" to Double.NaN)) }
        assertThrows(IllegalArgumentException::class.java) { catalog(recipe + ("methodId" to "dir/")) }
    }
}
