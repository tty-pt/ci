package pt.tty.axil

import android.Manifest
import android.annotation.SuppressLint
import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.Intent
import android.content.pm.PackageManager
import android.content.res.AssetManager
import android.net.Uri
import android.os.Bundle
import android.util.Log
import android.view.ViewGroup
import android.webkit.PermissionRequest
import android.webkit.ValueCallback
import android.webkit.WebChromeClient
import android.webkit.WebResourceError
import android.webkit.WebResourceRequest
import android.webkit.WebView
import android.webkit.WebViewClient
import android.widget.FrameLayout
import androidx.activity.OnBackPressedCallback
import androidx.activity.enableEdgeToEdge
import androidx.activity.result.contract.ActivityResultContracts
import androidx.appcompat.app.AppCompatActivity
import androidx.core.content.ContextCompat
import androidx.core.content.pm.PackageInfoCompat
import androidx.core.view.ViewCompat
import androidx.core.view.WindowInsetsCompat
import java.io.File
import java.io.FileNotFoundException
import java.io.FileOutputStream

class MainActivity : AppCompatActivity() {
    companion object {
        private const val TAG = "AxilApp"
        init { System.loadLibrary("app") }
    }

    private external fun nativeStart(dataDir: String, assetDir: String): Int
    private external fun nativeStop()

    private lateinit var webView: WebView
    private var pendingFileCallback: ValueCallback<Array<Uri>>? = null
    private var pendingPermissionRequest: PermissionRequest? = null
    private var pendingWebResources: List<String> = emptyList()

    private val fileChooserLauncher = registerForActivityResult(
        ActivityResultContracts.StartActivityForResult()
    ) { result ->
        val callback = pendingFileCallback
        pendingFileCallback = null
        if (callback == null) return@registerForActivityResult

        val data = result.data
        val uris: Array<Uri>? = when {
            result.resultCode != Activity.RESULT_OK -> null
            data?.clipData != null -> {
                val clip = data.clipData!!
                Array(clip.itemCount) { i -> clip.getItemAt(i).uri }
            }
            else -> WebChromeClient.FileChooserParams.parseResult(result.resultCode, data)
        }
        callback.onReceiveValue(uris)
    }

    private val permissionLauncher = registerForActivityResult(
        ActivityResultContracts.RequestMultiplePermissions()
    ) { grants ->
        val request = pendingPermissionRequest
        val resources = pendingWebResources
        pendingPermissionRequest = null
        pendingWebResources = emptyList()
        if (request == null) return@registerForActivityResult

        val grantedResources = resources.filter { res ->
            when (res) {
                PermissionRequest.RESOURCE_AUDIO_CAPTURE ->
                    grants[Manifest.permission.RECORD_AUDIO] == true ||
                    ContextCompat.checkSelfPermission(this, Manifest.permission.RECORD_AUDIO) == PackageManager.PERMISSION_GRANTED
                PermissionRequest.RESOURCE_VIDEO_CAPTURE ->
                    grants[Manifest.permission.CAMERA] == true ||
                    ContextCompat.checkSelfPermission(this, Manifest.permission.CAMERA) == PackageManager.PERMISSION_GRANTED
                else -> false
            }
        }
        if (grantedResources.isNotEmpty()) {
            request.grant(grantedResources.toTypedArray())
        } else {
            request.deny()
        }
    }

    private fun isLocalAppUri(uri: Uri): Boolean {
        val scheme = uri.scheme?.lowercase() ?: return false
        if (scheme != "http" && scheme != "https") return false
        val host = uri.host?.lowercase() ?: return false
        return host == "127.0.0.1" || host == "localhost"
    }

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
        enableEdgeToEdge()
        super.onCreate(savedInstanceState)
        val dataDir = filesDir.apply { mkdirs() }
        val assetDir = unpackBundledAssets(dataDir)
        val port = nativeStart(dataDir.absolutePath, assetDir.absolutePath)

