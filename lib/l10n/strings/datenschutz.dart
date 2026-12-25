// Die Texte des Themas 'privacy' (Deutsch und Englisch).
//
// DER WEG: Die Texte sind nach Themen getrennt, damit keine Datei
// zu lang wird (Grenze: 1000 Zeilen - siehe
// test/code_datei_groessen_test.dart). app_strings.dart fügt sie
// wieder zusammen.

const Map<String, Map<String, String>> stringsDatenschutz = {
  'de': {
    'del.accountHint':
        'Du willst das ganze Konto loswerden? Das geht auch - damit '
        'verschwindet alles, auch die Anmeldung.',
    'del.accountLink': 'Konto vollständig löschen',
    'del.allBtn': 'Alle Daten löschen (Konto bleibt)',
    'del.allText':
        'Löscht sämtliche Daten zu deinem Konto: Profil, Fotos, '
        'Standort, Likes, Funken, Nachrichten, Geräte, Verlauf und '
        'Meldungen. Dein Konto bleibt - du kannst dich weiter anmelden, '
        'findest dort aber nichts mehr.',
    'del.allTitle': 'Alles löschen',
    'del.confirmText': 'Folgende Daten werden gelöscht:',
    'del.confirmTitle': 'Daten löschen?',
    'del.deleteBtn': 'Löschen',
    'del.doneText':
        'Die gewählten Daten sind gelöscht. Dein Konto bleibt bestehen.',
    'del.doneTitle': 'Gelöscht',
    'del.elternaufsicht': 'Elternaufsicht',
    'del.elternaufsichtSub':
        'Die Freigabe deiner Eltern: sie wird beendet und deine Eltern '
        'erhalten keine Nachrichten mehr.',
    'del.fotos': 'Profilfotos',
    'del.fotosSub':
        'Alle Bilder im Profil, auch die in der Cloud gespeicherten.',
    'del.funken': 'Funken',
    'del.funkenSub':
        'Alle Funken (Matches). Achtung: damit endet der Chat - auch für '
        'die andere Person.',
    'del.geraete': 'Geräte und Schlüssel',
    'del.geraeteSub':
        'Deine Geräteliste, Passkeys, Push-Schlüssel und Prekeys. Nach '
        'dem Löschen musst du neue Geräte wieder anmelden.',
    'del.intro':
        'Du kannst einzelne Daten löschen, ohne dein Konto aufzugeben.',
    'del.intro2':
        'Die Löschung ist unwiderruflich - es gibt kein Wiederherstellen. '
        'Dein Konto, deine E-Mail-Adresse und dein Passwort bleiben.',
    'del.irreversible': 'Das lässt sich nicht rückgängig machen.',
    'del.likes': 'Likes',
    'del.likesSub': 'Die von dir gesetzten und die von dir erhaltenen Likes.',
    'del.meldungen': 'Meldungen und Berichte',
    'del.meldungenSub':
        'Deine Meldungen über andere und die Fehlerberichte, die du '
        'geschickt hast.',
    'del.nachrichten': 'Nachrichten',
    'del.nachrichtenSub':
        'Die von dir gesendeten Nachrichten. Empfangene Nachrichten sind '
        'Daten der anderen Person - die verschwinden dort.',
    'del.partialText':
        'Ein Teil konnte nicht gelöscht werden. Melde dich gern beim '
        'Support - dann schauen wir gemeinsam darauf.',
    'del.partialTitle': 'Teilweise gelöscht',
    'del.profil': 'Profilangaben',
    'del.profilSub':
        'Bio, Interessen, Musik, Vorstellung, Audio und deine Gewohnheiten.',
    'del.standort': 'Standortdaten',
    'del.standortSub':
        'Deine Koordinaten und dein Bundesland. Danach sieht niemand mehr, '
        'wie weit weg du bist.',
    'del.stimmung': 'Stimmung und Verlauf',
    'del.stimmungSub': 'Deine täglichen Stimmungsangaben und der Verlauf.',
    'del.transit': 'Transit Spark',
    'del.transitSub':
        'Deine Nahbereichs-Signale, deine Anwesenheit und die Grüße, die '
        'dir gesendet wurden.',
    'privacy.accountInfo':
        'E-Mail- und Passwort-Änderungen erfordern dein aktuelles '
        'Passwort. Bei E-Mail-Wechsel bestätigst du die neue Adresse '
        'über einen Link in beiden Postfächern.',
    'privacy.accountSection': 'Account',
    'privacy.backupChoosePw': 'Backup-Passwort wählen',
    'privacy.backupClipboardHint':
        'Der kopierte Code wird nach kurzer Zeit automatisch aus der '
        'Zwischenablage entfernt.',
    'privacy.backupCodeTitle': 'Dein Backup-Code',
    'privacy.backupCopied': 'Backup-Code kopiert.',
    'privacy.backupCreate': 'Backup erstellen',
    'privacy.backupCreateBtn': 'Backup erstellen',
    'privacy.backupCreateFailed': 'Backup konnte nicht erstellt werden.',
    'privacy.backupCreateSub':
        'Erstellt einen verschlüsselten Code mit deinen Chatschlüsseln. '
        'Bewahre Code und Passwort gut auf.',
    'privacy.backupKeepSafe':
        'Bewahre Code UND Passwort sicher auf (z. B. Passwort-Manager). '
        'Ohne beides ist eine Wiederherstellung unmöglich.',
    // Der Code wird nur auf Knopfdruck vorgelesen (NUTZERWUNSCH
    // 20.12.2026).
    'privacy.backupSpeakBtn': 'Laut vorlesen',
    'privacy.backupNoAutoRead':
        'Der Code wird nicht automatisch vorgelesen. Mit "Laut '
        'vorlesen" kannst du ihn dir vorlesen lassen.',
    'privacy.backupPasteCode': 'Backup-Code einfügen',
    'privacy.backupPw': 'Passwort (min. 8 Zeichen)',
    'privacy.backupPwMismatch': 'Passwörter stimmen nicht überein',
    'privacy.backupPwRepeat': 'Passwort wiederholen',
    'privacy.backupPwShort': 'Zu kurz (min. 8)',
    'privacy.backupRestore': 'Backup wiederherstellen',
    'privacy.backupRestoreSub':
        'Stellt die Chatschlüssel aus einem Backup-Code wieder her. Das '
        'überschreibt die aktuelle E2E-Identität. Nur für dasselbe Konto.',
    'privacy.changeEmail': 'E-Mail-Adresse ändern',
    'privacy.changeEmailInfo':
        'Du erhältst einen Bestätigungs-Link an deine alte UND neue '
        'Adresse. Die Änderung wird erst nach Bestätigung aktiv.',
    'privacy.changeEmailSent':
        'Bestätigungs-Link an beide E-Mail-Adressen gesendet.',
    'privacy.changeFailed': 'Änderung fehlgeschlagen',
    'privacy.changePassword': 'Passwort ändern',
    'privacy.changePasswordDone': 'Passwort geändert.',
    'privacy.consent': 'Einwilligungen',
    'privacy.dangerZone': 'Gefahrenzone',
    'privacy.dataInfo':
        'Thestia speichert Profilinformationen, Standortdaten (nur wenn du '
        'sie freigibst), Fotos, Chats, Likes und Funken. Alle Daten '
        'werden verschlüsselt übertragen und nur so lange gespeichert, '
        'wie dein Account aktiv ist.',
    'privacy.dataWaysInfo':
        'Beim Export entsteht die Datei thestia_data_export.json. Sie '
        'enthält dein Profil, deine Einstellungen, deine '
        'Such-Präferenzen und deine Stimmung (die Geräte-Daten) UND im '
        'Abschnitt "server" alle deine Daten vom Server - darunter '
        'auch Likes und Funken. Nicht dabei sind die Bilddateien '
        'selbst (Fotos erscheinen nur als Pfade). Deine '
        'Chat-Nachrichten sind nur dabei, wenn du den lokalen '
        'Chat-Verlauf eingeschaltet hast. Du kannst die Datei in ein '
        'anderes Konto mitnehmen. Die Schlüssel deiner Chats sind '
        'etwas anderes: die sichert der Bereich Deine Chats '
        'verschlüsseln weiter unten.',
    'privacy.deleteAccount': 'Account dauerhaft löschen',
    'privacy.deleteAccountSub':
        'DSGVO Art. 17: Recht auf Löschung. Alle Daten werden entfernt.',
    'privacy.deleteBody':
        'Dieser Schritt kann nicht rückgängig gemacht werden. Alle deine '
        'Daten (Profil, Fotos, Chats, Funken, Likes) werden dauerhaft '
        'gelöscht.',
    'privacy.deleteConfirm': 'Endgültig löschen',
    'privacy.deleteFailed': 'Account konnte nicht gelöscht werden',
    'privacy.deleteTitle': 'Account löschen?',
    'privacy.deletePasswordLabel': 'Passwort',
    'privacy.deletePasswordHint': 'Zum Löschen bitte dein Passwort eingeben.',
    'privacy.deletePasswordWrong':
        'Falsches Passwort - die Löschung wurde abgebrochen.',
    'privacy.e2eInfo':
        'Dieser Bereich sichert nur die Schlüssel deiner Chats, deine '
        'E2E-Identität. Er ist für dasselbe Konto gedacht, zum Beispiel '
        'nach einer Neuinstallation. Profil und Einstellungen kommen '
        'hier nicht mit: dafür ist Meine Daten exportieren weiter oben '
        'da.',
    'privacy.e2eSection': 'Deine Chats verschlüsseln',
    'privacy.export': 'Meine Daten exportieren',
    'privacy.exportFailed': 'Export fehlgeschlagen',
    'privacy.exportFilter': 'JSON-Dateien',
    'privacy.exportPartial':
        'Export erstellt. Die Server-Daten konnten nicht mitgeholt '
        'werden ({grund}) - die Datei enthält die Geräte-Daten.',
    'privacy.exportPlainBtn': 'Ohne Passwort fortfahren',
    'privacy.exportProtectBody':
        'Mit einem Passwort wird die Datei verschlüsselt (AES-256). '
        'Ohne Passwort liegt alles als lesbare JSON-Datei vor - schütze '
        'sie dann selbst beim Aufbewahren und Teilen.',
    'privacy.exportProtectBtn': 'Mit Passwort exportieren',
    'privacy.exportProtectTitle': 'Export schützen?',
    'privacy.exportReauthBody':
        'Für die Server-Daten musst du dich bestätigen: gib dein '
        'Passwort ein (wie bei der Konto-Löschung). Die Geräte-Daten '
        'werden auch ohne das exportiert.',
    'privacy.exportReauthOk': 'Anmelden und Server-Daten holen',
    'privacy.exportReauthTitle': 'Server-Daten holen',
    'privacy.exportSave': 'Daten in Dateien speichern',
    'privacy.exportSaveFailed': 'Die Datei konnte nicht gespeichert werden.',
    'privacy.exportSaveSub':
        'Legt dieselbe Datei direkt in deinen Dateien ab: ALLE deine '
        'Daten - die Geräte-Daten und die Server-Daten (Abschnitt '
        '"server"). Du wählst den Ort selbst, das Teilen-Menü kommt '
        'nicht.',
    'privacy.exportSaveUnsupported':
        'Auf diesem Gerät geht das direkte Speichern nicht. Nutze bitte '
        'Teilen und verschicke die Datei an einen Ort deiner Wahl, zum '
        'Beispiel per E-Mail an dich selbst.',
    'privacy.exportSaved':
        'Datei gespeichert: {name}. Du findest sie an dem Ort, den du '
        'gewählt hast.',
    'privacy.exportSavedPartial':
        'Datei gespeichert: {name}. Die Server-Daten konnten nicht '
        'mitgeholt werden ({grund}) - die Datei enthält die '
        'Geräte-Daten.',
    'privacy.exportServerBremse':
        'Du kannst pro Stunde 5 Exporte machen. Bitte versuch es '
        'später noch einmal.',
    'privacy.exportServerFehler':
        'Auf dem Server ist etwas schiefgelaufen. Bitte versuch '
        'es später noch einmal.',
    'privacy.exportServerNetz': 'keine Verbindung zum Internet',
    'privacy.exportServerSitzung': 'nicht angemeldet oder Sitzung abgelaufen',
    'privacy.exportServerWeg':
        'der Server ist gerade nicht erreichbar - bitte später '
        'wiederholen',
    // EHRHALTEN (NUTZERBEFUND 19.12.2026): "Der Text bei 'Meine Daten
    // exportieren' stimmt nicht, da ich da nur teilen kann und nicht
    // auf meinem Gerät ablegen kann." Das Teilen-Menü des Geräts bietet
    // das Ablegen nicht (nur auf manchen Geräten) - der direkte Weg
    // heißt "Daten in Dateien speichern" und steht direkt darunter.
    //
    // ERGÄNZT (20.12.2026): Der Export bringt jetzt ALLE Daten - die
    // Geräte-Daten UND die Server-Daten (Abschnitt "server").
    'privacy.exportSub':
        'Enthält ALLE deine Daten: die Geräte-Daten (Profil, '
        'Einstellungen, Such-Präferenzen, Stimmung, bei eingeschaltetem '
        'lokalen Verlauf die Chat-Verläufe) und die Server-Daten '
        '(Abschnitt "server"). Öffnet das Teilen-Menü deines Geräts. '
        'Zum Ablegen der Datei auf deinem Gerät nutze bitte "Daten in '
        'Dateien speichern".',
    'privacy.import': 'Daten importieren',
    'privacy.importApply': 'Importieren',
    'privacy.importBody':
        'Füge hier den Inhalt deiner Export-Datei (thestia_data_export.json) '
        'ein. Profil, Einstellungen, Such-Präferenzen und Stimmung werden '
        'wiederhergestellt und überschreiben dabei deine jetzigen Angaben. '
        'Chat-Verläufe und gespeicherte Profile kommen mit, wenn sie im '
        'Export dabei waren (lokaler Verlauf). Die Daten landen in dem '
        'Konto, mit dem du gerade angemeldet bist. Die Bilddateien selbst '
        'sind nicht dabei - Fotos erscheinen nur als Pfade. Der Abschnitt '
        '"server" (deine Daten vom Server, auch Likes und Funken) wird '
        'beim Import nicht zurückgespielt.',
    'privacy.importDecryptBody':
        'Diese Export-Datei ist verschlüsselt. Gib das Passwort ein, '
        'mit dem sie erstellt wurde.',
    'privacy.importDecryptFailed':
        'Die Datei konnte nicht geöffnet werden. Bitte prüfe das '
        'Passwort.',
    'privacy.importDecryptTitle': 'Verschlüsselte Datei',
    'privacy.importDone': 'Daten erfolgreich importiert.',
    'privacy.importFailed': 'Import fehlgeschlagen',
    'privacy.importHint': '{ ... JSON hier einfügen ... }',
    'privacy.importInvalid':
        'Die Datei konnte nicht gelesen werden. Bitte prüfe, ob '
        'es die richtige Datei ist.',
    'privacy.importNoData':
        'Die eingefügte Datei enthält keine Thestia-Daten (Profil, '
        'Einstellungen, Präferenzen, Stimmung, Chats). Es wurde nichts '
        'geändert.',
    'privacy.importSub':
        'Stellt Profil, Einstellungen, Such-Präferenzen, Stimmung und '
        'lokale Chat-Verläufe im Konto wieder her, mit dem du gerade '
        'angemeldet bist.',
    'privacy.importTitle': 'Daten importieren',
    'privacy.imprintSub':
        'Anbieterkennzeichnung nach § 5 DDG - Anschrift und Kontakt',
    'privacy.imprintTitle': 'Impressum',
    'privacy.imprintWeb': 'Die Webfassung im Browser öffnen',
    'privacy.legalSection': 'Rechtliches',
    'privacy.location': 'Standortfreigabe',
    'privacy.locationSub':
        'Du kannst die Standortfreigabe in den Systemeinstellungen deines '
        'Geräts jederzeit widerrufen.',
    'privacy.noTurnSub':
        'Die Verbindung zwischen zwei Geräten entsteht direkt. Kommt sie '
        'nicht zustande, läuft der Chat verschlüsselt über den Server '
        'des Betreibers - der sieht dann, wer mit wem schreibt, aber '
        'nicht den Inhalt.',
    'privacy.noTurnTitle': 'Kein TURN-Relay-Server',
    'privacy.policySub':
        'Was wir erheben, warum, und wie lange. Vollständiger Text.',
    'privacy.policyTitle': 'Datenschutzerklärung',
    'privacy.processorBrevo': 'Transaktions-E-Mails (Bestätigung, Reset)',
    'privacy.processorCloudflare': 'CAPTCHA (Turnstile)',
    'privacy.processorGoogle':
        'Push-Benachrichtigungen - nur in der Play-Store-Fassung '
        '(Firebase); im F-Droid-Build läuft UnifiedPush',
    'privacy.processorInfomaniak': 'Hosting der Anmelde-/CAPTCHA-Seite',
    'privacy.processorStun':
        'Ermittlung der öffentlichen IP-Adresse für die Direktverbindung '
        '(STUN) - keine Chat-Inhalte',
    'privacy.processorStunNames': 'Nextcloud, OVH, VoIPGate, VoIPStunt',
    'privacy.processorSupabase': 'Hosting, Datenbank, Authentifizierung (EU)',
    'privacy.processors': 'Auftragsverarbeiter',
    'privacy.processorsInfo':
        'Folgende Dienstleister (Art. 28 DSGVO) verarbeiten Daten im '
        'Auftrag. Chat-Inhalte sind Ende-zu-Ende-verschlüsselt und werden '
        'von keinem Dienstleister verarbeitet.',
    'privacy.push': 'Push Benachrichtigungen',
    'privacy.pushSub':
        'Öffnet die App-Einstellungen deines Geräts, dort kannst du die '
        'Benachrichtigungen steuern.',
    'privacy.restoreBtn': 'Wiederherstellen',
    'privacy.restoreConfirmTitle': 'Identität wiederherstellen?',
    'privacy.restoreEnterTitle': 'Backup eingeben',
    'privacy.restoreFailed':
        'Das hat nicht geklappt. Bitte prüfe Code und Passwort '
        'und versuch es noch einmal.',
    'privacy.restoreOverwrite':
        'Die aktuelle E2E-Identität auf diesem Gerät wird ÜBERSCHRIEBEN '
        '(bestehende verschlüsselte Sitzungen gehen verloren). Verwende nur '
        'ein Backup deines eigenen Kontos.',
    'privacy.restorePw': 'Backup-Passwort',
    'privacy.restored': 'E2E-Identität wiederhergestellt.',
    'privacy.termsSub': 'Was beim Benutzen der App erlaubt ist und was nicht',
    'privacy.termsTitle': 'Nutzungsbedingungen',
    'privacy.termsWeb': 'Die Webfassung im Browser öffnen',
    'privacy.totpConfirm': 'Bestätigen',
    // Melden (Nutzer + Bilder)
    'report.userTitle': 'Nutzer melden: {name}',
    'privacy.totpLabel': 'TOTP-Code (Authenticator-App)',
    'privacy.validator.invalidEmail': 'Ungültig',
    'privacy.validator.mismatch': 'Nicht identisch',
    'privacy.validator.tooShort': 'Zu kurz',
    'privacy.yourData': 'Deine Daten',
    // Der Einstieg in die Transparenz-Seite (DSGVO-Nachrüstung
    // 20.12.2026).
    'privacy.transparencySection': 'Transparenz & Schutz',
    'privacy.transparencyTitle': 'Schutzmaßnahmen und Fristen',
    'privacy.transparencySub':
        'Was die App technisch schützt, wie lange welche Daten liegen '
        'und welche Rechte du hast - jede Aussage mit Beleg.',
    // Das Löschprotokoll: drei Gruppen auf jedem Lösch-Weg
    // (DSGVO-Nachrüstung 20.12.2026).
    'prot.sofortTitle': 'Sofort gelöscht',
    'prot.woandersTitle': 'Bleibt woanders',
    'prot.befristetTitle': 'Bleibt befristet',
    'prot.ueberblick':
        'Bevor es endgültig ist: was jetzt verschwindet, was bei '
        'anderen bleibt und was als Nachweis befristet liegen bleibt.',
    'prot.doneTitle': 'So war es',
    'prot.doneIntro':
        'Das Protokoll deiner Löschung. Du kannst es jederzeit wieder '
        'ansehen.',
    'prot.showProtocol': 'Löschprotokoll ansehen',
    'prot.showProtocolSub':
        'Die Zusammenfassung der letzten Löschung: was gelöscht wurde, '
        'was woanders bleibt und was befristet liegen bleibt.',
    'prot.leer.sofort': 'Nichts ausgewählt.',
    'prot.leer.woanders':
        'Nichts - deine Löschung betrifft nur dieses Konto und den '
        'Server.',
    'prot.leer.befristet': 'Nichts - es bleiben keine Nachweisdaten liegen.',
    'prot.sofort.allesRest':
        'Außerdem: die letzten Profilangaben (Name, Alters-Nachweis), '
        'deine Teilnahmen an Dating Hour und Zufalls-Chats sowie die '
        'Zähler für Schutz-Limits.',
    'prot.woanders.nachrichten':
        'Die Nachrichten, die du erhalten hast, sind Daten der anderen '
        'Person: ihre Kopie liegt auf deren Gerät (dortiger Verlauf) '
        'und in deren Export.',
    'prot.woanders.funken':
        'Der Chat endet auch für die andere Person. Was sie davon auf '
        'ihrem Gerät gespeichert hat (ihr lokaler Verlauf), bleibt dort.',
    'prot.befristet.meldungen':
        'Meldungen anderer über dich bleiben als Nachweis für Moderation '
        'und Missbrauchsabwehr höchstens 180 Tage erhalten.',
    'prot.befristet.backups':
        'Automatische Sicherungen des Hosting-Anbieters werden '
        'innerhalb eines kurzen Zeitfensters überschrieben - die '
        'Löschung ist dort nicht augenblicklich.',
    'prot.konto.vorspann':
        'Bevor es endgültig ist: der Überblick über das, was passiert.',
    'prot.konto.sofort1':
        'Alles auf den Servern: Profil, Fotos und Audio, Standort, '
        'Likes, Funken, Nachrichten, Geräte und Schlüssel, Stimmung, '
        'Transit-Daten, Meldungen, Quiz und Sitzungen - dazu die '
        'Dateien im Speicher (Profilbilder, Verifikations-Video).',
    'prot.konto.sofort2':
        'Auch deine Anmeldung, Sitzungen, Passkeys und '
        'Zwei-Faktor-Einträge werden gelöscht.',
    'prot.konto.woanders1':
        'Nachrichten, die du gesendet hast, liegen als Kopie auf dem '
        'Gerät der anderen Person - und umgekehrt. Was dort im lokalen '
        'Verlauf gespeichert ist, bleibt dort.',
    'prot.konto.woanders2':
        'Funken und Chats enden für beide Seiten; was die andere Person '
        'gespeichert oder exportiert hat, bleibt bei ihr.',
    'prot.konto.befristet1':
        'Vom Konto bleibt nur eine Einweg-Kennung (Hash) in der '
        'Lösch-Markierung - ohne Name, E-Mail oder Inhalt. Sie hält '
        'nur fest, dass es das Konto gab.',
    'prot.konto.befristet2':
        'Falls deine E-Mail-Adresse in der Sperrliste steht, bleibt sie '
        'dort als Sperr-Nachweis (Zweck: Umgehung von '
        'Jugendschutz-Sperren verhindern, Art. 6 Abs. 1 lit. f DSGVO). '
        'Eine feste Frist gibt es nicht - gelöscht wird, sobald der '
        'Zweck entfällt.',
    'prot.konto.befristet3':
        'Bilder, die andere über dich gemeldet haben, liegen im '
        'privaten Speicher des Betreibers als Nachweis der Meldung. '
        'Dafür gelten die Fristen der Meldungs-Verarbeitung: 90 Tage '
        'nach Abschluss der Prüfung, harte Grenze 365 Tage nach '
        'Eingang.',
    'prot.konto.befristet4':
        'Der Nachweis, wer ein Ausweis-Video zur Prüfung geöffnet hat, '
        'bleibt 90 Tage.',
    'prot.konto.befristet5':
        'Die Sicherungen des Hosting-Anbieters werden innerhalb eines '
        'kurzen Zeitfensters überschrieben.',
    'prot.konto.befristet6':
        'Sicherheits-Ereignisse zu deinem Konto (Fehlversuche, '
        'abgelehnte Anfragen, mit IP-Adressen) bleiben noch 30 Tage '
        'liegen und werden dann gelöscht.',
    'prot.eltern.vorspann':
        'Bevor die Freigabe endet: was das für dich und deine Eltern '
        'bedeutet.',
    'prot.eltern.sofort':
        'Die Freigabe endet, deine Eltern erhalten keine Nachrichten '
        'mehr. Ihre E-Mail-Adresse wird gelöscht (sofort - bei '
        'gewählter Nachfrist am Ende der Frist). Dein Konto bleibt '
        'weiter nutzbar.',
    'prot.eltern.woanders':
        'Deine Daten gingen nie an deine Eltern: das Eltern-Portal '
        'zeigte nur den Stand der Freigabe, keine Profile, keine '
        'Inhalte, keine Nachrichten.',
    'prot.eltern.befristet':
        'Die Ereignisse der Freigabe (Anfrage, Bestätigung, Widerruf) '
        'bleiben als Nachweis 180 Tage. Der Bestätigungs-Link war nur '
        '24 Stunden gültig - gespeichert war davon nur ein Hash.',
  },
  'en': {
    'del.accountHint':
        'Want to get rid of the whole account? That works too - everything '
        'disappears, including the sign-in.',
    'del.accountLink': 'Delete account completely',
    'del.allBtn': 'Delete all data (keep account)',
    'del.allText':
        'Deletes all data associated with your account: profile, photos, '
        'location, likes, sparks, messages, devices, history and reports. '
        'Your account stays - you can still sign in, but you will find '
        'nothing there.',
    'del.allTitle': 'Delete everything',
    'del.confirmText': 'The following data will be deleted:',
    'del.confirmTitle': 'Delete data?',
    'del.deleteBtn': 'Delete',
    'del.doneText':
        'The selected data has been deleted. Your account still exists.',
    'del.doneTitle': 'Deleted',
    'del.elternaufsicht': 'Parental access',
    'del.elternaufsichtSub':
        'Your parents\' consent ends and they no longer receive any '
        'notifications.',
    'del.fotos': 'Profile photos',
    'del.fotosSub':
        'All images in the profile, including the ones stored in the cloud.',
    'del.funken': 'Sparks',
    'del.funkenSub':
        'All sparks (matches). Note: this ends the chat - for the other '
        'person as well.',
    'del.geraete': 'Devices and keys',
    'del.geraeteSub':
        'Your device list, passkeys, push keys and prekeys. After deleting '
        'them you have to register new devices again.',
    'del.intro':
        'You can delete individual pieces of data without giving up your '
        'account.',
    'del.intro2':
        'Deletion is irreversible - there is no undo. Your account, your '
        'email address and your password stay.',
    'del.irreversible': 'This cannot be undone.',
    'del.likes': 'Likes',
    'del.likesSub': 'The likes you gave and the likes you received.',
    'del.meldungen': 'Reports and bug reports',
    'del.meldungenSub':
        'Your reports about others and the error reports you sent.',
    'del.nachrichten': 'Messages',
    'del.nachrichtenSub':
        'The messages you sent. Received messages belong to the other '
        'person - they disappear on their side.',
    'del.partialText':
        'Some of it could not be deleted. Feel free to contact support - '
        'we will look at it together.',
    'del.partialTitle': 'Partially deleted',
    'del.profil': 'Profile details',
    'del.profilSub':
        'Bio, interests, music, introduction, audio and your habits.',
    'del.standort': 'Location data',
    'del.standortSub':
        'Your coordinates and your federal state. Afterwards nobody sees '
        'how far away you are.',
    'del.stimmung': 'Mood and history',
    'del.stimmungSub': 'Your daily mood entries and the history.',
    'del.transit': 'Transit Spark',
    'del.transitSub':
        'Your nearby signals, your presence and the greetings you '
        'received.',
    'privacy.accountInfo':
        'Email and password changes require your current password. For '
        'email changes you confirm the new address via a link sent to '
        'both inboxes.',
    'privacy.accountSection': 'Account',
    'privacy.backupChoosePw': 'Choose backup password',
    'privacy.backupClipboardHint':
        'The copied code is removed from the clipboard automatically '
        'after a short time.',
    'privacy.backupCodeTitle': 'Your backup code',
    'privacy.backupCopied': 'Backup code copied.',
    'privacy.backupCreate': 'Create backup',
    'privacy.backupCreateBtn': 'Create backup',
    'privacy.backupCreateFailed': 'Backup could not be created.',
    'privacy.backupCreateSub':
        'Generates an encrypted code with your chat keys. Keep code and '
        'password safe.',
    'privacy.backupKeepSafe':
        'Keep code AND password safe (e.g. password manager). Without '
        'both, a restore is impossible.',
    // The code is only read out on button press (user request
    // 2026-12-20).
    'privacy.backupSpeakBtn': 'Read aloud',
    'privacy.backupNoAutoRead':
        'The code is not read out automatically. Use "Read aloud" to '
        'hear it.',
    'privacy.backupPasteCode': 'Paste backup code',
    'privacy.backupPw': 'Password (min. 8 characters)',
    'privacy.backupPwMismatch': 'Passwords do not match',
    'privacy.backupPwRepeat': 'Repeat password',
    'privacy.backupPwShort': 'Too short (min. 8)',
    'privacy.backupRestore': 'Restore backup',
    'privacy.backupRestoreSub':
        'Restores the chat keys from a backup code. This overwrites the '
        'current E2E identity. Only for the same account.',
    'privacy.changeEmail': 'Change email address',
    'privacy.changeEmailInfo':
        'You will receive a confirmation link at your old AND new '
        'address. The change only becomes active after confirmation.',
    'privacy.changeEmailSent':
        'Confirmation link sent to both email addresses.',
    'privacy.changeFailed': 'Change failed',
    'privacy.changePassword': 'Change password',
    'privacy.changePasswordDone': 'Password changed.',
    'privacy.consent': 'Consents',
    'privacy.dangerZone': 'Danger zone',
    'privacy.dataInfo':
        'Thestia stores profile information, location data (only if you '
        'share it), photos, chats, likes and matches. All data is '
        'transferred encrypted and stored only as long as your account is '
        'active.',
    'privacy.dataWaysInfo':
        'Exporting creates the file thestia_data_export.json. It '
        'contains your profile, your settings, your search preferences '
        'and your mood (the device data) AND in the "server" section '
        'all your data from the server - including likes and sparks. '
        'The image files themselves are not included (photos appear as '
        'paths only). Your chat messages are only included if you '
        'switched on the local chat history. You can carry the file '
        'over to another account. The keys of your chats are a '
        'different thing: they are backed up in the section Encrypt '
        'your chats below.',
    'privacy.deleteAccount': 'Delete account permanently',
    'privacy.deleteAccountSub':
        'GDPR Art. 17: Right to erasure. All data will be removed.',
    'privacy.deleteBody':
        'This step cannot be undone. All your data (profile, photos, '
        'chats, matches, likes) will be permanently deleted.',
    'privacy.deleteConfirm': 'Delete permanently',
    'privacy.deleteFailed': 'Account could not be deleted',
    'privacy.deleteTitle': 'Delete account?',
    'privacy.deletePasswordLabel': 'Password',
    'privacy.deletePasswordHint': 'Enter your password to delete the account.',
    'privacy.deletePasswordWrong':
        'Wrong password - the deletion was cancelled.',
    'privacy.e2eInfo':
        'This area only backs up the keys of your chats, your E2E '
        'identity. It is meant for the same account, for example after '
        'reinstalling. Profile and settings are not included: for that '
        'see Export my data above.',
    'privacy.e2eSection': 'Encrypt your chats',
    'privacy.export': 'Export my data',
    'privacy.exportFailed': 'Export failed',
    'privacy.exportFilter': 'JSON files',
    'privacy.exportPartial':
        'Export created. The server data could not be fetched ({grund}) '
        '- the file contains the device data.',
    'privacy.exportPlainBtn': 'Continue without password',
    'privacy.exportProtectBody':
        'With a password the file is encrypted (AES-256). Without one '
        'everything ends up as a readable JSON file - protect it '
        'yourself when storing and sharing it.',
    'privacy.exportProtectBtn': 'Export with password',
    'privacy.exportProtectTitle': 'Protect export?',
    'privacy.exportReauthBody':
        'For the server data you have to confirm it is you: enter your '
        'password (as with account deletion). The device data is '
        'exported either way.',
    'privacy.exportReauthOk': 'Sign in and fetch server data',
    'privacy.exportReauthTitle': 'Fetch server data',
    'privacy.exportSave': 'Save data to files',
    'privacy.exportSaveFailed': 'The file could not be saved.',
    'privacy.exportSaveSub':
        'Puts the same file straight into your files: ALL your data - '
        'the device data and the server data (the "server" section). '
        'You pick the place yourself, without the share menu.',
    'privacy.exportSaveUnsupported':
        'On this device, saving directly is not possible. Please use '
        'Share and send the file to a place of your choice, for example '
        'by email to yourself.',
    'privacy.exportSaved':
        'File saved: {name}. You will find it in the place you chose.',
    'privacy.exportSavedPartial':
        'File saved: {name}. The server data could not be fetched '
        '({grund}) - the file contains the device data.',
    'privacy.exportServerBremse':
        'You can export 5 times per hour. Please try again later.',
    'privacy.exportServerFehler':
        'Something went wrong on the server. Please try again '
        'later.',
    'privacy.exportServerNetz': 'no internet connection',
    'privacy.exportServerSitzung': 'not signed in or session expired',
    'privacy.exportServerWeg':
        'the server is currently not reachable - please try again '
        'later',
    // HONEST (user report 19.12.2026): the share menu does not keep
    // the file on the device - the direct way is "Save data to files".
    //
    // EXTENDED (20.12.2026): the export now delivers ALL data - the
    // device data AND the server data (the "server" section).
    'privacy.exportSub':
        'Contains ALL your data: the device data (profile, settings, '
        'search preferences, mood, and with the local history switched '
        'on the chat histories) and the server data (the "server" '
        'section). Opens the share menu of your device. To keep the '
        'file on your device, please use "Save data to files".',
    'privacy.import': 'Import my data',
    'privacy.importApply': 'Import',
    'privacy.importBody':
        'Paste the contents of your export file '
        '(thestia_data_export.json) here. Profile, settings, search '
        'preferences and mood will be restored and overwrite what you '
        'have now. Chat histories and saved profiles are included if the '
        'export contained them (local history). The data goes into the '
        'account you are currently signed in to. The image files '
        'themselves are not included - photos appear as paths only. The '
        '"server" section (your data from the server, including likes '
        'and sparks) is not replayed on import.',
    'privacy.importDecryptBody':
        'This export file is encrypted. Enter the password it was '
        'created with.',
    'privacy.importDecryptFailed':
        'The file could not be opened. Please check the password.',
    'privacy.importDecryptTitle': 'Encrypted file',
    'privacy.importDone': 'Data imported successfully.',
    'privacy.importFailed': 'Import failed',
    'privacy.importHint': '{ ... paste JSON here ... }',
    'privacy.importInvalid':
        'The file could not be read. Please check that it is the '
        'right file.',
    'privacy.importNoData':
        'The pasted file contains no Thestia data (profile, settings, '
        'preferences, mood, chats). Nothing was changed.',
    'privacy.importSub':
        'Restores profile, settings, search preferences, mood and local '
        'chat histories in the account you are currently signed in to.',
    'privacy.importTitle': 'Import data',
    'privacy.imprintSub':
        'Provider identification pursuant to Sec. 5 DDG - address and contact',
    'privacy.imprintTitle': 'Imprint',
    'privacy.imprintWeb': 'Open the web version in your browser',
    'privacy.legalSection': 'Legal',
    'privacy.location': 'Location sharing',
    'privacy.locationSub':
        'You can revoke location sharing at any time in your device\'s '
        'system settings.',
    'privacy.noTurnSub':
        'The connection between two devices is established directly. If it '
        'does not come up, the chat runs encrypted through the '
        'operator'
        's server - which then sees who is chatting with '
        'whom, but not the contents.',
    'privacy.noTurnTitle': 'No TURN relay server',
    'privacy.policySub': 'What we collect, why, and for how long. Full text.',
    'privacy.policyTitle': 'Privacy policy',
    'privacy.processorBrevo': 'Transactional emails (confirmation, reset)',
    'privacy.processorCloudflare': 'CAPTCHA (Turnstile)',
    'privacy.processorGoogle':
        'Push notifications - Play Store build only (Firebase); the '
        'F-Droid build uses UnifiedPush',
    'privacy.processorInfomaniak': 'Hosting of the auth/CAPTCHA page',
    'privacy.processorStun':
        'Determination of your public IP address for the direct connection '
        '(STUN) - no chat contents',
    'privacy.processorStunNames': 'Nextcloud, OVH, VoIPGate, VoIPStunt',
    'privacy.processorSupabase': 'Hosting, database, authentication (EU)',
    'privacy.processors': 'Processors',
    'privacy.processorsInfo':
        'The following service providers (Art. 28 GDPR) process data on '
        'our behalf. Chat content is end-to-end encrypted and is not '
        'processed by any provider.',
    'privacy.push': 'Push notifications',
    'privacy.pushSub':
        'Opens your device\'s app settings, where you can control '
        'notifications.',
    'privacy.restoreBtn': 'Restore',
    'privacy.restoreConfirmTitle': 'Restore identity?',
    'privacy.restoreEnterTitle': 'Enter backup',
    'privacy.restoreFailed':
        'That did not work. Please check code and password and '
        'try again.',
    'privacy.restoreOverwrite':
        'The current E2E identity on this device will be OVERWRITTEN '
        '(existing encrypted sessions are lost). Only use a backup of '
        'your own account.',
    'privacy.restorePw': 'Backup password',
    'privacy.restored': 'E2E identity restored.',
    'privacy.termsSub': 'What is allowed when using the app, and what is not',
    'privacy.termsTitle': 'Terms of use',
    'privacy.termsWeb': 'Open the web version in the browser',
    'privacy.totpConfirm': 'Confirm',
    // Reporting (users + images)
    'report.userTitle': 'Report user: {name}',
    'privacy.totpLabel': 'TOTP code (authenticator app)',
    'privacy.validator.invalidEmail': 'Invalid',
    'privacy.validator.mismatch': 'Does not match',
    'privacy.validator.tooShort': 'Too short',
    'privacy.yourData': 'Your data',
    // The entry to the transparency page (GDPR retrofit 2026-12-20).
    'privacy.transparencySection': 'Transparency & protection',
    'privacy.transparencyTitle': 'Protections and retention periods',
    'privacy.transparencySub':
        'What the app protects technically, how long which data stays '
        'where, and which rights you have - every statement with its '
        'evidence.',
    // The deletion protocol: three groups on every deletion path
    // (GDPR retrofit 2026-12-20).
    'prot.sofortTitle': 'Deleted immediately',
    'prot.woandersTitle': 'Stays elsewhere',
    'prot.befristetTitle': 'Stays temporarily',
    'prot.ueberblick':
        'Before it is final: what disappears now, what stays with '
        'others, and what stays temporarily as evidence.',
    'prot.doneTitle': 'This is how it was',
    'prot.doneIntro':
        'The protocol of your deletion. You can look at it again at '
        'any time.',
    'prot.showProtocol': 'View deletion protocol',
    'prot.showProtocolSub':
        'The summary of the last deletion: what was deleted, what '
        'stays elsewhere, and what stays temporarily.',
    'prot.leer.sofort': 'Nothing selected.',
    'prot.leer.woanders':
        'Nothing - your deletion only affects this account and the '
        'server.',
    'prot.leer.befristet': 'Nothing - no evidence data is left behind.',
    'prot.sofort.allesRest':
        'Also: the last profile details (name, age proof), your '
        'participations in dating hour and random chats, and the '
        'counters for protection limits.',
    'prot.woanders.nachrichten':
        'The messages you received belong to the other person: their '
        'copy lies on their device (their history) and in their export.',
    'prot.woanders.funken':
        'The chat ends for the other person as well. What they saved on '
        'their device (their local history) stays there.',
    'prot.befristet.meldungen':
        'Reports by others about you stay as evidence for moderation '
        'and abuse prevention for at most 180 days.',
    'prot.befristet.backups':
        'Automatic backups of the hosting provider are overwritten '
        'within a short window - deletion is not instant there.',
    'prot.konto.vorspann': 'Before it is final: an overview of what happens.',
    'prot.konto.sofort1':
        'Everything on the servers: profile, photos and audio, '
        'location, likes, sparks, messages, devices and keys, mood, '
        'transit data, reports, quizzes and sessions - plus the files '
        'in storage (profile photos, verification video).',
    'prot.konto.sofort2':
        'Your sign-in, sessions, passkeys and two-factor entries are '
        'deleted as well.',
    'prot.konto.woanders1':
        'Messages you sent lie as a copy on the other person\'s device '
        '- and the other way around. What is saved there in the local '
        'history stays there.',
    'prot.konto.woanders2':
        'Sparks and chats end for both sides; what the other person '
        'saved or exported stays with them.',
    'prot.konto.befristet1':
        'From the account only a one-way identifier (hash) stays in the '
        'deletion marker - no name, no email, no content. It only '
        'records that the account existed.',
    'prot.konto.befristet2':
        'If your email address is on the block list, it stays there as '
        'blocking evidence (purpose: preventing the circumvention of '
        'youth protection bans, Art. 6 (1) (f) GDPR). There is no fixed '
        'period - it is deleted once the purpose no longer applies.',
    'prot.konto.befristet3':
        'Images that others reported about you lie in the operator\'s '
        'private storage as evidence of the report. The retention rules '
        'of report processing apply: 90 days after the review is '
        'finished, a hard limit of 365 days after submission.',
    'prot.konto.befristet4':
        'The record of who opened an ID video for review stays for 90 '
        'days.',
    'prot.konto.befristet5':
        'The backups of the hosting provider are overwritten within a '
        'short window.',
    'prot.konto.befristet6':
        'Security events about your account (failed attempts, rejected '
        'requests, with IP addresses) stay for 30 more days and are '
        'then deleted.',
    'prot.eltern.vorspann':
        'Before the consent ends: what that means for you and your '
        'parents.',
    'prot.eltern.sofort':
        'The consent ends and your parents no longer receive any '
        'messages. Their email address is deleted (immediately - with a '
        'chosen grace period, at the end of it). Your account stays '
        'usable.',
    'prot.eltern.woanders':
        'Your data never went to your parents: the parent portal only '
        'showed the status of the consent, no profiles, no content, no '
        'messages.',
    'prot.eltern.befristet':
        'The events of the consent (request, confirmation, revocation) '
        'stay as evidence for 180 days. The confirmation link was only '
        'valid for 24 hours - and only a hash of it was stored.',
  },
};
