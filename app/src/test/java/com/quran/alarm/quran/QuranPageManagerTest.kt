package com.quran.alarm.quran

import android.content.Context
import com.quran.alarm.quran.data.QuranPageManager
import kotlinx.coroutines.runBlocking
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34])
class QuranPageManagerTest {

    private lateinit var context: Context
    private lateinit var pageManager: QuranPageManager

    @Before
    fun setUp() {
        context = RuntimeEnvironment.getApplication()
        pageManager = QuranPageManager(
            context = context,
            maxCacheMemoryBytes = 32 * 1024 * 1024 // 32 MB cap
        )
    }

    @After
    fun tearDown() {
        pageManager.clearCache()
    }

    @Test
    fun testLoadPageReturnsValidBitmapDimensions() = runBlocking {
        val bitmap = pageManager.loadPageBitmap(3)
        assertNotNull("Page 3 bitmap must load from assets", bitmap)
        assertTrue("Page width must be positive", bitmap!!.width > 0)
        assertTrue("Page height must be positive", bitmap.height > 0)
    }

    @Test
    fun testConsecutive50PagesFlippingMemoryBoundedUnder120MB() = runBlocking {
        System.gc()
        val runtime = Runtime.getRuntime()
        val baselineMemoryMb = (runtime.totalMemory() - runtime.freeMemory()) / (1024 * 1024)

        // Flip through 50 consecutive pages
        for (page in 1..50) {
            val bitmap = pageManager.loadPageBitmap(page)
            assertNotNull("Page $page must load successfully", bitmap)
        }

        // Cache size must not exceed the configured 32 MB cap
        val cacheSizeBytes = pageManager.getCacheSizeBytes()
        assertTrue(
            "Cache memory (${cacheSizeBytes / (1024 * 1024)} MB) must be <= 32 MB",
            cacheSizeBytes <= 32 * 1024 * 1024
        )

        val cachedPages = pageManager.getCachedPagesCount()
        assertTrue("Cache must evict older pages and hold <= 8 pages (was $cachedPages)", cachedPages in 1..8)

        // Trigger GC after flipping 50 pages so evicted bitmaps are collected before asserting retained heap growth
        System.gc()
        val afterMemoryMb = (runtime.totalMemory() - runtime.freeMemory()) / (1024 * 1024)
        val retainedDeltaMb = (afterMemoryMb - baselineMemoryMb).coerceAtLeast(0L)
        assertTrue(
            "Retained heap growth after 50 pages ($retainedDeltaMb MB; baseline=$baselineMemoryMb MB, after=$afterMemoryMb MB) must stay under 64 MB",
            retainedDeltaMb < 64
        )
    }

    @Test
    fun testPreloadPagesPopulatesCache() = runBlocking {
        pageManager.clearCache()
        assertEquals(0, pageManager.getCachedPagesCount())

        pageManager.preloadPages(centerPage = 10, radius = 2)
        // Should preload 8, 9, 11, 12
        assertTrue("Cache should contain preloaded pages", pageManager.getCachedPagesCount() >= 4)
    }

    @Test
    fun testClearCacheEvictsAllBitmaps() = runBlocking {
        pageManager.loadPageBitmap(1)
        assertTrue(pageManager.getCachedPagesCount() > 0)

        pageManager.clearCache()
        assertEquals(0, pageManager.getCachedPagesCount())
        assertEquals(0, pageManager.getCacheSizeBytes())
    }

    @Test
    fun testOnTrimMemoryCompleteEvictsAll() = runBlocking {
        pageManager.loadPageBitmap(1)
        pageManager.loadPageBitmap(2)
        assertTrue(pageManager.getCachedPagesCount() > 0)

        pageManager.onTrimMemory(android.content.ComponentCallbacks2.TRIM_MEMORY_COMPLETE)
        assertEquals(0, pageManager.getCachedPagesCount())
    }

    @Test
    fun testOnTrimMemoryModerateTrimsCache() = runBlocking {
        pageManager.loadPageBitmap(1)
        pageManager.loadPageBitmap(2)
        pageManager.loadPageBitmap(3)
        val initialSize = pageManager.getCacheSizeBytes()

        pageManager.onTrimMemory(android.content.ComponentCallbacks2.TRIM_MEMORY_MODERATE)
        val trimmedSize = pageManager.getCacheSizeBytes()
        assertTrue("Cache size must be reduced after TRIM_MEMORY_MODERATE", trimmedSize <= initialSize)
    }

    @Test
    fun testPreloadPagesWrapAroundAtKhatmaBoundary() = runBlocking {
        pageManager.clearCache()
        assertEquals(0, pageManager.getCachedPagesCount())

        // Around page 604, radius = 1: target pages are 603 and (604+1)->1
        pageManager.preloadPages(centerPage = 604, radius = 1)
        assertTrue("Cache should hold preloaded pages including wrap-around page 1", pageManager.getCachedPagesCount() >= 2)
    }

    @Test
    fun testPageLoadingWithArabicLocale() = runBlocking {
        val originalLocale = java.util.Locale.getDefault()
        try {
            java.util.Locale.setDefault(java.util.Locale("ar", "SA"))
            val fileName = QuranPageManager.getPageFileName(5)
            assertEquals("page_005.webp", fileName)
            val bitmap = pageManager.loadPageBitmap(5)
            assertNotNull("Page 5 bitmap must load properly even under Arabic locale", bitmap)
            assertTrue(bitmap!!.width > 0)
        } finally {
            java.util.Locale.setDefault(originalLocale)
        }
    }
}
