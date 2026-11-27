package pt.tty.axil

import android.annotation.SuppressLint
import android.content.res.AssetManager
import android.os.Bundle
import android.webkit.WebView
import android.webkit.WebViewClient
import androidx.activity.OnBackPressedCallback
import androidx.appcompat.app.AppCompatActivity
import androidx.core.content.pm.PackageInfoCompat
import java.io.File
import java.io.FileNotFoundException
import java.io.FileOutputStream

class MainActivity : AppCompatActivity() {
    companion object {
        init { System.loadLibrary("app") }
    }

    private external fun nativeStart(dataDir: String, assetDir: String): Int
    private external fun nativeStop()

    private lateinit var webView: WebView

    private fun copyAssetTree(am: AssetManager, srcPath: String, dstDir: File, overwrite: Boolean) {
        val entries = am.list(srcPath) ?: return
        if (entries.isEmpty()) {
            if (!overwrite && dstDir.exists()) return
            try {
                am.open(srcPath).use { input ->
                    dstDir.parentFile?.mkdirs()
                    FileOutputStream(dstDir).use { output -> input.copyTo(output) }
                }
            } catch (_: FileNotFoundException) {
                // Empty or absent asset directory (e.g. optional seed/ tree).
            }
            return
        }
        dstDir.mkdirs()
        for (name in entries) {
            copyAssetTree(am, "$srcPath/$name", File(dstDir, name), overwrite)
        }
    }

    private fun unpackBundledAssets(dataDir: File): File {
        val htdocsDir = File(dataDir, "htdocs")
        val stampFile = File(dataDir, ".assets-version")
        val pkgInfo = packageManager.getPackageInfo(packageName, 0)
        val versionStamp = "${pkgInfo.versionName ?: "0"}-${PackageInfoCompat.getLongVersionCode(pkgInfo)}"

        val needsUnpack = !htdocsDir.exists() ||
            !stampFile.exists() ||
            stampFile.readText().trim() != versionStamp

        if (needsUnpack) {
            copyAssetTree(assets, "htdocs", htdocsDir, overwrite = true)
            copyAssetTree(assets, "seed", File(dataDir, "var"), overwrite = false)
            copyAssetTree(assets, "mods.load", File(dataDir, "mods.load"), overwrite = true)
            copyAssetTree(assets, "serve.allow", File(dataDir, "serve.allow"), overwrite = true)
            stampFile.writeText(versionStamp)
        }
        return htdocsDir
    }

    @SuppressLint("SetJavaScriptEnabled")
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val dataDir = filesDir.apply { mkdirs() }
        val assetDir = unpackBundledAssets(dataDir)
        val port = nativeStart(dataDir.absolutePath, assetDir.absolutePath)

        webView = WebView(this).apply {
            settings.javaScriptEnabled = true
            settings.domStorageEnabled = true
            webViewClient = WebViewClient()
            if (port > 0) {
                loadUrl("http://127.0.0.1:$port/")
            } else {
                loadData(
                    "<html><body><h2>Embedded server failed to start</h2></body></html>",
                    "text/html",
                    "utf-8"
                )
            }
        }
        setContentView(webView)

        onBackPressedDispatcher.addCallback(this, object : OnBackPressedCallback(true) {
            override fun handleOnBackPressed() {
                if (webView.canGoBack()) {
                    webView.goBack()
                } else {
                    isEnabled = false
                    onBackPressedDispatcher.onBackPressed()
                }
            }
        })
    }

    override fun onDestroy() {
        nativeStop()
        super.onDestroy()
    }
}
