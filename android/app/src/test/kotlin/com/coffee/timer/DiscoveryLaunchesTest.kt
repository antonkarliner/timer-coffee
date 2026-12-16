package com.coffee.timer

import org.junit.Assert.*
import org.junit.Test

class DiscoveryLaunchesTest {
    @Test fun coldAndWarmTapsDrainOnceInOrder() {
        val launches = DiscoveryLaunches()
        assertTrue(launches.enqueue("101", replay = false))
        assertTrue(launches.enqueue("102", replay = false))
        assertEquals(mapOf("action" to "recipe", "id" to "101", "source" to "android_pin"), launches.take())
        assertEquals("102", launches.take()?.get("id"))
        assertNull(launches.take())
        assertTrue(launches.enqueue("102", replay = false))
        assertEquals("102", launches.take()?.get("id"))
    }

    @Test fun searchOnlyOpensAnExactRecipeId() {
        val launches = DiscoveryLaunches()
        assertTrue(launches.enqueue("101", replay = false, search = true))
        assertEquals("android_search", launches.take()?.get("source"))
        for (bad in listOf("101?coffee=42", "101#extra", "101/", "101%2F")) {
            assertFalse(launches.enqueue(bad, replay = false, search = true))
        }
    }

    @Test fun personalSearchTokensNeverLaunchAsPinsOrReplay() {
        val launches = DiscoveryLaunches()
        val token = "p_" + "abcdef01".repeat(8)
        assertFalse(launches.enqueue(token, replay = false))
        assertFalse(launches.enqueue(token, replay = true, search = true))
        for (bad in listOf("raw-id", token.dropLast(1), token + "a", token + "/", token + "?coffee=15",
            token.replace('a', 'A'), token.replace('b', 'x'))) {
            assertFalse(launches.enqueue(bad, replay = false, search = true))
        }
        assertTrue(launches.enqueue(token, replay = false, search = true))
        assertEquals(mapOf("action" to "recipe", "id" to token, "source" to "android_search"), launches.take())
        assertNull(launches.take())
    }

    @Test fun recentsAndMalformedExtrasAreIgnored() {
        val launches = DiscoveryLaunches()
        assertFalse(launches.enqueue("101", replay = true))
        for (bad in listOf(null, "", " ", "1\n", "../diary", "user_01", "1".repeat(19))) {
            assertFalse(launches.enqueue(bad, replay = false))
        }
        assertNull(launches.take())
    }
}
