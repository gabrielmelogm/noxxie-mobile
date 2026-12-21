package dev.noxxie.api

import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertTrue

class PlansTest {
    @Test fun missingFieldsFallBackToTheDefaults() {
        val config = NoxxieJson.decodeFromString<AppConfig>("""{"plans":{"free":{"screenMaxHeight":360},"pro":{}}}""")
        assertEquals(360, config.plans.free.screenMaxHeight)
        assertEquals(30, config.plans.free.screenMaxFps)
        assertEquals(Pricing(), config.pricing)
    }

    @Test fun formatsStorageAndPrice() {
        assertEquals("500 MB", PlanText.storage(524_288_000))
        assertEquals("5 GB", PlanText.storage(5_368_709_120))
        assertEquals("1,5 GB", PlanText.storage(1_610_612_736))
        assertEquals("R$ 5,00", Pricing().formattedPrice())
    }

    @Test fun badgeFollowsThePlanAndTheChoice() {
        val mine = User("u1", "Ana", plan = "pro", proBadgeIn = listOf("members", "profile", "nope"))
        assertEquals(listOf(ProBadgePlace.PROFILE, ProBadgePlace.MEMBERS), mine.badgePlaces)
        assertTrue(mine.showsProBadge(ProBadgePlace.MEMBERS))
        assertFalse(mine.showsProBadge(ProBadgePlace.MESSAGES))
        assertFalse(mine.copy(showProBadge = false).showsProBadge(ProBadgePlace.PROFILE))
        assertTrue(User("u2", "Bia", pro = true).showsProBadge(ProBadgePlace.PROFILE))
        assertFalse(User("u3", "Caio").showsProBadge(ProBadgePlace.PROFILE))
    }
}
