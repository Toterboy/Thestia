// Der Datenexport, das direkte Speichern und der Datenimport
// (Datenschutz -> Deine Daten).
//
// DER WEG: Die Hauptdatei war zu lang (> 1000 Zeilen). Der Export, das
// Speichern und der Import stehen deshalb hier als Teil der Hauptdatei
// (part of) - so bleiben die privaten Namen unverändert. Der Test
// `code_datei_groessen_test` verhindert, dass eine Datei wieder zu
// lang wird.
//
// ZWEI WEGE FÜR DIESELBE DATEI (NUTZERWUNSCH 19.12.2026): "Wenn ich
// die json haben will, kann ich sie nur teilen und sehe keine Option
// sie in meinen Dateien zu speichern. Zumindest nicht auf direktem
// Weg."
//   * "Meine Daten exportieren" teilt thestia_data_export.json über
//     das Teilen-Menü des Geräts (der Bestandsweg),
//   * "Daten in Dateien speichern" legt dieselbe Datei DIREKT in den
//     Dateien des Nutzers ab (ohne Teilen-Menü).
//
// BEIDE Wege erzeugen dieselbe Datei: Profil, Einstellungen,
// Such-Präferenzen und Stimmung. Fotos, Likes und Funken kommen nicht
// mit. Chat-Nachrichten sind nur dabei, wenn der verschlüsselte
// lokale Verlauf eingeschaltet ist (v0.8.0) - die Erklärtexte auf dem
// Bildschirm sagen das genau so.

part of '../privacy_screen.dart';

/// Baut den Inhalt der Export-Datei als JSON-Text.
///
/// Die Daten kommen aus den laufenden Providern (Profil, Einstellungen,
/// Präferenzen, Stimmung). Chat-Verläufe (v0.8.0) und QR-Kontakte
/// gehören NUR dazu, wenn der verschlüsselte lokale Verlauf aktiv ist
/// (Opt-in) - sonst existieren keine gespeicherten Nachrichten.
Future<String> _exportJson(WidgetRef ref) async {
  final profile = ref.read(profileProvider);
  final settings = ref.read(settingsProvider);
  final prefs = ref.read(userPreferencesProvider);
  // Die Stimmung: bewusst NICHT nur `ref.read(moodProvider)` - der
  // Provider ist autoDispose und lädt asynchron, ein bloßes Lesen
  // liefert fast immer noch null (siehe MoodNotifier.laden).
  final stimmung = await ref.read(moodProvider.notifier).laden();
  final historyEnabled = await ref.read(chatHistoryLocalEnabledProvider.future);
  final chatExport = historyEnabled
      ? await ref.read(chatServiceProvider).exportHistory()
      : <String, dynamic>{};
  final qrContacts = historyEnabled
      ? ref.read(chatProvider.notifier).exportQrContacts()
      : <Map<String, String>>[];

  final exportData = <String, dynamic>{
    'exportedAt': DateTime.now().toIso8601String(),
    'app': 'Thestia',
    'userId': AppConstants.currentUserId,
    'profile': profile.toJson(),
    'settings': settings.toJson(),
    'preferences': prefs.toJson(),
    'mood': stimmung?.value,
    // Chat-Verläufe (v0.8.0): entschlüsselte Nachrichten AUS DEM lokalen
    // Speicher - NUR wenn der Nutzer den verschlüsselten Verlauf aktiv
    // hat. Beim Import werden sie wiederhergestellt (Gerätewechsel).
    if (chatExport.isNotEmpty) 'chats': chatExport,
    if (qrContacts.isNotEmpty) 'qrContacts': qrContacts,
    'note':
        'Chat-Verläufe sind Ende-zu-Ende verschlüsselt und verbleiben '
        'auf deinen Geräten. Sie werden von keinem Server verarbeitet. '
        'Lokal gespeicherte Verläufe stehen - nur wenn der '
        'verschlüsselte lokale Verlauf eingeschaltet ist - zusätzlich im '
        'Feld "chats" dieser Datei und werden beim Import '
        'wiederhergestellt.',
    'processors': [
      {'name': 'Supabase Inc.', 'purpose': 'Hosting, Datenbank, Auth'},
      {'name': 'Google LLC (Firebase)', 'purpose': 'Push-Benachrichtigungen'},
      {'name': 'Brevo', 'purpose': 'Transaktions-E-Mails'},
      {'name': 'Cloudflare Inc.', 'purpose': 'CAPTCHA (Turnstile)'},
      {'name': 'Infomaniak', 'purpose': 'Hosting Auth-/CAPTCHA-Seite'},
      // BEFUND (16.11.2026, Audit): Die vier öffentlichen STUN-Server
      // sehen beim Aufbau der Direktverbindung die öffentliche
      // IP-Adresse des Nutzers - das ist eine Verarbeitung im Auftrag
      // und gehört in den Export. Ebenso der Hinweis, dass es derzeit
      // KEINEN TURN-Relay gibt (die Liste behauptete vorher, Cloudflare
      // betreibe TURN - das war falsch).
      {
        'name': 'Nextcloud, OVH, VoIPGate, VoIPStunt',
        'purpose':
            'STUN: Ermittlung der oeffentlichen IP-Adresse fuer '
            'die Direktverbindung (keine Inhalte)',
      },
      {
        'name': 'Hinweis zum TURN-Relay',
        'purpose':
            'Es gibt derzeit keinen TURN-Relay-Server. Kommt die '
            'Direktverbindung nicht zustande, laeuft der Chat ueber den '
            'Server des Betreibers - der sieht dann, wer mit wem '
            'schreibt, nicht aber den Inhalt.',
      },
      // BEFUND (14.11.2026, Betreiber): Hier stand
      // "Apple Inc. (App-Store-Verteilung)" - der Datenschutz-Screen
      // sagt aber (seit 14.11.2026, auf Wunsch des Betreibers), dass
      // es KEINE App-Store-Verteilung gibt. Der Export widersprach
      // also dem Bildschirm und der veröffentlichten Erklärung.
      //
      // DER WEG: Die Liste nennt dieselben Auftragsverarbeiter wie
      // der Bildschirm - ohne Apple.
    ],
  };
  return const JsonEncoder.withIndent('  ').convert(exportData);
}

