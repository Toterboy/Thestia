# Roadmap

Öffentliche Planung ohne Termine. Was drin ist, steht drin; was nicht
drum herum steht, ist noch nicht entschieden. Die Hintergründe stehen im
[CHANGELOG](CHANGELOG.md), in den [ADRs](docs/adr/) und unter
`docs/betrieb/`.

## Die Versionsregel

- Neue Nutzerfunktion = **MINOR** (0.x.0). Fixes und Polish = **PATCH**
  (0.x.y).
- Auch eine Änderung der Datenverarbeitung **für Nutzende** ist eine neue
  Nutzerfunktion.
- **Eine noch nie veröffentlichte Fassung wird nicht neu nummeriert.**
  Ist die aktuelle Fassung (z. B. 0.10.2) noch nicht draußen, gehören
  ihre Fixes zu **ihr** – es gibt nur eine neue Build-Nummer. Erst wenn
  eine Fassung veröffentlicht wurde, zählt der Sprung auf die nächste
  Nummer. (Zwei Mal passiert: 22.11.2026 mit Build 57 und 24.11.2026 mit
  Build 58 – beide Male hätte die Nummer bleiben müssen.)
- Jede Fassung hat einen Build; der Build ist das, was im Store liegt.
  Der Admin-Build hat eine eigene Build-Nummer (Basis + 9000).
- Eine Abweichung von der Regel wird im [CHANGELOG](CHANGELOG.md)
  begründet – nicht stillschweigend.

## Die Öffentlichkeitsregel (18.12.2026, Betreiber – bestätigt 20.12.2026)

> "Bitte gib in den Dokumenten, die öffentlich sind nicht zu viele
> Infos zu Sicherheitsrelevanten Fixes, da alte Versionen sonst
> gebrochen werden könnten."

