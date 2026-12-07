# Flutter Play Core deferred components (unused in standalone APK)
-dontwarn com.google.android.play.core.**

# TensorFlow Lite (tflite_flutter YOLO model & optional GPU delegate references)
-keep class org.tensorflow.lite.** { *; }
-dontwarn org.tensorflow.lite.**
-dontwarn org.tensorflow.lite.gpu.**

# Google ML Kit Barcode Scanning
-keep class com.google.mlkit.** { *; }
-keep class com.google.android.gms.internal.mlkit_vision_barcode.** { *; }
-dontwarn com.google.mlkit.**
