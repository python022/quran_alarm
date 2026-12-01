package com.quran.alarm

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File
import javax.xml.parsers.DocumentBuilderFactory

class BuildSanityTest {

    private fun resolveManifestFile(): File {
        return listOf(
            File("src/main/AndroidManifest.xml"),
            File("app/src/main/AndroidManifest.xml")
        ).firstOrNull { it.exists() }
            ?: error("AndroidManifest.xml must exist in src/main or app/src/main")
    }

    @Test
    fun verifyZeroInternetPermissionInManifest() {
        val manifestFile = resolveManifestFile()
        val content = manifestFile.readText()
        assertFalse("BIND_ACCESSIBILITY_SERVICE must NOT be present", content.contains("BIND_ACCESSIBILITY_SERVICE"))
        assertFalse("BIND_DEVICE_ADMIN must NOT be present", content.contains("BIND_DEVICE_ADMIN"))
        assertFalse("REQUEST_IGNORE_BATTERY_OPTIMIZATIONS must NOT be present", content.contains("REQUEST_IGNORE_BATTERY_OPTIMIZATIONS"))
        assertTrue("SYSTEM_ALERT_WINDOW must be present for full-screen alarm overlay", content.contains("SYSTEM_ALERT_WINDOW"))

        val docFactory = DocumentBuilderFactory.newInstance().apply { isNamespaceAware = true }
        val doc = docFactory.newDocumentBuilder().parse(manifestFile)
        val androidNs = "http://schemas.android.com/apk/res/android"
        val toolsNs = "http://schemas.android.com/tools"
        val permissionNodes = doc.getElementsByTagName("uses-permission")
        var hasInternetRemoveRule = false
        for (i in 0 until permissionNodes.length) {
            val node = permissionNodes.item(i)
            val name = node.attributes?.getNamedItemNS(androidNs, "name")?.nodeValue.orEmpty()
            val toolsOp = node.attributes?.getNamedItemNS(toolsNs, "node")?.nodeValue.orEmpty()
            if (name == "android.permission.INTERNET") {
                assertTrue("android.permission.INTERNET must only appear with tools:node=\"remove\"", toolsOp == "remove")
                hasInternetRemoveRule = true
            }
            if (name == "android.permission.ACCESS_NETWORK_STATE") {
                assertTrue("android.permission.ACCESS_NETWORK_STATE must only appear with tools:node=\"remove\"", toolsOp == "remove")
            }
        }
        assertTrue("Source AndroidManifest.xml must actively strip INTERNET via tools:node=\"remove\"", hasInternetRemoveRule)
        assertTrue(
            "MainActivity must declare android.intent.category.LAUNCHER (not action.LAUNCHER) so app icon appears on Home Screen",
            content.contains("android.intent.category.LAUNCHER") && !content.contains("android.intent.action.LAUNCHER")
        )
    }

    @Test
    fun verifyZeroNetworkApisInProductionSource() {
        val sourceDir = listOf(File("src/main/java"), File("app/src/main/java")).first { it.exists() }
        val forbiddenApis = listOf("HttpURLConnection", "OkHttpClient", "Retrofit", "java.net.Socket", ".openStream(")
        val kotlinFiles = sourceDir.walkTopDown().filter { it.isFile && it.extension == "kt" }.toList()
        assertTrue("Production Kotlin files must be found", kotlinFiles.isNotEmpty())
        for (file in kotlinFiles) {
            val content = file.readText()
            for (api in forbiddenApis) {
                assertTrue("Forbidden network API $api found in ${file.name}", !content.contains(api))
            }
        }
    }
}