/// Der Bestandsweg: die Export-Datei erzeugen und über das
/// Teilen-Menü des Geräts weitergeben.
Future<void> _datenExportStarten(BuildContext context, WidgetRef ref) async {
  final json = await _exportJson(ref);
  if (!context.mounted) return;

  if (kIsWeb) {
    // Web kann keine Datei-Share-API nutzen: Inhalt im Dialog anzeigen.
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(L10n.t(context, 'privacy.yourData')),
        content: SingleChildScrollView(
          child: SelectableText(json, style: const TextStyle(fontSize: 11)),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: Text(L10n.t(context, 'common.ok')),
          ),
        ],
      ),
    );
    return;
  }

  try {
    final dir = await getTemporaryDirectory();
    final file = File('${dir.path}/thestia_data_export.json');
    await file.writeAsString(json);
    try {
      await SharePlus.instance.share(
        ShareParams(
          files: [XFile(file.path, mimeType: 'application/json')],
          subject: 'Thestia Datenexport',
          text: 'Dein Thestia-Datenexport (JSON).',
        ),
      );
    } finally {
      // Temporäre Export-Datei (enthält alle Profildaten) wieder
      // löschen, damit nichts im Temp-Verzeichnis liegen bleibt
      // (Audit N2).
      // Best effort.
      await bestEffort('delete', () async {
        if (await file.exists()) await file.delete();
      });
    }
  } catch (e) {
    // SECURITY-AUDIT 08.12.2026 (L-22): Rohfehler nicht in die
    // Nutzeroberfläche - die Ursache bleibt im Log.
    if (kDebugMode) debugPrint('[Privacy] Export fehlgeschlagen: $e');
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(L10n.t(context, 'privacy.exportFailed'))),
      );
    }
  }
}

