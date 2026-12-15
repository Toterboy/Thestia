package com.thestia.app

import android.os.Build
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import androidx.biometric.BiometricManager
import androidx.biometric.BiometricPrompt
import androidx.core.content.ContextCompat
import androidx.fragment.app.FragmentActivity
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.security.KeyStore
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

/**
 * Hardware-gebundener Schluessel fuer den Hive-Master-Schluessel
 * (Sicherheits-Checkliste Punkt 3, siehe lib/services/storage/
 * hardware_keystore.dart fuer die Gesamtlogik).
 *
 * KURZ: Ein AES-256-Schluessel in AndroidKeyStore (StrongBox wenn
 * vorhanden, sonst TEE), gebunden an die NUTZER-AUTHENTIFIZIERUNG
 * (Biometrie oder Geraete-Code, pro Nutzung). Das Ein-/Auswickeln
 * laeuft ueber BiometricPrompt mit CryptoObject - ohne den Nutzer
 * kommt niemand an den Klartext, auch nicht mit Root.
 *
 * Warum setInvalidatedByBiometricEnrollment(false): eine NEU
 * eingerichtete Biometrie (zweiter Finger) darf den Schluessel nicht
 * unbrauchbar machen - sonst waere jede Fingerabdruck-Aenderung ein
 * Datenverlust. Entfernt der Nutzer den Geraete-Code komplett, ist
 * der Schluessel trotzdem verloren (dokumentiert, Backup-Hinweis).
 *
 * Der Methoden-Kanal "thestia/hardware_keystore" spricht:
 *   verfuegbar / hardwareGebunden / einwickeln / auswickeln / loeschen.
 * Die Texte fuer den Biometrie-Dialog kommen VON DART (L10n).
 */
class HardwareKeystore(private val activity: FragmentActivity) {
    companion object {
        private const val ALIAS = "thesta_hw_master"
        private const val KEYSTORE = "AndroidKeyStore"
        private const val GCM_TAG_BITS = 128
        private const val IV_BYTES = 12
    }

    /** True, wenn der Schluessel in StrongBox liegt (sonst TEE). */
    private var strongBox = false