        webView = WebView(this).apply {
            settings.javaScriptEnabled = true
            settings.domStorageEnabled = true
            if (BuildConfig.CAP_AUDIO || BuildConfig.CAP_CAMERA) {
                settings.mediaPlaybackRequiresUserGesture = false
            }

            webViewClient = object : WebViewClient() {
                private var mainFrameFailed = false

                override fun shouldOverrideUrlLoading(
                    view: WebView?,
                    request: WebResourceRequest?
                ): Boolean {
                    val uri = request?.url ?: return false
                    if (isLocalAppUri(uri)) return false
                    val scheme = uri.scheme?.lowercase() ?: return false
                    if (scheme == "http" || scheme == "https" || scheme == "mailto" || scheme == "tel") {
                        try {
                            startActivity(Intent(Intent.ACTION_VIEW, uri))
                        } catch (_: ActivityNotFoundException) {
                            Log.w(TAG, "No activity for external URI: $uri")
                        }
                        return true
                    }
                    return false
                }

                override fun onReceivedError(
                    view: WebView?,
                    request: WebResourceRequest?,
                    error: WebResourceError?
                ) {
                    super.onReceivedError(view, request, error)
                    if (request?.isForMainFrame == true) {
                        mainFrameFailed = true
                        Log.e(TAG, "Main frame load error: ${error?.errorCode} ${error?.description} (${request.url})")
                    }
                }

                override fun onPageFinished(view: WebView?, url: String?) {
                    super.onPageFinished(view, url)
                    if (mainFrameFailed || url.isNullOrBlank()) {
                        mainFrameFailed = false
                        return
                    }
                    Log.i(TAG, "Page loaded: $url")
                    view?.evaluateJavascript(
                        "(function(){return document.body?document.body.innerText.trim().length:0;})()"
                    ) { len ->
                        Log.i(TAG, "Page ready: $url (textLen=$len)")
                    }
                }
            }

            webChromeClient = object : WebChromeClient() {
                override fun onShowFileChooser(
                    webView: WebView?,
                    filePathCallback: ValueCallback<Array<Uri>>?,
                    fileChooserParams: FileChooserParams?
                ): Boolean {
                    pendingFileCallback?.onReceiveValue(null)
                    pendingFileCallback = filePathCallback
                    val intent = fileChooserParams?.createIntent() ?: return false
                    return try {
                        fileChooserLauncher.launch(intent)
                        true
                    } catch (_: ActivityNotFoundException) {
                        pendingFileCallback?.onReceiveValue(null)
                        pendingFileCallback = null
                        false
                    }
                }

                override fun onPermissionRequest(request: PermissionRequest?) {
                    if (request == null) return
                    val allowedResources = mutableListOf<String>()
                    val neededPerms = mutableListOf<String>()
                    for (res in request.resources) {
                        when (res) {
                            PermissionRequest.RESOURCE_AUDIO_CAPTURE -> if (BuildConfig.CAP_AUDIO) {
                                allowedResources.add(res)
                                if (ContextCompat.checkSelfPermission(
                                        this@MainActivity,
                                        Manifest.permission.RECORD_AUDIO
                                    ) != PackageManager.PERMISSION_GRANTED
                                ) {
                                    neededPerms.add(Manifest.permission.RECORD_AUDIO)
                                }
                            }
                            PermissionRequest.RESOURCE_VIDEO_CAPTURE -> if (BuildConfig.CAP_CAMERA) {
                                allowedResources.add(res)
                                if (ContextCompat.checkSelfPermission(
                                        this@MainActivity,
                                        Manifest.permission.CAMERA
                                    ) != PackageManager.PERMISSION_GRANTED
                                ) {
                                    neededPerms.add(Manifest.permission.CAMERA)
                                }
                            }
                        }
                    }
                    if (allowedResources.isEmpty()) {
                        request.deny()
                        return
                    }
                    if (neededPerms.isEmpty()) {
                        request.grant(allowedResources.toTypedArray())
                    } else {
                        pendingPermissionRequest?.deny()
                        pendingPermissionRequest = request
                        pendingWebResources = allowedResources
                        permissionLauncher.launch(neededPerms.distinct().toTypedArray())
                    }
                }

                override fun onPermissionRequestCanceled(request: PermissionRequest?) {
                    if (pendingPermissionRequest == request) {
                        pendingPermissionRequest = null
                        pendingWebResources = emptyList()
                    }
                }
            }

            if (port > 0) {
                val url = "http://127.0.0.1:$port/"
                Log.i(TAG, "Server started on $url")
                loadUrl(url)
            } else {
                Log.e(TAG, "Embedded server failed to start")
                loadData(
                    "<html><body><h2>Embedded server failed to start</h2></body></html>",
                    "text/html",
                    "utf-8"
                )
            }
        }
        val root = FrameLayout(this).apply {
            addView(
                webView,
                FrameLayout.LayoutParams(
                    ViewGroup.LayoutParams.MATCH_PARENT,
                    ViewGroup.LayoutParams.MATCH_PARENT
                )
            )
        }
        setContentView(root)
        ViewCompat.setOnApplyWindowInsetsListener(root) { v, windowInsets ->
            val bars = windowInsets.getInsets(
                WindowInsetsCompat.Type.systemBars() or WindowInsetsCompat.Type.ime()
            )
            v.setPadding(bars.left, bars.top, bars.right, bars.bottom)
            windowInsets
        }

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
        pendingFileCallback?.onReceiveValue(null)
        pendingFileCallback = null
        pendingPermissionRequest?.deny()
        pendingPermissionRequest = null
        if (isFinishing) {
            nativeStop()
        }
        super.onDestroy()
    }
}
