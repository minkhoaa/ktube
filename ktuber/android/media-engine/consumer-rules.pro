# KTuber :media-engine consumer ProGuard/R8 rules
-keepattributes JavascriptInterface,*Annotation*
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

# Android API 34+ HttpEngine & Cronet / GMS CronetDynamite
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
