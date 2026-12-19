package com.thestia.app

import android.app.Activity
import android.app.Application
import android.bluetooth.BluetoothManager
import android.bluetooth.le.AdvertiseCallback
import android.bluetooth.le.AdvertiseData
import android.bluetooth.le.AdvertiseSettings
import android.content.Context
import android.content.Intent
import android.os.Bundle
import android.view.WindowManager
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

/**
 * MainActivity mit drei Zusatzaufgaben:
 *  1. FLAG_SECURE verhindert Screenshots und Screen-Recording (Privatsphäre:
 *     Keine Fotos/Chats anderer Nutzer via Screenshot teilbar).
 *  2. Transit Spark (v0.9.0): BLE-Advertising über einen nativen
 *     Platform-Channel ("thestia/transit_ble"). Bewusst KEIN Plugin:
 *     flutter_ble_peripheral 3.1.0 kompiliert mit dem aktuellen
 *     Kotlin-Setup nicht (Argument-Type-Mismatch im Plugin-Code) - der
 *     eigene Channel ist minimal, wartbar und dependency-frei.
 *     Scanning läuft separat über flutter_blue_plus.
 *  3. Play Integrity (v0.9.0, nur Play-Flavor): Channel "thestia/integrity"
 *     für App-/Geräte-Attestierung bei der Video-Verifizierung. Der
 *     eigentliche Helper liegt im Play-Source-Set und wird per
 *     Reflection aufgerufen (F-Droid baut ohne ihn).
 */
// BASIS (15.12.2026): FlutterFragmentActivity statt FlutterActivity -
// local_auth (Biometrie-Entsperren) braucht den Fragment-Host für den
// BiometricPrompt. Ohne das wirft das Plugin beim Aufruf.
class MainActivity : FlutterFragmentActivity() {
    private val channelName = "thestia/transit_ble"
    private val integrityChannelName = "thestia/integrity"
    private val appChannelName = "thestia/app"

    /**
     * Datei direkt in den Dateien speichern (19.12.2026, Nutzerwunsch:
     * "Wenn ich die json haben will, kann ich sie nur teilen und sehe
     * keine Option sie in meinen Dateien zu speichern."). Eigener Kanal
     * statt file_selector: der Fork third_party/file_selector_android
     * implementiert getSaveLocation nicht.
     */
    private val dateiSpeicherChannelName = "thestia/datei_speicher"

    /** Anfrage-Code für den System-Speicherdialog (ACTION_CREATE_DOCUMENT). */
    private val speicherAnfrage = 7442

    /** Das wartende Ergebnis des Speicherdialogs (null = keins offen). */
    private var pendingSaveResult: MethodChannel.Result? = null

    /** Der zu schreibende Inhalt für den offenen Speicherdialog. */
    private var pendingSaveInhalt: String? = null

    /** Der vorgeschlagene Dateiname für den offenen Speicherdialog. */
    private var pendingSaveName: String? = null
    private var advertiser: android.bluetooth.le.BluetoothLeAdvertiser? = null
    private var advertiseCallback: AdvertiseCallback? = null

    /** Hardware-gebundener Schluessel (Sicherheits-Checkliste Punkt 3). */
    private val hardwareKeystore by lazy { HardwareKeystore(this) }