Das Projekt ist **bewusst Open Source** (20.12.2026, Betreiber: „Es soll
nicht closed source werden" - und: „Sicherheitsrelevante Sachen sollen
natürlich privat bleiben, aber das Grundlegende soll schon Open Source
sein"). Was das konkret heißt:

**OFFEN (gehört zu Open Source):** App-Code, Funktionen, Tests,
Design-Dokumente (`docs/technik/`), Rechts-Texte, Website, das
Gefährdungsmodell (die Datenschutzerklärung verweist darauf), die
Nutzungs-Anleitungen.

**PRIVAT (bleibt lokal, nie ins Repository):**
1. **Geheimnisse**: Passwörter, Schlüssel, Konten-IDs, Zugangsdaten -
   nie, nirgends. Das prüfen die Gates (check_keystore_secrets,
   check_konto_uuids u. a.). Persönliche Notizen unter `docs/betrieb/`
   (soweit nicht eingetragen) sind Arbeitsnotizen und bleiben lokal.
2. **Schwachstellen-Details**: was genau angreifbar war, wo, und wie
   die Behebung technisch funktioniert - das gehört in die lokalen
   Notizen, nicht in das öffentliche Repository. Auch
   Sicherheits-Fixes werden in Commits und im CHANGELOG **allgemein**
   beschrieben (z. B. „Härtungen und Fehlerbehebungen", ohne
   Angriffsweg, ohne betroffene Stelle). Wer eine alte Fassung nutzt,
   soll aus unserer Dokumentation keine Anleitung bekommen.

Praxis für neue Einträge: im CHANGELOG und in Commits zu
Sicherheitspunkten kurz und allgemein bleiben; die Tiefe steht in den
lokalen Notizen (`docs/betrieb/`, nicht eingetragen).

## Umgesetzt

- **0.5.0** – Erste öffentliche Beta: Find your Match, Zufallschat,
  QR-Verbindung, Dating Hour, Quiz-Freischaltung, 2FA/Passkeys,
  E2E-Chats und -Anrufe, Video-Verifizierung, Entfernungsanzeige
- **0.6.x** – 6 Farbschemata, verschlüsseltes E2E-Key-Backup
  (PBKDF2 + AES-256-GCM), Safety Center, Bild-Blur im Chat mit
  Meldungs-Workflow, UnifiedPush, Build-Flavors `play`/`fdroid`,
  „Funke“-Umbenennung, Passkey-Diagnose, Accessibility-Durchlauf
  (ScreenReader-Labels, Text-Skalierung bis 3,2×)
- **0.7.0** – Sicherheitsaudit: serverseitig erzwungener Jugendschutz,
  Session im Keystore/Keychain, E2E-Reparatur (PreKey- und
  SignedPreKey-Rotation, persistenter Identity-Trust), vollständige
  Account-Löschung inkl. Storage-Wipe, Anti-Trilateration,
  EXIF-Stripping, Zertifikat-Pinning, offene Registrierung
- **0.7.1** – Doppelte E-Mail-Registrierung abgefangen, Ladekreis ab dem
  ersten Start, Stadt/Ort + Präferenzen serverseitig (überstehen
  Neuinstallationen), Standort-Erkennung ohne Einfrieren, 2FA-„Später
  erinnern“, abgerundete Dropdowns, englische Auth-Texte, Bild-Meldung mit
  NSFW-KI-Vorprüfung, Admin-Sperrwerkzeug mit Begründung
- **0.7.2** – Dating Hour: Startzeit 20:00 Europe/Berlin, Mindestteilnehmer
  20, keine Partner-Dopplungen, Admin-Blackscreen behoben, Zurück-Geste
  beendet die App nicht
- **0.7.3** – Altersspanne im Profil-Editor, Ladekreis nach dem
  Anmelden-Klick, Dating-Hour-Rückzug führt zur Seite davor,
  Teilnehmer-Fortschritt „X von 20“, 2FA-Anzeige mit frischem MFA-Status,
  Auto-Logout nach Stunden, Benachrichtigungs-Symbol, Reporter-Pseudonymisierung,
  Nachweis-Pflicht für Bild-Meldungen, 20er-Ziel nur mit Accounts ab 24 h
- **0.8.0** – Musik-Geschmack (inkl. „Instrumental“), 60 echte
  Quiz-Fragen, eigene Kategorie „Erschlossene Funken“ (ohne Countdown und
  ohne Verlängern-Druck), Chatverwaltung (ausblenden, Re-Funke ohne Druck),
  Ideen-Rad im Meet-Intent, Dating Hour ausgebaut (Frage-Karten für
  Schüchterne), sichtbarer Verbindungs-Score, ehrliches Beenden
  (Absage-Texte), NSFW on-device (gebündeltes Modell, dauerhaft getestet),
  Profilbild-Prüfung beim Upload mit Einspruch-Dialog, i18n-Ausbau,
  serverseitige UI-Einstellungen (Blind Mode, Sichtbarkeit, Dark Mode,
  Benachrichtigungen, Blur)
- **0.9.0** – **Transit Spark** (BLE-Nahbereichs-Funke): Encounter-Cache
  (45 min), Advertising/Scanning, Matching per RPC `match_proximity_spark`
  mit Jugendschutz, Messe-Modus (RSSI-Schärfe), Merkmals-Tags,
  `public_profiles` als SECURITY-DEFINER-RPCs, Entdecken-Gruppierung
  („Unterwegs“), Onboarding als Interview (Frage-Bubbles, zweisprachig),
  Soft-Ping (einseitiges Anschreiben, genau ein Versuch je Begegnung)
- **0.10.0** – **Standort-Privatisierung**: Der Ort (Stadt) wird nicht mehr
  erhoben, gespeichert oder angezeigt; sichtbar ist nur das Bundesland.
  Die Koordinaten liegen auf einem serverseitig erzwungenen 5-km-Raster in
  einer nur für den Eigentümer lesbaren Tabelle. Die Entfernungsanzeige ist
  aus und zustimmungspflichtig. Dazu: **Transit Spark auf echten Geräten**
  (BLE-Gerätetest bestanden), BLE-Härtung im Funk (Token-Rotation mit
  Jitter, gepulstes Scanning, frisches Token nach jedem Neustart),
  **Find-your-Spark-Ausbau** (Zufall und Kategorien, serverseitige
  Altersgrenze), **Elternaufsicht für 16- und 17-Jährige**,
  Vorstellungs-Vorlagen (Text + Audio), Suchfilter mit drei echten Modi,
  Suchradius für Minderjährige begrenzt (25 km), Admin-Posteingang, kein
  Session-Fix über einen Deep-Link, `FLAG_SECURE` auf allen Bildschirmen,
  öffentliches Threat-Model
- **0.10.1** (Build 51/52/54/55) – **Die eigene Tastatur im Chat**
  (Build 54: die Systemtastatur sieht im Chat keinen einzigen Buchstaben),
  **Der Name bei Transit Spark ist abschaltbar** (der Nutzer entscheidet
  selbst – Dialog beim ersten Öffnen, Schalter jederzeit änderbar),
  „Nachricht für alle löschen“ (der Server speichert nur die Tatsache,
  keinen Inhalt), Transit Spark: mehrere mit derselben Beschreibung
  anschreiben, ungefährer Ort als Selbstauskunft statt als Standort,
  serverseitiger Nachrichtenzähler, Kategorie-Sicht ohne Sackgasse
- **0.10.2** (Build 56/57/58/59) – **Das Impressum steht als Text in der App**
  (der verifizierte App-Link öffnete die App selbst statt des Browsers),
  **die Funkenliste lädt wieder** (drei `STABLE`-Funktionen schrieben in
  die Datenbank → HTTP 405), Schalter je Punkt für das öffentliche Profil
  (Musik, Lieblingssong, Lieblingskünstler, Gewohnheiten), eigene Screens
  für blockierte Nutzer und Meldungen im Safety Center, echter
  Geburtstags-Hintergrund, runde Chat-Bilder ohne Rahmen, der Zufallschat
  fragt beim Verlassen nach, die Auswahl im Auswahl-Modus der
  Funken-Liste schneidet den Knopf nicht mehr ab, deutlicher Testausbau (Builds 58/59/65 - die langen Testlisten stehen im CHANGELOG, nicht hier)
- **0.11.0** (Build 76) – **Die Nachricht überdenken** und **die
  eigene Tastatur wird einstellbar**. Vor dem Senden fragt die App, wie
  der Nutzer die Nachricht selbst versteht – und ob sie wirklich so
  bleiben soll. Einstellbar im Drei-Punkte-Menü des Chats: bei jeder
  Nachricht oder ab etwa 250 Zeichen, global
  für alle Kontakte oder je Kontakt/Funke einzeln (der Extra-Knopf im
  Eingabefeld ist wieder weg – er nahm dem Schreibfeld Platz weg). Die App-Tastatur
  (Build 54) bekommt ihren eigenen Hintergrund (wie die App, in der
  Akzentfarbe der Farbwelt oder eine eigene Farbe) und ihre eigene
  Belegung (wie die App, immer QWERTZ, immer QWERTY) – App-Sprache und
  Werkzeug sind damit getrennt
- **0.11.0 (zweiter Durchgang, 02.12.2026)** - serverseitiger
  Jugendschutz auf allen Aktionspfaden und die Alias-Sperre der
  Elternfreigabe (Migrationen 227-229), der Direkt-Chat kommt wieder
  an, und die UI-Runde des Betreibers: Untermenüs für die
  öffentlichen Profil-Schalter und die Tastatur, Sanctuary im
  Profil-Menü statt in den Einstellungen, Tastatur-Optik mit fester
  Tastenhöhe, Eingabeleiste mit "+"-Menü (mehr Platz für den Text),
  die Geburtstagsvorschau in den Farben des gewählten Stils.
  Details im CHANGELOG (Build 76).


## In Arbeit

- [x] **Website-Umzug auf Infomaniak** (Netlify bleibt als Fallback;
  `thestia.de` und `auth.thestia.de` werden dort getrennt - eigene
  Verzeichnisse, eigene Zertifikate; DNS und Zertifikate stehen, der
  Upload ist am 23.11.2026 erfolgt. Der Sicherheitscheck bekommt das
  Design der Website. Details: docs/betrieb/WEBSITE-HOSTING.md)
- [ ] **F-Droid-Einreichung** (google-freier Flavor, UnifiedPush,
  Fastlane-Metadaten liegen vor; die Einreichung steht aus)
- [~] **Branding-Feinschliff** (Store-Icon 512×512, Feature Graphic
  1024×500 und Favicon sind erzeugt; offen sind die Masken und die
  Farbwirkung)
- [x] Store-Listing auch auf Englisch (eigene Screenshots und eigenes
  Feature Graphic je Sprache)
- [x] Vorstellungs-Vorlagen (Text + Audio)

## Geplant

### 0.11.0 – Emotionaler Rückzugsort (Sanctuary) & lokaler KI-Reflexions-Chat

> **Entschieden am 27.11.2026:** Die App lädt **kein** KI-Modell selbst
> herunter – der Nutzer lädt es selbst und importiert es. Die App nennt
> ein paar **Empfehlungen** (Name, Größe, RAM-Bedarf, Lizenz, Herkunft).
> Damit ruft die App keinen US-Dienst ab (das Drittlandproblem stellt
> sich nicht).

- Ein **vollständig offline** geschützter Raum zur Selbstreflexion bei
  Frust, Zurückweisung oder emotionalen Tiefs – betrieben von rein lokalen
  Sprachmodellen. Kein Server, kein Konto, keine Weitergabe: Was im
  Sanctuary geschrieben wird, bleibt im RAM (optional lokal
  AES-verschlüsselt)
- Details: [docs/technik/lokale-ki-reflexion.md](docs/technik/lokale-ki-reflexion.md)

### 0.11.0 – Der Sanctuary (Grundbau: Modelle selbst holen)

- **Die App lädt kein KI-Modell selbst herunter** – der Nutzer holt die
  GGUF-Datei selbst (Browser, Dateimanager, PC) und importiert sie. Die
  App nennt nur ein paar **Empfehlungen**: fünf Modelle in zwei Stufen
  (kompakt / ausgewogen) mit Name, Herkunft, Dateigröße, RAM-Bedarf,
  Lizenz-Hinweis und den verfügbaren Quantisierungen.
- **Der Import prüft die Datei** (echte GGUF-Signatur, Größe zwischen
  50 MB und 20 GB), kopiert sie in das eigene Verzeichnis des Geräts
  (eine Datei im Download-Ordner wäre beim Aufräumen weg) und merkt sie
  sich. Ein selbst importiertes Modell wird als „Fremdmodell" markiert.
- *Umsetzung:* `lib/models/sanctuary/sanctuary_empfehlung.dart`,
  `lib/services/sanctuary/sanctuary_modell_service.dart`.
- **Die Oberfläche steht** (28.11.2026): der Screen *Sanctuary* (Einstellungen
  → Datenschutz & Konto → Sanctuary) mit dem Pflichtbanner, dem
  Reflexionsfeld, den importierten Modellen, dem Import-Knopf (die
  Datei-Auswahl des Geräts) und dem Katalog der Empfehlungen.
- **Die Krisen-Erkennung steht** (28.11.2026): zwei Stufen (nach
  Hoffnungslosigkeit, nach einem konkreten Plan), der Hinweis erscheint
  beim Schreiben und nennt Notruf 112, Telefonseelsorge, Telefonseelsorge
  Österreich und Nummer gegen Kummer. Das Wegtippen ist definiert (der
  Hinweis bleibt weg, eine stärkere Formulierung bringt ihn wieder, der
  Knopf in der Kopfzeile bleibt). Eine dokumentierte Testmenge (fünfzehn
  Positivfälle, zehn Negativfälle) hält den Recall fest.
- **Die Inferenz steht** (28.11.2026): llama.cpp läuft auf dem Gerät –
  und die **llama.cpp-Version steht an einer Stelle**
  (`set(LLAMA_CPP_TAG b10068)` in der CMakeLists des lokalen Forks
  `third_party/llama_flutter_android`). Ein Update von llama.cpp ist eine
  Zahl und ein Neubau – kein Diff über 1600 Dateien. Die App redet mit
  dem Interface `SanctuaryEngine`, nicht mit llama.cpp (so ist der Weg
  ohne die native Bibliothek prüfbar). Der System-Prompt ist fest:
  Empathie, genau eine offene Frage, keine Diagnose, kein Heilversprechen,
  und die Notfallkontakte, wenn es um eine Krise geht.
- *Umsetzung:* `lib/screens/sanctuary/sanctuary_screen.dart`,
  `lib/widgets/sanctuary/sanctuary_krise_banner.dart`,
  `lib/services/sanctuary/sanctuary_krise.dart`,
  `lib/services/sanctuary/sanctuary_engine.dart`,
  `lib/services/sanctuary/sanctuary_llama_engine.dart`,
  `lib/services/sanctuary/sanctuary_prompt.dart`,
  `lib/providers/sanctuary/sanctuary_provider.dart`,
  `lib/providers/sanctuary/sanctuary_inferenz_provider.dart`,
  `third_party/llama_flutter_android/`.
- **Kein Medizinprodukt – und die Rechtsberatung bleibt beim Betreiber**
  (28.11.2026): Die App stellt keine Diagnose, misst keine
  Gesundheitsdaten und verspricht keine Heilung (das Banner sagt es, der
  System-Prompt verbietet es). Das ist die Facts-Lage, aus der der
  Betreiber die Einordnung als Hersteller trifft – **in die App gehört
  dafür nichts**, und im Store wird der Sanctuary nicht als
  Heilsversprechen beworben. Details in
  [docs/technik/lokale-ki-reflexion.md](docs/technik/lokale-ki-reflexion.md).
- **Stand 02.12.2026:** Oberfläche, Krisen-Erkennung und Inferenz
  stehen; die Befunde aus dem Testen sind behoben. Der Testausbau
  gehört nicht in die Roadmap - er steht als EINE Runde im CHANGELOG
  (statt hier als acht Zwischenmeldungen mit Fehlergeschichten).
- **Offen:** die Rechtsberatung zur Haftungsformulierung (eine Frage an
  den Betreiber, kein Code) und die Verfeinerung der System-Prompts je
  Modell (mit echten Modellen auf echten Geräten).

### 0.11.0 – Die Sync-Dates („Begegnung statt Bildschirm")

- **Zwei Menschen, die weit auseinander wohnen, treffen sich zur selben
  Zeit an verschiedenen Orten:** Beide gehen spazieren und telefonieren
  dabei, beide starten denselben Film, beide kochen dasselbe Rezept. Das
  Ideen-Rad schlägt sie **immer** vor (nicht nur bei großer Distanz).
- **Der Zeitpunkt** kommt aus einer kurzen Liste (heute 20 Uhr, morgen
  18 Uhr, selbst wählen). Wer vorschlägt, macht den Vorschlag; wer
  annimmt, darf ihn ändern. Beide sehen denselben Termin – er steht
  serverseitig (Migration 223 `sync_dates`).
- **Während des Dates ist nur dieser Chat benutzbar:** alle anderen
  Chats und Modi sind gesperrt (die Einstellungen bleiben offen). Die
  Sperre sitzt im Router – jeder andere Weg wird auf den Chat des Dates
  umgeleitet. Die App soll Abwesenheit feiern statt Bindung zu erzeugen.
- **Das Date endet mit dem Anruf**, und der Anruf-Screen zeigt, wie
  lange man schon telefoniert.
- *Umsetzung:* `lib/models/dating_hour/sync_date.dart`,
  `lib/services/dating_hour/sync_date_service.dart`,
  `lib/providers/dating_hour/sync_date_provider.dart`,
  `lib/widgets/chat/sync_date_card.dart`,
  `lib/widgets/chat/sync_date_zeitwahl.dart`, die Migration 223 und die
  Umleitung in `lib/routing/app_router.dart`.
- **Die Vorfreude steht in der Chat-Kopfzeile:** sobald ein Termin steht,
  steht er da ("Termin: 27.11. 20:00 - freut euch auf das Date!"), und
  läuft das Date gerade, steht das da. Das ist die Antizipation statt
  Chat-Metriken: der Termin ist das, worauf man sich freut.
- **Der sanfte Nudge zu Anruf und Sprachnachricht** bei Distanz-Funken
  steht: über dem Chat erscheint einmal ein schmaler Streifen
  („Stimmen verbinden mehr als Texte - ruf doch an.") mit dem Anruf-Knopf.
  Er kommt nur bei großer Entfernung (ab 50 km) und nur einmal je Chat
  (der Merker liegt im lokalen Speicher). Wer ihn wegwischt, sieht ihn
  nicht wieder.
- **Offen:** der Offline-Knopf nach dem echten Treffen (die Grundlage
  steht: der Ruhemodus) und die Sprachnachricht als Alternative zum
  Anruf im Nudge.

### 0.12.0 – Web-Bridge, Transit-Reachability & Zero-Install-Gast-Verbindungen

- **Flutter Web für Gäste ohne Konto** unter eigener Domain
  (`web.thestia.de`, ein CNAME bei Spaceship – kein Nameserver-Wechsel)
- **OS-Level „System-Ping"**, passiver Funk-Leuchtturm,
  Fahrplan-Synchronisation mit Live-Strecken-Board, Same-Train-Matching,
  interaktive Web-Visitenkarte, Treffpunkt-Orchestrator („Mittendrin")
- **Multimodale KI (Bildunterstützung):** Modelle mit `mmproj.gguf`
  können Bilder verstehen (z. B. „Was ist auf diesem Foto?" im
  KI-Reflexions-Chat). Grundlage: Ausbau der eingebetteten
  llama.cpp-Runtime um die Vision-Teile (libmtmd/clip) plus
  mmproj-Import und Übergabe an die Laufzeit. Lokal wie bisher: die
  Bilder verlassen das Gerät nicht.
- **Gruppen und Foren** kommen danach
- Details: [docs/technik/web-bridge.md](docs/technik/web-bridge.md)

### 0.13.0 – Barrierefreiheit in der App und auf der Website

- **Ziel: für alle bedienbar.** App UND Web-Seiten/Web-App sollen mit
  Screenreader, großer Schrift und ohne Farbsehen einwandfrei
  funktionieren (Nutzerwunsch 20.12.2026).
- **In der App:** jedes Bedienelement sauber beschriftet und in
  sinnvoller Reihenfolge erreichbar, Zustände werden angesagt
  („lädt", „gespeichert", „fehlgeschlagen"), Textgrößen folgen der
  Systemeinstellung, Kontraste geprüft, Bewegungen lassen sich
  reduzieren.
- **Auf der Website und Web-App:** vollständige Tastaturbedienung,
  klare Überschriften-Struktur, Alt-Texte für alle Bilder,
  Formulare mit Feldbeschriftungen, vergrößerbare Schrift ohne
  Brüche im Layout.
- **Geprüft wie alles andere:** automatische Prüfungen als Gates
  (ergänzt um Barrierefreiheits-Prüfungen) plus echte Geräte-Runden
  mit TalkBack und VoiceOver.

### 0.14.0 – Fest der Liebe: der digitale Brief (Zieltermin: 14. Februar 2027)

Ein Brief wie ein echter: schreiben, versiegeln, auspacken. Die
Funktionen, die die Verbindung zwischen zwei Menschen tragen.

- **Der digitale Brief**: ein ruhiger eigener Schreib-Bereich, der
  Umschlag mit Wachssiegel, eine sanfte Auspack-Animation beim
  Öffnen. Vier Motive (Winterherz, Blumen, Klassisch, Festlich) plus
  Akzentfarbe. Ton und Haptik beim Öffnen, beides abschaltbar.
  Barrierefrei gedacht: die Animation ist das Sahnehäubchen - der
  Inhalt ist immer Text und für Vorlesesoftware voll zugänglich.
- **Saison-Motive**: ein Extra-Motiv zu Weihnachten (23.-25.12.) und
  zum Valentinstag (13.-15.02.), jedes Jahr wiederkehrend - die Tage
  leuchten hervor, alle anderen Motive bleiben jederzeit verfügbar.
- **Brief-Editor**: eigene Vorlagen gestalten, speichern und teilen.
- **Ideen-Postfach**: Ideen und Wünsche gehen direkt aus der App an
  den Betreiber (wie das Fenster für Fehlerberichte).
- **"Zusammen"**: wer angibt, in einer Beziehung zu sein, markiert
  die Partnerin/den Partner - oder dass diese Person die App nicht
  nutzt. Damit werden die Dating-Modi gesperrt: kein Weg zu neuen
  Kontakten, auch nicht über "Freunde suchen". Chats mit bestehenden
  Kontakten bleiben. Selbst gewählt, nur selbst umkehrbar - ein
  Versprechen, kein Kontrollwerkzeug.

## Gemeldet am 27.11.2026


Aus dem Testen der App gemeldet. Die drei Fehler sind behoben, die
Wünsche stehen noch aus.

### Behoben (27.11.2026)

- [x] **Vier Befunde, alle behoben:** die Re-Funke-Zeile brach
  Buchstabe für Buchstabe um, die Profilvorschau hatte keinen
  Hintergrund, die eigene Tastatur wurde im Dating-Hour-Chat nicht
  angewendet, und die Überschrift „Archivierte Funken" lief über den
  Rand. Ursache und Lösung je Punkt stehen im CHANGELOG
  (27.11.2026) - nicht noch einmal hier.

### Wünsche

- [x] **Der Offline-Knopf nach dem echten Treffen** - erledigt (Details
  im CHANGELOG, 27.11.2026): beide bestätigen das Treffen, dann
  schweigt die App bis zum Morgen; Anrufe kommen weiter durch.
- [x] **Die App-Tastatur sieht aus wie die des Systems** - erledigt
  (grauer Grund, weiße Buchstabentasten, dunklere Funktionstasten,
  farbige Eingabetaste, Relief und Abstand; die eigene Farbe bleibt
  erhalten). Überarbeitet am 02.12.2026: feste Tastenhöhe wie beim
  System, blanke Leertaste.
- [x] **Zwischen System- und App-Tastatur umschalten** - erledigt
  (Knopf neben dem Eingabefeld).
- [~] **Mehr Animationen.** Angefangen: die eigene Tastatur fährt beim
  Öffnen von unten ein (wie die des Systems). *Offen:* Welche Bewegungen
  noch - das ist mit dem Betreiber zu klären (die Vorschläge der App:
  das Blenden der Kacheln, die Reaktion auf das Senden, der Wechsel
  zwischen den Reitern).

### Die Frage des Betreibers ist beantwortet

- [x] **Die Profilvorschau bleibt, wo sie ist** (im Profilmenü unter
  „Profil Vorschau" – „So sehen dich andere"). *Entschieden am
  27.11.2026.*

## Ideen (nicht eingeplant)

- Eigene Chat-Hintergründe zeichnen (eigene Farbverläufe, Muster-Zeichner
  als Vektor, fremde Muster der Gegenseite als Vorlage)
- Spenden-Button mit echter Zieladresse (Abwicklung, steuerliche
  Behandlung, Beleg, Rückerstattung)
- Eigene Komponenten statt Standard-Widgets (eine Optik statt drei)
- Admin-Screen-Überarbeitung (internes Werkzeug: Kennzahlen, Suche im
  Sperren-Tab, einheitliche Karten- und Empty-States)
- Gruppen-Micro-Events (2–6 Teilnehmer)
- Gesichtsfeld-Check (Profilbild vs. Verifizierungs-Video) über ein
  selbstgehostetes Open-Source-Modell
- Digitale Entgiftung: sanfte Nutzungs-Erinnerungen
- Drittanbieter als eigenes Betriebsrisiko führen (je Anbieter
  Auftragsverarbeitungsvertrag, Drittlandtransfer, Notfallplan)
- Aufbewahrungskatalog konsolidieren (einschließlich Backups,
  Pre-Key-Speicher und Push-Payloads)
- Date-Safety-Check-in nach einem echten Treffen (dezent, rein lokal –
  steht im Konflikt mit dem Standortabgleich aus 0.12.0)
- Privacy-Dashboard im Profil (welche Daten liegen nur lokal, welche
  serverseitig)
- „Abschied in die Realität“: nach einem bestätigten Treffen ein
  sanfter, einmaliger Vorschlag zum direkten Kontaktaustausch
- Vier-Tage-Notizen zur Person: alle vier Tage kann (optional) eine
  verschlüsselte, lokale Notiz mit Leitfragen festgehalten werden
  (was mag ich, was ist aufgefallen, was weniger gefällt, wo ist
  Klärungsbedarf). Teilen bleibt bewusst manuell als Gesprächsanstoß
  im Chat; die Abfrage kommt höchstens alle vier Tage und ist
  abschaltbar (für alle Chats oder je Chat)

## Wo die Details stehen

Öffentlich (im Repository):

- [CHANGELOG.md](CHANGELOG.md) – was in welcher Fassung drin war, mit den
  Hintergründen der Fehler, die zu den Änderungen führten
- [docs/technik/elternaufsicht.md](docs/technik/elternaufsicht.md) – die
  Aufsicht für 16- und 17-Jährige
- [docs/technik/lokale-ki-reflexion.md](docs/technik/lokale-ki-reflexion.md)
  – der Plan für 0.11.0
- [docs/technik/web-bridge.md](docs/technik/web-bridge.md) – der Plan für
  0.12.0
- [website/threat-model.md](website/threat-model.md) – das
  öffentliche Threat-Model (auf der Website)
- [docs/betrieb/WEBSITE-HOSTING.md](docs/betrieb/WEBSITE-HOSTING.md) – das
  Webhosting

Lokal (nicht im Repository, beim Betreiber):

- `docs/adr/` – die Entscheidungen, die gelten
- `docs/betrieb/BETRIEBSAUFGABEN.md` – der Betrieb, die Abnahme und die
  offenen Punkte
- `docs/recht/` – Datenschutz, DSFA, die Entwürfe
- `docs/technik/offene-entscheidungen.md` – was noch offen ist (Recht,
  Produkt, Technik – jeweils mit dem Ort, an dem es entschieden wird)
