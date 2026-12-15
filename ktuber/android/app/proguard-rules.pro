# Flutter & Kotlin rules
-keep class io.flutter.app.** { *; }
-keep class io.flutter.plugin.** { *; }
-keep class io.flutter.util.** { *; }
-keep class io.flutter.view.** { *; }
-keep class io.flutter.** { *; }
-keep class io.flutter.plugins.** { *; }

# KTuber application, Flutter Bridge & :media-engine
-keepattributes JavascriptInterface,*Annotation*
-keep class com.ktuber.ktuber.** { *; }
-keep class com.ktuber.mediaengine.** { *; }
-keepclassmembers class * {
    @android.webkit.JavascriptInterface <methods>;
}

# Narrow AndroidX Media3 rules (avoid wildcard `-keep class androidx.media3.**` which blocks R8 shrinking)
-keep class androidx.media3.exoplayer.dash.DashMediaSource$Factory { *; }
-keep class androidx.media3.exoplayer.hls.HlsMediaSource$Factory { *; }
-keep class androidx.media3.datasource.HttpEngineDataSource$Factory { *; }
-keep class androidx.media3.datasource.cronet.CronetDataSource$Factory { *; }
-keep class androidx.media3.session.DefaultMediaNotificationProvider { *; }
-keep class androidx.media3.datasource.DataSourceBitmapLoader { *; }
-dontwarn androidx.media3.**

# Cronet / Play Services CronetDynamite / API 34+ HttpEngine
-keep class org.chromium.net.** { *; }
-keep class com.google.android.gms.net.PlayServicesCronetProvider { *; }
-keep class com.google.android.gms.net.CronetProviderInstaller { *; }
-dontwarn org.chromium.net.**
-dontwarn com.google.android.gms.net.**
-dontwarn android.net.http.**

# OkHttp3 & Okio (OkHttp ships its own consumer ProGuard rules; only suppress optional JVM platform warnings)
-dontwarn okhttp3.**
-dontwarn okio.**
-dontwarn javax.annotation.**
-dontwarn org.conscrypt.**
-dontwarn org.bouncycastle.**
-dontwarn org.openjsse.**

# Kotlin Coroutines
-keepnames class kotlinx.coroutines.internal.MainDispatcherFactory {}
-keepnames class kotlinx.coroutines.CoroutineExceptionHandler {}
-keepclassmembers class kotlinx.coroutines.** {
    volatile <fields>;
}

# Suppress Play Core warnings
-dontwarn com.google.android.play.core.**