/// Der direkte Weg (NUTZERWUNSCH 19.12.2026): dieselbe Export-Datei
/// ohne Teilen-Menü direkt in den Dateien des Nutzers ablegen.
///
/// ABBRECHEN IST KEIN FEHLER: Schließt der Nutzer den
/// Speicherdialog des Geräts, passiert nichts - weder eine Fehler-
/// noch eine Erfolgsmeldung.
Future<void> _datenInDateienSichern(BuildContext context, WidgetRef ref) async {
  final json = await _exportJson(ref);
  if (!context.mounted) return;

  final ergebnis = await ref
      .read(dateiSpeicherProvider)
      .sichern(
        dateiname: 'thestia_data_export.json',
        inhalt: json,
        dialogName: L10n.t(context, 'privacy.exportFilter'),
      );
  if (!context.mounted) return;

  switch (ergebnis.art) {
    case DateiSpeicherArt.gespeichert:
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            L10n.tf(context, 'privacy.exportSaved', {
              'name': ergebnis.name ?? 'thestia_data_export.json',
            }),
          ),
          behavior: SnackBarBehavior.floating,
        ),
      );
    case DateiSpeicherArt.abgebrochen:
      // Der Nutzer hat den Speicherdialog bewusst geschlossen. Das ist
      // KEIN Fehler - es wird deshalb nichts gemeldet (weder rot noch
      // grün).
      break;
    case DateiSpeicherArt.nichtMoeglich:
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(L10n.t(context, 'privacy.exportSaveUnsupported')),
          behavior: SnackBarBehavior.floating,
        ),
      );
    case DateiSpeicherArt.fehlgeschlagen:
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(L10n.t(context, 'privacy.exportSaveFailed')),
          behavior: SnackBarBehavior.floating,
        ),
      );
  }
}