    /** Wurde der Lifecycle-Callback fuer FLAG_SECURE schon registriert? */
    private var secureCallbackRegistered = false

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // FLAG_SECURE verhindert Screenshots und Screen-Recording.
        // Schützt die Privatsphäre: Keine Fotos/Chats anderer Nutzer
        // können via Screenshot unkontrolliert weitergegeben werden.
        // Ausnahme: Store-Screenshot-Builds (Manifest-Meta "allowScreenshots"
        // via THESTIA_ALLOW_SCREENSHOTS=true) - NUR für eigene
        // Play-Store-Bilder, niemals verteilen.
        if (!screenshotsAllowed()) {
            window.setFlags(
                WindowManager.LayoutParams.FLAG_SECURE,
                WindowManager.LayoutParams.FLAG_SECURE
            )
            // ... und fuer jede Activity, die NICHT von uns kommt - vor
            // allem der Bild-Crop aus image_cropper
            // (com.yalantis.ucrop.UCropActivity). Dort war der
            // Screenshot-Schutz vorher nicht gesetzt: auf dem
            // Profilbild-Screen konnte also ein Foto gemacht werden.
            secureOtherActivities()
        }
    }

    /**
     * Setzt FLAG_SECURE auf jede Activity, die nicht von uns stammt.
     *
     * WARUM (03.11.2026): FLAG_SECURE wurde bisher nur in der
     * MainActivity gesetzt. Der Bild-Crop (image_cropper) oeffnet eine
     * eigene Activity - auf ihr war der Screenshot-Schutz nicht
     * gesetzt. Die Activity laesst sich nicht von uns ableiten (sie
     * stammt aus dem Plugin), also registriert die App einen
     * Lifecycle-Callback, der das Flag bei jeder Activity setzt.
     *
     * Der Callback wird nur registriert, wenn Screenshots verboten
     * sind - der Store-Screenshot-Build bleibt unberuehrt.
     */
    private fun secureOtherActivities() {
        if (secureCallbackRegistered) return
        secureCallbackRegistered = true
        application.registerActivityLifecycleCallbacks(
            object : Application.ActivityLifecycleCallbacks {
                override fun onActivityCreated(activity: Activity, savedInstanceState: Bundle?) {
                    if (activity is MainActivity) return
                    activity.window.setFlags(
                        WindowManager.LayoutParams.FLAG_SECURE,
                        WindowManager.LayoutParams.FLAG_SECURE
                    )
                }

                override fun onActivityStarted(activity: Activity) {}
                override fun onActivityResumed(activity: Activity) {}
                override fun onActivityPaused(activity: Activity) {}
                override fun onActivityStopped(activity: Activity) {}
                override fun onActivitySaveInstanceState(activity: Activity, outState: Bundle) {}
                override fun onActivityDestroyed(activity: Activity) {}
            }
        )
    }

    /**
     * Dürfen in diesem Build Screenshots gemacht werden?
     *
     * NUR die interne Screenshot-APK (Build mit
     * THESTIA_ALLOW_SCREENSHOTS=true) darf das. Alle Store-Releases
     * behalten FLAG_SECURE - sonst könnte jeder ein Foto eines Chats
     * oder eines fremden Profils machen.
     *
     * WICHTIG (31.10.2026): der TYP des Manifest-Werts ist nicht
     * stabil. aapt2 kompiliert "true"/"false" als BOOLEAN, nicht als
     * String - im Manifest steht dann
     *
     *     android:value(0x01010024)=false
     *
     * und nicht mehr `= (Raw: "false")`. Bundle.getString liefert bei
     * einem Boolean NULL, Bundle.getBoolean bei einem String FALSE.
     * Wer nur eine der beiden Varianten prüft, bekommt deshalb immer
     * "nein" - und die Screenshot-APK wäre eine APK, in der sich kein
     * Screenshot aufnehmen lässt.
     */
    private fun screenshotsAllowed(): Boolean {
        return try {
            val info = packageManager.getApplicationInfo(
                packageName,
                android.content.pm.PackageManager.GET_META_DATA
            )
            val meta = info.metaData ?: return false
            // Zuerst der String-Fall (falls aapt2 den Wert als String
            // kompiliert hat).
            val alsString = meta.getString("allowScreenshots")
            if (alsString != null) {
                return alsString.equals("true", ignoreCase = true)
            }
            // Sonst der Boolean-Fall - der ist der Normalfall.
            meta.getBoolean("allowScreenshots")
        } catch (_: Exception) {
            // Fail-closed: im Zweifel bleibt FLAG_SECURE stehen.
            false
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            channelName
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "startAdvertise" -> {
                    val token = call.argument<String>("token") ?: ""
                    // Jitter-Zyklus kommt aus Dart (transit_ble_privacy.dart).
                    // Default 30 s, falls ein alter Client den Wert nicht
                    // mitschickt - sonst wuerde dort der starre Takt laufen.
                    val cycleMs = call.argument<Int>("cycleMs") ?: 30_000
                    startAdvertise(token, cycleMs, result)
                }
                "stopAdvertise" -> {
                    stopAdvertise()
                    result.success(true)
                }
                else -> result.notImplemented()
            }
        }
        // Play Integrity (v0.9.0, Manipulationsschutz): Der Helper liegt
        // im Play-Source-Set und existiert in F-Droid-Builds NICHT -
        // deshalb Reflection statt direktem Aufruf (kompiliert überall).
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            integrityChannelName
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "requestToken" -> requestIntegrityToken(call, result)
                else -> result.notImplemented()
            }
        }
        // App-Neustart (15.12.2026): Sicherheits-Updates können einen
        // Neustart verlangen - die App leitet ihn selbst ein.
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            appChannelName
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "restart" -> {
                    result.success(null)
                    neustarten()
                }
                else -> result.notImplemented()
            }
        }
        // Hardware-gebundener Schluessel (15.12.2026, Sicherheits-
        // Checkliste Punkt 3): AES in AndroidKeyStore, an die Nutzer-
        // Authentifizierung gebunden. Die Logik liegt in
        // HardwareKeystore.kt, hier wird nur angeschlossen.
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "thestia/hardware_keystore"
        ).setMethodCallHandler { call, result ->
            hardwareKeystore.rufe(call, result)
        }
        // Datei direkt in den Dateien speichern (19.12.2026): der
        // System-Speicherdialog (ACTION_CREATE_DOCUMENT), der Inhalt
        // wird an den gewählten Ort geschrieben. Abbrechen ist KEIN
        // Fehler - es kommt null zurück.
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            dateiSpeicherChannelName
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "sichern" -> dateiSichern(call, result)
                else -> result.notImplemented()
            }
        }
    }

    /**
     * Öffnet den System-Speicherdialog und merkt sich Inhalt und Ergebnis.
     *
     * DER WEG: ACTION_CREATE_DOCUMENT (Storage Access Framework). Der
     * Nutzer wählt Ort und Namen - danach schreibt die App den Inhalt
     * direkt dorthin (siehe onActivityResult). Das Ergebnis für Flutter
     * kommt erst dort: Erfolg = Anzeigename der Datei, Abbruch = null,
     * Fehler = error.
     */
    private fun dateiSichern(
        call: io.flutter.plugin.common.MethodCall,
        result: MethodChannel.Result
    ) {
        val name = call.argument<String>("name") ?: "thestia_data_export.json"
        val inhalt = call.argument<String>("inhalt") ?: ""
        val mime = call.argument<String>("mimeType") ?: "application/json"
        if (pendingSaveResult != null) {
            // Es läuft schon ein Speichervorgang - nicht überlagern.
            result.error("LAUFEND", "Es läuft bereits ein Speichervorgang", null)
            return
        }
        try {
            val intent = Intent(Intent.ACTION_CREATE_DOCUMENT).apply {
                addCategory(Intent.CATEGORY_OPENABLE)
                type = mime
                putExtra(Intent.EXTRA_TITLE, name)
            }
            pendingSaveResult = result
            pendingSaveInhalt = inhalt
            pendingSaveName = name
            startActivityForResult(intent, speicherAnfrage)
        } catch (e: Exception) {
            pendingSaveResult = null
            pendingSaveInhalt = null
            pendingSaveName = null
            android.util.Log.e("ThestiaDatei", "Kein Speicherdialog: $e")
            try {
                result.error("FEHLER", "Kein Speicherdialog verfügbar", null)
            } catch (_: Exception) {
            }
        }
    }

    /**
     * Schreibt den Inhalt an den vom Nutzer gewählten Ort.
     *
     * WICHTIG (19.12.2026): Abbruch (RESULT_CANCELED) ist KEIN Fehler.
     * Der Nutzer darf den Speicherdialog jederzeit schließen - es kommt
     * null zurück und die Oberfläche meldet weder Fehler noch Erfolg.
     */
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode != speicherAnfrage) return
        val result = pendingSaveResult ?: return
        val inhalt = pendingSaveInhalt ?: ""
        val ersatzName = pendingSaveName ?: "thestia_data_export.json"
        pendingSaveResult = null
        pendingSaveInhalt = null
        pendingSaveName = null
        val uri = data?.data
        if (resultCode != Activity.RESULT_OK || uri == null) {
            result.success(null)
            return
        }
        try {
            contentResolver.openOutputStream(uri)?.use { aus ->
                aus.write(inhalt.toByteArray(Charsets.UTF_8))
            } ?: run {
                result.error("FEHLER", "Datei nicht beschreibbar", null)
                return
            }
            result.success(anzeigeName(uri, ersatzName))
        } catch (e: Exception) {
            android.util.Log.e("ThestiaDatei", "Speichern fehlgeschlagen: $e")
            try {
                result.error("FEHLER", "Speichern fehlgeschlagen", null)
            } catch (_: Exception) {
            }
        }
    }

    /**
     * Der Anzeigename der gespeicherten Datei - die Rückmeldung an den
     * Nutzer nennt ihn ("Datei gespeichert: {name}"). Ohne auslesbaren
     * Namen bleibt der Vorschlagsname stehen.
     */
    private fun anzeigeName(uri: android.net.Uri, ersatz: String): String {
        return try {
            contentResolver.query(
                uri,
                arrayOf(android.provider.OpenableColumns.DISPLAY_NAME),
                null,
                null,
                null
            )?.use { zeiger ->
                if (zeiger.moveToFirst()) {
                    val spalte =
                        zeiger.getColumnIndex(android.provider.OpenableColumns.DISPLAY_NAME)
                    if (spalte >= 0) zeiger.getString(spalte) ?: ersatz else ersatz
                } else {
                    ersatz
                }
            } ?: ersatz
        } catch (e: Exception) {
            ersatz
        }
    }

    /**
     * Startet die App neu: Launcher-Intent mit leerer Task-History und
     * Ende des Prozesses. Ohne das Prozess-Ende würde der alte
     * Flutter-Zustand überleben - genau der soll weg.
     */
    private fun neustarten() {
        val intent = packageManager.getLaunchIntentForPackage(packageName)
        if (intent != null) {
            intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TASK)
            startActivity(intent)
        }
        Runtime.getRuntime().exit(0)
    }

    /**
     * Fordert ein Play-Integrity-Token an (nur Play-Flavor).
     * F-Droid/iOS/Fehler → error → Dart fällt auf manuelle Prüfung zurück.
     *
     * Flavor-Erkennung OHNE BuildConfig (ist per Default deaktiviert):
     * Existiert die Helper-Klasse (Play-Source-Set), läuft ein
     * Play-Build - sonst (F-Droid) sauber UNAVAILABLE.
     *
     * R8-Hinweis: Der Helper ist in proguard-rules.pro per -keep
     * geschützt (Originalname + Member). R8 löst Class.forName/
     * getMethod bei gehaltener Klasse in direkte Aufrufe auf - die
     * Reflection-Strings verschwinden deshalb aus dem Release-Dex,
     * der Aufrufpfad bleibt erhalten (Mapping prüfen).
     */
    private fun requestIntegrityToken(
        call: io.flutter.plugin.common.MethodCall,
        result: MethodChannel.Result
    ) {
        val nonce = call.argument<String>("nonce") ?: ""
        if (nonce.isEmpty()) {
            result.error("ARG", "nonce fehlt", null)
            return
        }
        try {
            val helper = Class.forName("com.thestia.app.PlayIntegrityHelper")
            val method = helper.getMethod(
                "requestToken",
                android.app.Activity::class.java,
                String::class.java,
                MethodChannel.Result::class.java
            )
            method.invoke(null, this, nonce, result)
        } catch (e: ClassNotFoundException) {
            try {
                result.error("UNAVAILABLE", "Nur in Play-Builds verfügbar", null)
            } catch (_: Exception) {
            }
        } catch (e: Exception) {
            try {
                result.error("UNAVAILABLE", "Integrity n/a", null)
            } catch (_: Exception) {
            }
        }
    }

    /**
     * Startet das BLE-Advertising ("WST1" + Token, Hersteller-ID 0xFFFF).
     *
     * WICHTIG: Bluetooth-Advertising ist ASYNCHRON - startAdvertising()
     * kehrt sofort zurück, Erfolg/Misserfolg kommen über den
     * [AdvertiseCallback]. Die alte Version meldete immer sofort "true",
     * sodass z. B. ADVERTISE_FAILED_DATA_TOO_LARGE (Paket > 31 Byte)
     * stilles Funkstille bedeutete ("0 in Reichweite" trotz Nachbar).
     * Deshalb wird [result] erst im Callback beantwortet.
     */
    /**
     * Jitter-Zyklus des Advertisings (v0.9.2). Die Verzoegerung kommt von
     * Dart (transit_ble_privacy.dart, dort getestet) - hier nur der Timer.
     */
    private var cycleHandler: android.os.Handler? = null
    private var cycleRunnable: Runnable? = null
    private var currentToken: String? = null

    private fun startAdvertise(
        token: String,
        cycleMs: Int,
        result: MethodChannel.Result
    ) {
        var replied = false
        fun reply(ok: Boolean) {
            if (!replied) {
                replied = true
                try {
                    result.success(ok)
                } catch (_: Exception) {
                }
            }
        }
        try {
            stopAdvertise()
            currentToken = token
            val manager = getSystemService(Context.BLUETOOTH_SERVICE) as BluetoothManager
            advertiser = manager.adapter?.bluetoothLeAdvertiser
            val adv = advertiser
            if (adv == null || token.length < 8) {
                reply(false)
                return
            }

            val data = AdvertiseData.Builder()
                .setIncludeDeviceName(false)
                .setIncludeTxPowerLevel(false)
                .addManufacturerData(0xFFFF, "WST1$token".toByteArray(Charsets.UTF_8))
                .build()
            val settings = AdvertiseSettings.Builder()
                .setAdvertiseMode(AdvertiseSettings.ADVERTISE_MODE_LOW_LATENCY)
                .setConnectable(false)
                .setTxPowerLevel(AdvertiseSettings.ADVERTISE_TX_POWER_MEDIUM)
                .build()

            val callback = object : AdvertiseCallback() {
                override fun onStartSuccess(settingsInEffect: AdvertiseSettings) {
                    advertiseCallback = this
                    reply(true)
                    scheduleJitterRestart(cycleMs)
                }

                override fun onStartFailure(errorCode: Int) {
                    // Nach Rotation/Neustart kann der Stack noch laufen.
                    if (errorCode == ADVERTISE_FAILED_ALREADY_STARTED) {
                        advertiseCallback = this
                        reply(true)
                    } else {
                        android.util.Log.e(
                            "ThestiaTransit",
                            "Advertising fehlgeschlagen, Code: $errorCode"
                        )
                        // KEIN Zyklus planen: der Stack sendet nicht. Eine
                        // Neustart-Schleife wuerde hier nur Akku fressen.
                        reply(false)
                    }
                }
            }
            adv.startAdvertising(settings, data, callback)
            // Sicherheitsnetz: Kommt gar kein Callback, nicht ewig hängen
            // (Dart hat zusätzlich ein 10-s-Timeout).
            android.os.Handler(android.os.Looper.getMainLooper()).postDelayed({
                reply(false)
            }, 8000)
        } catch (e: Exception) {
            reply(false)
        }
    }

    /**
     * Plant den naechsten Advertising-Neustart nach [delayMs].
     *
     * stopAdvertising + startAdvertising erzeugt eine Funkluecke in
     * variabler Laenge. Das bricht die sessionuebergreifend konstante Phase
     * des ~100-ms-Takts auf. Die Adresse selbst vergibt der Stack als
     * Resolvable Private Address - daran wird hier nichts geaendert.
     */
    private fun scheduleJitterRestart(delayMs: Int) {
        cancelJitterRestart()
        val token = currentToken ?: return
        if (token.isBlank()) return
        // Untergrenze: unter ~10 s ist der Neustart teurer als der
        // Erkenntnisgewinn, und der Stack braucht Luft.
        val delay = delayMs.coerceIn(10_000, 120_000)
        val handler = android.os.Handler(android.os.Looper.getMainLooper())
        cycleHandler = handler
        val runnable = object : Runnable {
            override fun run() {
                val advNow = advertiser
                val cbNow = advertiseCallback
                if (advNow == null || cbNow == null || currentToken == null) return
                try {
                    advNow.stopAdvertising(cbNow)
                    val data = AdvertiseData.Builder()
                        .setIncludeDeviceName(false)
                        .setIncludeTxPowerLevel(false)
                        .addManufacturerData(
                            0xFFFF,
                            "WST1$token".toByteArray(Charsets.UTF_8)
                        )
                        .build()
                    val settings = AdvertiseSettings.Builder()
                        .setAdvertiseMode(AdvertiseSettings.ADVERTISE_MODE_LOW_LATENCY)
                        .setConnectable(false)
                        .setTxPowerLevel(AdvertiseSettings.ADVERTISE_TX_POWER_MEDIUM)
                        .build()
                    // Neuer Callback je Zyklus: derselbe Callback-Objekt
                    // kann nach stopAdvertising nicht wiederverwendet werden.
                    val next = object : AdvertiseCallback() {
                        override fun onStartSuccess(settingsInEffect: AdvertiseSettings) {
                            advertiseCallback = this
                            scheduleJitterRestart(
                                (delay * 0.8).toInt() + (delay * 0.4 * Math.random()).toInt()
                            )
                        }

                        override fun onStartFailure(errorCode: Int) {
                            if (errorCode != ADVERTISE_FAILED_ALREADY_STARTED) {
                                android.util.Log.e(
                                    "ThestiaTransit",
                                    "Jitter-Neustart fehlgeschlagen, Code: $errorCode"
                                )
                            }
                        }
                    }
                    advNow.startAdvertising(settings, data, next)
                } catch (e: Exception) {
                    android.util.Log.e("ThestiaTransit", "Jitter-Neustart: $e")
                }
            }
        }
        cycleRunnable = runnable
        handler.postDelayed(runnable, delay.toLong())
    }

    private fun cancelJitterRestart() {
        cycleRunnable?.let { cycleHandler?.removeCallbacks(it) }
        cycleRunnable = null
        cycleHandler = null
    }

    private fun stopAdvertise() {
        // Zyklus zuerst beenden - sonst startet der Handler nach dem
        // Stopp noch einmal und sendet weiter.
        cancelJitterRestart()
        currentToken = null
        try {
            val cb = advertiseCallback
            val adv = advertiser
            if (adv != null && cb != null) {
                adv.stopAdvertising(cb)
            }
        } catch (e: Exception) {
            // Best effort.
        } finally {
            advertiseCallback = null
        }
    }
}
