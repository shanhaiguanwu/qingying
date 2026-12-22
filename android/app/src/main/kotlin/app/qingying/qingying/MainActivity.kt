package app.qingying.qingying

import android.app.PictureInPictureParams
import android.content.ClipData
import android.content.Intent
import android.content.pm.PackageInfo
import android.content.pm.PackageManager
import android.content.pm.Signature
import android.content.res.Configuration
import android.provider.Settings
import android.net.Uri
import android.net.wifi.WifiManager
import android.os.Build
import android.util.Rational
import android.media.AudioManager
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import org.json.JSONObject
import java.io.File
import java.security.MessageDigest

class MainActivity : FlutterActivity() {
 private var platformChannel: MethodChannel? = null
 private var pendingPick: MethodChannel.Result? = null
 private var lock: WifiManager.MulticastLock? = null
 override fun configureFlutterEngine(engine: FlutterEngine) {
  super.configureFlutterEngine(engine)
  platformChannel = MethodChannel(engine.dartExecutor.binaryMessenger, "app.qingying/platform")
  platformChannel!!.setMethodCallHandler { call, result ->
   try { when(call.method) {
    "appVersion" -> {
     val info=packageManager.getPackageInfo(packageName,0)
     val code=if(Build.VERSION.SDK_INT>=28) info.longVersionCode else @Suppress("DEPRECATION") info.versionCode.toLong()
     result.success(mapOf("versionName" to info.versionName,"versionCode" to code))
    }
    "packageSigningInfo" -> {
     val info=packageSigningInfo(call.argument<String>("apkPath"))
     if(info==null) result.error("signing_unavailable","无法读取安装包签名信息",null)
     else result.success(info)
    }
    "sessionRead" -> result.success(SessionVault(this).read())
    "sessionSave" -> { SessionVault(this).save(call.argument<String>("value") ?: throw IllegalArgumentException("缺少会话")); result.success(null) }
    "sessionClear" -> { SessionVault(this).clear(); result.success(null) }
    "isEmulator" -> result.success(Build.FINGERPRINT.startsWith("generic") || Build.MODEL.contains("Emulator") || Build.MODEL.contains("sdk_gphone") || Build.HARDWARE == "goldfish" || Build.HARDWARE == "ranchu" || Build.PRODUCT.startsWith("sdk"))
    "pip" -> { if(Build.VERSION.SDK_INT>=26 && packageManager.hasSystemFeature("android.software.picture_in_picture")) { if(enterPictureInPictureMode(PictureInPictureParams.Builder().setAspectRatio(Rational(16,9)).build())) result.success(null) else result.error("unavailable","系统未允许进入画中画",null) } else result.error("unavailable","当前设备不支持画中画",null) }
    "pipStatus" -> result.success(Build.VERSION.SDK_INT>=26 && isInPictureInPictureMode)
    "pickVideo" -> { if(pendingPick!=null) result.error("busy","文件选择器正在打开",null) else { pendingPick=result; startActivityForResult(Intent(Intent.ACTION_OPEN_DOCUMENT).apply { type="video/*"; addCategory(Intent.CATEGORY_OPENABLE); addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION) },7201) } }
    "brightness" -> { val v=call.argument<Number>("value")?.toFloat()?:0.5f; window.attributes=window.attributes.apply { screenBrightness=v.coerceIn(0.01f,1f) }; result.success(null) }
    "brightnessReset" -> { window.attributes=window.attributes.apply { screenBrightness=-1f }; result.success(null) }
    "mediaLevels" -> { val audio=getSystemService(AUDIO_SERVICE) as AudioManager; val max=audio.getStreamMaxVolume(AudioManager.STREAM_MUSIC).coerceAtLeast(1); val brightness=window.attributes.screenBrightness.takeIf { it>=0 } ?: (Settings.System.getInt(contentResolver,Settings.System.SCREEN_BRIGHTNESS,128)/255f); result.success(mapOf("brightness" to brightness,"volume" to audio.getStreamVolume(AudioManager.STREAM_MUSIC).toDouble()/max)) }
    "volume" -> { val audio=getSystemService(AUDIO_SERVICE) as AudioManager; val v=(call.argument<Number>("value")?.toFloat()?:0.5f).coerceIn(0f,1f); audio.setStreamVolume(AudioManager.STREAM_MUSIC,(v*audio.getStreamMaxVolume(AudioManager.STREAM_MUSIC)).toInt(),0); result.success(null) }
    "multicast" -> { if(call.argument<Boolean>("enabled")==true) { if(lock==null) lock=(applicationContext.getSystemService(WIFI_SERVICE) as WifiManager).createMulticastLock("qingying-dlna").apply { setReferenceCounted(false) }; if(lock?.isHeld==false) lock?.acquire() } else if(lock?.isHeld==true) lock?.release(); result.success(null) }
    "downloadList" -> result.success(DownloadService.tasks(this))
    "downloadEnqueue" -> { val title=call.argument<String>("title")?:"视频"; val url=call.argument<String>("url")?:""; val headers=call.argument<Map<String,String>>("headers")?:emptyMap(); DownloadService.enqueue(this,title,url,JSONObject(headers),call.argument<String>("playlist"),call.argument<String>("hlsPlan")); result.success(null) }
    "downloadAction" -> { DownloadService.command(this,call.argument<String>("action")?:"",call.argument<String>("id")?:""); result.success(null) }
    "installUpdate" -> {
     val raw=call.argument<String>("path")?:throw IllegalArgumentException("缺少更新包")
     val dir=File(cacheDir,"updates").canonicalFile
     val file=File(raw).canonicalFile
     if(file.parentFile!=dir || !file.name.endsWith(".apk") || !file.isFile) throw IllegalArgumentException("更新包无效")
     if(Build.VERSION.SDK_INT>=26 && !packageManager.canRequestPackageInstalls()) {
      startActivity(Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,Uri.parse("package:$packageName")))
      result.success("permission")
     } else {
      val uri=FileProvider.getUriForFile(this,"$packageName.updatefileprovider",file)
      val intent=Intent(Intent.ACTION_VIEW).apply {
       setDataAndType(uri,"application/vnd.android.package-archive")
       clipData=ClipData.newRawUri("",uri)
       addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
      }
      startActivity(intent)
      result.success("started")
     }
    }
    else -> result.notImplemented()
   }} catch(e:Exception) { result.error("platform",e.message,null) }
  }
  }
  @Suppress("DEPRECATION")
  private fun packageSigningInfo(apkPath: String?): Map<String, Any>? {
   val flags=if(Build.VERSION.SDK_INT>=Build.VERSION_CODES.P) PackageManager.GET_SIGNING_CERTIFICATES else PackageManager.GET_SIGNATURES
   val info: PackageInfo?=if(apkPath==null) packageManager.getPackageInfo(packageName,flags) else packageManager.getPackageArchiveInfo(apkPath,flags)
   if(info==null) return null
   val signatures: Array<Signature> = if(Build.VERSION.SDK_INT>=Build.VERSION_CODES.P) {
    info.signingInfo?.apkContentsSigners ?: emptyArray()
   } else {
    info.signatures ?: emptyArray()
   }
   val signers=signatures.map { signature ->
    MessageDigest.getInstance("SHA-256").digest(signature.toByteArray())
     .joinToString("") { byte -> (byte.toInt() and 0xFF).toString(16).padStart(2,'0') }
   }.distinct().sorted()
   val id=info.packageName ?: return null
   if(signers.isEmpty()) return null
   val code=if(Build.VERSION.SDK_INT>=Build.VERSION_CODES.P) info.longVersionCode else info.versionCode.toLong()
   return mapOf("packageName" to id,"versionCode" to code,"signerSha256" to signers)
  }
  override fun onPictureInPictureModeChanged(active: Boolean, configuration: Configuration) {
  super.onPictureInPictureModeChanged(active, configuration)
  platformChannel?.invokeMethod("pipChanged", active)
 }
 override fun onActivityResult(requestCode:Int,resultCode:Int,data:Intent?) {
  super.onActivityResult(requestCode,resultCode,data)
  if(requestCode==7201) { val uri=if(resultCode==RESULT_OK)data?.data else null; if(uri!=null) { try { contentResolver.takePersistableUriPermission(uri,Intent.FLAG_GRANT_READ_URI_PERMISSION) } catch(_:Exception){} };pendingPick?.success(uri?.toString());pendingPick=null }
 }
 override fun onDestroy() { if(lock?.isHeld==true)lock?.release();super.onDestroy() }
}