/// Datenimport (v0.8.0, erweitert 20.12.2026): JSON aus dem Export
/// einlesen und Profil, Einstellungen, Such-Präferenzen, Stimmung und -
/// bei lokalem Verlauf - Chat-Verläufe wiederherstellen. Die Daten
/// landen in dem Konto, mit dem der Nutzer gerade angemeldet ist (der
/// Server-Schreibweg hängt am Login).
///
/// BEFUND (20.12.2026, Funktionsprüfung des Rundlaufs): Der Import
/// stellte bisher nur Profil, einen TEIL der Einstellungen und die
/// Präferenzen wieder her. Obwohl der Export sie enthält und der
/// Dateikopf es behauptete, gingen verloren:
///   * die Stimmung ('mood'),
///   * die Chat-Verläufe ('chats') - ChatService.importHistory existierte,
///     wurde aber nie aufgerufen,
///   * die QR-Kontakte ('qrContacts'),
///   * die Hälfte der Einstellungen (nur der ui_prefs-Spiegel-Teil wurde
///     übernommen: Theme, Sichtbarkeits-Schalter, Nachrichten-Prüfung,
///     Ruhemodus & Co. fehlten).
/// Dazu kam ein HALBER ZUSTAND: die Blöcke wurden nacheinander
/// geschrieben - ein kaputter Block hinten ließ die Blöcke davor bereits
/// überschrieben zurück und meldete dann "fehlgeschlagen".
///
/// JETZT in ZWEI Schritten: erst ALLES lesen und prüfen (Schritt 1),
/// dann erst schreiben (Schritt 2). Ein abgewiesener Import ändert
/// nichts. Innerhalb von Schritt 2 beginnt die Stimmung (Server-Aufruf,
/// die einzige Schreibstelle, die das Netz braucht) - scheitert sie,
/// wurde noch nichts lokal überschrieben.
Future<void> _datenImportStarten(BuildContext context, WidgetRef ref) async {
  final ctrl = TextEditingController();
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(L10n.t(context, 'privacy.importTitle')),
      // SCROLLBAR: Der Erklärtext sagt jetzt auch, in welches Konto die
      // Daten kommen und was nicht dabei ist - auf kleinen Bildschirmen
      // passte das nicht mehr in den Dialog (Overflow um 40 px).
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(L10n.t(context, 'privacy.importBody')),
            const SizedBox(height: 12),
            TextField(
              enableIMEPersonalizedLearning: false,
              autocorrect: false,
              enableSuggestions: false,
              controller: ctrl,
              maxLines: 8,
              decoration: InputDecoration(
                hintText: L10n.t(context, 'privacy.importHint'),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(ctx).pop(false),
          child: Text(L10n.t(context, 'common.cancel')),
        ),
        FilledButton(
          onPressed: () => Navigator.of(ctx).pop(true),
          child: Text(L10n.t(context, 'privacy.importApply')),
        ),
      ],
    ),
  );
  if (confirmed != true || !context.mounted) return;

  // SCHRITT 1: LESEN. Das JSON selbst ...
  Object? roh;
  try {
    roh = jsonDecode(ctrl.text);
  } catch (_) {
    roh = null;
  }
  if (roh is! Map) {
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(L10n.t(context, 'privacy.importInvalid')),
        behavior: SnackBarBehavior.floating,
      ),
    );
    return;
  }
  final map = Map<String, dynamic>.from(roh);

  // ... und alle Blöcke vollständig prüfen, bevor geschrieben wird.
  final _ImportDaten daten;
  try {
    daten = _ImportDaten.lesen(map);
  } catch (e) {
    // SECURITY-AUDIT 08.12.2026 (L-22): Rohfehler nicht in die
    // Nutzeroberfläche - die Ursache bleibt im Log.
    if (kDebugMode) debugPrint('[Privacy] Import fehlgeschlagen: $e');
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(L10n.t(context, 'privacy.importFailed')),
        behavior: SnackBarBehavior.floating,
      ),
    );
    return;
  }
  if (daten.istLeer) {
    // Gültiges JSON, aber KEINE Thestia-Daten (fremde Datei, leerer
    // Auszug). "Erfolgreich importiert" wäre hier gelogen.
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(L10n.t(context, 'privacy.importNoData')),
        behavior: SnackBarBehavior.floating,
      ),
    );
    return;
  }

  // SCHRITT 2: SCHREIBEN. Die Stimmung zuerst - sie ist die einzige
  // Schreibstelle, die das Netz braucht. Scheitert sie, ist noch nichts
  // lokal überschrieben.
  try {
    if (daten.stimmung != null) {
      await ref.read(moodProvider.notifier).setMood(daten.stimmung!);
    }
    // Profil (ersetzt das Profil GANZ - was in der Datei steht, gilt).
    if (daten.profil != null) {
      await ref.read(profileProvider.notifier).setProfile(daten.profil!);
    }
    // Einstellungen: die Datei gewinnt, was sie nicht nennt bleibt.
    if (daten.einstellungen != null) {
      await ref
          .read(settingsProvider.notifier)
          .applyImportedSettings(daten.einstellungen!);
    }
    // Präferenzen (Entfernung, Altersspanne, Geschlechter-Filter, ...).
    if (daten.praeferenzen != null) {
      final prefs = daten.praeferenzen!;
      final notifier = ref.read(userPreferencesProvider.notifier);
      await notifier.setGenderPreferences(prefs.genderPreferences);
      await notifier.setDistanceFilterMode(prefs.distanceFilterMode);
      await notifier.setMaxDistanceKm(prefs.maxDistanceKm);
      await notifier.setPreferredState(prefs.preferredState);
      // v0.10.0: prefs.location entfällt - der Import darf keinen
      // Ortsnamen aus einer alten Datensicherung zurückbringen.
      await notifier.setRelationshipType(prefs.relationshipType);
    }
    // Chat-Verläufe und QR-Kontakte (nur im Export, wenn der lokale
    // Verlauf eingeschaltet war). Der Import schaltet den lokalen
    // Verlauf mit ein - sonst wären die Nachrichten nach dem nächsten
    // Start wieder unsichtbar.
    if (daten.hatChats) {
      await ref.read(localStorageProvider).saveBool('chat_history_local', true);
      ref.read(chatProvider.notifier).setHistoryPersistence(true);
      if (daten.qrKontakte.isNotEmpty) {
        await ref
            .read(chatProvider.notifier)
            .importQrContacts(daten.qrKontakte);
      }
      if (daten.chats.isNotEmpty) {
        await ref.read(chatProvider.notifier).importHistory(daten.chats);
      }
    }
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(L10n.t(context, 'privacy.importDone')),
        behavior: SnackBarBehavior.floating,
      ),
    );
  } catch (e) {
    if (kDebugMode) debugPrint('[Privacy] Import fehlgeschlagen: $e');
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(L10n.t(context, 'privacy.importFailed')),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }
}

/// Die geprüften Blöcke einer Datenexport-Datei (siehe
/// [_datenImportStarten]).
///
/// [lesen] prüft ALLES, bevor irgendetwas geschrieben wird: ein
/// kaputter Block wirft, und der Aufrufer lässt den gesamten Import
/// fehlschlagen - kein halber Zustand (Muster aus
/// lib/services/chat/encryption_backup.dart: "Erst vollständig prüfen,
/// dann schreiben").
class _ImportDaten {
  const _ImportDaten({
    this.profil,
    this.einstellungen,
    this.praeferenzen,
    this.stimmung,
    this.chats = const <String, List<Message>>{},
    this.qrKontakte = const <Map<String, String>>[],
  });

