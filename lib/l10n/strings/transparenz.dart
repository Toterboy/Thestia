// Die Texte des Themas 'transparenz' (Deutsch und Englisch).
//
// DER WEG: Die Texte sind nach Themen getrennt, damit keine Datei
// zu lang wird (Grenze: 1000 Zeilen - siehe
// test/code_datei_groessen_test.dart). app_strings.dart fügt sie
// wieder zusammen.
//
// Diese Datei trägt die Texte der Transparenz-Seite
// (lib/screens/privacy/transparenz_screen.dart): Schutzmaßnahmen,
// Aufbewahrungsfristen und die DSGVO-Rechte.

const Map<String, Map<String, String>> stringsTransparenz = {
  'de': {
    // Die Transparenz-Seite (DSGVO-Nachrüstung 20.12.2026).
    'trans.title': 'Transparenz & Schutz',
    'trans.intro':
        'Was die App technisch schützt - und wie lange was wo liegt. '
        'Jede Aussage hier ist aus dem Code belegt.',
    'trans.e2eSection': 'Verschlüsselung',
    'trans.e2eTitle': 'Ende-zu-Ende (Signal-Protokoll)',
    'trans.e2eText':
        'Chats laufen über das Signal-Protokoll (X3DH und Double '
        'Ratchet). Die Schlüssel entstehen auf deinem Gerät - der '
        'Server sieht nur Chiffretexte und die Metadaten, wer wann mit '
        'wem schreibt.',
    'trans.e2ePqTitle': 'Post-Quanten-Ebene (ML-KEM-768)',
    'trans.e2ePqText':
        'Trägt das Gegenüber einen gültig signierten ML-KEM-768-Schlüssel '
        '(FIPS 203), laufen die Nachrichten über zwei Verschlüsselungen '
        'gleichzeitig: Signal UND ML-KEM. Ohne gültige Signatur startet '
        'diese Ebene nicht (fail-closed). Im Chat zeigt ein Chip an, '
        'wenn beide Ebenen aktiv sind.',
    'trans.e2eSafetyTitle': 'Sicherheitsnummer',
    'trans.e2eSafetyText':
        'Zu jedem Chat gibt es eine Sicherheitsnummer nach '
        'Signal-Standard. Du kannst sie persönlich abgleichen; eine '
        'Änderung kündigt sich in der App an.',
    'trans.e2eKeysTitle': 'Schlüssel: Geheimnisse bleiben beim Gerät',
    'trans.e2eKeysText':
        'Die geheimen Chatschlüssel liegen verschlüsselt im Keystore '
        'deines Geräts. Für den Nachrichtenaufbau liegen nur öffentliche '
        'Vorab-Schlüssel auf dem Server. Ein Backup deiner Schlüssel '
        'machst du selbst unter Deine Chats verschlüsseln.',
    'trans.bleSection': 'Nahbereich (Transit Spark)',
    'trans.bleTokenTitle': 'Kurzzeit-Tokens mit Rotation',
    'trans.bleTokenText':
        'Die Funktokens sind rein zufällig (10 Byte), enthalten keine '
        'Geräte-Adresse und wechseln alle 6 bis 14 Minuten (Basis 10 '
        'Minuten mit Zufallsversatz von 40 Prozent). Der Server sieht '
        'zwei Tokens pro Funke - keine Geräte-Kennungen, keine '
        'MAC-Adressen.',
    'trans.bleNaeheTitle': 'Nähe muss beidseitig sichtbar sein',
    'trans.bleNaeheText':
        'Erst wenn sich beide Geräte gegenseitig gesehen haben, entsteht '
        'ein Vorschlag. Per Funk wird niemand geortet: der Standort '
        'dient nur der Entfernungsanzeige.',
    'trans.bleHistorieTitle': 'Lokale Begegnungshistorie',
    'trans.bleHistorieText':
        'Deine Begegnungen liegen verschlüsselt im Keystore deines '
        'Geräts - nur Token und Zeitpunkt, keine Position. Funkfähig '
        'sind sie 45 Minuten, sichtbar 2 Stunden; danach werden sie '
        'verworfen. Beim Abmelden wird alles gelöscht.',
    'trans.bleServerTitle': 'Kurzlebig auch auf dem Server',
    'trans.bleServerText':
        'Signale und Merkmale: 24 Stunden. Zuwinke (Soft-Pings): 48 '
        'Stunden. Die Anwesenheit zählt nur 45 Minuten für Vorschläge '
        'und wird spätestens nach 2 Stunden entfernt.',
    'trans.fristenSection': 'Aufbewahrungsfristen',
    'trans.fristenIntro':
        'Wie lange die einzelnen Datenkategorien liegen - jeweils mit '
        'dem Lösch-Job, der es tut.',
    'trans.frist.standortTitle': 'Standort',
    'trans.frist.standort':
        '30 Tage nach der letzten Prüfung, danach täglich gelöscht '
        '(Lösch-Job purge_stale_locations, Migration 129).',
    'trans.frist.videoTitle': 'Verifikations-Video',
    'trans.frist.video':
        '30 Tage nach der Freigabe der Verifizierung (bei Ablehnung 30 '
        'Tage ab Einreichung), Sicherheitsnetz 90 Tage ohne Entscheidung '
        '(Migration 171). Die entschlüsselte Kopie bei der Sichtung: 20 '
        'Minuten (Migration 152).',
    'trans.frist.meldungenTitle': 'Meldungen und Fehlerberichte',
    'trans.frist.meldungen':
        'Meldungen über andere inklusive beigefügter Nachrichten: '
        'höchstens 180 Tage (Migration 060).',
    'trans.frist.elternTitle': 'Ereignisse der Elternfreigabe',
    'trans.frist.eltern':
        'Anfrage, Bestätigung und Widerruf: 180 Tage (Migration 239). '
        'Der Bestätigungs-Link gilt 24 Stunden (Migration 179).',
    'trans.frist.ausweisTitle': 'Nachweis der Ausweis-Sichtung',
    'trans.frist.ausweis':
        'Wer ein Ausweis-Video zur Prüfung geöffnet hat: 90 Tage '
        '(Migration 220).',
    'trans.frist.relayTitle': 'Nachrichten unterwegs',
    'trans.frist.relay':
        'Der Server-Zwischenspeicher zur Zustellung wird nach 30 Tagen '
        'geleert (Migration 106).',
    'trans.frist.hinweisTitle': 'Hinweis "gelöscht für alle"',
    'trans.frist.hinweis': 'Ohne Inhalt, 180 Tage (Migration 210).',
    'trans.frist.bilderTitle': 'Gemeldete Bilder',
    'trans.frist.bilder':
        '90 Tage nach Abschluss der Prüfung, harte Grenze 365 Tage nach '
        'Eingang (Migration 255 und 256).',
    'trans.frist.sperrlisteTitle': 'Sperrliste',
    'trans.frist.sperrliste':
        'E-Mail-Adressen gesperrter Konten bleiben ohne feste Frist, '
        'bis der Zweck (Sperren-Umgehung) entfällt - so dokumentiert in '
        'Migration 129.',
    'trans.frist.securityTitle': 'Sicherheits-Ereignisse',
    'trans.frist.security':
        'Fehlversuche und abgelehnte Anfragen inklusive IP-Adressen: 30 '
        'Tage, danach gelöscht (täglicher Lösch-Job).',
    'trans.frist.rateLimitTitle': 'Schutz-Zähler',
    'trans.frist.rateLimit':
        'Mitschnitte der Schutz-Limits (Rate-Limits) inklusive '
        'IP-Adressen: 7 Tage, danach gelöscht (täglicher Lösch-Job).',
    'trans.einspruchSection': 'Einspruch und Entsperrung',
    'trans.einspruchText':
        'Gegen eine Entscheidung der Moderation kannst du Widerspruch '
        'einlegen: schreibe an moderation@thestia.de. Geprüft wird von '
        'einer Person, die nicht an der ursprünglichen Entscheidung '
        'beteiligt war.',
    'trans.unbanText':
        'Gesperrte Konten können einen Entsperrungsantrag stellen - '
        'auch ohne Anmeldung, direkt in der App.',
    'trans.appealText':
        'Gegen eine Bild-Entscheidung legst du in der App Einspruch '
        'ein - der Knopf sitzt am betroffenen Bild.',
    'trans.threatSection': 'Gefährdungsmodell',
    'trans.threatText':
        'Das öffentliche Gefährdungsmodell sagt, wovor Thestia schützt '
        '- und wovor bewusst nicht: Funk-Metadaten sind technisch '
        'beobachtbar, und Ende-zu-Ende-Verschlüsselung schützt Inhalte, '
        'nicht Kommunikationsmuster.',
    'trans.threatLink': 'Gefährdungsmodell öffnen',
    'trans.threatLinkSub':
        'Das Angriffsbild als öffentliche Datei auf thestia.de',
    'trans.rechteSection': 'Deine Rechte (DSGVO)',
    'trans.rechteExport':
        'Auskunft und Übertragbarkeit (Art. 15, 20): Meine Daten '
        'exportieren liefert deine Daten als JSON-Datei - die '
        'Geräte-Daten und die Server-Daten.',
    'trans.rechteLoeschung':
        'Löschung (Art. 17): Daten löschen für einzelne Kategorien, '
        'Account dauerhaft löschen für alles - beide Wege mit dem '
        'Löschprotokoll.',
    'trans.rechteWiderruf':
        'Widerruf (Art. 7 Abs. 3): Standortfreigabe und Push in den '
        'Einwilligungen, Elternfreigabe jederzeit beendbar.',
    'trans.rechteBerichtigung':
        'Berichtigung (Art. 16): alle Profilfelder sind in der App frei '
        'änderbar.',
    'trans.rechteBeschwerde':
        'Beschwerde (Art. 77): bei einer Aufsichtsbehörde, zum Beispiel '
        'der Landesdatenschutzbehörde.',
  },
  'en': {
    // The transparency page (GDPR retrofit 2026-12-20).
    'trans.title': 'Transparency & protection',
    'trans.intro':
        'What the app protects technically - and how long what stays '
        'where. Every statement here is backed by the code.',
    'trans.e2eSection': 'Encryption',
    'trans.e2eTitle': 'End-to-end (Signal protocol)',
    'trans.e2eText':
        'Chats run on the Signal protocol (X3DH and Double Ratchet). '
        'The keys are created on your device - the server only sees '
        'ciphertexts and the metadata of who chats with whom and when.',
    'trans.e2ePqTitle': 'Post-quantum layer (ML-KEM-768)',
    'trans.e2ePqText':
        'If the other side carries a validly signed ML-KEM-768 key '
        '(FIPS 203), messages run through two encryptions at once: '
        'Signal AND ML-KEM. Without a valid signature this layer does '
        'not start (fail-closed). In the chat, a chip shows when both '
        'layers are active.',
    'trans.e2eSafetyTitle': 'Safety number',
    'trans.e2eSafetyText':
        'Every chat has a safety number according to the Signal '
        'standard. You can compare it in person; a change is announced '
        'in the app.',
    'trans.e2eKeysTitle': 'Keys: secrets stay with the device',
    'trans.e2eKeysText':
        'The secret chat keys are stored encrypted in your device\'s '
        'keystore. Only public pre-keys for setting up messages sit on '
        'the server. You create a backup of your keys yourself under '
        'Encrypt your chats.',
    'trans.bleSection': 'Nearby (Transit Spark)',
    'trans.bleTokenTitle': 'Short-lived tokens with rotation',
    'trans.bleTokenText':
        'The radio tokens are purely random (10 bytes), contain no '
        'device address, and change every 6 to 14 minutes (base 10 '
        'minutes with a random offset of 40 percent). The server sees '
        'two tokens per spark - no device identifiers, no MAC '
        'addresses.',
    'trans.bleNaeheTitle': 'Proximity must be visible on both sides',
    'trans.bleNaeheText':
        'A suggestion only appears when both devices have seen each '
        'other. Nobody is located by radio: the location only serves '
        'the distance display.',
    'trans.bleHistorieTitle': 'Local encounter history',
    'trans.bleHistorieText':
        'Your encounters are stored encrypted in your device\'s '
        'keystore - only token and time, no position. They work for 45 '
        'minutes and stay visible for 2 hours; afterwards they are '
        'discarded. Signing out deletes everything.',
    'trans.bleServerTitle': 'Short-lived on the server too',
    'trans.bleServerText':
        'Signals and features: 24 hours. Soft pings: 48 hours. '
        'Presence only counts for 45 minutes for suggestions and is '
        'removed after 2 hours at the latest.',
    'trans.fristenSection': 'Retention periods',
    'trans.fristenIntro':
        'How long the individual categories of data stay - each with '
        'the cleanup job that does it.',
    'trans.frist.standortTitle': 'Location',
    'trans.frist.standort':
        '30 days after the last check, then deleted daily (cleanup job '
        'purge_stale_locations, migration 129).',
    'trans.frist.videoTitle': 'Verification video',
    'trans.frist.video':
        '30 days after the verification is approved (on rejection 30 '
        'days from submission), a safety net of 90 days without a '
        'decision (migration 171). The decrypted copy during review: 20 '
        'minutes (migration 152).',
    'trans.frist.meldungenTitle': 'Reports and bug reports',
    'trans.frist.meldungen':
        'Reports about others including attached messages: at most 180 '
        'days (migration 060).',
    'trans.frist.elternTitle': 'Events of parental consent',
    'trans.frist.eltern':
        'Request, confirmation and revocation: 180 days (migration '
        '239). The confirmation link is valid for 24 hours (migration '
        '179).',
    'trans.frist.ausweisTitle': 'Record of ID reviews',
    'trans.frist.ausweis':
        'Who opened an ID video for review: 90 days (migration 220).',
    'trans.frist.relayTitle': 'Messages in transit',
    'trans.frist.relay':
        'The server cache for delivery is emptied after 30 days '
        '(migration 106).',
    'trans.frist.hinweisTitle': 'Note "deleted for everyone"',
    'trans.frist.hinweis': 'Without content, 180 days (migration 210).',
    'trans.frist.bilderTitle': 'Reported images',
    'trans.frist.bilder':
        '90 days after the review is finished, a hard limit of 365 '
        'days after submission (migrations 255 and 256).',
    'trans.frist.sperrlisteTitle': 'Block list',
    'trans.frist.sperrliste':
        'Email addresses of blocked accounts stay without a fixed '
        'period, until the purpose (preventing ban circumvention) no '
        'longer applies - as documented in migration 129.',
    'trans.frist.securityTitle': 'Security events',
    'trans.frist.security':
        'Failed attempts and rejected requests including IP addresses: '
        '30 days, then deleted (daily cleanup job).',
    'trans.frist.rateLimitTitle': 'Protection counters',
    'trans.frist.rateLimit':
        'Records of the protection limits (rate limits) including IP '
        'addresses: 7 days, then deleted (daily cleanup job).',
    'trans.einspruchSection': 'Objections and unbanning',
    'trans.einspruchText':
        'You can object to a moderation decision: write to '
        'moderation@thestia.de. It is reviewed by a person who was not '
        'involved in the original decision.',
    'trans.unbanText':
        'Blocked accounts can request unblocking - even without signing '
        'in, right in the app.',
    'trans.appealText':
        'Against an image decision you file an objection in the app - '
        'the button sits on the image in question.',
    'trans.threatSection': 'Threat model',
    'trans.threatText':
        'The public threat model states what Thestia protects against '
        '- and what it deliberately does not: radio metadata is '
        'technically observable, and end-to-end encryption protects '
        'content, not communication patterns.',
    'trans.threatLink': 'Open threat model',
    'trans.threatLinkSub':
        'The attack model as a public file on '
        'thestia.de',
    'trans.rechteSection': 'Your rights (GDPR)',
    'trans.rechteExport':
        'Access and portability (Art. 15, 20): Export my data delivers '
        'your data as a JSON file - the device data and the server '
        'data.',
    'trans.rechteLoeschung':
        'Erasure (Art. 17): Delete data for individual categories, '
        'Delete account permanently for everything - both paths with '
        'the deletion protocol.',
    'trans.rechteWiderruf':
        'Withdrawal (Art. 7 (3)): location sharing and push under '
        'consents, parental consent can be ended at any time.',
    'trans.rechteBerichtigung':
        'Rectification (Art. 16): all profile fields can be changed '
        'freely in the app.',
    'trans.rechteBeschwerde':
        'Complaint (Art. 77): with a supervisory authority, for example '
        'the state data protection authority.',
  },
};
