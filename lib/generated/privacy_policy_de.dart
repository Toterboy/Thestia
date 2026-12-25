// GENERIERTE DATEI - NICHT VON HAND ÄNDERN.
// Quelle: docs/recht/DATENSCHUTZ.md
// Neu erzeugen mit: python tool/web/make_privacy_policy.py

import 'package:thestia/generated/privacy_policy_blocks.dart';

/// Die vollständige Datenschutzerklärung als Blöcke, in der
/// Reihenfolge der Quelle.
const List<PrivacyBlock> kPrivacyPolicyDe = <PrivacyBlock>[
  PrivacyBlock('h1', 'Datenschutzerklärung für Thestia'),
  PrivacyBlock('p', '**Stand: Dezember 2026** · Version 24 (v0.10.2)'),
  PrivacyBlock(
    'p',
    'Thestia ist ein datenschutzorientiertes Open-Source-Projekt (AGPLv3). Der Schutz deiner persönlichen Sphäre steht an erster Stelle: Es werden keine Werbetracker eingesetzt, keine Verhaltensprofile erstellt und keine Nutzerdaten an Dritte verkauft.',
  ),
  PrivacyBlock('p', '---'),
  PrivacyBlock('h2', '1. Grundsatz und Verantwortliche Stelle'),
  PrivacyBlock(
    'p',
    '**Kontakt:** Fragen zur Verarbeitung deiner Daten, Auskunft, Berichtigung oder Löschung erreichst du über das In-App-Bug-Report-Formular (*Einstellungen → Datenschutz → Bug melden*) oder über die **Kontaktadresse `datenschutz@thestia.de`**. Für eine Löschung auf Anfrage nenne deine User-ID - dann werden auch die nach dem obigen aufgeführten Restdaten entfernt.',
  ),
  PrivacyBlock(
    'p',
    'Verantwortliche Stelle im Sinne der DSGVO ist **Thestia**, das Projekt von Thoralf Illg (Store-Eintrag: *Thestia*). Kontaktaufnahme für alle datenschutzbezogenen Anliegen: über das **In-App-Bug-Report-Formular** (Einstellungen) oder per E-Mail an `datenschutz@thestia.de`. Für die Anbieterkennzeichnung nach § 5 DDG (Impressum) siehe <https://auth.thestia.de/impressum>.',
  ),
  PrivacyBlock(
    'p',
    'Die serverseitige Verarbeitung erfolgt in der EU-Region von Supabase (Vertragspflichten als Auftragsverarbeiter nach Art. 28 DSGVO, siehe Abschnitt 6). Der Quellcode ist öffentlich einsehbar und selbst hostbar; betreibt jemand eine eigene Instanz, ist diese Instanz selbst Verantwortliche Stelle, und zwar unter ihrem eigenen Namen.',
  ),
  PrivacyBlock(
    'p',
    '**Prinzipien (Art. 5 DSGVO):** Datenminimierung, Zweckbindung, Speicherbegrenzung, Datenschutz durch Technik (E2E, on-device) und Transparenz. Es gibt **keine** Werbe-Ökosystem-Integration, **kein** Tracking-Pixel und **keine** nutzerübergreifende Verhaltensanalyse.',
  ),
  PrivacyBlock('h2', '2. Erhobene Daten und Verarbeitungszwecke'),
  PrivacyBlock(
    'table_head',
    '',
    cells: <String>['Kategorie', 'Daten', 'Zweck', 'Löschung'],
  ),
  PrivacyBlock(
    'table',
    '',
    cells: <String>[
      'Kontodaten',
      'Name, E-Mail, Geburtsdatum, Geschlecht',
      'Kontoverwaltung, Jugendschutzfilter (serverseitig erzwungen)',
      'Mit Account-Löschung',
    ],
  ),
  PrivacyBlock(
    'table',
    '',
    cells: <String>[
      'Standortdaten',
      'Bundesland sowie Koordinaten, vor dem Speichern auf ein 5-km-Raster gerundet',
      'Entfernungsberechnung; die Koordinaten liegen ausschließlich in einer nur für den Eigentümer lesbaren Tabelle und verlassen den Server nicht',
      '30 Tage nach dem letzten Standortschreiben; mit Account-Löschung',
    ],
  ),
  PrivacyBlock(
    'table',
    '',
    cells: <String>[
      'Elternaufsicht',
      'E-Mail-Adresse eines Elternteils, Stand der Freigabe, Zeitfenster der erlaubten Nutzung, vierstellige PIN (nur als Hash), Zeitpunkte der Anfrage, Bestätigung und des Widerrufs',
      'Zustimmung der Sorgeberechtigten für Konten im Alter 16/17; Begrenzung der Nutzungszeit; Benachrichtigung der Eltern bei neuen Funken. Der Elternteil ist **Genehmiger, nicht Nutzer** - er hat kein Konto und sieht weder Nachrichten noch Profile',
      'Mit dem Ende der Freigabe; die Ereignisse für Benachrichtigungen werden nach dem Versand gelöscht',
    ],
  ),
  PrivacyBlock(
    'table',
    '',
    cells: <String>[
      'Standortanzeige',
      'Entfernung in Stufen von 10 km, nur wenn die betroffene Person das **eingeschaltet** hat; unter 5 km wird nichts angezeigt. **Für 16- und 17-Jährige ist die Anzeige ausgeschlossen - auch wenn sie den Schalter einschalten**',
      'Andere Nutzer sehen nur die Stufe, nie einen Wert in Metern oder Kilometern. Ohne Einschaltung sehen sie gar keine Entfernung. Die Sperre für Minderjährige sitzt in der Datenbank (`profile_distance_km`, Migration 163) und richtet sich nach dem verifizierten Alter',
      '–',
    ],
  ),
  PrivacyBlock(
    'table',
    '',
    cells: <String>[
      'Ortsangabe',
      'Wird nicht erhoben',
      'Seit v0.10.0 wird kein Ort, keine Stadt und kein Postleitzahl-Bereich gespeichert oder angezeigt – nur das Bundesland',
      '–',
    ],
  ),
  PrivacyBlock(
    'table',
    '',
    cells: <String>[
      '**Angaben zur sexuellen Orientierung** (abgeleitet, nicht erhoben): zu wem du suchst, was du suchst, deine Interessen, dein Geschlecht',
      'Voraussetzung für das Matching; Art. 9 Abs. 2 lit. a DSGVO – Verarbeitung nur mit deiner ausdrücklichen Einwilligung (siehe Abschnitt 2b)',
      'mit der Kontolöschung; jederzeit einzeln löschbar',
    ],
  ),
  PrivacyBlock(
    'table',
    '',
    cells: <String>[
      'Profilangaben',
      'Bio, Interessen, **Vorstellung (Text pflicht, Audio optional)**, Gewohnheiten (Rauchen/Alkohol/Drogen), Mood, Musik-Geschmack, **Profilbild** (siehe Abschnitt 3a)',
      'Vermittlung passender Kontakte („Funken")',
      'Mit Account-Löschung',
    ],
  ),
  PrivacyBlock(
    'table',
    '',
    cells: <String>[
      'Kategorie-Suche ("Find your Spark nach Kategorie")',
      'Deine Interessen als Kategorie, dein Vorstellungstext, dein Alter',
      'Andere können dich in einer Interessens-Kategorie finden und deine Vorstellung **als Text** lesen. Die Altersgrenze ist **serverseitig erzwungen**: 16- und 17-Jährige sehen ausschließlich 16- und 17-Jährige, Erwachsene ausschließlich Erwachsene - auch ein manipuliertes Gerät kommt nicht daran vorbei. Deine **Audio**-Vorstellung wird in der Kategorie-Suche **nicht** übertragen - dort wird nur dein Vorstellungstext gezeigt',
      'Mit Account-Löschung',
    ],
  ),
  PrivacyBlock(
    'table',
    '',
    cells: <String>[
      'Vorstellungs-Audio',
      'Deine Audio-Aufnahme (max. 5 Minuten, nur Text und Ton, keine Metadaten)',
      'Sie ist das **Aushängeschild** von „Find your Match": Im Kandidaten-Deck wird sie abgespielt, **bevor** es ein Like gibt. Der Server gibt sie nur an eingeloggte, alterskompatible, nicht blockierte Nutzer heraus - über eine signierte URL, die eine Stunde gültig ist. Die Datei liegt im privaten Bucket (nur der eigene Ordner ist über die RLS lesbar); sie ist **nicht** clientseitig verschlüsselt',
      'Mit Account-Löschung',
    ],
  ),
  PrivacyBlock(
    'table',
    '',
    cells: <String>[
      'Zeitzone',
      'Die Zeitzone deines Geräts als IANA-Namen (z. B. „Europe/Berlin")',
      'Der Server rechnet deinen Geburtstag in **deiner** Zeitzone - so sieht jeder seinen Geburtstag am selben Tag. Ein unbekannter Name wird vom Server stillschweigend verworfen',
      'Mit Account-Löschung',
    ],
  ),
  PrivacyBlock(
    'table',
    '',
    cells: <String>[
      'Geburtstags-Hinweis',
      'Ob **heute** der Geburtstag der Person ist',
      'Der Hinweis (Rahmen und „Geburtstag"-Chip) erscheint **nur** bei deinem eigenen Profil und bei Personen, mit denen du bereits ein **Match** hast. Für Fremde in der Suche wird er nicht geliefert - sonst ergäben das sichtbare Alter und der Hinweis zusammen das genaue Geburtsdatum (Migration 219)',
      '–',
    ],
  ),
  PrivacyBlock(
    'table',
    '',
    cells: <String>[
      'Geräte-Liste',
      'Gerätemodell (Hersteller + Modellkennung, z. B. „Samsung SM-S921B"), Plattform, App-Version, Zeitstempel der letzten Anmeldung; bei einer Anmeldung von einem **neuen** Gerät zusätzlich eine Benachrichtigungs-Mail mit Gerätename, App-Version und Zeitpunkt',
      'Anzeige „Wo bin ich eingeloggt?" + „Überall abmelden" (Migration 071/078); kein Standort, keine Seriennummer, keine Werbe-ID',
      'Automatisch beim Abmelden; mit Account-Löschung',
    ],
  ),
  PrivacyBlock(
    'table',
    '',
    cells: <String>[
      'Präferenzen',
      'Suchradius, Altersspanne, Geschlechts-Filter, „Ich suche", Farbwelt, UI-Schalter (Blind Mode, Sichtbarkeit, Benachrichtigungen)',
      'Wiederherstellung nach Neuinstallation (Migration 066/071/074/076)',
      'Mit Account-Löschung',
    ],
  ),
  PrivacyBlock(
    'table',
    '',
    cells: <String>[
      'Push-Tokens',
      'FCM-Token (nur Play) bzw. UnifiedPush-Endpunkt (F-Droid)',
      'Zustellung von Push-Signalen **ohne Nachrichteninhalt**',
      'Mit Account-Löschung / Abmelden',
    ],
  ),
  PrivacyBlock(
    'table',
    '',
    cells: <String>[
      'Aussehen-Merkmale (Transit Spark)',
      'Kategorie und Wert eines Merkmals (Kleidung je Kategorie, Kopfbedeckung, Schuhe, Accessoires, Haarfarbe/-länge/-frisur, Augenfarbe) sowie die zugehörige Farbangabe, jeweils als Liste von bis zu acht Werten',
      'Merkmals-Abgleich in Transit Spark: "was ich an dir bemerkt habe" gegen "was du über dich sagst". Nur die Auswahl wird übertragen, nicht der Zweck',
      'Nach 24 Stunden (Cron `cleanup-transit-signals`)',
    ],
  ),
  PrivacyBlock(
    'table',
    '',
    cells: <String>[
      'Land',
      'Wohnsitzland (DE, AT, CH und weitere)',
      'Anzeige des Landes im Profil und bei Match-Partnern',
      'Mit Account-Löschung',
    ],
  ),
  PrivacyBlock(
    'table',
    '',
    cells: <String>[
      'Gerätekennung',
      'Zufällige Kennung des Geräts (vom App erzeugt, z. B. „dev-1737000000000-a1b2"; **keine** MAC-Adresse, **keine** Werbe-ID, **keine** Android-ID, **keine** UUID des Geräts)',
      'Anmeldung deiner eigenen Geräte für die Ende-zu-Ende-Verschlüsselung',
      'Automatisch beim Abmelden; mit Account-Löschung',
    ],
  ),
  PrivacyBlock(
    'table',
    '',
    cells: <String>[
      'Bild-Prüfhash',
      'SHA-256-Hash eines von dir gesendeten Chatbildes, zusammen mit der Kennung des Empfängers',
      'Nachweis, dass ein gemeldetes Bild tatsächlich in einem Chat geflossen ist (Missbrauchsschutz gegen willkürliche Meldungen)',
      'Mit Account-Löschung',
    ],
  ),
  PrivacyBlock(
    'table',
    '',
    cells: <String>[
      'Standort-Zeitstempel',
      'Zeitpunkt der letzten Standortprüfung',
      'Plausibilitätsprüfung (unplausible Ortswechsel)',
      'Mit Account-Löschung',
    ],
  ),
  PrivacyBlock(
    'table',
    '',
    cells: <String>[
      'Merkzeichen des Kontos',
      'Gehashte Kontokennung (SHA-256 mit einem servergeheimen Salt - kein Klartext, keine E-Mail, kein Name)',
      'Verhinderung, dass ein gelöschtes Konto erneut registriert wird',
      '365 Tage, danach automatische Löschung (Cron `cleanup-deleted-users`)',
    ],
  ),
  PrivacyBlock(
    'table',
    '',
    cells: <String>[
      'Sicherheits-Protokoll',
      'Anlass eines Ereignisses (z. B. ein fehlgeschlagener Sicherheitscheck, eine abgelehnte Verwaltungs- oder E-Mail-Anfrage), Zeitpunkt und die IP-Adresse des Absenders',
      'Erkennung von Missbrauch und Angriffen; der Betreiber erhält eine tägliche Zusammenfassung',
      '30 Tage, danach automatische Löschung (Cron `cleanup-security-events`)',
    ],
  ),
  PrivacyBlock(
    'table',
    '',
    cells: <String>[
      'Rate-Limit-Zähler',
      'Ein Zähler je Zugriffsart und Zeitfenster, im Schlüssel mit deiner Kontokennung oder E-Mail-Adresse',
      'Schutz vor Brute-Force und Überlastung (z. B. zu viele Anmeldeversuche)',
      '7 Tage, danach automatische Löschung (Cron `cleanup-rate-limit-hits`)',
    ],
  ),
  PrivacyBlock(
    'table',
    '',
    cells: <String>[
      'Foto-Wiedererkennung',
      'SHA-256-Hash eines Profilbildes sowie eine Verknüpfung zweier Konten, die dasselbe Bild genutzt haben',
      'Erkennung, dass ein gesperrtes oder gelöschtes Konto dieselben Bilder erneut verwendet (Missbrauchsschutz)',
      '365 Tage, danach automatische Löschung (Cron `cleanup-profile-photo-hashes`); sofort mit Account-Löschung',
    ],
  ),
  PrivacyBlock(
    'table',
    '',
    cells: <String>[
      'Alters-Änderungs-Nachweis',
      'Alter und neuer Wert des Geburtsdatums bei einer Änderung, ohne Inhalte daneben',
      'Nachvollziehbarkeit von Änderungen am Geburtsdatum für den Jugendschutz',
      '180 Tage, danach automatische Löschung (Cron `cleanup-profiles-age-audit`)',
    ],
  ),
  PrivacyBlock(
    'table',
    '',
    cells: <String>[
      'Verifizierung',
      'Selbstaufnahme mit Bild **und Ton** zur Schätzung des Alters. Das Video wird **auf dem Gerät verschlüsselt** (AES-256-GCM) und nur der Chiffrat übertragen; der Schlüssel liegt in einer Tabelle, auf die die App keinen Zugriff hat. Zweck: Altersprüfung für den Jugendschutz und die 18+-Freigabe von Transit Spark. Bei Ablehnung werden Video und Schlüssel gelöscht, sonst **30 Tage nach der Freigabe der Verifizierung** (Migration 171; die Frist lief früher ab der Einreichung - ein Video, das Wochen auf die Sichtung wartete, wurde am Tag der Freigabe schon gelöscht). Liegt eine Verifizierung länger als 90 Tage ohne Entscheidung, wird das Video ebenfalls gelöscht - die Sichtung braucht es, aber es darf nicht unbegrenzt liegen (Abschnitt 7). Nur bei einer manuellen Sichtung durch die Administration entsteht kurzzeitig eine entschlüsselte Kopie, die nach 20 Minuten automatisch gelöscht wird. Der Zugriff der Administration auf ein Video wird in einem **Zugriffsprotokoll** festgehalten (welche Person, wann, welche Aktion) und nach 90 Tagen gelöscht (Migration 220)',
    ],
  ),
  PrivacyBlock('h2', '2a. Anmeldung von einem neuen Gerät'),
  PrivacyBlock(
    'p',
    'Wenn du dich von einem Gerät anmeldest, das wir bisher nicht kennen, schicken wir dir eine E-Mail. In der steht, **welches** Gerät es war (Modell, App-Version) und **wann** (Uhrzeit). Damit du eine fremde Anmeldung bemerken kannst, ohne dass dafür jemand dein Passwort kennen muss.',
  ),
  PrivacyBlock(
    'p',
    'Die Prüfung, ob es ein neues Gerät ist, passiert auf unserem Server – nicht in der App. Ein Angreifer mit deinem Passwort kann die Mail also weder unterdrücken noch verhindern.',
  ),
  PrivacyBlock(
    'p',
    'Wir versenden höchstens fünf solche Mails pro Konto und Stunde. Direkt nach der Registrierung gibt es keine: die erste Anmeldung ist die Registrierung selbst.',
  ),
  PrivacyBlock(
    'p',
    'Wenn du dich an einem neuen Gerät anmeldest, kannst du unter *Einstellungen → Datenschutz & Account → Geräte* sehen, welche Geräte zu deinem Konto gehören, und fremde Sitzungen abmelden.',
  ),
  PrivacyBlock(
    'h2',
    '2b. Angaben, aus denen sich die sexuelle Orientierung ergibt',
  ),
  PrivacyBlock(
    'p',
    '**Das muss ausdrücklich gesagt werden, weil es besondere Daten sind.**',
  ),
  PrivacyBlock(
    'p',
    'Thestia fragt dich **nicht** nach deiner sexuellen Orientierung. Aber aus deinen Angaben lässt sie sich sehr wohl ableiten – das ist bei einer Dating-App unvermeidlich, denn der ganze Zweck der App ist, Menschen mit passenden Wünschen zusammenzubringen. Zusammen ergeben diese Angaben Rückschlüsse auf deine sexuelle Orientierung:',
  ),
  PrivacyBlock('table_head', '', cells: <String>['Angabe', 'Rückschluss']),
  PrivacyBlock(
    'table',
    '',
    cells: <String>[
      '**Zu wen du suchst** (`gender_preferences`: „Männer", „Frauen", „Alle")',
      'ob du Männer, Frauen oder alle suchst',
    ],
  ),
  PrivacyBlock(
    'table',
    '',
    cells: <String>[
      '**Was du suchst** (`relationship_type`: „eine Beziehung", „kurz", „offen")',
      'welche Ausrichtung deiner Wunsch hat',
    ],
  ),
  PrivacyBlock(
    'table',
    '',
    cells: <String>[
      '**Deine Interessen** (z. B. „Romantik", „Erotik")',
      'welche Art von Kontakt du suchst',
    ],
  ),
  PrivacyBlock(
    'table',
    '',
    cells: <String>[
      '**Dein eigenes Geschlecht** (`gender`)',
      'in Kombination mit dem Obigen die Orientierung',
    ],
  ),
  PrivacyBlock(
    'p',
    '**Rechtsgrundlage:** Das sind Daten der **besonderen Kategorie** nach **Art. 9 DSGVO** – die Verarbeitung ist deshalb nur zulässig, weil du **ausdrücklich eingewilligt hast** (Art. 9 Abs. 2 lit. a). Deine Einwilligung erteilst du **mit der Registrierung**; der Hinweis dazu steht im Registrierungsformular. Du kannst sie jederzeit widerrufen – siehe Abschnitt 8.',
  ),
  PrivacyBlock('p', '**Was das praktisch bedeutet:**'),
  PrivacyBlock(
    'li',
    'Wir fragen nicht nach der Orientierung, und wir speichern sie auch nicht als eigenes Feld.',
  ),
  PrivacyBlock(
    'li',
    'Wir leiten sie nicht aus deinem Verhalten ab und verkaufen nichts weiter. Die Match-Berechnung nutzt deine Angaben, um dir passende Menschen zu zeigen – mehr nicht.',
  ),
  PrivacyBlock(
    'li',
    'In der **Dating Hour** wird nach dieser Wahl gepaart: Das Event ist für **alle** – gesucht wird nach den eigenen Einstellungen jeder Person. Die Paarung ist **beidseitig** – niemand bekommt jemanden gegen seinen eigenen Wunsch. Findet sich niemand Passendes, wird nicht gepaart, sondern gewartet.',
  ),
  PrivacyBlock(
    'li',
    'Wir zeigen deine Angaben auch nicht anderen in der Form „sucht Männer". Andere sehen dein Profil, deine Interessen und (nach Freigabe) deine Fotos – aber nicht deine Suchpräferenzen.',
  ),
  PrivacyBlock(
    'li',
    'Wenn du die Angaben löschst (Abschnitt 7), sind auch die Rückschlüsse weg: die Filter werden auf den Standard zurückgesetzt.',
  ),
  PrivacyBlock(
    'p',
    '**Wichtig:** Auf diese Angaben verzichten wir nicht. Eine Dating-App ohne die Möglichkeit zu sagen, wen man sucht, wäre keine Dating-App. Wir sagen es nur offen.',
  ),
  PrivacyBlock('h2', '3. Ende-zu-Ende-Verschlüsselung (Signal-Protokoll)'),
  PrivacyBlock(
    'p',
    'Sämtliche regulären Chat-Nachrichten, Bilder und Sprachanrufe zwischen Nutzern werden Ende-zu-Ende über das **Signal-Protokoll** verschlüsselt. Weder die Betreiber noch zwischengeschaltete Server können Nachrichteninhalte einsehen.',
  ),
  PrivacyBlock(
    'li',
    '**Übertragungsweg:** Direkte Peer-to-Peer-Verbindung (WebRTC) wird versucht; gelingt sie nicht, übernimmt der Server **ausschließlich den Transport des verschlüsselten Chiffrats** (Relay-Fallback). Die Verschlüsselung ist in beiden Fällen Ende-zu-Ende und identisch – der Server sieht und verarbeitet in keinem Fall Klartext. Auf die Verbindungsqualität hat das keinen Einfluss, auf die Privatsphäre ebenso wenig.',
  ),
  PrivacyBlock(
    'li',
    '**Es gibt derzeit keinen TURN-Relay-Server.** Für den Aufbau der Direktverbindung fragt die App die öffentliche IP-Adresse bei öffentlichen STUN-Servern ab (nextcloud/Hetzner, miwifi/OVH, voipgate, voipstunt – Abschnitt 6). Ein TURN-Relay wäre nur nötig, wenn zwei Geräte hinter sehr restriktiven Netzen keine direkte Verbindung zustande bringen – dann greift der Relay-Fallback des Betreibers. **Was das für dich heißt:** Kommt die Direktverbindung nicht zustande, sieht der Betreiber, **wer mit wem** schreibt (Uhrzeit, Dauer, Richtung) – **nicht** den Inhalt. Beim STUN-Aufruf sieht der jeweilige STUN-Betreiber deine öffentliche IP-Adresse; mehr nicht.',
  ),
  PrivacyBlock(
    'li',
    'Identitäts- und Sitzungsschlüssel werden im verschlüsselten Geräte-Keystore (Android Keystore / iOS Keychain) gehalten.',
  ),
  PrivacyBlock(
    'li',
    'Ein optionales, **passwortverschlüsseltes Key-Backup** (PBKDF2 + AES-256-GCM) erlaubt den Gerätewechsel; der Schlüssel liegt ausschließlich beim Nutzer. Verlust von Backup **und** Passwort ist unwiederbringlich – daraus kann keine Datenwiederherstellung durch das Team erfolgen.',
  ),
  PrivacyBlock('h2', '3a. Verschlüsselte Profilbilder (neu ab v0.8.x)'),
  PrivacyBlock(
    'p',
    'Profilbilder werden **bereits auf deinem Gerät** per AES-256-GCM verschlüsselt, bevor sie hochgeladen werden. Der Server (Supabase Storage, privater Bucket) speichert ausschließlich den Ciphertext – auch bei einem Storage-Zwischenfall sind die Bilder unlesbar. Der Ent- schlüsselungs-Schlüssel wird zufällig pro Bild erzeugt und im eigenen Profil-Eintrag mitgeführt; nur Personen, die dein Profil sehen dürfen (Sichtbarkeits-Einstellung + Altersschutz), laden und entschlüsseln das Bild lokal. Zusätzlich läuft vor jedem Upload eine **rein lokale NSFW-Vorprüfung** (ONNX-Modell on-device): Bilde-Bytes, Scores und Ergebnis verarbeiten sich ausschließlich auf dem Gerät; bei Nicht- bestehen verlässt das Bild dein Gerät nicht (Einspruch mit manueller Team-Prüfung ist möglich).',
  ),
  PrivacyBlock('h3', '3b-1. Der Name beim Zuwinken (v0.10.1)'),
  PrivacyBlock(
    'p',
    'Wenn du bei Transit Spark jemandem zuwinkst, sieht diese Person deinen Namen - sofern du das erlaubt hast.',
  ),
  PrivacyBlock(
    'p',
    'Beim **ersten Öffnen** des Transit-Radars fragt die App dich einmal: soll dein Name sichtbar sein? Du entscheidest das selbst - es gibt keine Voreinstellung. "Nein, bleib anonym" ist genauso eine Entscheidung wie "Ja". Danach ist der Dialog weg, und du kannst es im Transit-Radar jederzeit ändern ("Namen beim Zuwinken zeigen"). Ist der Schalter aus, sieht die Person nur "Jemand winkt dir zu" und kann deinen Namen nicht zuordnen.',
  ),
  PrivacyBlock(
    'table_head',
    '',
    cells: <String>['Angabe', 'Empfänger', 'Zweck', 'Speicherung'],
  ),
  PrivacyBlock(
    'table',
    '',
    cells: <String>[
      'Dein Anzeigename',
      'die Person, der du zuwinkst',
      'Zuordnung des Zuwinkens',
      'nicht gespeichert - der Name wird beim Lesen der Zuwinke aufgelöst und nie in die Zeile geschrieben',
    ],
  ),
  PrivacyBlock(
    'p',
    '**Was der Schalter nicht schützt:** Wer unmittelbar neben dir steht, erkennt dich trotzdem. Der Schalter betrifft ausschließlich deinen Namen in der App - er ist kein Schutz vor der Begegnung selbst.',
  ),
  PrivacyBlock(
    'p',
    'Die Nahbereichs-Liste selbst bleibt immer anonym: wer in der Nähe ist, sieht keine Namen (nur "vor 3 Minuten gesehen").',
  ),
  PrivacyBlock('h3', '3b-2. Der ungefähre Ort beim Transit Spark (v0.10.1)'),
  PrivacyBlock(
    'p',
    'Beim Transit Spark kannst du angeben, wo du ungefähr bist: „Zug, Wagen 3" oder „Messe, Halle 2 bei den Toiletten". Diese Angabe geht mit deinem Signal zum Server und steht bei den Personen, die dich finden können.',
  ),
  PrivacyBlock(
    'p',
    '**Das ist eine Selbstauskunft – kein Standort.** Die App ermittelt deinen Ort nicht, es werden keine Koordinaten übertragen und nichts berechnet. Du schreibst selbst, was du nennen willst; leer bleibt leer.',
  ),
  PrivacyBlock(
    'table_head',
    '',
    cells: <String>['Angabe', 'Empfänger', 'Zweck', 'Speicherung'],
  ),
  PrivacyBlock(
    'table',
    '',
    cells: <String>[
      'Deine Ortsangabe (Art + Text, max. 60 Zeichen)',
      'die Personen in der Nähe, deren Beschreibung passt',
      'sie sollen wissen, wo sie dich suchen sollen',
      'sichtbar mit dem Signal (45 Minuten), serverseitige Löschung nach 24 Stunden (Cron `cleanup-transit-signals`)',
    ],
  ),
  PrivacyBlock(
    'p',
    '**Sichtbarkeit:** Nur Menschen, die selbst eine Beschreibung gewählt haben, sehen deine Ortsangabe – und nur, solange dein Signal gültig ist (45 Minuten). Der Empfänger muss die Beschreibung „ansehen" (unter Transit Spark: „Blicke getauscht"), damit die Liste gefüllt wird.',
  ),
  PrivacyBlock('h3', '3b-3. Die Anzahl der gesendeten Nachrichten (v0.10.1)'),
  PrivacyBlock(
    'p',
    'In der Funkenliste steht neben deinem Chat eine kleine Zahl: die Anzahl der Nachrichten, die die andere Person geschrieben hat.',
  ),
  PrivacyBlock(
    'table_head',
    '',
    cells: <String>['Angabe', 'Empfänger', 'Zweck', 'Speicherung'],
  ),
  PrivacyBlock(
    'table',
    '',
    cells: <String>[
      'Anzahl der gesendeten Nachrichten je Funke',
      'nur du',
      'Übersicht über den Verlauf',
      'serverseitig am Funke, dauerhaft (bis zum Löschen des Funkes)',
    ],
  ),
  PrivacyBlock(
    'p',
    '**Es wird kein Inhalt gespeichert** – nur eine Zahl. Die Zahl gehört zum jeweiligen Funke und ist nur für dessen Teilnehmer sichtbar.',
  ),
  PrivacyBlock('h3', '3b-4. „Für alle gelöscht" (v0.10.1)'),
  PrivacyBlock(
    'p',
    'Wenn du eine eigene Nachricht für alle löschst, merkt sich der Server **nur die Tatsache**, dass diese Nachricht gelöscht wurde. Kein Text, keine Chiffre, kein Inhalt – der Server weiß damit nichts über den Inhalt, das er nicht schon beim Zustellen sieht.',
  ),
  PrivacyBlock(
    'table_head',
    '',
    cells: <String>['Angabe', 'Empfänger', 'Zweck', 'Speicherung'],
  ),
  PrivacyBlock(
    'table',
    '',
    cells: <String>[
      '„Diese Nachricht wurde gelöscht" (Nachrichten-ID, Zeitpunkt)',
      'nur die Teilnehmer des Funkes',
      'die gelöschte Nachricht beim Gegenüber als Hinweis anzeigen',
      'serverseitig am Funke, 180 Tage, danach automatisch entfernt',
    ],
  ),
  PrivacyBlock('h3', '3b-5. Die eigene Tastatur (v0.10.1)'),
  PrivacyBlock(
    'p',
    'Beim Schreiben im Chat (1:1-Chat, Zufallschat, Dating Hour) zeigt die App **ihre eigene Tastatur**. Die Tastatur deines Geräts wird dabei **nicht geöffnet**: Das Eingabefeld steht auf `readOnly`, und auf Android und iOS entsteht bei einem solchen Feld überhaupt keine Eingabeverbindung. Die Tastatur deines Handys sieht deshalb **keinen einzigen Buchstaben** deiner Nachricht - und kann aus ihr auch nichts lernen.',
  ),
  PrivacyBlock(
    'p',
    'In allen anderen Eingabefeldern (Profil, Notizen, Meldungen) läuft weiterhin die Systemtastatur. Dort sorgt die App dafür, dass die Tastatur **nicht aus deinen Angaben lernt** (`enableIMEPersonalizedLearning: false`, Android), und in den Feldern mit persönlichem Text sind zusätzlich Autokorrektur und Vorschläge abgeschaltet.',
  ),
  PrivacyBlock(
    'table_head',
    '',
    cells: <String>['Angabe', 'Empfänger', 'Zweck', 'Speicherung'],
  ),
  PrivacyBlock(
    'table',
    '',
    cells: <String>[
      'Der von dir getippte Text (im Chat)',
      'niemand außer der Person, an die die Nachricht geht - sie wird Ende-zu-Ende verschlüsselt übertragen',
      'die Nachricht',
      'wie jede Nachricht: verschlüsselt im Chatverlauf',
    ],
  ),
  PrivacyBlock(
    'table',
    '',
    cells: <String>[
      'Die Tastenereignisse der eigenen Tastatur',
      'niemand - sie laufen im Gerät direkt in das Eingabefeld',
      'die Eingabe',
      'keine',
    ],
  ),
  PrivacyBlock(
    'table',
    '',
    cells: <String>[
      'Der Inhalt der Zwischenablage (nur wenn du selbst auf "Einfügen" tippst)',
      'niemand - er wird lokal in das Eingabefeld geschrieben',
      'das Einfügen von Text',
      'keine - der Text wird Teil deiner Nachricht und verschlüsselt übertragen',
    ],
  ),
  PrivacyBlock(
    'p',
    '**Was das nicht ist:** Der Android-Schalter gegen das Lernen hat auf iOS keine Entsprechung - dort wirkt nur die eigene Tastatur. Und in den Feldern mit Systemtastatur sieht die Tastatur deinen Text weiterhin; sie darf ihn nur nicht lernen. Sichtbarer Text kann außerdem immer über den Bildschirm abgefangen werden - dagegen steht die Screenshot-Sperre der App (auf Android; iOS lässt sich das leider nicht unterbinden).',
  ),
  PrivacyBlock('h3', '3b-6. Was andere in deinem Profil sehen (v0.10.2)'),
  PrivacyBlock(
    'p',
    'Dein öffentliches Profil zeigt nicht alles, was du angegeben hast. Unter **„Datenschutz & Account"** kannst du **jeden Punkt einzeln** abschalten: deine gemagten Musik-Genres, die abgelehnten Genres, deinen Lieblingssong, deinen Lieblings-Künstler sowie deine Gewohnheiten (Rauchen, Alkohol, Drogen). Die Entfernung (grob, in Stufen) und dein Name beim Transit-Zuwinken haben eigene Schalter.',
  ),
  PrivacyBlock(
    'table_head',
    '',
    cells: <String>['Angabe', 'Empfänger', 'Zweck', 'Speicherung'],
  ),
  PrivacyBlock(
    'table',
    '',
    cells: <String>[
      'Die Schalter selbst (welche Punkte sichtbar sind)',
      'nur du und der Server, der sie auswertet',
      'sie entscheiden, was das öffentliche Profil zeigt',
      'serverseitig bei deinem Profil',
    ],
  ),
  PrivacyBlock(
    'table',
    '',
    cells: <String>[
      'Die abgeschalteten Angaben (z. B. dein Lieblingssong)',
      'niemand - der Server liefert sie gar nicht erst',
      'der Rest des Profils',
      'wie die Angabe selbst: bei deinem Profil',
    ],
  ),
  PrivacyBlock(
    'p',
    '**Der Server entscheidet, nicht dein Gerät:** Die Schalter werden mit deinem Profil gespeichert und bei jedem Aufruf des öffentlichen Profils ausgewertet. Ein Gerät, auf dem der Schalter fehlt, kann die Angabe nicht doch anzeigen.',
  ),
  PrivacyBlock('h2', '3b. Nahbereichsfunk (BLE, „Transit Spark")'),
  PrivacyBlock(
    'p',
    'Transit Spark nutzt Bluetooth Low Energy, damit zwei Personen sich in der Nähe begegnen können, ohne sich ansprechen zu müssen. Dabei werden Funk-Metadaten verarbeitet.',
  ),
  PrivacyBlock(
    'p',
    '**Was gesendet wird:** ein ephemerer, zufälliger Token (keine Geräte-ID, kein Name, keine MAC-Adresse des Geräts). Der Stack des Betriebssystems vergibt für das Advertising eine auflösbare Privatadresse; die App setzt keine feste Adresse.',
  ),
  PrivacyBlock(
    'p',
    '**Was empfangen wird:** der Scanner ist seit v0.9.2 auf die Hersteller-ID der App gefiltert. Vorher verarbeitete er jedes Bluetooth-Signal in Reichweite (Uhren, Kopfhörer, Beacons); das ist korrigiert. Seit dem 06.11.2026 wird ein empfangenes Signal zusätzlich streng geprüft: gültig ist nur ein vollständiges Thestia-Token (20 Hexzeichen nach der Kennung „WST1"). Alles andere – jedes fremde Bluetooth-Gerät – wird verworfen und kommt überhaupt nicht erst in die Begegnungsliste. Die Anzeige „X Thestia-Signale in Reichweite" zählt deshalb nur echte App-Nutzerinnen und -Nutzer.',
  ),
  PrivacyBlock(
    'p',
    '**Standortberechtigung (Android 11 und älter):** Auf diesen Systemversionen verlangt Android für das Bluetooth-Scannen zusätzlich die genaue Standortberechtigung – ohne sie blockiert das Betriebssystem den Scan stillschweigend. Die App deklariert diese Berechtigung deshalb ausschließlich für Android 11 und älter (`maxSdkVersion="30"`). Ab Android 12 genügt `BLUETOOTH_SCAN`; dort wird der Standort für das Radar **nicht** abgefragt. Der Standort wird für das Radar weder gespeichert noch übertragen – er dient allein der Freigabe des Scan-Vorgangs durch das Betriebssystem. Vor der Anfrage zeigt die App eine kurze Offenlegung (wie bei Kamera und Mikrofon), die den Nutzerinnen und Nutzern sagt, worum es geht.',
  ),
  PrivacyBlock(
    'p',
    '**Was lokal bleibt:** Begegnungen (Token, Zeitstempel, stärkstes RSSI) werden ausschließlich auf dem Gerät gespeichert, mit einer Vorhaltezeit von 45 Minuten, danach automatische Löschung. Sie werden nicht an den Server übertragen.',
  ),
  PrivacyBlock(
    'p',
    '**Was der Server sieht:** sobald eine Person den Radarscan startet, wird deren eigenes Token auf dem Server hinterlegt – ohne das könnte gar keine Begegnung zustande kommen. **Das Token ist nicht anonym im Sinne von „der Server weiß nichts, wer es ist":** Der Server kennt dein Konto und dein Token – er ist also deinem Konto zugeordnet. Es trägt aber **keine Geräte-Identität** (keine MAC-Adresse, keine Android-ID, keine Seriennummer) und ist nicht von einer anderen Person zu unterscheiden. Erst wenn beide Personen ausdrücklich bestätigen ("Blicke getauscht"), werden die zuletzt beobachteten Tokens, die gewählten Merkmale und die von der Person angegebene Selbstbeschreibung zur Prüfung übermittelt. Der Server prüft Alter und Blockierstatus.',
  ),
  PrivacyBlock(
    'p',
    '**Merkmale im Klartext:** Die gewählten Merkmale (Kategorie, Wert, Farbe) und die freitextliche Selbstbeschreibung liegen als Klartext in `transit_signals` – anders als Chat-Nachrichten, die als Chiffrat transportiert werden. Grund: die Merkmale sind der Matching-Input, und ein Chiffrat könnte nicht verglichen werden. Sie sind nur für die Gegenseite bestimmt und werden nach 24 Stunden gelöscht.',
  ),
  PrivacyBlock(
    'p',
    '**Merkmale einer dritten Person:** Die Merkmale, die du an einer anderen Person bemerkt hast, sind Aussehensdaten über jemanden, der selbst nichts davon weiÕ. Sie werden ausschließlich im Transit-Matching verwendet, nicht angezeigt und nicht an Dritte weitergegeben. Die Selbstbeschreibung (dein eigenes Aussehen) sieht dagegen nur die Person, mit der du dich getroffen hast.',
  ),
  PrivacyBlock(
    'p',
    '**Verminderung des Funk-Fingerprints:** Das Advertising wird in unregelmäßigen Abständen neu gestartet und das Encounter-Token wird nicht in einem starren Zeitraster gewechselt. Damit ist das Sendemuster nicht sessionübergreifend konstant. Ein vollständiger Schutz gegen das Mitschreiben des Funks ist damit nicht verbunden: Bluetooth ist ein Funkmedium und im Umfeld beobachtbar.',
  ),
  PrivacyBlock(
    'p',
    '**Keine Ortung:** Transit Spark ermittelt keine Position per Funk. Der Standort wird nur für die Entfernungsanzeige der Profile verwendet und dient serverseitig nach 30 Tagen der Löschung (Migration 129, Cron `purge_stale_locations`).',
  ),
  PrivacyBlock(
    'p',
    '**Gespeichert wird nicht der Standort, sondern ein Rasterpunkt:** Seit v0.10.0 werden Koordinaten vor dem Speichern auf ein Raster von 5 km gerundet – serverseitig erzwungen, nicht nur in der App. Wer in einem Land mit Millionen Einwohnern wohnt, kann aus diesen Daten keinen Wohnort ableiten. Der Ort selbst wird nicht erhoben, angezeigt oder gespeichert; sichtbar ist ausschließlich das Bundesland.',
  ),
  PrivacyBlock(
    'p',
    '**Auch der Verifizierungs-Standort liegt auf diesem Raster:** Die App speichert für die Altersprüfung einen Standort (im Keystore des Geräts, nicht auf dem Server). Auch dieser wird vor dem Speichern auf das 5-km- Raster gerundet – auf jeder Systemversion. Das ist wichtig, weil auf Android 11 und älter die genaue Standortberechtigung technisch erzwungen wird (für das Bluetooth-Scannen) und das Betriebssystem dort noch keine Wahl zwischen „ungefähr" und „genau" anbietet. Die App behält so nie einen exakten Standort – und die Genauigkeit von 5 km reicht für ihren Zweck (die Stadt wird abgeleitet, nichts genaueres).',
  ),
  PrivacyBlock(
    'p',
    '**Entfernungsanzeige ist Zustimmungssache:** Die Anzeige ist standardmäßig aus und muss pro Person eingeschaltet werden. Aus bedeutet serverseitig `null` – es wird keine Restentfernung aus dem Bundesland zurückgerechnet. Eingeschaltet bedeutet: andere sehen eine Stufe von 10 km, keine Zahl.',
  ),
  PrivacyBlock(
    'h2',
    '3c. Lokale Kontaktdaten („Connect to others") und Sicherheits-Aufklärung',
  ),
  PrivacyBlock(
    'p',
    '**Kontaktdaten (freiwillig, ausschließlich lokal):** In „Connect to others" kannst du freiwillig eine Telefonnummer sowie Handles für Signal, Threema, Instagram, Snapchat, Discord oder eigene Apps hinterlegen. Diese Angaben werden **ausschließlich auf deinem Gerät** im verschlüsselten Keystore (Android) bzw. in der Keychain (iOS) gespeichert – in einem eigenen Speicherbereich (`SecureNamespaces.contacts`). Sie werden **nicht an Supabase, an Thestia-Server oder an Dritte übertragen** und nicht serverseitig gesichert. Ein Gerätewechsel oder eine Neuinstallation überträgt sie nicht.',
  ),
  PrivacyBlock(
    'p',
    'Geteilt werden die Angaben nur, wenn du in der App aktiv auf „Teilen" oder „Kopieren" tippst: „Teilen" übergibt den von dir erzeugten Text an das Betriebssystem (Share-Sheet), „Kopieren" legt ihn in die Zwischenablage. Was danach mit dem Text geschieht, liegt außerhalb unseres Einflussbereichs. Du kannst die Angaben jederzeit im Formular entfernen und erneut speichern; mit dem Löschen der App-Daten werden sie ebenfalls entfernt. Telefonnummern werden vor dem Speichern auf ein gültiges Format geprüft, aber nicht an einen Server zur Validierung gesendet.',
  ),
  PrivacyBlock(
    'p',
    '**Sicherheits-Aufklärung vor dem Setup:** Nach der E-Mail-Bestätigung fragt die App, ob du schon einmal eine Dating-App benutzt hast und ob dir die Gefahren beim Online-Dating bewusst sind. Die Antworten (Ja/Nein), der aktuelle Schritt und die Startzeit der Aufklärung werden **nur lokal** in den App-Einstellungen (SharedPreferences) gespeichert, damit der Ablauf nach einem Neustart fortgesetzt werden kann. Sie werden nicht an den Server übertragen und nicht für Profiling oder Werbung genutzt. Die Aufklärung dauert höchstens fünf Minuten; die ausführliche Fassung steht unter <https://auth.thestia.de/dating-sicherheit>.',
  ),
  PrivacyBlock(
    'h2',
    '4. Lokaler Chat-Verlauf (optional) und lokaler KI-Reflexions-Chat (Sanctuary, geplant ab v0.10.0)',
  ),
  PrivacyBlock(
    'p',
    '**Lokaler Chat-Verlauf (seit v0.8.x):** Auf Wunsch speichert die App Chats verschlüsselt (AES-256, SecureHive; Schlüssel im Keystore) lokal auf dem Gerät – wählbar zwischen „Aus", „200 Nachrichten pro Chat" und „Kompletter Verlauf" (Standard). Die Daten verlassen das Gerät nicht und können jederzeit durch Deaktivieren gelöscht werden. Der JSON-Datenexport enthält den Verlauf (Einsicht/Übertragbarkeit), der Import stellt ihn wieder her.',
  ),
  PrivacyBlock(
    'p',
    'Der folgende Reflexions-Assistent ist **geplant für v0.10.0** und noch nicht Teil dieser Version; die Beschreibung gilt dem geplanten Stand. Sämtliche Zusagen dieses Abschnitts - lokal, ohne Übertragung - sind erst mit der Veröffentlichung einschlägig.',
  ),
  PrivacyBlock(
    'p',
    'Geplant läuft er vollständig lokal („On-Device") auf deinem Smartphone. Sämtliche Texteingaben, hochgeladene Screenshots und generierte Antworten verbleiben ausschließlich auf deinem Gerät und werden zu keinem Zeitpunkt an externe Server übertragen.',
  ),
  PrivacyBlock(
    'li',
    'Chatverläufe verbleiben **flüchtig im RAM** oder werden optional **rein lokal AES-verschlüsselt** in Hive abgelegt (Standard: flüchtig).',
  ),
  PrivacyBlock(
    'li',
    'Die Krisen-Erkennung (Regex auf suizidbezogene Begriffe) läuft ausschließlich lokal; angezeigt werden dann Notfallkontaktdaten (Telefonseelsorge 0800 111 0 111 / 0800 111 0 222, Nummer gegen Kummer 116 111). Es werden **keine** Analyse- oder Meldungsdaten erzeugt.',
  ),
  PrivacyBlock(
    'li',
    'Die „Modellqualität beanstanden"-Funktion übermittelt ausschließlich den vom Nutzer freigegebenen Textauszug sowie Modell-Metadaten (Modellname, Quantisierung, App-Version) – niemals vollständige Chatverläufe.',
  ),
  PrivacyBlock(
    'li',
    'Modell-Downloads (GGUF) sind nutzerinitiiert und erfolgen direkt von Hugging Face; die App übermittelt dabei keine zusätzlichen Metadaten.',
  ),
  PrivacyBlock('h2', '5. Meldesystem und Missbrauchsschutz'),
  PrivacyBlock(
    'li',
    'Chat-Bilder werden im Regelbetrieb **niemals serverseitig gescannt**.',
  ),
  PrivacyBlock(
    'li',
    'Meldet ein Empfänger ein empfangenes Bild, wird dieses **lokal auf dem Gerät** per ONNX-Modell vorbewertet. Der Meldende sieht das Ergebnis und entscheidet: Nur nach expliziter Bestätigung wird das betroffene Bild an die Administration zur manuellen Prüfung übertragen. Die Einordnung erfolgt dann **beim Betreiber lokal** (KI-Modell auf dessen Gerät, ohne Weitergabe des Bildes an Dritte); eine automatische Entscheidung über eine Meldung wird nicht getroffen. Zur Sichtung wird das Bild in einem privaten Speicher des eigenen Servers abgelegt und der Moderations-Adresse per E-Mail zugesandt (Abschnitt 6).',
  ),
  PrivacyBlock(
    'li',
    'Meldungen sind **pseudonymisiert**: Die Identität des Meldenden wird dem Gemeldeten niemals offengelegt (technisch SHA-256-Hash, Migration 069).',
  ),
  PrivacyBlock(
    'li',
    'Berichte über unzureichende Modellqualität im Reflexions-Chat enthalten ausschließlich den vom Nutzer freigegebenen Textauszug sowie Modell-Metadaten.',
  ),
  PrivacyBlock('h2', '6. Datenweitergabe und Drittanbieter'),
  PrivacyBlock(
    'table_head',
    '',
    cells: <String>['Anbieter', 'Daten', 'Zweck', 'Region'],
  ),
  PrivacyBlock(
    'table',
    '',
    cells: <String>[
      'Supabase (EU-Region)',
      'Kontodaten, verschlüsselte Authentifizierungs-Token, Profildaten',
      'Hosting von Accounts, DB, Auth',
      'EU (Verarbeitungsvertrag über Supabase Europe B.V.)',
    ],
  ),
  PrivacyBlock(
    'table',
    '',
    cells: <String>[
      'Supabase Realtime (gleiche Supabase-Instanz)',
      'Beim Aufbau einer Sprach- oder Videoverbindung: das SDP-Angebot und die ICE-Kandidaten - darin deine **lokale IP-Adresse**',
      'Verbindungsaufbau (Signalisierung) zwischen genau den beiden Beteiligten. Der Kanal ist privat: nur die beiden Parteien können ihn lesen. Der eigentliche Audio- und Bildinhalt läuft **nicht** hierüber, sondern direkt zwischen den Geräten (WebRTC)',
      'EU',
    ],
  ),
  PrivacyBlock(
    'table',
    '',
    cells: <String>[
      'Firebase Cloud Messaging (nur Play-Store-Version)',
      'Push-Token, „stumme" Push-Signale',
      'Zustellsignal; Inhalte werden danach lokal per WebRTC/E2E geladen',
      'Google-Infrastruktur (verarbeitet nur das Token)',
    ],
  ),
  PrivacyBlock(
    'table',
    '',
    cells: <String>[
      'UnifiedPush (F-Droid-Version, z. B. ntfy)',
      'Push-Endpunkt',
      'Google-freie Push-Zustellung',
      'Selbst wählbar (kann vollständig selbst gehostet sein)',
    ],
  ),
  PrivacyBlock(
    'table',
    '',
    cells: <String>[
      'Spaceship (Domain- und Mail-Hosting)',
      'Empfängeradresse, bei eingehenden Mails der Absender, bei ausgehenden Mails der Inhalt der Transaktions-Mail; beim Weiterleiten der Kinderschutz-Meldung der vollständige Meldungsinhalt',
      'Weiterleitung eingehender Mails an das Postfach der Kontaktperson; Versand der Transaktions-Mails über den Mail-Relay des Providers',
      'EU (Niederlande/USA, je nach Relay)',
    ],
  ),
  PrivacyBlock(
    'table',
    '',
    cells: <String>[
      'Brevo',
      'E-Mail-Adresse; bei einem Bug-Report zusätzlich die von dir angegebene Beschreibung, Geräteinformationen, deine User-ID und bis zu fünf Screenshots; bei einer Bildmeldung das gemeldete Bild',
      'Transaktions-E-Mails (Bestätigung, Passwort-Reset, Bug-Report), Kopie an den Support, manuelle Sichtung gemeldeter Bilder',
      'EU',
    ],
  ),
  PrivacyBlock(
    'table',
    '',
    cells: <String>[
      'Mailjet (optional, derzeit nicht konfiguriert)',
      'E-Mail-Adresse, Bestätigungs- und Bestätigungslinks',
      'Versand der Transaktions-E-Mails (Registrierungsbestätigung, Passwort-Reset), falls Mailjet konfiguriert ist; andernfalls versendet Brevo',
      'Frankreich (EU)',
    ],
  ),
  PrivacyBlock(
    'table',
    '',
    cells: <String>[
      'Cloudflare',
      'CAPTCHA-Token (Turnstile)',
      'Bot-Schutz',
      'Global (EU-PoP bevorzugt)',
    ],
  ),
  PrivacyBlock(
    'table',
    '',
    cells: <String>[
      'Infomaniak',
      'CAPTCHA-Zwischenseite, Datenschutzerklärung',
      'Hosting der Anmelde-/CAPTCHA-Seite und der veröffentlichten Datenschutzerklärung',
      'Schweiz (CH)',
    ],
  ),
  PrivacyBlock(
    'table',
    '',
    cells: <String>[
      'Hugging Face',
      'Beim Download einer KI-Modelldatei: keine personenbezogenen Daten',
      'Host der frei verügbaren KI-Modelldateien (GGUF) - ausschließlich nutzerinitiierte Downloads (Sanctuary)',
      'Global',
    ],
  ),
  PrivacyBlock(
    'table',
    '',
    cells: <String>[
      'STUN-Server (nextcloud/Hetzner, miwifi/OVH, voipgate, voipstunt)',
      'Deine IP-Adresse',
      'Ermittlung der öffentlichen Adresse für den Direktverbindungsversuch bei Video- und Sprachanrufen; über diese Server wird kein Inhalt übertragen',
      'Deutschland, Frankreich, Niederlande (EU)',
    ],
  ),
  PrivacyBlock(
    'table',
    '',
    cells: <String>[
      'Google Ireland Limited (Play Integrity, nur Play-Store-Version)',
      'Bei der Video-Verifizierung ein gerätebezogenes Integritäts-Token (die Aussage, ob Gerät und App unverändert sind)',
      'Erkennung manipulierter Geräte oder Umgebungen als Missbrauchsschutz für die Altersprüfung; geprüft wird auf unserem Server',
      'Google-Infrastruktur',
    ],
  ),
  PrivacyBlock(
    'table',
    '',
    cells: <String>[
      'Plattform-Geocoder (auf Android die Google-Play-Dienste, auf iOS Apple)',
      'Die gerasterte (abgerundete) Standortangabe - nur, wenn du die Ortsnamen-Funktion nutzt',
      'Ermittlung des Ortsnamens für die Anzeige in der App (z. B. im Profil)',
      'Google- bzw. Apple-Infrastruktur',
    ],
  ),
  PrivacyBlock(
    'table',
    '',
    cells: <String>[
      'Codeberg e.V. (geplant ab v0.12.0)',
      'Keine personenbezogenen Daten',
      'Trackerfreies Hosting der Flutter-Web-Artefakte (statische Dateien)',
      'Berlin, Deutschland',
    ],
  ),
  PrivacyBlock(
    'table',
    '',
    cells: <String>[
      'Liberapay (nur, wenn du den Spenden-Button benutzt)',
      '**Aus der App: keine.** Die App öffnet lediglich einen Link in deinem Browser. Die Zahlung selbst läuft vollständig auf der Website des Anbieters; die App erhält weder eine Bestätigung noch eine Spender-Kennung und weiß nicht, ob gespendet wurde',
      'Freiwillige Spende zur Unterstützung des Projekts',
      'EU (Niederlande)',
    ],
  ),
  PrivacyBlock(
    'p',
    '**Finanzdaten:** Die App erhebt **keine** Zahlungs- oder Finanzdaten. Es gibt keinen In-App-Kauf, kein Abo und kein Bezahlsystem in der App. Der einzige finanzielle Vorgang ist der freiwillige Spenden-Button im Profil: er öffnet die Website des Anbieters im Browser. Die App überträgt dabei nichts – keine Kartendaten, keine Käufer-ID, keine Transaktionsbestätigung, keinen Zahlungsstatus. Sie weiß nicht einmal, ob gespendet wurde (deshalb gibt es bewusst auch keine Spender-Bestätigung und kein Spender-Abzeichen in der App).',
  ),
  PrivacyBlock(
    'p',
    '**Keine** Weitergabe an Werbenetzwerke, Datenbroker oder Analyse-Dienste. **Keine** Nutzung von Google Analytics, Crashlytics oder ähnlichen Produkten (Bug-Reports laufen über das In-App-Formular und enthalten nur die vom Nutzer geprüften Angaben).',
  ),
  PrivacyBlock(
    'p',
    '**Internes Protokoll (freiwillig, v0.11.0):** Die App hält auf deinem Gerät ein kurzes, verschlüsseltes Diagnose-Protokoll der letzten technischen Abläufe fest (höchstens 200 Einträge, ältere als 14 Tage werden automatisch verworfen). Es enthält Zeitpunkte und technische Meldungen der App - **keine** Chat-Inhalte, **keine** Eingaben, bereinigt um E-Mail-Adressen und Zugangsschlüssel. Wenn du einen Bug-Report sendest, kannst du **freiwillig per Kästchen** einen Ausschnitt der letzten Einträge mitschicken (das Kästchen ist standardmäßig leer). Ohne dein Ankreuzen verlässt nichts davon das Gerät. Das Protokoll bleibt lokal, wird nie von selbst übertragen und verschwindet mit der Abmeldung und der Kontolöschung.',
  ),
  PrivacyBlock('h2', '7. Speicherfristen und Kontolöschung'),
  PrivacyBlock(
    'p',
    'Du hast jederzeit das Recht auf vollständige Löschung deines Kontos (**Art. 17 DSGVO – Recht auf Löschung**) – und du kannst auch einzelne Daten löschen, ohne dein Konto aufzugeben.',
  ),
  PrivacyBlock(
    'p',
    '**Daten löschen ohne das Konto zu löschen (v0.10.0):** Unter *Datenschutz & Account* findest du den Eintrag **Daten löschen**. Du kreuzt an, was verschwinden soll, und bestätigst. Das Konto, deine E-Mail-Adresse und dein Passwort bleiben – du kannst dich weiter anmelden.',
  ),
  PrivacyBlock(
    'p',
    'Zur Auswahl stehen: Profilfotos, Standortdaten (Koordinaten und Bundesland), Profilangaben (Bio, Interessen, Musik, Vorstellung, Audio, Gewohnheiten), Likes, Funken, die von dir gesendeten Nachrichten, deine Geräteliste mit Passkeys und Push-Schlüsseln, Stimmung und Verlauf, deine Meldungen und Fehlerberichte, Transit-Spark-Daten sowie die elterliche Freigabe. „Alle Daten löschen" entfernt sämtliche Daten zum Konto und lässt das Konto selbst bestehen.',
  ),
  PrivacyBlock(
    'p',
    'Die Löschung ist **unwiderruflich** – es gibt in der App kein Wiederherstellen. Was auch die Gegenseite betrifft, steht bei der jeweiligen Kategorie: Funken zu löschen beendet den Chat auch für die andere Person; empfangene Nachrichten sind Daten der anderen Person und verschwinden dort.',
  ),
  PrivacyBlock(
    'p',
    '**Hinweis zu Backups des Hosting-Anbieters:** Unser Hosting-Anbieter (Supabase) fertigt zur eigenen Wiederherstellung automatische Sicherungen der Datenbank an und kann Daten innerhalb eines kurzen, vertraglich geregelten Zeitfensters (Point-in-Time-Recovery) wiederherstellen. Diese Sicherungen werden nach Ablauf dieses Fensters endgültig überschrieben. Wir löschen deine Daten also auch dort – der Widerruf geschieht jedoch nicht augenblicklich, sondern innerhalb dieses technisch bedingten Fensters.',
  ),
  PrivacyBlock('p', 'Die Löschung erfolgt unmittelbar auf dem Server.'),
  PrivacyBlock(
    'li',
    'Bei Ausführung der In-App-Funktion **„Account löschen"** (unter Datenschutz & Account, mit 2FA-Bestätigung) werden alle personenbezogenen Daten auf den Servern unverzüglich entfernt: Profil, Nachrichten-Metadaten, Likes/Matches, Reports-Bezug, Geräte-Liste, Push-Token, Signal-PreKeys und Storage-Dateien (Avatar/Audio).',
  ),
  PrivacyBlock(
    'li',
    'Lokale Datenbanken auf dem Gerät werden im selben Zug bereinigt (E2E-Identität, Verifizierungsdaten, Temp-Dateien).',
  ),
  PrivacyBlock(
    'li',
    'Technisch notwendige Restdaten (z. B. Ban-Einträge gegen Umgehung von Jugendschutz-Sperren) werden nur so lange gespeichert, wie gesetzlich bzw. zweckgebunden erforderlich (Art. 6 Abs. 1 lit. f DSGVO) und anschließend gelöscht.',
  ),
  PrivacyBlock(
    'li',
    'Flüchtige Web-Gast-Sitzungen (geplant ab v0.12.0) zerstören sich serverseitig nach 24–48 Stunden rückstandslos.',
  ),
  PrivacyBlock(
    'li',
    'Transit-Spark-Signale (Tokens, Merkmale, Selbstbeschreibung) werden nach 24 Stunden automatisch gelöscht (Cron `cleanup-transit-signals`).',
  ),
  PrivacyBlock(
    'li',
    'Die **Transit-Zuwinke** (Soft-Pings: die Nachricht, die beim Zuwinken mitgeht) werden nach **48 Stunden** ungültig und danach automatisch entfernt. Die Begegnungs-Token, auf denen sie beruhen, werden mit dem Signal nach 45 Minuten ungültig.',
  ),
  PrivacyBlock(
    'li',
    'Das Verifikations-Video wird verschlüsselt gespeichert (nur der Chiffrat liegt dauerhaft im Speicher). Bei der Sichtung durch die Administration entsteht kurzzeitig eine entschlüsselte Kopie, die nach 20 Minuten automatisch gelöscht wird. Das Video selbst wird nach spätestens 30 Tagen nach der Freigabe gelöscht - zusammen mit seinem Schlüssel (Cron `cleanup-verification-videos`).',
  ),
  PrivacyBlock('h2', '7a. Daten löschen: die öffentlichen Seiten'),
  PrivacyBlock(
    'p',
    'Zwei Seiten im Web sind für dich erreichbar und nennen die Wege, auf denen du die Löschung deiner Daten anfordern kannst:',
  ),
  PrivacyBlock(
    'li',
    '**Daten löschen** (`https://thestia.de/daten-loeschen`): die Schritte für die Löschung einzelner Kategorien und für die vollständige Löschung, die Art der gelöschten und der aufbewahrten Daten mit ihren Aufbewahrungsdauern.',
  ),
  PrivacyBlock(
    'li',
    '**Eltern und Jugendliche** (`https://thestia.de/eltern`): wie die elterliche Zustimmung für 16- und 17-Jährige abläuft, welche Daten dabei verarbeitet werden und welche Rechte der Jugendliche behält.',
  ),
  PrivacyBlock('h2', '8. Deine Rechte (Art. 15–21 DSGVO)'),
  PrivacyBlock(
    'li',
    '**Auskunft (Art. 15):** Der In-App-Datenexport („Meine Daten exportieren") liefert deine personenbezogenen Daten als JSON-Datei: die auf deinem Gerät gespeicherten Daten und zusätzlich die Daten, die ausschließlich auf dem Server liegen (z. B. Matches, Likes, gemeldete Inhalte, deine Geräteliste) - sie werden beim Export selbst mitgeholt (Abschnitt „server" der Datei). Bewusst entfernt sind dort die Angaben von Meldenden, Admin-Kennungen und die Berechtigungsmittel der Eltern (Token, PIN) - fremde Daten und Geheimnisse.',
  ),
  PrivacyBlock(
    'li',
    '**Berichtigung (Art. 16):** Alle Profilfelder sind in der App frei editier- und löschbar.',
  ),
  PrivacyBlock(
    'li',
    '**Löschung (Art. 17):** Siehe Abschnitt 7. Einzelne Datenkategorien lassen sich in der App unter *Datenschutz & Account* löschen, ohne das Konto aufzugeben. Für alles andere (auch Daten, die nur auf dem Server liegen) genügt eine Nachricht an uns.',
  ),
  PrivacyBlock(
    'li',
    '**Widerruf der Einwilligung (Art. 7 Abs. 3, Art. 9 Abs. 2 lit. a):** Du kannst die Einwilligung in die Verarbeitung der besonderen Kategorien jederzeit widerrufen (siehe Abschnitt 2b). Danach stellen wir die Verarbeitung ein; die betroffenen Daten werden gelöscht, sofern es keine andere Rechtsgrundlage gibt. Der Widerruf berührt die Rechtmäßigkeit der bis dahin erfolgten Verarbeitung nicht.',
  ),
  PrivacyBlock(
    'li',
    '**Einschränkung/Widerspruch (Art. 18/21):** Über die Kontaktwege in Abschnitt 1.',
  ),
  PrivacyBlock(
    'li',
    '**Datenübertragbarkeit (Art. 20):** JSON-Export über die In-App- Funktion.',
  ),
  PrivacyBlock(
    'li',
    '**Beschwerderecht (Art. 77):** Bei einer Aufsichtsbehörde, z. B. der Landesdatenschutzbehörde.',
  ),
  PrivacyBlock('h2', '9. Kinder- und Jugendschutz'),
  PrivacyBlock(
    'p',
    'Die Nutzung ist ab **16 Jahren** gestattet. 16- und 17-Jährige sind serverseitig strikt getrennt: Sie sehen ausschließlich andere Minderjährige, Fotos sind für Erwachsene technisch unsichtbar (Blind Mode erzwungen), und die Altersfilter sind serverseitig begrenzt (Migration 056). Geburtsdaten werden zur Durchsetzung dieses Jugendschutzes verarbeitet (Art. 6 Abs. 1 lit. c/f) und gegenüber anderen Nutzern nie angezeigt (nur gerundetes Alter).',
  ),
  PrivacyBlock(
    'p',
    '**Grobe Entfernung (v0.10.0):** 16- und 17-Jährige geben **keine Entfernung** preis - auch nicht die ungefähre in 10-km-Stufen. Die Sperre sitzt in der Datenbank (`profile_distance_km`, Migration 163) und richtet sich nach dem **verifizierten** Alter; in der App ist der Schalter für diese Altersgruppe gesperrt. In einem Umfeld, in dem man sich über die Nähe zu anderen ausmacht, sagt eine ungefähre Angabe mehr aus als bei Erwachsenen - deshalb bleibt sie hier aus. Für Erwachsene ändert sich nichts.',
  ),
  PrivacyBlock(
    'p',
    '**Elternfreigabe für 16- und 17-Jährige (v0.10.0):** Für Konten in diesem Alter sieht Thestia die Zustimmung der Sorgeberechtigten vor. Die Zustimmung ist **freiwillig**: nach § 3a JUG kann eine Person ab dem vollendeten 16. Lebensjahr selbst einwilligen, und niemand wird an der Nutzung gehindert, weil die Zustimmung ausbleibt.',
  ),
  PrivacyBlock('p', 'So läuft es:'),
  PrivacyBlock(
    'li',
    'Der Jugendliche trägt die E-Mail-Adresse eines Elternteils ein. Sie muss **eine andere** sein als die eigene Kontoadresse - sonst würde sich der Jugendliche selbst als Elternteil eintragen.',
  ),
  PrivacyBlock(
    'li',
    'Der Elternteil erhält eine E-Mail mit einem Link, bestätigt dort die Freigabe und kann sie jederzeit mit einem Klick widerrufen. Der Link enthält einen Zugangsschlüssel, der nur als Hash gespeichert wird und nach 24 Stunden ungültig ist.',
  ),
  PrivacyBlock(
    'li',
    '**Der Elternteil hat kein Konto.** Er sieht ausschließlich, was für die Aufsicht nötig ist: ob eine Freigabe besteht, welchen Rhythmus die Benachrichtigungen haben und ob die Nutzungszeit begrenzt ist.',
  ),
  PrivacyBlock(
    'li',
    '**Die E-Mail-Adresse des Elternteils wird mit dem Ende der Freigabe gelöscht.** Endet die Freigabe, wird die Adresse nicht mehr gebraucht: es gibt keine Benachrichtigungen mehr und keinen Zugang zum Elternportal. Sie wird dann aus unseren Daten entfernt. Hat der Jugendliche eine Nachfrist gewählt ("noch einen Monat behalten"), endet die Freigabe erst nach dieser Frist, und die Adresse wird erst dann gelöscht.',
  ),
  PrivacyBlock(
    'li',
    '**Benachrichtigungen:** entsteht zwischen dem Jugendlichen und einer anderen Person ein Funke (ein gegenseitiges „Du magst mich" - nicht schon ein einzelnes Like), bekommt der Elternteil eine kurze Nachricht. Die Häufigkeit legt er selbst fest: täglich, wöchentlich, monatlich oder gar nicht. **Wir nennen dabei keine Namen, keine Profile und keine Inhalte** - der Elternteil erfährt nur, *dass* ein Funke entstanden ist. Wer das nicht möchte, erfährt es nicht.',
  ),
  PrivacyBlock(
    'li',
    '**Nutzungszeit:** der Elternteil kann ein Zeitfenster festlegen, in dem die App genutzt werden darf. Diese Einstellung ist mit einer vierstelligen PIN geschützt; die PIN wird nur auf dem Server geprüft und ist auf dem Gerät des Jugendlichen nicht gespeichert. Der Jugendliche kann sie deshalb nicht selbst ändern - aber er kann sie auch nicht erraten (die Prüfung ist nach fünf Fehlversuchen für eine Stunde gesperrt).',
  ),
  PrivacyBlock(
    'li',
    '**Mit 18 endet die Pflicht zur Zustimmung.** Dann entscheidet der Jugendliche selbst: Zugriff beenden, für 1 bis 6 Monate behalten oder erstmal weiter behalten. Auch ab 18 bleibt der Abschnitt in den Einstellungen sichtbar, damit die Freigabe aus der Zeit mit 16/17 geordnet werden kann.',
  ),
  PrivacyBlock(
    'p',
    'Wir protokollieren jede Anfrage, Bestätigung und jeden Widerruf mit Zeitpunkt (Art. 5 Abs. 2 DSGVO, Rechenschaftsnachweis). Die Daten des Jugendlichen selbst geben wir an den Elternteil **nicht** weiter.',
  ),
  PrivacyBlock(
    'p',
    '**Was die Nutzungszeit nicht ist:** Sie ist eine Hausregel auf dem Gerät des Jugendlichen. Sie verhindert die versehentliche Überschreitung - sie ist aber kein technisches Verbot. Wer ein gerootetes Gerät hat oder die App selbst baut, kommt an ihr vorbei. Das ist eine Tatsache, die wir nicht beschönigen.',
  ),
  PrivacyBlock(
    'p',
    '**Transit Spark ist davon ausgenommen und nur ab 18 Jahren nutzbar.** Die Sperre sitzt an zwei Stellen, weil eine allein nichts taugt:',
  ),
  PrivacyBlock(
    'li',
    '**Im Gerät**, fail-closed: fehlt das Geburtsdatum, gilt die Person nicht als nachgewiesen volljährig und wird gesperrt - nicht etwa freigelassen.',
  ),
  PrivacyBlock(
    'li',
    '**In der Datenbank**, für den Radar, das Matching und die Kontaktaufnahme (`transit_spark_adult()`, Migration 131). Geprüft wird dort zusätzlich die gefundene Person, weil die übliche Altersband-Regel sonst auch 16-Jährige zuließe. Alte RPC-Signaturen wurden entfernt, weil sie die Sperre umgangen hätten.',
  ),
  PrivacyBlock(
    'p',
    'Voraussetzung für die Freigabe ist die Altersverifikation aus Abschnitt 2: Sie nutzt Kamera **und** Mikrofon und fragt beide erst nach einem erklärenden Dialog an, der verrät, wofür sie gebraucht werden.',
  ),
  PrivacyBlock(
    'p',
    '**Maßgebliches Alter (v0.10.0):** Für den Jugendschutz zählt das Alter, das per Video **verifiziert** wurde - nicht die Angabe im Profil. Ein Konto ohne Verifizierung erscheint in keiner Begegnungsliste; die Angabe im Profil wirkt erst nach der Verifizierung. Wer sich mit einem falschen Geburtsdatum anmeldet, wird deshalb nicht als erwachsen behandelt, sondern gar nicht erst vorgeschlagen.',
  ),
  PrivacyBlock(
    'p',
    '**Beidseitige Sichtbarkeit (v0.10.0):** Wer 16 oder 17 Jahre alt ist, sieht ausschließlich Personen, die ebenfalls 16 oder 17 Jahre alt sind – niemals einen Erwachsenen. Und ein Erwachsener sieht niemals eine Person unter 18. Das gilt in beide Richtungen, nicht nur in einer: der Filter beruht auf einem Vergleich beider Altersangaben. Die Altersspanne im Profil ist nach unten auf 10 Jahre unter dem eigenen Alter begrenzt (und nie unter 18, sobald du volljährig bist) - wer eine grössere Altersdifferenz wählt, bekommt sie serverseitig nicht geliefert.',
  ),
  PrivacyBlock(
    'p',
    '**Verpflichtende Kinderschutz-Standards (v0.10.0):** Google Play verlangt für Dating-, Social- und Random-Chat-Apps unabhängig von einer Altersbeschränkung vier Dinge, die wir über die App und über eine öffentliche Seite bereitstellen:',
  ),
  PrivacyBlock(
    'li',
    'Ein **ausdrückliches Verbot** von Kindesmissbrauch und sexueller Ausbeutung von Kindern (CSAE/CSAM) in den in der App akzeptierten Community-Standards.',
  ),
  PrivacyBlock(
    'li',
    'Eine **benannte Kontaktperson** für Hinweise auf Kindesmissbrauch.',
  ),
  PrivacyBlock(
    'li',
    'Ein **beschriebener Meldeweg**: in der App über die Meldung mit dem Grund „Hinweis auf Kindesmissbrauch (CSAE/CSAM)“, per E-Mail an die Kontaktperson oder bei unmittelbarer Gefahr direkt an Polizei oder Notruf.',
  ),
  PrivacyBlock(
    'li',
    'Ein dokumentierter **Prozess bei Bekanntwerden** solcher Fälle: vorrangige Prüfung, Sperre des Kontos bis zum Abschluss, Entfernung des Inhalts und Meldung bestätigter Fälle an die zuständigen Stellen.',
  ),
  PrivacyBlock(
    'p',
    'Die öffentliche Seite liegt unter <https://auth.thestia.de/kinderschutz>. Die Kontaktperson wird auf dieser Seite namentlich genannt.',
  ),
  PrivacyBlock('h2', '10. Angriffsbild und Risikoabschätzung'),
  PrivacyBlock(
    'p',
    'Die technische Bewertung der Verarbeitung ist öffentlich: das Angriffsbild findest du unter <https://auth.thestia.de/threat-model.md>. Die Risiken nach Art. 35 DSGVO nach Art. 35 DSGVO (Datenschutz-Folgenabschätzung) liegen als Entwurf vor und sind noch nicht rechtlich geprüft; wir stellen sie auf Anfrage zur Verfügung. Dort sind auch die Punkte benannt, die Thestia bewusst **nicht** zusichert: Funk-Metadaten sind technisch beobachtbar, und Ende-zu-Ende- Verschlüsselung schützt Inhalte, nicht Kommunikationsmuster.',
  ),
  PrivacyBlock('h2', '11. Änderungen dieser Erklärung'),
  PrivacyBlock(
    'p',
    'Bei funktionalen Änderungen (neue Datenkategorien, neue Anbieter) wird diese Erklärung in der App und im Repository aktualisiert; die Änderungshistorie ist über die Versionszeile am Dokumentkopf und die Git-Historie nachvollziehbar.',
  ),
  PrivacyBlock('p', '---'),
  PrivacyBlock('h3', 'Historie'),
  PrivacyBlock(
    'table_head',
    '',
    cells: <String>['Version', 'Datum', 'Änderung'],
  ),
  PrivacyBlock(
    'table',
    '',
    cells: <String>[
      '25',
      '2026-12',
      '**Zwei weitere Kategorien im Datenkatalog ergänzt (Sicherheits-Review vom 20.12.2026):** die **Foto-Wiedererkennung** (SHA-256-Hashes von Profilbildern, 365 Tage, sofort mit Account-Löschung) und der **Alters-Änderungs-Nachweis** (180 Tage). Die Fristen galten bereits, fehlten aber in der Übersicht.',
    ],
  ),
  PrivacyBlock(
    'table',
    '',
    cells: <String>[
      '25',
      '2026-12',
      '**Internes Protokoll (freiwillig) für Bug-Reports:** Die App hält lokal ein verschlüsseltes Diagnose-Protokoll der letzten technischen Abläufe fest (höchstens 200 Einträge, ältere als 14 Tage werden automatisch verworfen) - keine Chat-Inhalte, keine Eingaben, bereinigt um E-Mail-Adressen und Zugangsschlüssel. Beim Senden eines Bug-Reports kann freiwillig per Kästchen (standardmäßig leer) ein Ausschnitt der letzten Einträge mitgeschickt werden; ohne Ankreuzen verlässt nichts davon das Gerät. Das Protokoll bleibt lokal und verschwindet mit Abmeldung und Kontolöschung',
    ],
  ),
  PrivacyBlock(
    'table',
    '',
    cells: <String>[
      '24',
      '2026-12',
      '**Aufbewahrungsfristen für Betriebsdaten festgelegt (Sicherheits-Review vom 20.12.2026):** Das **Sicherheits-Protokoll** (Anlass, Zeitpunkt, IP-Adresse) wird nach **30 Tagen** gelöscht, die **Rate-Limit-Zähler** nach **7 Tagen** (Cron-Jobs `cleanup-security-events` und `cleanup-rate-limit-hits`) - beide Angaben sind neu im Datenkatalog. Außerdem richtiggestellt: das **Merkzeichen gelöschter Konten** ist kein MD5-Hash und bleibt nicht dauerhaft bestehen - es ist ein mit einem servergeheimen Salt berechneter SHA-256-Hash und wird nach **365 Tagen** gelöscht (Migration 263). Und: die Löschung der Speicherobjekte (Verifikationsvideos, Klartext-Vorschauen, gemeldete Bilder) läuft seit Migration 259 über die vorgesehene Schnittstelle des Speichers, damit die Fristen aus Abschnitt 7 tatsächlich eingehalten werden.',
    ],
  ),
  PrivacyBlock(
    'table',
    '',
    cells: <String>[
      '23',
      '2026-11',
      '**Falschaussagen korrigiert (Sicherheits-Review vom 13.11.2026):** Vier Angaben in dieser Erklärung stimmten nicht mit dem Code überein - sie sind jetzt richtiggestellt. (a) Das **Vorstellungs-Audio** liegt nicht clientseitig verschlüsselt auf dem Server, und es wird nicht erst bei einem Funke freigegeben: Im Kandidaten-Deck von „Find your Match" wird es schon vor dem Like abgespielt (das ist der Zweck des Modus). Neu aufgenommen als eigene Datenkategorie. (b) Die **Zeitzone** des Geräts wird bei jedem Start gemeldet (der Server rechnet damit den Geburtstag) - sie stand bisher nicht im Datenkatalog. (c) Beim **WebRTC-Verbindungsaufbau** (Sprach- und Videoanrufe) gehen SDP-Angebot und ICE-Kandidaten - mit der lokalen IP-Adresse - über Supabase Realtime; das stand bisher nicht in der Liste der Anbieter. (d) Das **Transit-Token** ist nicht „anonym" im Sinne von „der Server kennt die Person nicht" - es ist dem Konto zugeordnet, trägt aber keine Geräte-Identität. Außerdem präzisiert: die Gerätekennung ist eine app-erzeugte Kennung (keine Geräte-UUID), die Transit-Zuwinke verfallen nach 48 Stunden, und die eigene Tastatur liest nichts mit (Abschnitt 3b-5).',
    ],
  ),
  PrivacyBlock(
    'table',
    '',
    cells: <String>[
      '22',
      '2026-11',
      '**Aufbewahrung des Verifikationsvideos auf die Freigabe umgestellt:** Die Frist lief bisher ab dem Upload - ein Video, das Wochen auf die Sichtung wartete, wurde am Tag der Freigabe schon gelöscht. Jetzt bleiben die Videos **30 Tage nach der Freigabe der Verifizierung**; bei einer Ablehnung 30 Tage ab der Einreichung, und als Sicherheitsnetz 90 Tage ohne Entscheidung (Migration 171).',
    ],
  ),
  PrivacyBlock(
    'table',
    '',
    cells: <String>[
      '21',
      '2026-11',
      '**Angaben zur sexuellen Orientierung ausdrücklich offengelegt:** Die Einwilligung in die Verarbeitung dieser besonderen Kategorie (Art. 9 Abs. 2 lit. a DSGVO) wird mit der Registrierung erteilt; der Hinweis dazu steht im Registrierungsformular, der Widerruf in Abschnitt 8.',
    ],
  ),
  PrivacyBlock(
    'table',
    '',
    cells: <String>[
      '20',
      '2026-11',
      '**Elternfreigabe für 16- und 17-Jährige:** Die Zustimmung der Sorgeberechtigten wird angefragt (E-Mail-Adresse eines Elternteils, muss von der eigenen Kontoadresse abweichen) und vom Elternteil per Link bestätigt. Der Elternteil ist Genehmiger, nicht Nutzer - er hat kein Konto und sieht keine Profile. Er kann die Benachrichtigung über neue Funken im Rhythmus täglich/wöchentlich/monatlich/gar nicht einstellen (ohne Namen, Profile oder Inhalte), eine Nutzungszeit per PIN-geschütztem Zeitfenster setzen und die Freigabe jederzeit widerrufen. Mit 18 entscheidet der Jugendliche selbst. Jede Anfrage, Bestätigung und jeder Widerruf wird protokolliert.',
    ],
  ),
  PrivacyBlock(
    'table',
    '',
    cells: <String>[
      '19',
      '2026-11',
      '**Grobe Entfernung für Minderjährige abgeschaltet:** 16- und 17-Jährige zeigen keine Entfernung an - auch nicht die ungefähre in 10-km-Stufen. Die Sperre sitzt in der Datenbank und richtet sich nach dem verifizierten Alter; der Schalter ist in der App für diese Altersgruppe gesperrt. Für Erwachsene ändert sich nichts',
    ],
  ),
  PrivacyBlock(
    'table',
    '',
    cells: <String>[
      '18',
      '2026-10',
      '**Verifikation auch serverseitig erzwungen:** Die Verifikationspflicht für Find your Spark, Dating Hour und Transit Spark wurde bisher nur im Gerät geprüft - die Server-Funktionen ließen sich mit eigenem Aufruf umgehen. Jetzt erzwingen sie die Verifikation selbst (Migration 161). Zusätzlich gilt ohne Altersangabe nicht mehr ein erfundenes Alter von 26 Jahren, sondern das Alter bleibt unbekannt und die 18+-Sperre greift. Das Verifikationsvideo wird im automatischen Freigabeweg nun ebenfalls verschlüsselt abgelegt - vorher lag es im Klartext im Speicher',
    ],
  ),
  PrivacyBlock(
    'table',
    '',
    cells: <String>[
      '17',
      '2026-10',
      '**Lokale Kontaktdaten und Sicherheits-Aufklärung:** „Connect to others" speichert Telefonnummer und Handles freiwillig und ausschließlich verschlüsselt auf dem Gerät; keine Übertragung an Server, kein Geräte-Sync. Die neue Aufklärung vor dem Setup speichert Antworten und Fortschritt nur lokal. Ergänzt Abschnitt 3c und die öffentliche Seite `/dating-sicherheit`',
    ],
  ),
  PrivacyBlock(
    'table',
    '',
    cells: <String>[
      '15',
      '2026-10',
      '**Speicherfristen eingelöst und Kontaktweg ergänzt:** Die Erklärung kündigte seit Version 8 die Löschung des Verifikations-Videos nach 30 Tagen an - eingelöst war sie nicht (es gab keinen Löschjob). Der Cronjob `cleanup-verification-videos` (Migration 160) entfernt jetzt Chiffrat und Schlüssel nach 30 Tagen. Außerdem: der Kontaktweg nennt eine eigene E-Mail-Adresse, die verantwortliche Stelle wird namentlich benannt, und Spaceship ist als Auftragsverarbeiter für das Mail-Hosting eingetragen. Der Satz zu den Transit-Spark-Signalen in Abschnitt 7 war zudem zerbrochen',
    ],
  ),
  PrivacyBlock(
    'table',
    '',
    cells: <String>[
      '16',
      '2026-10',
      '**Sicherheitscheck (CAPTCHA) genauer beschrieben:** Die WebView des Sicherheitschecks wird nur für diesen Zweck geöffnet und lässt ausschließlich `auth.thestia.de` und die Turnstile-Dienste von Cloudflare zu. Drittanbieter-Cookies sind dort **nicht** zugelassen - es wird deshalb kein Sitzungs-Cookie von Cloudflare gespeichert, weder im Gerät noch in der App. Im Fehlerfall zeigt die App nur eine allgemeine Meldung - die technischen Einzelheiten des Fehlers werden nicht angezeigt',
    ],
  ),
  PrivacyBlock(
    'table',
    '',
    cells: <String>[
      '14',
      '2026-10',
      '**Kinderschutz-Standards:** Verbot von Kindesmissbrauch (CSAE/CSAM) in den Community-Standards, eigene Meldeart in der App, öffentliche Kinderschutz-Seite mit benannter Kontaktperson und Meldeweg an die zuständigen Stellen. Von Google Play für Dating-Apps unabhängig von einer Altersbeschränkung verlangt',
    ],
  ),
  PrivacyBlock(
    'table',
    '',
    cells: <String>[
      '13',
      '2026-10',
      '**Lösch-URL und Kontaktweg:** Die Löschung des Kontos ist über die Webseite <https://auth.thestia.de/konto-loeschen> beschrieben (Pflichtfeld im Play Console) und der Kontaktweg für Auskunft, Berichtigung und Löschung auf Anfrage ist in Abschnitt 1 genannt',
    ],
  ),
  PrivacyBlock(
    'table',
    '',
    cells: <String>[
      '12',
      '2026-10',
      '**Kein TURN-Relay:** Für Video- und Sprachanrufe wird weiterhin ausschließlich STUN verwendet - es gibt aktuell keinen Relay-Anbieter, der ohne Kreditkarte und ohne Eigenbetrieb nutzbar wäre. Der TURN-Support ist als Aufgabe auf der Roadmap hinterlegt und wird erst mit Anbieter und Datenschutz-Eintrag umgesetzt',
    ],
  ),
  PrivacyBlock(
    'table',
    '',
    cells: <String>[
      '11',
      '2026-10',
      '**TURN-Relay aufgeführt:** Der bei Video- und Sprachanrufen eingesetzte Relay-Server (Metered Open Relay) ist jetzt als Drittanbieter benannt - mit den Daten, die er sieht (IP-Adresse, Zeitpunkt, Dauer der Weiterleitung) und der Aussage, dass die übertragenen Medien Ende-zu-Ende verschlüsselt bleiben',
    ],
  ),
  PrivacyBlock(
    'table',
    '',
    cells: <String>[
      '10',
      '2026-10',
      '**Verifiziertes Alter ist maßgeblich:** Der Jugendschutz-Filter rechnet jetzt mit dem per Video bestätigten Alter statt mit der Angabe im Profil, und Konten ohne Verifizierung erscheinen in keiner Begegnungsliste. Vorher konnte jede Altersangabe ungeprüft durchgesetzt werden',
    ],
  ),
  PrivacyBlock(
    'table',
    '',
    cells: <String>[
      '9',
      '2026-10',
      '**Jugendschutz verschärft:** Die Sichtbarkeit ist jetzt beidseitig gefiltert - 16- und 17-Jährige sehen nur Gleichaltrige, nie einen Erwachsenen, und ein Erwachsener sie nie. Die Altersspanne ist nach unten auf 10 Jahre unter dem eigenen Alter begrenzt. Minderjährige werden bei der Video-Verifizierung immer von Hand geprüft',
    ],
  ),
  PrivacyBlock(
    'table',
    '',
    cells: <String>[
      '8',
      '2026-10',
      '**Video verschlüsselt:** Das Verifikations-Video wird auf dem Gerät mit AES-256-GCM verschlüsselt; im Speicher liegt nur der Chiffrat. Der Schlüssel liegt in einer Tabelle ohne Client-Zugriff. Die früheren Angaben „verschlüsselt nur auf dem Gerät“ und „7 Tage“ waren falsch',
    ],
  ),
  PrivacyBlock(
    'table',
    '',
    cells: <String>[
      '7',
      '2026-10',
      '**v0.10.0 – Aussehen-Merkmale:** Die Merkmale in Transit Spark sind jetzt in Kategorien gegliedert (Oberteil, Unterteil, Kopf, Schuhe, Accessoires, Haar, Augen) mit je einem Wert pro Kategorie, einer Suche und eigenen Farbpaletten für Haar- und Augenfarbe. Die Merkmale liegen im Klartext in `transit_signals` – anders als Chat-Inhalte, die als Chiffrat transportiert werden – und werden nach 24 Stunden gelöscht. Merkmale, die du an einer anderen Person bemerkt hast, werden nur für das Matching verwendet, nicht angezeigt und nicht an Dritte weitergegeben',
    ],
  ),
  PrivacyBlock(
    'table',
    '',
    cells: <String>[
      '6',
      '2026-10',
      '**v0.10.0 – Standort neu:** Der Ort (Stadt) wird nicht mehr erhoben, gespeichert oder angezeigt; sichtbar ist nur das Bundesland. Koordinaten liegen vor dem Speichern auf einem 5-km-Raster in einer nur für den Eigentümer lesbaren Tabelle. Die Entfernungsanzeige ist aus und muss eingeschaltet werden; eingeschaltet zeigt sie Stufen von 10 km, unter 5 km gar nichts. Die Spalten `city`, `location_lat` und `location_lng` wurden aus `profiles` entfernt. Löschung nach 30 Tagen bleibt bestehen',
    ],
  ),
  PrivacyBlock(
    'table',
    '',
    cells: <String>[
      '5',
      '2026-10',
      'v0.9.2: Altersprüfung mit Kamera **und** Ton korrekt als aktiv beschrieben (war als "deaktiviert" geführt), 18+-Sperre für Transit Spark, Entfernungsangabe korrigiert, Sanctuary als geplant für v0.10.0 gekennzeichnet',
    ],
  ),
  PrivacyBlock(
    'table',
    '',
    cells: <String>[
      '4',
      '2026-09',
      'Verschlüsselte Profilbilder + on-device NSFW-Vorprüfung (3a), lokaler Chat-Verlauf (3 Modi), Gerätemodell in der Geräte-Liste (078), Präferenzen-/UI-Sync (074/076) ergänzt',
    ],
  ),
  PrivacyBlock(
    'table',
    '',
    cells: <String>[
      '3',
      '2026-09',
      'Sanctuary (on-device KI), Geräte-Liste (071), Web-Bridge/Codeberg (0.12.0-Ausblick), Rechte-Kapitel ergänzt',
    ],
  ),
  PrivacyBlock(
    'table',
    '',
    cells: <String>[
      '2',
      '2026-08',
      'UnifiedPush, NSFW-Melde-Workflow, Ban-Einträge',
    ],
  ),
  PrivacyBlock(
    'table',
    '',
    cells: <String>['1', '2026-07', 'Erste öffentliche Fassung (Beta)'],
  ),
];
