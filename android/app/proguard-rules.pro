# Setup › Allow Everything (KorieAdb).
# Conscrypt refers to classes of very old Android versions that Korie never runs on.
-dontwarn com.android.org.conscrypt.SSLParametersImpl
-dontwarn org.apache.harmony.xnet.provider.jsse.SSLParametersImpl
# libadb-android finds Conscrypt's exportKeyingMaterial by reflection (adb pairing).
-keep class org.conscrypt.** { *; }
# spake2-java (pairing) calls into native code; keep what the native side looks up.
-keep class io.github.muntashirakon.crypto.** { *; }
-keep class io.github.muntashirakon.adb.** { *; }
# Bouncy Castle: Korie's adb certificate.
-keep class org.bouncycastle.** { *; }
-dontwarn org.bouncycastle.**
