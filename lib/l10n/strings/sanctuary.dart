// Die Texte des Themas 'sanctuary' (Deutsch und Englisch).
//
// DER WEG: Die Texte sind nach Themen getrennt, damit keine Datei
// zu lang wird (Grenze: 1000 Zeilen - siehe
// test/code_datei_groessen_test.dart). app_strings.dart fügt sie
// wieder zusammen.
//
// DER TON: Der Sanctuary ist ein ruhiger Ort. Die Texte sind es auch -
// keine Werbung, keine Panik, keine Versprechen, die die App nicht
// halten kann.
//
// REDESIGN (NUTZERWUNSCH 20.12.2026): "es muss einfacher werden für
// Leute, die nicht im Thema sind." Die Texte sind kürzer und wärmer
// geworden, der Vorbereitungs-Bildschirm ist samt seinen Texten
// entfallen ("Gespräch starten", "Gespräch vorbereiten"), und die
// FUSSZEILE ist auf EINE knappe Zeile geschrumpft ("Dein Text bleibt
// auf diesem Gerät" ist raus - zu lang, und die Vorgabe lautet jetzt
// "standardmäßig nicht gespeichert", siehe Inkognito).
const Map<String, Map<String, String>> stringsSanctuary = {
  'de': {
    'sanctuary.abbrechen': 'Abbrechen',
    'sanctuary.absenderDu': 'Du',
    'sanctuary.absenderSchreibt': 'schreibt',
    'sanctuary.auswahlTitel': 'Modell und Rolle',
    'sanctuary.banner':
        'KIs machen Fehler. Der Sanctuary ist eine Reflexionshilfe und '
        'ersetzt keine Therapie.',
    // DIE KURZE FUSSZEILE (NUTZERWUNSCH 20.12.2026): "KI kann Fehler
    // machen" + kurzer Zusatz als EINE knappe Zeile, wie bei üblichen
    // Chatbots.
    'sanctuary.bannerKurz': 'KI kann Fehler machen, kein Ersatz für Therapie.',
    'sanctuary.bildAnhaengen': 'Bild anhängen',
    'sanctuary.bildKommt': 'Bilder anhängen kommt mit der nächsten Version.',
    // DIE DENKSTUFE (NUTZERWUNSCH 20.12.2026): AN = leuchtet und das
    // Modell überlegt sichtbar, AUS = direkte Antwort.
    'sanctuary.denkstufeAn': 'Denkstufe an: das Modell überlegt sichtbar',
    'sanctuary.denkstufeAus': 'Denkstufe aus: das Modell antwortet direkt',
    'sanctuary.eintrag': 'Sanctuary',
    'sanctuary.eintragSub':
        'Der stille Raum für Reflexion. Alles bleibt auf deinem Gerät.',
    'sanctuary.gedankengang': 'Gedankengang',
    'sanctuary.gedankengangLaeuft': 'Denkt nach …',
    'sanctuary.gedankengangAuf': 'Gedankengang aufklappen',
    'sanctuary.gedankengangZu': 'Gedankengang einklappen',
    'sanctuary.geladenKurz': 'geladen',
    'sanctuary.gespraechLoeschen': 'Gespräch löschen',
    'sanctuary.gespraechOhneTitel': 'Gespräch ohne Titel',
    'sanctuary.gespraecheAlleFrage':
        'Wirklich alle gespeicherten Gespräche löschen?',
    'sanctuary.gespraecheAlleJa': 'Alle löschen',
    'sanctuary.gespraecheAlleLoeschen': 'Alle Gespräche löschen',
    'sanctuary.gespraecheDatum': 'Zuletzt geschrieben: {date}',
    'sanctuary.gespraecheHinweis':
        'Tippe auf ein Gespräch, um es weiterzuschreiben. Es bleibt auf '
        'diesem Gerät, bis du es löschst.',
    'sanctuary.gespraecheLeer': 'Noch keine gespeicherten Gespräche.',
    'sanctuary.gespraecheTitel': 'Deine Gespräche',
    'sanctuary.groesse': 'Größe',
    'sanctuary.gruppeGespraech': 'Gespräch',
    'sanctuary.herkunft': 'Herkunft',
    // INKOGNITO (NUTZERWUNSCH 20.12.2026): die Vorgabe ist "nicht
    // speichern" (Datenschutz-Vorgabe vom 19.12.) - ein Druck schaltet
    // auf "behalten" und zurück. Die Sätze sagen den Zustand klar.
    'sanctuary.inkognitoAn':
        'Inkognito an: Dieses Gespräch wird nicht '
        'gespeichert.',
    'sanctuary.inkognitoAus':
        'Inkognito aus: Dieses Gespräch wird auf dem '
        'Gerät gespeichert.',
    'sanctuary.importFehler.datei_fehlt': 'Die Datei wurde nicht gefunden.',
    'sanctuary.importFehler.kein_gguf':
        'Das ist keine GGUF-Datei (die Signatur "GGUF" fehlt am Anfang).',
    'sanctuary.importFehler.kopieren_fehlt':
        'Die Datei konnte nicht kopiert werden. Ist der Speicher voll?',
    'sanctuary.importFehler.unerwartet':
        'Der Import ist fehlgeschlagen: {grund}',
    'sanctuary.importFehler.zu_gross':
        'Die Datei ist zu groß für das Modell (höchstens 20 GB).',
    'sanctuary.importFehler.zu_klein':
        'Die Datei ist zu klein für ein Sprachmodell (mindestens 50 MB).',
    'sanctuary.importOk': 'Das Modell ist importiert.',
    'sanctuary.inferenzOffen':
        'Die Antworten kommen, sobald auf diesem Gerät ein Modell läuft. '
        'Der Import und der Krisenhinweis funktionieren schon.',
    'sanctuary.katalogHinweis':
        'Die App lädt nichts herunter. Diese Modelle sind ein Vorschlag - '
        'die Datei holst du dir selbst (Browser, Dateimanager oder PC), '
        'im Format .gguf.',
    'sanctuary.katalogTitel': 'Vorgeschlagene Modelle',
    'sanctuary.kiAbsender': 'Die KI',
    'sanctuary.kiAusTitel': 'KI-Zusatzfunktionen sind ausgeschaltet',
    'sanctuary.kiAusText':
        'Du hast die KI-Zusatzfunktionen in den Einstellungen '
        'ausgeschaltet - Reflexions-Chat und eigene Modelle sind damit '
        'weg. Die Sicherheitsprüfungen der App bleiben unabhängig '
        'davon an.',
    'sanctuary.kiChatOeffnen': 'Reflexions-Chat öffnen',
    'sanctuary.kiChatTitel': 'Reflexions-Chat',
    'sanctuary.kiLaedt': 'Das Modell wird geladen …',
    'sanctuary.kiSchreibt': 'Die KI schreibt …',
    'sanctuary.kopfOeffnen': 'Modell oder Rolle wechseln',
    'sanctuary.kriseHoch':
        'Es klingt, als ginge es dir gerade sehr schlecht. Bitte rede mit '
        'jemandem - die Nummern unten sind sofort erreichbar.',
    'sanctuary.kriseHochZusatz':
        'Geh jetzt zu einem Menschen und bleib nicht allein. Der Notruf 112 '
        'ist rund um die Uhr erreichbar.',
    // NUTZERWUNSCH (19.12.2026): "Oben rechts 'Hilfe anzeigen' kann
    // einfach nur 'Hilfe' heißen, dann sieht es cleaner aus."
    'sanctuary.kriseHilfeKnopf': 'Hilfe',
    'sanctuary.kriseKontakte': 'Notfallkontakte',
    'sanctuary.kriseNiedrig':
        'Wenn es dir gerade schwerfällt: Hier sind Menschen, die zuhören '
        'können. Sie sind rund um die Uhr erreichbar.',
    'sanctuary.kriseSchutzHinweis':
        'Der Hinweis gehört fest zur App: Er liegt unter dem Modell und '
        'lässt sich nicht abschalten.',
    'sanctuary.kriseTitel': 'Du bist nicht allein',
    'sanctuary.kriseWeg': 'Jetzt nicht',
    'sanctuary.keinModell':
        'Für eine Reflexion brauchst du ein Modell - importiere eines '
        '(die App lädt keines herunter).',
    'sanctuary.ladeUnfall':
        'Der letzte Ladeversuch mit "{modell}" hat die App beendet. '
        'Das Modell wird nicht automatisch geladen. Mit "Trotzdem '
        'versuchen" kannst du es einmalig doch versuchen - die App '
        'stürzt dabei möglicherweise erneut ab. Oder entferne es über '
        '"Löschen" in der Modell-Liste.',
    'sanctuary.ladeUnfallHinweis':
        'Hinweis: Beim letzten Laden von "{modell}" ist die App '
        'abgestürzt - damals mit einem älteren Stand der App. Dieser '
        'Stand ist neu, deshalb kannst du es noch einmal versuchen.',
    'sanctuary.lizenz': 'Lizenz',
    'sanctuary.lizenz.gemma4e2b': 'Apache-2.0 (vor dem Download prüfen)',
    'sanctuary.lizenz.gemma4e4b': 'Apache-2.0 (vor dem Download prüfen)',
    'sanctuary.lizenz.qwen35': 'Apache-2.0 (vor dem Download prüfen)',
    'sanctuary.lizenz.spark25': 'Lizenz des Repositorys prüfen',
    'sanctuary.lizenz.spark25gross': 'Lizenz des Repositorys prüfen',
    'sanctuary.meldungSchliessen': 'Verstanden',
    'sanctuary.modellAuswahlTitel': 'Modell für die Reflexion',
    'sanctuary.modellEmpfehlung': 'Passt zu {modell}',
    'sanctuary.modellEntladen': 'Modell entladen',
    'sanctuary.modellEntladenGesperrt':
        'Während eine Reflexion läuft: erst abbrechen, dann entladen.',
    'sanctuary.modellFremd':
        'Fremdmodell: ungeprüfte Qualität, keine Haftungsübernahme.',
    'sanctuary.modellGroesse': '{mb} MB',
    'sanctuary.modellGroesseQuant': 'ca. {mb} MB ({quant})',
    'sanctuary.modellImportHinweis':
        'Du lädst die Datei selbst herunter (Browser, Dateimanager oder '
        'PC) und wählst sie hier aus - es muss eine .gguf-Datei sein. Die '
        'App lädt nichts selbst herunter.',
    'sanctuary.modellImportieren': 'Modell importieren',
    'sanctuary.modellLoeschen': 'Löschen',
    // MODELLWECHSEL IM GESPRÄCH (NUTZERWUNSCH 20.12.2026): während die
    // KI schreibt, ist er gesperrt - mit diesem klaren Hinweis.
    'sanctuary.modellWechselGesperrt':
        'Während die KI schreibt, kannst du das Modell nicht wechseln.',
    'sanctuary.modelleLeer': 'Noch kein Modell importiert.',
    'sanctuary.nummerGegenKummer': 'Nummer gegen Kummer',
    'sanctuary.modelleTitel': 'Deine Modelle',
    'sanctuary.model.gemma4e2b':
        'Kompakt und schnell - das Modell für die meisten Geräte.',
    'sanctuary.model.gemma4e4b':
        'Ausgewogen und schnell - der beste Kompromiss aus Qualität und '
        'Größe.',
    'sanctuary.model.qwen35':
        'Gründlicher und sprachstark - für lange, schwierige Texte.',
    'sanctuary.model.spark25':
        'Gut im Deutschen, kompakt - eine gute Wahl für lange Texte.',
    'sanctuary.model.spark25gross':
        'Gut im Deutschen, tiefer in der Reflexion - für lange Gespräche.',
    'sanctuary.notruf': 'Notruf',
    'sanctuary.notrufHinweis': 'Wenn es dir akut schlecht geht, ruf die 112.',
    'sanctuary.reflexionFeld': 'Schreib, was dir durch den Kopf geht ...',
    'sanctuary.rolleAktiv': 'Rolle: {rolle}',
    'sanctuary.rolleHinweis': 'Die Rolle bestimmt, wie die KI antwortet.',
    'sanctuary.rolleNachdenken': 'Nachdenken',
    'sanctuary.rolleNachdenkenErklaerung':
        'Wenn du ein Thema gründlich durchdenken und ordnen möchtest.',
    'sanctuary.rolleTitel': 'Wobei soll ich helfen?',
    'sanctuary.rolleUnterhalten': 'Unterhalten',
    'sanctuary.rolleUnterhaltenErklaerung':
        'Wenn du einfach plaudern und ablenken möchtest - leicht und '
        'freundlich.',
    'sanctuary.rolleUnterstuetzung': 'Unterstützung',
    'sanctuary.rolleUnterstuetzungErklaerung':
        'Wenn dir etwas auf dem Herzen liegt und du jemanden brauchst, '
        'der zuhört und mitdenkt.',
    // DIE DREI SCHRITTE (NUTZERWUNSCH 20.12.2026): "ein klarer Weg
    // 'Gefällt mir -> herunterladen -> importieren' (ein Ziel, wenige
    // Schritte)."
    'sanctuary.schrittGefallt': 'Gefällt mir',
    'sanctuary.schrittGemerkt': 'Gemerkt',
    'sanctuary.schrittHerunterladen': 'Datei herunterladen',
    'sanctuary.schrittHerunterladenText':
        'Lade die .gguf-Datei selbst herunter: im Browser, im '
        'Dateimanager oder am PC.',
    'sanctuary.schrittImportieren': 'Importieren',
    'sanctuary.stufe1': 'Kompakt (für die meisten Geräte)',
    'sanctuary.stufe2': 'Gründlicher (braucht mehr RAM und Speicher)',
    'sanctuary.starten': 'Reflexion starten',
    'sanctuary.telefonseelsorge': 'Telefonseelsorge',
    'sanctuary.telefonseelsorgeOesterreich': 'Telefonseelsorge Österreich',
    'sanctuary.trotzdemVersuchen': 'Trotzdem versuchen',
    'sanctuary.trotzdemWarnung':
        'Die App ist beim letzten Laden abgestürzt - nochmal versuchen?',
    'sanctuary.trotzdemWarnungTitel': 'Nochmal versuchen?',
    'sanctuary.vorschlaegeOeffnen': 'Vorschläge ansehen',
    'sanctuary.vorschlaegeWeg':
        'Ein Ziel, drei Schritte: Gefällt mir, herunterladen, importieren.',
    'sanctuary.title': 'Sanctuary',
    // NUTZERWUNSCH 21.12.2026 (Punkte F und I), ANGEHÄNGT weil der
    // Chat-Arbeitsgang parallel in dieser Datei schreibt: die
    // ehrlichen Merkmale der Vorschlags-Karten ("Nachdenken",
    // "Bild-Unterstützung - die App kann heute noch keine Bilder"),
    // der allgemeine Hinweis über den Vorschläge-Bereich (die
    // Haftungs-Aussage gilt für ALLE Modelle, nicht nur für fremde)
    // und die Einordnung der neuen Katalog-Empfehlung LFM3-VL-2B.
    'sanctuary.merkmalNachdenken': 'Nachdenken',
    'sanctuary.merkmalBilder': 'Bild-Unterstützung',
    'sanctuary.merkmalJa': 'ja',
    'sanctuary.merkmalNein': 'nein',
    'sanctuary.merkmalBilderFolgt':
        'ja - die App kann heute noch keine Bilder (folgt mit v0.12)',
    'sanctuary.merkmalBilderNein': 'nein - nur Text',
    'sanctuary.model.lfm3vl2b':
        'Klein, sieht Bilder und denkt vor der Antwort nach. Für die '
        'Bild-Funktion kommt später eine kleine Hilfsdatei (mmproj) dazu.',
    'sanctuary.lizenz.lfm3vl2b': 'LFM Open License (vor dem Download prüfen)',
    'sanctuary.modellFremdEinordnung':
        'Fremdmodell (nicht unter den Vorschlägen).',
    'sanctuary.vorschlaegeHaftung':
        'Vorschläge sind Beispiele - die Modelle sind ungeprüft, ich '
        'kann nicht für ihr Verhalten garantieren.',
    // REFLEXIONS-CHAT (NUTZERWUNSCH 21.12.2026, Punkte A, B, C, E, G),
    // ANGEHÄNGT weil der Vorschläge-Arbeitsgang parallel in dieser
    // Datei schreibt: die Platzhalter-Kopfzeile, die Modell-Namen
    // (kürzen und umbenennen), "Nachgedacht für X Sekunden", das
    // Plus-Menü in der Textblase und die Antwort-Aktionen (Kopieren,
    // Neu generieren, Löschen).
    'sanctuary.antwortKopieren': 'Antwort kopieren',
    'sanctuary.antwortLoeschen': 'Antwort löschen',
    'sanctuary.antwortNeu': 'Neu generieren',
    'sanctuary.dateinameZeile': 'Datei: {datei}',
    'sanctuary.gedankengangFertig': 'Nachgedacht für {sek} Sekunden',
    'sanctuary.gedankengangFertig1': 'Nachgedacht für 1 Sekunde',
    'sanctuary.kopfPlatzhalter': 'Modell und Rolle wählen',
    'sanctuary.kopfPlatzhalterUnter': 'Tippen öffnet die Auswahl',
    'sanctuary.kopiert': 'Antwort kopiert.',
    'sanctuary.plusDenkenAn': 'Nachdenken: an',
    'sanctuary.plusDenkenAus': 'Nachdenken: aus',
    'sanctuary.plusMenue': 'Weitere Eingaben',
    'sanctuary.umbenennen': 'Modell umbenennen',
    'sanctuary.umbenennenFeld': 'Eigener Name',
    'sanctuary.umbenennenSpeichern': 'Speichern',
    'sanctuary.umbenennenTitel': 'Modell umbenennen',
    'sanctuary.autoEntladenHinweis':
        'Das Modell wird beim Verlassen des Chats automatisch entladen.',
  },
  'en': {
    'sanctuary.abbrechen': 'Stop',
    'sanctuary.absenderDu': 'You',
    'sanctuary.absenderSchreibt': 'writes',
    'sanctuary.auswahlTitel': 'Model and role',
    'sanctuary.banner':
        'AIs make mistakes. The Sanctuary is a tool for reflection, not a '
        'replacement for therapy.',
    'sanctuary.bannerKurz': 'AIs make mistakes, not a replacement for therapy.',
    'sanctuary.bildAnhaengen': 'Attach an image',
    'sanctuary.bildKommt': 'Attaching images comes with the next version.',
    'sanctuary.denkstufeAn': 'Thinking on: the model thinks visibly',
    'sanctuary.denkstufeAus': 'Thinking off: the model answers directly',
    'sanctuary.eintrag': 'Sanctuary',
    'sanctuary.eintragSub':
        'The quiet room for reflection. Everything stays on your device.',
    'sanctuary.gedankengang': 'Thinking',
    'sanctuary.gedankengangLaeuft': 'Thinking …',
    'sanctuary.gedankengangAuf': 'Expand the thinking',
    'sanctuary.gedankengangZu': 'Collapse the thinking',
    'sanctuary.geladenKurz': 'loaded',
    'sanctuary.gespraechLoeschen': 'Delete conversation',
    'sanctuary.gespraechOhneTitel': 'Conversation without a title',
    'sanctuary.gespraecheAlleFrage': 'Really delete all saved conversations?',
    'sanctuary.gespraecheAlleJa': 'Delete all',
    'sanctuary.gespraecheAlleLoeschen': 'Delete all conversations',
    'sanctuary.gespraecheDatum': 'Last written: {date}',
    'sanctuary.gespraecheHinweis':
        'Tap a conversation to continue it. It stays on this device until '
        'you delete it.',
    'sanctuary.gespraecheLeer': 'No saved conversations yet.',
    'sanctuary.gespraecheTitel': 'Your conversations',
    'sanctuary.groesse': 'Size',
    'sanctuary.gruppeGespraech': 'Conversation',
    'sanctuary.herkunft': 'Source',
    'sanctuary.inkognitoAn':
        'Incognito on: this conversation will not be saved.',
    'sanctuary.inkognitoAus':
        'Incognito off: this conversation is saved on this device.',
    'sanctuary.importFehler.datei_fehlt': 'The file was not found.',
    'sanctuary.importFehler.kein_gguf':
        'This is not a GGUF file (the "GGUF" signature is missing).',
    'sanctuary.importFehler.kopieren_fehlt':
        'The file could not be copied. Is the storage full?',
    'sanctuary.importFehler.unerwartet': 'The import failed: {grund}',
    'sanctuary.importFehler.zu_gross':
        'The file is too large for the model (at most 20 GB).',
    'sanctuary.importFehler.zu_klein':
        'The file is too small for a language model (at least 50 MB).',
    'sanctuary.importOk': 'The model has been imported.',
    'sanctuary.inferenzOffen':
        'The answers will come once a model runs on this device. Importing '
        'and the crisis notice already work.',
    'sanctuary.katalogHinweis':
        'The app downloads nothing. These models are a suggestion - get the '
        'file yourself (browser, file manager or PC), as a .gguf file.',
    'sanctuary.katalogTitel': 'Suggested models',
    'sanctuary.kiAbsender': 'The AI',
    'sanctuary.kiAusTitel': 'AI extras are switched off',
    'sanctuary.kiAusText':
        'You switched off AI extras in settings - reflection chat and '
        'own models are gone with it. The app\'s safety checks stay on '
        'regardless.',
    'sanctuary.kiChatOeffnen': 'Open the reflection chat',
    'sanctuary.kiChatTitel': 'Reflection chat',
    'sanctuary.kiLaedt': 'The model is loading …',
    'sanctuary.kiSchreibt': 'The AI is writing …',
    'sanctuary.kopfOeffnen': 'Change the model or role',
    'sanctuary.kriseHoch':
        'It sounds like things are very hard for you right now. Please talk '
        'to someone - the numbers below are reachable right away.',
    'sanctuary.kriseHochZusatz':
        'Go to a person now and do not stay alone. The emergency number '
        '112 is reachable around the clock.',
    'sanctuary.kriseHilfeKnopf': 'Help',
    'sanctuary.kriseKontakte': 'Emergency contacts',
    'sanctuary.kriseNiedrig':
        'If things feel heavy right now: here are people who listen. They '
        'are reachable around the clock.',
    'sanctuary.kriseSchutzHinweis':
        'This notice is part of the app: it sits below the model and cannot '
        'be switched off.',
    'sanctuary.kriseTitel': 'You are not alone',
    'sanctuary.kriseWeg': 'Not now',
    'sanctuary.keinModell':
        'For a reflection you need a model - import one (the app does not '
        'download any).',
    'sanctuary.ladeUnfall':
        'The last attempt to load "{modell}" closed the app. The model '
        'is not loaded automatically. With "Try anyway" you can force '
        'one attempt - the app may crash again. Or remove it via '
        '"Delete" in the model list.',
    'sanctuary.ladeUnfallHinweis':
        'Note: the last attempt to load "{modell}" closed the app - '
        'that was with an older build of the app. This build is new, '
        'so you can try again.',
    'sanctuary.lizenz': 'License',
    'sanctuary.lizenz.gemma4e2b': 'Apache-2.0 (check before downloading)',
    'sanctuary.lizenz.gemma4e4b': 'Apache-2.0 (check before downloading)',
    'sanctuary.lizenz.qwen35': 'Apache-2.0 (check before downloading)',
    'sanctuary.lizenz.spark25': 'Check the license of the repository',
    'sanctuary.lizenz.spark25gross': 'Check the license of the repository',
    'sanctuary.meldungSchliessen': 'Understood',
    'sanctuary.modellAuswahlTitel': 'Model for the reflection',
    'sanctuary.modellEmpfehlung': 'Matches {modell}',
    'sanctuary.modellEntladen': 'Unload the model',
    'sanctuary.modellEntladenGesperrt':
        'While a reflection is running: stop it first, then unload.',
    'sanctuary.modellFremd':
        'Third-party model: unchecked quality, no liability taken.',
    'sanctuary.modellGroesse': '{mb} MB',
    'sanctuary.modellGroesseQuant': 'about {mb} MB ({quant})',
    'sanctuary.modellImportHinweis':
        'You download the file yourself (browser, file manager or PC) and '
        'pick it here - it must be a .gguf file. The app downloads nothing '
        'on its own.',
    'sanctuary.modellImportieren': 'Import a model',
    'sanctuary.modellLoeschen': 'Delete',
    'sanctuary.modellWechselGesperrt':
        'While the AI is writing you cannot switch the model.',
    'sanctuary.modelleLeer': 'No model imported yet.',
    'sanctuary.nummerGegenKummer': 'Nummer gegen Kummer',
    'sanctuary.modelleTitel': 'Your models',
    'sanctuary.model.gemma4e2b':
        'Compact and fast - the model for most devices.',
    'sanctuary.model.gemma4e4b':
        'Balanced and fast - the best compromise between quality and size.',
    'sanctuary.model.qwen35':
        'More thorough and strong in language - for long, difficult texts.',
    'sanctuary.model.spark25':
        'Good in German, compact - a good choice for long texts.',
    'sanctuary.model.spark25gross':
        'Good in German, deeper in reflection - for long conversations.',
    'sanctuary.notruf': 'Emergency number',
    'sanctuary.notrufHinweis': 'If you are in acute distress, call 112.',
    'sanctuary.reflexionFeld': 'Write what is on your mind ...',
    'sanctuary.rolleAktiv': 'Role: {rolle}',
    'sanctuary.rolleHinweis': 'The role shapes how the AI answers.',
    'sanctuary.rolleNachdenken': 'Reflect',
    'sanctuary.rolleNachdenkenErklaerung':
        'When you want to think a topic through and put it in order.',
    'sanctuary.rolleTitel': 'What should I help with?',
    'sanctuary.rolleUnterhalten': 'Chat',
    'sanctuary.rolleUnterhaltenErklaerung':
        'When you just want to chat and take your mind off things - '
        'light and friendly.',
    'sanctuary.rolleUnterstuetzung': 'Support',
    'sanctuary.rolleUnterstuetzungErklaerung':
        'When something is on your mind and you need someone who '
        'listens and thinks along.',
    'sanctuary.schrittGefallt': 'I like it',
    'sanctuary.schrittGemerkt': 'Marked',
    'sanctuary.schrittHerunterladen': 'Download the file',
    'sanctuary.schrittHerunterladenText':
        'Download the .gguf file yourself: in the browser, the file '
        'manager or on a PC.',
    'sanctuary.schrittImportieren': 'Import',
    'sanctuary.stufe1': 'Compact (for most devices)',
    'sanctuary.stufe2': 'More thorough (needs more RAM and storage)',
    'sanctuary.starten': 'Start the reflection',
    'sanctuary.telefonseelsorge': 'Telefonseelsorge',
    'sanctuary.telefonseelsorgeOesterreich': 'Telefonseelsorge Austria',
    'sanctuary.trotzdemVersuchen': 'Try anyway',
    'sanctuary.trotzdemWarnung':
        'The app crashed the last time the model was loaded - try again?',
    'sanctuary.trotzdemWarnungTitel': 'Try again?',
    'sanctuary.vorschlaegeOeffnen': 'See the suggestions',
    'sanctuary.vorschlaegeWeg':
        'One goal, three steps: like it, download it, import it.',
    'sanctuary.title': 'Sanctuary',
    'sanctuary.merkmalNachdenken': 'Thinking',
    'sanctuary.merkmalBilder': 'Image support',
    'sanctuary.merkmalJa': 'yes',
    'sanctuary.merkmalNein': 'no',
    'sanctuary.merkmalBilderFolgt':
        'yes - the app cannot read images yet (comes with v0.12)',
    'sanctuary.merkmalBilderNein': 'no - text only',
    'sanctuary.model.lfm3vl2b':
        'Small, sees images and thinks before answering. The image '
        'feature will later need a small helper file (mmproj).',
    'sanctuary.lizenz.lfm3vl2b': 'LFM Open License (check before downloading)',
    'sanctuary.modellFremdEinordnung':
        'Third-party model (not among the suggestions).',
    'sanctuary.vorschlaegeHaftung':
        'The suggestions are examples - the models are untested, I '
        'cannot guarantee how they behave.',
    // Reflection chat (21.12.2026, points A, B, C, E, G), appended
    // because the suggestions workstream writes in this file in
    // parallel: the placeholder header, the model names (shorten and
    // rename), "Thought for X seconds", the plus menu in the text
    // bubble and the answer actions (copy, regenerate, delete).
    'sanctuary.antwortKopieren': 'Copy the answer',
    'sanctuary.antwortLoeschen': 'Delete the answer',
    'sanctuary.antwortNeu': 'Regenerate',
    'sanctuary.dateinameZeile': 'File: {datei}',
    'sanctuary.gedankengangFertig': 'Thought for {sek} seconds',
    'sanctuary.gedankengangFertig1': 'Thought for 1 second',
    'sanctuary.kopfPlatzhalter': 'Choose a model and a role',
    'sanctuary.kopfPlatzhalterUnter': 'Tap to choose',
    'sanctuary.kopiert': 'Answer copied.',
    'sanctuary.plusDenkenAn': 'Thinking: on',
    'sanctuary.plusDenkenAus': 'Thinking: off',
    'sanctuary.plusMenue': 'More input options',
    'sanctuary.umbenennen': 'Rename the model',
    'sanctuary.umbenennenFeld': 'Own name',
    'sanctuary.umbenennenSpeichern': 'Save',
    'sanctuary.umbenennenTitel': 'Rename the model',
    'sanctuary.autoEntladenHinweis':
        'The model is unloaded automatically when you leave the chat.',
  },
};
