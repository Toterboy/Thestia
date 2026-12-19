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
    'mood': ref.read(moodProvider)?.value,
    // Chat-Verläufe (v0.8.0): entschlüsselte Nachrichten AUS DEM lokalen
    // Speicher - NUR wenn der Nutzer den verschlüsselten Verlauf aktiv
    // hat. Beim Import werden sie wiederhergestellt (Gerätewechsel).
    if (chatExport.isNotEmpty) 'chats': chatExport,
    if (qrContacts.isNotEmpty) 'qrContacts': qrContacts,
    'note':
        'Chat-Verläufe sind Ende-zu-Ende verschlüsselt und verbleiben '
        'auf deinen Geräten. Sie werden von keinem Server verarbeitet '
        'und können daher nicht exportiert werden.',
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

/// Datenimport (v0.8.0): JSON aus dem Export einlesen und Profil,
/// Einstellungen und Präferenzen wiederhergestellt. Die Daten landen
/// in dem Konto, mit dem der Nutzer gerade angemeldet ist (der
/// Server-Schreibweg hängt am Login). Chat-Inhalte sind bewusst nicht
/// Teil des Imports (E2E).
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

  Map<String, dynamic>? map;
  try {
    map = Map<String, dynamic>.from(
      jsonDecode(ctrl.text) as Map<String, dynamic>,
    );
  } catch (_) {
    map = null;
  }
  if (map == null) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(L10n.t(context, 'privacy.importInvalid')),
        behavior: SnackBarBehavior.floating,
      ),
    );
    return;
  }

  try {
    // Profil.
    if (map['profile'] is Map) {
      final profile = UserProfile.fromJson(
        Map<String, dynamic>.from(map['profile'] as Map),
      );
      await ref.read(profileProvider.notifier).setProfile(profile);
    }
    // Einstellungen (blind mode, Sichtbarkeit, Dark Mode, ...).
    if (map['settings'] is Map) {
      await ref
          .read(settingsProvider.notifier)
          .applyServerUiPrefs(
            Map<String, dynamic>.from(map['settings'] as Map),
          );
    }
    // Präferenzen (Entfernung, Altersspanne, Geschlechter-Filter, ...).
    if (map['preferences'] is Map) {
      final prefs = UserPreferences.fromJson(
        Map<String, dynamic>.from(map['preferences'] as Map),
      );
      final notifier = ref.read(userPreferencesProvider.notifier);
      await notifier.setGenderPreferences(prefs.genderPreferences);
      await notifier.setDistanceFilterMode(prefs.distanceFilterMode);
      await notifier.setMaxDistanceKm(prefs.maxDistanceKm);
      await notifier.setPreferredState(prefs.preferredState);
      // v0.10.0: prefs.location entfällt - der Import darf keinen
      // Ortsnamen aus einer alten Datensicherung zurückbringen.
      await notifier.setRelationshipType(prefs.relationshipType);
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
