// Der Vertrauensanker für Sicherheits-Updates (Nutzerwunsch 15.12.2026:
// "In der App soll beim Appstart nach einem Update für das Signal
// Protokoll gesucht werden ... Ich würde es als Sicherheitsupdate
// bezeichnen").
//
// DER WEG: Sicherheits-Konfigurationen (Zertifikats-Pins,
// Protokoll-Versionen) kommen aus der app_config-Tabelle und sind mit
// ML-DSA-65 (FIPS 204, post-quanten-sicher) SIGNIERT. Dieser
// öffentliche Schlüssel ist der einzige, dem die App glaubt - er ist in
// die App COMPILED und damit nicht über den Update-Kanal selbst
// austauschbar (sonst könnte sich der Kanal beliebige Schlüssel geben).
//
// EINRICHTUNG (einmalig, siehe docs/technik/SICHERHEITS-UPDATES.md):
//     dart run tool/scripts/security_config_tools.dart keys
// erzeugt ein Schlüsselpaar. Der ÖFFENTLICHE Schlüssel (Base64) wird
// HIER eingetragen, der PRIVATE Schlüssel bleibt beim Betreiber (Datei
// im Git-Niemals-Bereich, nie in die App, nie ins Repository).
//
// SOLANGE HIER DER LEERE PLATZHALTER STEHT, IST DAS FEATURE INAKTIV:
// die App ignoriert Sicherheits-Konfigurationen vollständig (fail-
// closed - eine ungeprüfte Konfiguration darf nichts verändern). Es
// gibt einen Prüf-Check, der auf den Platzhalter hinweist.
const String kSicherheitsConfigOeffentlich = '';
