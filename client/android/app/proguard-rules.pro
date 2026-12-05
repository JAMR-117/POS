# Flutter Wrapper / Engine
-keep class io.flutter.app.** { *; }
-keep class io.flutter.plugin.** { *; }
-keep class io.flutter.util.** { *; }
-keep class io.flutter.view.** { *; }
-keep class io.flutter.** { *; }
-keep class io.flutter.plugins.** { *; }

# Plugins
-keep class com.tekartik.sqflite.** { *; }

# Suppress generic warnings
-dontwarn java.awt.**
-dontwarn javax.naming.**
-dontwarn sun.misc.**

# Suppress Google Play Core deferred components warnings
-dontwarn com.google.android.play.core.**
