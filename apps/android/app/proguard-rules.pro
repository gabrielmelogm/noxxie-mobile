# O código nativo do WebRTC chama estas classes pelo nome.
-keep class org.webrtc.** { *; }
-keep class org.jni_zero.** { *; }
-dontwarn org.webrtc.**
-dontwarn org.jni_zero.**
# O ML Kit cria estas classes pelo nome, lendo o manifesto.
-keep class * implements com.google.firebase.components.ComponentRegistrar { <init>(); }