    fun rufe(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "verfuegbar" -> result.success(true)
            "hardwareGebunden" -> result.success(hardwareGebunden())
            "einwickeln" -> einwickeln(call, result)
            "auswickeln" -> auswickeln(call, result)
            "loeschen" -> {
                try {
                    keyStore().deleteEntry(ALIAS)
                    result.success(null)
                } catch (fehler: Exception) {
                    result.error("loeschen", fehler.message, null)
                }
            }
            else -> result.notImplemented()
        }
    }

    private fun hardwareGebunden(): Boolean {
        return try {
            val key = schluesselOderAnlegen()
            // Der KeyStore selbst sagt nicht "StrongBox ja/nein" -
            // gemerkt wird es beim Anlegen. Ohne Anlage gilt: geprueft
            // ist es nicht, also nicht behauptet.
            key != null && strongBox
        } catch (fehler: Exception) {
            false
        }
    }

    private fun keyStore(): KeyStore =
        KeyStore.getInstance(KEYSTORE).apply { load(null) }

    /**
     * Holt den Schluessel oder legt ihn beim ersten Mal an.
     * Die Anlage selbst braucht keine Authentifizierung - die verlangt
     * erst die NUTZUNG (Ein-/Auswickeln).
     */
    private fun schluesselOderAnlegen(): SecretKey? {
        val store = keyStore()
        val vorhanden = store.getEntry(ALIAS, null) as? KeyStore.SecretKeyEntry
        if (vorhanden != null) return vorhanden.secretKey

        val generator = KeyGenerator.getInstance(
            KeyProperties.KEY_ALGORITHM_AES, KEYSTORE
        )
        val spec = KeyGenParameterSpec.Builder(
            ALIAS,
            KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT
        )
            .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
            .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
            .setKeySize(256)
            // Pro Nutzung: jede Entpackung fragt den Nutzer (siehe
            // Kommentar in hardware_keystore.dart, "WARUM PRO NUTZUNG").
            .setUserAuthenticationRequired(true)
            // NEU eingerichtete Biometrie darf den Schluessel nicht
            // unbrauchbar machen - sonst Datenverlust beim Finger-
            // abdruck-Nachtrag.
            .setInvalidatedByBiometricEnrollment(false)

        if (Build.VERSION.SDK_INT >= 30) {
            spec.setUserAuthenticationParameters(
                0,
                KeyProperties.AUTH_BIOMETRIC_STRONG or
                    KeyProperties.AUTH_DEVICE_CREDENTIAL
            )
        } else {
            @Suppress("DEPRECATION")
            spec.setUserAuthenticationValidityDurationSeconds(0)
        }

        // StrongBox wenn da (API 28+), sonst TEE. Auf Emulatoren und
        // aelteren Geraeten schlaegt StrongBox fehl - dann ohne,
        // der Schluessel bleibt trotzdem KeyStore-gebunden.
        try {
            spec.setIsStrongBoxBacked(true)
            generator.init(spec.build())
            strongBox = true
        } catch (fehler: Exception) {
            spec.setIsStrongBoxBacked(false)
            generator.init(spec.build())
            strongBox = false
        }
        return generator.generateKey()
    }

    private fun einwickeln(call: MethodCall, result: MethodChannel.Result) {
        val datenB64 = call.argument<String>("daten")
        if (datenB64 == null) {
            result.error("einwickeln", "Feld 'daten' fehlt.", null)
            return
        }
        try {
            val klartext = Base64.decode(datenB64, Base64.NO_WRAP)
            val cipher = Cipher.getInstance("AES/GCM/NoPadding")
            cipher.init(Cipher.ENCRYPT_MODE, schluesselOderAnlegen())
            val iv = cipher.iv
            authentifiziere(cipher, call, {
                val chiffre = cipher.doFinal(klartext)
                val blob = ByteArray(iv.size + chiffre.size)
                System.arraycopy(iv, 0, blob, 0, iv.size)
                System.arraycopy(chiffre, 0, blob, iv.size, chiffre.size)
                result.success(Base64.encodeToString(blob, Base64.NO_WRAP))
            }, { meldung ->
                result.error("einwickeln", meldung, null)
            })
        } catch (fehler: Exception) {
            result.error("einwickeln", fehler.message, null)
        }
    }

    private fun auswickeln(call: MethodCall, result: MethodChannel.Result) {
        val blobB64 = call.argument<String>("blob")
        if (blobB64 == null) {
            result.error("auswickeln", "Feld 'blob' fehlt.", null)
            return
        }
        try {
            val blob = Base64.decode(blobB64, Base64.NO_WRAP)
            if (blob.size <= IV_BYTES) {
                result.error("auswickeln", "Blob zu klein.", null)
                return
            }
            val iv = blob.copyOfRange(0, IV_BYTES)
            val chiffre = blob.copyOfRange(IV_BYTES, blob.size)
            val cipher = Cipher.getInstance("AES/GCM/NoPadding")
            cipher.init(
                Cipher.DECRYPT_MODE,
                schluesselOderAnlegen(),
                GCMParameterSpec(GCM_TAG_BITS, iv)
            )
            authentifiziere(cipher, call, {
                val klartext = cipher.doFinal(chiffre)
                result.success(
                    Base64.encodeToString(klartext, Base64.NO_WRAP)
                )
            }, { meldung ->
                result.error("auswickeln", meldung, null)
            })
        } catch (fehler: Exception) {
            result.error("auswickeln", fehler.message, null)
        }
    }

    /**
     * Zeigt den Biometrie-Dialog fuer den initialisierten [cipher] und
     * fuehrt bei Erfolg [weiter] aus (auf demselben Cipher - der
     * Schluessel gilt erst danach als authentifiziert).
     */
    private fun authentifiziere(
        cipher: Cipher,
        call: MethodCall,
        weiter: () -> Unit,
        abbruch: (String) -> Unit
    ) {
        val executor = ContextCompat.getMainExecutor(activity)
        val callback = object : BiometricPrompt.AuthenticationCallback() {
            override fun onAuthenticationSucceeded(
                ergebnis: BiometricPrompt.AuthenticationResult
            ) {
                weiter()
            }

            override fun onAuthenticationError(
                code: Int, fehlerText: CharSequence
            ) {
                abbruch(fehlerText.toString())
            }

            override fun onAuthenticationFailed() {
                // Ein einzelner misslungener Finger ist kein Abbruch -
                // der Dialog laeuft weiter. Endgueltig meldet
                // onAuthenticationError.
            }
        }
        val prompt = BiometricPrompt(activity, executor, callback)
        val info = BiometricPrompt.PromptInfo.Builder()
            .setTitle(call.argument<String>("titel") ?: "Thestia")
            .setSubtitle(call.argument<String>("untertitel"))
            // Die Authenticators-Konstanten liegen bei BiometricManager
            // (androidx.biometric 1.1.0 - NICHT BiometricPrompt!).
            .setAllowedAuthenticators(
                BiometricManager.Authenticators.BIOMETRIC_STRONG or
                    BiometricManager.Authenticators.DEVICE_CREDENTIAL
            )
            .build()
        prompt.authenticate(info, BiometricPrompt.CryptoObject(cipher))
    }
}