  final UserProfile? profil;
  final Map<String, dynamic>? einstellungen;
  final UserPreferences? praeferenzen;
  final Mood? stimmung;
  final Map<String, List<Message>> chats;
  final List<Map<String, String>> qrKontakte;

  /// Gibt es Chat-Daten (Verläufe oder Kontakte) zurückzuspielen?
  bool get hatChats => chats.isNotEmpty || qrKontakte.isNotEmpty;

  /// Ist gar kein bekannter Block dabei (fremde/leere Datei)?
  bool get istLeer =>
      profil == null &&
      einstellungen == null &&
      praeferenzen == null &&
      stimmung == null &&
      !hatChats;

  /// Liest und prüft alle Blöcke. Wirft [FormatException] bei kaputten
  /// Angaben (auch bei falschen Typen der Blöcke selbst).
  factory _ImportDaten.lesen(Map<String, dynamic> map) {
    UserProfile? profil;
    if (map.containsKey('profile') && map['profile'] != null) {
      final roh = map['profile'];
      if (roh is! Map) {
        throw const FormatException('profile ist kein Objekt.');
      }
      profil = UserProfile.fromJson(Map<String, dynamic>.from(roh));
    }

    Map<String, dynamic>? einstellungen;
    if (map.containsKey('settings') && map['settings'] != null) {
      final roh = map['settings'];
      if (roh is! Map) {
        throw const FormatException('settings ist kein Objekt.');
      }
      einstellungen = Map<String, dynamic>.from(roh);
    }

    UserPreferences? praeferenzen;
    if (map.containsKey('preferences') && map['preferences'] != null) {
      final roh = map['preferences'];
      if (roh is! Map) {
        throw const FormatException('preferences ist kein Objekt.');
      }
      // Wirft bei fremden Werten (z. B. distanceFilterMode: "quatsch") -
      // der Import soll kaputte Angaben nicht stillschweigend schlucken
      // (Test rest_privacy_test: "eine kaputte Angabe wird gemeldet").
      praeferenzen = UserPreferences.fromJson(Map<String, dynamic>.from(roh));
    }

    Mood? stimmung;
    if (map.containsKey('mood') && map['mood'] != null) {
      final roh = map['mood'];
      if (roh is! String) {
        throw const FormatException('mood ist kein Text.');
      }
      stimmung = Mood.fromValue(roh);
      if (stimmung == null) {
        throw FormatException('Unbekannte Stimmung: $roh');
      }
    }

    final chats = <String, List<Message>>{};
    if (map.containsKey('chats') && map['chats'] != null) {
      final roh = map['chats'];
      if (roh is! Map) {
        throw const FormatException('chats ist kein Objekt.');
      }
      roh.forEach((matchId, liste) {
        if (liste is! List) {
          throw FormatException('Chat $matchId ist keine Liste.');
        }
        final nachrichten = <Message>[];
        for (final nachricht in liste) {
          if (nachricht is! Map) {
            throw FormatException('Nachricht in $matchId ist kein Objekt.');
          }
          nachrichten.add(
            Message.fromJson(Map<String, dynamic>.from(nachricht)),
          );
        }
        chats[matchId.toString()] = nachrichten;
      });
    }

    final qrKontakte = <Map<String, String>>[];
    if (map.containsKey('qrContacts') && map['qrContacts'] != null) {
      final roh = map['qrContacts'];
      if (roh is! List) {
        throw const FormatException('qrContacts ist keine Liste.');
      }
      for (final eintrag in roh) {
        if (eintrag is! Map) {
          throw const FormatException('QR-Kontakt ist kein Objekt.');
        }
        final kontakt = Map<String, dynamic>.from(eintrag);
        qrKontakte.add(<String, String>{
          'matchId': textOf(kontakt, const ['matchId']) ?? '',
          'partnerId': textOf(kontakt, const ['partnerId']) ?? '',
          'name': textOf(kontakt, const ['name']) ?? '',
        });
      }
    }

    return _ImportDaten(
      profil: profil,
      einstellungen: einstellungen,
      praeferenzen: praeferenzen,
      stimmung: stimmung,
      chats: chats,
      qrKontakte: qrKontakte,
    );
  }
}
