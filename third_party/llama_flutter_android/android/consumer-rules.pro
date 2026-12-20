# ProGuard/R8-Regeln des Plugins (THESTIA-PATCH 20.12.2026).
#
# WARUM DAS HIER LIEGT (GERÄTE-LOG Nothing Phone (2)): Die App baut
# ihre Releases MIT Verkleinerung (android/app/build.gradle.kts:
# isMinifyEnabled = true). R8 verkürzt dabei Klassen- und Methoden-
# namen - und die JNI-Brücke DIESES Plugins sucht Java-Seiten beim
# NAMEN (GetMethodID/FindClass). Der Absturz am Gerät war genau das:
#   "Abort message: 'No pending exception expected: java.lang.NoSuch-
#   MethodError: no non-static method "Lc12;.invoke(Ljava/lang/Object;)
#   Ljava/lang/Object;"'"
# Die Lambda-Klasse des Fortschritts-Rückrufs war zu "c12" verkürzt,
# ihre Methode "invoke" nicht mehr auffindbar - und am hängenden
# Fehler räumte ART die App ab. BEIDE Modelle, nur im Release.
#
# Diese Datei reist MIT dem Plugin (consumerProguardFiles in der
# build.gradle.kts) - jede App, die das Plugin einbindet, bekommt die
# Regeln automatisch. Doppelt liegen sie zusätzlich in
# android/app/proguard-rules.pro der App (Regel dort: gleiche Begründung).

# JNI: Klassen MIT nativen Methoden behalten Namen UND Member - sonst
# findet die Java_...-Zuordnung der .so nichts mehr (Standard-Regel
# jeder JNI-Bibliothek).
-keepclasseswithmembernames class * { native <methods>; }

# Die Klassen des Plugins: die JNI-Exporte suchen
# "com.write4me.llama_flutter_android.LlamaFlutterAndroidPlugin" beim
# Namen, und auch die Kotlin-Rückruf-Lambdas des Plugins leben in
# diesem Paket. Ohne die Regel landen sie als "a1"/"b2"/"c12" im APK.
-keep class com.write4me.llama_flutter_android.** { *; }

# Die Kotlin-Funktions-Typen: die Brücke nimmt Rückrufe als
# kotlin.jvm.functions.Function1 entgegen und ruft dessen Methode
# "invoke(Ljava/lang/Object;)Ljava/lang/Object;" per Namen auf.
# Interface UND Methoden müssen erhalten bleiben - das Interface
# dient der Brücke als Suchanker (siehe rufeRueckrufAuf in
# android/src/main/cpp/jni_wrapper.cpp).
-keep class kotlin.jvm.functions.** { *; }
