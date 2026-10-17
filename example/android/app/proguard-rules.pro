# shared_preferences_android 2.5.0 calls its Pigeon JNI registrar by name from Dart and
# ships no keep rules, so R8 removes those methods and SharedPreferences.getInstance()
# fails in release builds (NoSuchMethodError on SharedPreferencesApiRegistrar.getAll).
# Remove once the plugin ships its own consumer rules.
-keep class io.flutter.plugins.sharedpreferences.** { *; }

# Kotlin runtime classes the JNI bindings (package:jni) look up by name.
-keep class kotlin.Unit { *; }
-keep class kotlin.Result { *; }
-keep class kotlin.Result$Failure { *; }
-keep class kotlin.coroutines.Continuation { *; }
-keep class kotlin.coroutines.intrinsics.IntrinsicsKt { *; }
-keep class kotlin.coroutines.intrinsics.CoroutineSingletons { *; }
-keep class kotlin.enums.EnumEntries { *; }
-keep class kotlin.jvm.internal.DefaultConstructorMarker { *; }
