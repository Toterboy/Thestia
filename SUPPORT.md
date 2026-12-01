# Support

Danke, dass du Thestia nutzt. Hier steht, welche Versionen unterstützt werden und wie du Feedback/Bug-Reports loswirst.

## Unterstützte Versionen

| Version | Status | Anmerkung |
| --- | --- | --- |
| **die jeweils neueste veröffentlichte Version** | ✅ **Unterstützt** | Bug-Reports willkommen; Security-Fixes |
| **alle älteren Versionen** | ❌ **End of Support** | Keine Bug- und Security-Fixes mehr; bitte auf die neueste Version aktualisieren |

### Warum es das Mindest-Build-Gate gibt

Der Support-Zustieg ist eine Folge der Alterssperre für Transit Spark,
nicht nur eine Versionspolitik.

Transit Spark ist ab v0.9.2 auf **volljährige Nutzende (18+)** beschränkt –
in der App und serverseitig. Ältere Builds enthalten diese Sperre nicht:
v0.9.1 blendet die Funktion für Minderjährige lediglich mit einem
Hinweistext aus, statt sie zu blockieren. Solange solche Builds
weitergeliefert werden, lässt sich die Beschränkung umgehen – unabhängig
vom Server, weil die alte App die serverseitige Prüfung gar nicht erst
aufruft.

Seit **Migration 156** steht das serverseitige Mindest-Build-Gate
(`app_config.min_app_version_build`) auf **31**: Jeder ältere Build – auch
v0.9.2 (Build 30) – bekommt beim Start den Update-Hinweis. Das Gate setzt
die Grenze serverseitig durch, ohne dass ein Update alter Clients nötig
wäre. Unterstützungstechnisch gilt unabhängig davon die Regel von oben:
nur die neueste veröffentlichte Version bekommt Fixes.

Umsetzung: `supabase/migrations/131_transit_spark_adults_only.sql`
(Alterssperre) und `supabase/migrations/156_verification_trigger_repair_and_report_types.sql`
(Mindest-Build-Gate auf 31).

### Installation von v0.9.2: deinstallieren statt aktualisieren

**v0.9.2 lässt sich nicht über eine installierte v0.9.0/0.9.1
aktualisieren.** Die alte App muss vorher deinstalliert werden:

```powershell
adb uninstall com.thestia.app
```

Grund ist der Wechsel des Signier-Zertifikats vor dem ersten
Store-Upload. Android erlaubt ein Update nur bei identischer Signatur,
sonst schlägt es mit `INSTALL_FAILED_UPDATE_INCOMPATIBLE` fehl. Die
anschließende Meldung „Die App konnte nicht gestartet werden" ist nur
der Folgezustand des abgebrochenen Updates.

Nach dem Deinstallieren muss ein **Passkey neu registriert** werden –
Android löscht Passkeys beim Deinstallieren. Das Konto selbst bleibt
erhalten.

### Update-Hinweis für alte Builds

Die App kennt ihre Mindestversion selbst: Der Server hält die minimale
Flutter-Build-Nummer in der `app_config`-Tabelle
(`min_app_version_build`, Migration 034/076). Liegt der installierte
Build darunter, zeigt die App beim Start einen Update-Hinweis
(fail-open: bei Netz-/Schema-Fehlern startet die App normal).

Aktuell: `min_app_version_build = 48` (gesetzt in Migration 201). Die
Wert-Historie steht in den Migrationen selbst (076 Start, 130 auf 29,
132 auf 30 wegen der Alterssperre für Transit Spark, 156 auf 31, 201
auf 48); die Unterstützungsregel davon unabhängig steht oben.

## Bugs melden

- **In-App (empfohlen)**: Einstellungen → Bug-Report. Die Meldung
  enthält Version, Geräteinfos und (optional) einen Log-Auszug – das
  beschleunigt die Zuordnung erheblich.
- **GitHub**: [Issues](https://github.com/Toterboy/Thestia/issues)
  anlegen, bitte **Version** (siehe Einstellungen → Info) und
  **Variante** (play/fdroid) angeben.

## Sicherheitslücken

Bitte NICHT als öffentliches Issue melden. Kontaktiere die Maintainer
privat (GitHub-Konto), damit ein Fix vor dem öffentlichen Disclosure
eingespielt werden kann.

## Beta-Hinweis

Thestia ist als Beta klassifiziert (Versionsnummer beginnt mit
`0.`): Schnittstellen und Verhalten können sich jederzeit ändern,
solange die Major-Version 0 ist.
