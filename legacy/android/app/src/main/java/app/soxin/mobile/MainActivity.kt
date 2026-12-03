package app.soxin.mobile

import android.app.Activity
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.Typeface
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.view.View
import android.view.WindowInsets
import android.webkit.*
import android.view.ViewGroup.LayoutParams.WRAP_CONTENT
import android.widget.*
import org.json.JSONObject
import java.net.HttpURLConnection
import java.net.URL
import java.util.UUID
import java.util.concurrent.Executors
import javax.crypto.Mac
import javax.crypto.spec.SecretKeySpec

class MainActivity : Activity() {
    private val executor = Executors.newSingleThreadExecutor()
    private lateinit var panel: LinearLayout
    private lateinit var status: TextView
    private var picker: ValueCallback<Array<Uri>>? = null
    private var web: WebView? = null
    private val origin = "http://127.0.0.1:4321"
    private var busy = false
    @Volatile private var foreground = false

    override fun onCreate(state: Bundle?) {
        super.onCreate(state)
        setup()
        if (getPreferences(0).contains("installed") && allowed()) launch()
    }
    private fun allowed() = checkSelfPermission(Termux.permission) == PackageManager.PERMISSION_GRANTED
    private fun button(label: String, action: () -> Unit) {
        panel.addView(Button(this).apply { text = label; setOnClickListener { if (!busy) action() } })
    }
    private fun showScreen(content: View) {
        if (Build.VERSION.SDK_INT < 35) {
            setContentView(content)
            return
        }
        val root = FrameLayout(this).apply {
            setBackgroundColor(android.graphics.Color.WHITE)
            addView(content)
            setOnApplyWindowInsetsListener { view, insets ->
                val edges = insets.getInsets(WindowInsets.Type.systemBars() or
                    WindowInsets.Type.displayCutout() or WindowInsets.Type.ime())
                view.setPadding(edges.left, edges.top, edges.right, edges.bottom)
                WindowInsets.CONSUMED
            }
        }
        setContentView(root)
        root.requestApplyInsets()
    }
    private fun setup() {
        panel = LinearLayout(this).apply { orientation = LinearLayout.VERTICAL; setPadding(32,40,32,32) }
        val iconSize = (resources.displayMetrics.density * 64).toInt()
        panel.addView(ImageView(this).apply {
            setImageResource(R.drawable.soxin_launcher_art)
            importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_NO
        }, iconSize, iconSize)
        panel.addView(TextView(this).apply {
            text = getString(R.string.app_name)
            textSize = 28f
            setTypeface(typeface, Typeface.BOLD)
            setPadding(0, 0, 0, (resources.displayMetrics.density * 12).toInt())
        }, WRAP_CONTENT, WRAP_CONTENT)
        val scroll = ScrollView(this)
        scroll.addView(panel)
        showScreen(scroll)
        status = TextView(this)
        panel.addView(status)
        val installed = runCatching { packageManager.getPackageInfo("com.termux",0) }.getOrNull()
        if (installed == null) {
            status.text = "Install Termux from F-Droid, open it once, then reopen SoXin."
            button("Get Termux") { startActivity(Intent(Intent.ACTION_VIEW,Uri.parse("https://f-droid.org/packages/com.termux/"))) }
            return
        }
        val version=installed.versionName.orEmpty().substringBefore('+').split('.')
        if (version.firstOrNull()=="0" && (version.getOrNull(1)?.toIntOrNull() ?: 0)<109) {
            status.text="Update Termux to version 0.109 or later to receive command results."
            button("Update Termux") { startActivity(Intent(Intent.ACTION_VIEW,Uri.parse("https://f-droid.org/packages/com.termux/"))) }
            return
        }
        status.text = "Open Termux once. Set allow-external-apps = true in ~/.termux/termux.properties and run termux-reload-settings. Then grant SoXin command permission."
        button("Open Termux") { packageManager.getLaunchIntentForPackage("com.termux")?.let { startActivity(it) } }
        button("Grant command permission") { requestPermissions(arrayOf(Termux.permission), 1) }
        button("Set up and open SoXin") {
            val prefs=getPreferences(0)
            if (prefs.contains("installed") && !busy) prefs.edit().clear().apply()
            launch()
        }
        button("Sign in to Codex") { operation(Operation.LOGIN) }
        button("Verify both model roles") { operation(Operation.CHECK) }
    }
    private fun work(action: () -> Unit) {
        if (busy) return
        if (!allowed()) { status.text="Grant the Termux command permission first."; return }
        busy=true
        executor.execute {
            try { action() }
            catch (e: Exception) { runOnUiThread { status.text=e.message ?: "Termux operation failed. Check permissions and retry." } }
            finally { runOnUiThread { busy=false } }
        }
    }
    private fun step(op: Operation) {
        runOnUiThread { status.text="Running " + op.name.lowercase() + "…" }
        val ready: (() -> Boolean)? = if (op == Operation.START) { { health() != null } } else null
        val result=Termux.run(this,op,ready)
        check(result.code==0) { op.name + " failed. Check Termux settings and connectivity, then retry." }
    }
    private fun operation(op: Operation) = work {
        step(op)
        runOnUiThread { status.text = op.name + " completed." }
    }
    private fun health(): JSONObject? = runCatching {
        val nonce=UUID.randomUUID().toString()
        val conn=URL("$origin/api/health?n=$nonce").openConnection() as HttpURLConnection
        val json=try {
            conn.connectTimeout=1500; conn.readTimeout=2000; conn.instanceFollowRedirects=false
            JSONObject(conn.inputStream.bufferedReader().use { it.readText() })
        } finally { conn.disconnect() }
        val release=Termux.release(this)
        val mac=Mac.getInstance("HmacSHA256")
        mac.init(SecretKeySpec(Termux.key(this).toByteArray(),"HmacSHA256"))
        val proof=mac.doFinal("$nonce:$release".toByteArray()).joinToString("") { "%02x".format(it) }
        check(json.getString("release")==release && json.getString("proof")==proof && json.getString("mode")=="App")
        json
    }.getOrNull()
    private fun launch() = work {
        val prefs=getPreferences(0)
        val release=Termux.release(this)
        if (health()==null) {
            if (prefs.getString("installed","")!=release) {
                for(op in listOf(Operation.PROBE,Operation.DEPENDENCIES,Operation.INSTALL)) {
                    if (!prefs.getBoolean(release+op.name,false)) {
                        step(op)
                        prefs.edit().putBoolean(release+op.name,true).commit()
                    }
                }
            }
            step(Operation.START)
        }
        check(health()!=null) { "Service identity check failed. Check the Termux service log." }
        prefs.edit().putString("installed",release).apply()
        runOnUiThread { if (!isDestroyed) dashboard() }
    }
    private fun dashboard() {
        val view=WebView(this)
        web=view
        view.settings.apply { javaScriptEnabled=true; domStorageEnabled=true; allowFileAccess=false; allowContentAccess=false }
        view.webViewClient=object:WebViewClient() {
            override fun shouldOverrideUrlLoading(v:WebView,r:WebResourceRequest):Boolean {
                val u=r.url
                if (u.scheme=="http" && u.encodedAuthority=="127.0.0.1:4321") return false
                if (r.isForMainFrame && u.scheme in listOf("http","https")) runCatching { startActivity(Intent(Intent.ACTION_VIEW,u)) }
                return true
            }
        }
        view.webChromeClient=object:WebChromeClient() {
            override fun onShowFileChooser(v:WebView, callback:ValueCallback<Array<Uri>>, params:FileChooserParams):Boolean {
                picker?.onReceiveValue(null); picker=callback
                val intent=Intent(Intent.ACTION_OPEN_DOCUMENT).addCategory(Intent.CATEGORY_OPENABLE).setType("image/*")
                intent.putExtra(Intent.EXTRA_ALLOW_MULTIPLE,params.mode==FileChooserParams.MODE_OPEN_MULTIPLE)
                startActivityForResult(intent,2)
                return true
            }
        }
        showScreen(view)
        val stamp=System.currentTimeMillis().toString()
        val mac=Mac.getInstance("HmacSHA256")
        mac.init(SecretKeySpec(Termux.key(this).toByteArray(),"HmacSHA256"))
        val grant=mac.doFinal((stamp+":dashboard-session").toByteArray()).joinToString("") { "%02x".format(it) }
        view.loadUrl("$origin/#chat",mapOf("X-SoXin-Session" to "$stamp:$grant"))
        syncSchedule()
    }
    private val scheduleCheck = Runnable { syncSchedule() }
    private fun syncSchedule() {
        val view=web ?: return
        executor.execute {
            if (health()?.optBoolean("configured")==true) {
                val prefs=getSharedPreferences("sync",Context.MODE_PRIVATE)
                if (foreground && prefs.getBoolean("deferred",false)) {
                    val result=runCatching { Termux.run(this,Operation.SYNC) }.getOrNull()
                    if (result!=null) {
                        val edit=prefs.edit().putBoolean("deferred",false).putLong("attempt",System.currentTimeMillis())
                        if (result.status=="Synchronized") edit.putLong("success",System.currentTimeMillis())
                        edit.apply()
                    }
                }
                DailySync.schedule(applicationContext)
            }
            runOnUiThread { if(web===view && foreground && !isDestroyed) { view.removeCallbacks(scheduleCheck); view.postDelayed(scheduleCheck,30000L) } }
        }
    }
    override fun onResume() {
        super.onResume()
        foreground=true
        syncSchedule()
    }
    override fun onPause() {
        foreground=false
        web?.removeCallbacks(scheduleCheck)
        syncSchedule()
        super.onPause()
    }
    override fun onActivityResult(requestCode:Int,resultCode:Int,data:Intent?) {
        super.onActivityResult(requestCode,resultCode,data)
        if(requestCode==2) {
            val clip=data?.clipData
            val uris=if (resultCode!=RESULT_OK) null else if(clip!=null) Array(clip.itemCount){clip.getItemAt(it).uri} else data?.data?.let{arrayOf(it)}
            picker?.onReceiveValue(uris?.filter { it.scheme=="content" }?.toTypedArray()); picker=null
        }
    }
    override fun onBackPressed() {
        val v=web
        if(v==null) super.onBackPressed() else if(v.canGoBack()) v.goBack() else {
            v.removeCallbacks(scheduleCheck); web=null; setup(); v.destroy()
        }
    }
    override fun onDestroy() {
        web?.removeCallbacks(scheduleCheck); web?.destroy(); web=null
        picker?.onReceiveValue(null); executor.shutdownNow()
        super.onDestroy()
    }
}
