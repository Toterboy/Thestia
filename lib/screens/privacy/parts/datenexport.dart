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
// Such-Präferenzen und Stimmung (die GERÄTE-Daten) - und seit
// 20.12.2026 zusätzlich die SERVER-Daten im Abschnitt "server"
// (NUTZERWUNSCH "machs einfach direkt": der Export soll ALLE Daten
// bringen). Die Server-Daten kommen aus der SECURITY DEFINER-RPC
// export_my_data (Migration 265): je Tabelle die eigenen Zeilen,
// unverändert - auch Likes und Funken. Fotos kommen nur als Pfade
// mit, die Bilddateien selbst nie. Chat-Nachrichten sind nur dabei,
// wenn der verschlüsselte lokale Verlauf eingeschaltet ist (v0.8.0) -
// die Erklärtexte auf dem Bildschirm sagen das genau so.
//
// FEHLERWEG (M4): Die RPC kann scheitern (429 Bremse, 503, Netz weg,
// Token abgelaufen). Der LOKALE Export bleibt in JEDEM Fall möglich:
// die Datei bekommt dann `server: {"fehlt": <Grund>}` und die
// Meldung sagt klar, dass nur die Geräte-Daten drin sind. Bei einer
// abgelaufenen Sitzung gibt es vorher den Re-Auth-Weg (Passwort, wie
// bei der Konto-Löschung).

part of '../privacy_screen.dart';

/// Der Schutz des Exports vor dem Schreiben (Sicherheits-Check).
///
/// Der Export enthält ALLES, was die App über den Nutzer weiß - eine
/// ungeschützte Datei ist ein Datenabfluss, sobald sie auf dem Weg
/// bleibt (geteiltes Gerät, Cloud-Speicher, Anhang). Deshalb fragt der
/// Export vor dem Schreiben nach einem Passwort: MIT Passwort wird die
/// Datei verschlüsselt (AES-256-GCM, Schlüssel aus dem Passwort -
/// dieselbe Kryptographie wie das E2E-Backup,
/// lib/services/storage/backup_crypto.dart). OHNE Passwort geht es als
/// Klartext weiter - die Warnung steht im Dialog.
class _ExportSchutz {
  const _ExportSchutz.abgebrochen() : passwort = null, weiter = false;
  const _ExportSchutz.klartext() : passwort = null, weiter = true;
  const _ExportSchutz.verschluesselt(this.passwort) : weiter = true;

  /// Das gewählte Passwort (null = ungeschützt).
  final String? passwort;

  /// Weitermachen oder nicht (der Nutzer hat abgebrochen).
  final bool weiter;
}

/// Fragt, ob und wie der Export geschützt wird.
Future<_ExportSchutz> _exportSchutzFragen(BuildContext context) async {
  final pwCtrl = TextEditingController();
  final pw2Ctrl = TextEditingController();
  final formKey = GlobalKey<FormState>();

  final ergebnis = await showDialog<_ExportSchutz>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(L10n.t(ctx, 'privacy.exportProtectTitle')),
      content: SingleChildScrollView(
        child: Form(
          key: formKey,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(L10n.t(ctx, 'privacy.exportProtectBody')),
              const SizedBox(height: 12),
              TextFormField(
                enableIMEPersonalizedLearning: false,
                controller: pwCtrl,
                obscureText: true,
                decoration: InputDecoration(
                  labelText: L10n.t(ctx, 'privacy.backupPw'),
                ),
                validator: (v) => v != null && v.length >= 8
                    ? null
                    : L10n.t(ctx, 'privacy.backupPwShort'),
              ),
              const SizedBox(height: 12),
              TextFormField(
                enableIMEPersonalizedLearning: false,
                controller: pw2Ctrl,
                obscureText: true,
                decoration: InputDecoration(
                  labelText: L10n.t(ctx, 'privacy.backupPwRepeat'),
                ),
                validator: (v) => v == pwCtrl.text
                    ? null
                    : L10n.t(ctx, 'privacy.backupPwMismatch'),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () =>
              Navigator.of(ctx).pop(const _ExportSchutz.abgebrochen()),
          child: Text(L10n.t(ctx, 'common.cancel')),
        ),
        TextButton(
          onPressed: () =>
              Navigator.of(ctx).pop(const _ExportSchutz.klartext()),
          child: Text(L10n.t(ctx, 'privacy.exportPlainBtn')),
        ),
        FilledButton(
          onPressed: () {
            if (formKey.currentState!.validate()) {
              Navigator.of(ctx).pop(_ExportSchutz.verschluesselt(pwCtrl.text));
            }
          },
          child: Text(L10n.t(ctx, 'privacy.exportProtectBtn')),
        ),
      ],
    ),
  );
  // BEWUSST OHNE dispose() (22.12.2026): der Dialog ist beim
  // Zurückgeben noch beim Ausblenden im Baum - ein dispose() hier
  // lässt die Fokus-Verwaltung abstürzen (im Test als "_dependents
  // is not true" gesehen). Die kurzlebigen Controller werden
  // eingesammelt - dasselbe Muster wie in e2e_backup.dart.
  return ergebnis ?? const _ExportSchutz.abgebrochen();
}

/// Dateiname und Inhalt der Export-Datei - je nach Schutz.
///
/// MIT Passwort: verschlüsselter Behälter (Base64 aus
/// lib/services/storage/backup_crypto.dart), Endung `.enc`. OHNE:
/// die lesbare JSON-Datei.
Future<({String dateiname, String inhalt, String mimeType})> _exportDatenPacken(
  String json,
  _ExportSchutz schutz,
) async {
  if (schutz.passwort == null) {
    return (
      dateiname: 'thestia_data_export.json',
      inhalt: json,
      mimeType: 'application/json',
    );
  }
  final behaelter = await BackupCrypto.encrypt(json, schutz.passwort!);
  return (
    dateiname: 'thestia_data_export.json.enc',
    inhalt: behaelter,
    mimeType: 'text/plain',
  );
}

/// Ist der Text ein verschlüsselter Export-Behälter?
///
/// Erkennung über den Kopf des Formats V2 (siehe
/// lib/services/storage/backup_crypto.dart): nur dann wird nach einem
/// Passwort gefragt - für fremde Dateien bleibt es beim klaren
/// "nicht gültig".
bool _istExportBehaelter(String text) {
  try {
    final bytes = base64Decode(text.trim());
    if (bytes.length < BackupCrypto.v2Kopf.length) return false;
    for (var i = 0; i < BackupCrypto.v2Kopf.length; i++) {
      if (bytes[i] != BackupCrypto.v2Kopf[i]) return false;
    }
    return true;
  } catch (_) {
    return false;
  }
}

/// Öffnet eine verschlüsselte Export-Datei mit dem Passwort des Nutzers.
///
/// Liefert die entschlüsselten Daten oder null. Für alle Fehler und den
/// Abbruch gilt: die Meldung kommt hier selbst, Rohfehler gehen ins
/// interne Log (Sicherheits-Check).
Future<Object?> _verschluesselteDateiLesen(
  BuildContext context,
  String roh,
) async {
  final pwCtrl = TextEditingController();
  final passwort = await showDialog<String>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(L10n.t(ctx, 'privacy.importDecryptTitle')),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(L10n.t(ctx, 'privacy.importDecryptBody')),
            const SizedBox(height: 12),
            TextField(
              enableIMEPersonalizedLearning: false,
              controller: pwCtrl,
              obscureText: true,
              decoration: InputDecoration(
                labelText: L10n.t(ctx, 'privacy.backupPw'),
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(ctx).pop(),
          child: Text(L10n.t(ctx, 'common.cancel')),
        ),
        FilledButton(
          onPressed: () => Navigator.of(ctx).pop(pwCtrl.text),
          child: Text(L10n.t(ctx, 'common.continue')),
        ),
      ],
    ),
  );
  // Bewusst ohne dispose() - siehe _exportSchutzFragen.
  if (passwort == null || passwort.trim().isEmpty || !context.mounted) {
    return null;
  }

  try {
    final klartext = await BackupCrypto.decrypt(roh.trim(), passwort);
    return jsonDecode(klartext);
  } on InvalidBackupException catch (e) {
    // Falsches Passwort oder manipulierte Daten - das darf der Nutzer
    // wissen, die Einzelheiten nicht.
    appLog('[Privacy] Import-Entschlüsselung fehlgeschlagen: $e');
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(L10n.t(context, 'privacy.importDecryptFailed')),
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
    return null;
  } catch (e) {
    // Gar kein Behälter (fremde Datei) oder kaputt.
    appLog('[Privacy] Import-Entschlüsselung fehlgeschlagen: $e');
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(L10n.t(context, 'privacy.importInvalid')),
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
    return null;
  }
}

/// Der Server-Teil des Exports als eigener Abschnitt der Datei -
/// oder der Grund, warum er fehlt (dann als `server: {"fehlt": ...}`).
class _ServerAbschnitt {
  const _ServerAbschnitt.erhalten(this.katalog) : grundKey = null;
  const _ServerAbschnitt.gefehlt(this.grundKey) : katalog = null;

  /// Die Antwort der RPC `export_my_data` (Schlüssel = Tabellenname).
  final Map<String, dynamic>? katalog;

  /// L10n-Schlüssel des Grundes (null bei Erfolg).
  final String? grundKey;

  factory _ServerAbschnitt.von(DatenexportErgebnis erg) {
    if (erg.istErhalten) return _ServerAbschnitt.erhalten(erg.katalog!);
    return _ServerAbschnitt.gefehlt(_serverGrundKey(erg.grund!));
  }

  /// Der Inhalt des Abschnitts "server" in der Datei.
  Map<String, dynamic> inDatei() =>
      katalog ?? <String, dynamic>{'fehlt': L10n.tWithoutContext(grundKey!)};
}

/// Der L10n-Schlüssel zum Grund eines fehlenden Server-Teils.
String _serverGrundKey(DatenexportGrund grund) => switch (grund) {
  DatenexportGrund.bremse => 'privacy.exportServerBremse',
  DatenexportGrund.nichtErreichbar => 'privacy.exportServerWeg',
  DatenexportGrund.netz => 'privacy.exportServerNetz',
  DatenexportGrund.sitzung => 'privacy.exportServerSitzung',
  DatenexportGrund.fehler => 'privacy.exportServerFehler',
};

/// Holt die Server-Daten für den Export - mit dem Re-Auth-Weg bei
/// einer abgelaufenen Sitzung.
///
/// DAS MUSTER IST DAS DER KONTO-LÖSCHUNG (delete_account_action.dart,
/// Security-Audit M-6): eine frische Anmeldung ist der Beweis, den die
/// Serverseite akzeptiert. Hier ist es kein Schutz, sondern der Weg zu
/// den Daten: ohne gültige Sitzung liefert die RPC nichts.
///
/// Abgebrochen oder fehlgeschlagen? Dann bleiben die Geräte-Daten der
/// Export - der Grund steht in der Meldung und in der Datei.
Future<_ServerAbschnitt> _serverDatenFuerExport(BuildContext context) async {
  final dienst = DatenexportService();
  final erg = await dienst.serverDatenHolen();
  if (erg.istErhalten || erg.grund != DatenexportGrund.sitzung) {
    return _ServerAbschnitt.von(erg);
  }

  // Ohne bekannte Kontoadresse ist kein Re-Auth möglich (und ein
  // Nutzer ohne Konto hat auch keine Server-Daten).
  final email = SupabaseService.currentUser?.email;
  if (email == null || !context.mounted) return _ServerAbschnitt.von(erg);

  final passwortCtrl = TextEditingController();
  final passwort = await showDialog<String>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(L10n.t(ctx, 'privacy.exportReauthTitle')),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(L10n.t(ctx, 'privacy.exportReauthBody')),
            const SizedBox(height: 16),
            TextField(
              controller: passwortCtrl,
              obscureText: true,
              enableIMEPersonalizedLearning: false,
              enableSuggestions: false,
              autocorrect: false,
              decoration: InputDecoration(
                labelText: L10n.t(ctx, 'privacy.deletePasswordLabel'),
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(ctx).pop(),
          child: Text(L10n.t(ctx, 'common.cancel')),
        ),
        FilledButton(
          onPressed: () => Navigator.of(ctx).pop(passwortCtrl.text),
          child: Text(L10n.t(ctx, 'privacy.exportReauthOk')),
        ),
      ],
    ),
  );
  // Bewusst ohne dispose() - siehe _exportSchutzFragen.
  if (passwort == null || passwort.trim().isEmpty || !context.mounted) {
    // Abgebrochen: die Geräte-Daten kommen trotzdem in die Datei.
    return _ServerAbschnitt.von(erg);
  }

  // Das CAPTCHA geht mit wie überall beim Anmelden (die
  // Sicherheits-Invariante verlangt das - siehe _reauthenticate).
  String? captchaToken;
  if (AppConstants.captchaEnabled && !kIsWeb) {
    captchaToken = await showCaptchaChallenge(context);
    if (captchaToken == null) return _ServerAbschnitt.von(erg);
  }
  if (!context.mounted) return _ServerAbschnitt.von(erg);
  try {
    await SupabaseService.client.auth.signInWithPassword(
      email: email,
      password: passwort,
      captchaToken: captchaToken,
    );
  } catch (e) {
    // Falsches Passwort, abgelaufener Link, Netz weg: der Export geht
    // trotzdem weiter - nur eben ohne Server-Daten.
    if (kDebugMode) {
      appLog('[Privacy] Re-Auth für Export fehlgeschlagen: $e');
    }
    return _ServerAbschnitt.von(erg);
  }
  return _ServerAbschnitt.von(await dienst.serverDatenHolen());
}

/// Baut den Inhalt der Export-Datei als JSON-Text.
///
/// Die GERÄTE-Daten kommen aus den laufenden Providern (Profil,
/// Einstellungen, Präferenzen, Stimmung). Chat-Verläufe (v0.8.0) und
/// QR-Kontakte gehören NUR dazu, wenn der verschlüsselte lokale
/// Verlauf aktiv ist (Opt-in) - sonst existieren keine gespeicherten
/// Nachrichten. Die SERVER-Daten kommen aus der RPC `export_my_data`
/// (Abschnitt "server") - oder der Abschnitt trägt `fehlt` mit dem
/// Grund ([_ServerAbschnitt]).
Future<({String json, String? fehlGrundKey})> _exportJson(
  BuildContext context,
  WidgetRef ref,
) async {
  // ZUERST die Server-Daten: sie brauchen das Netz, können die Bremse
  // auslösen und brauchen im Fehlerfall den Re-Auth-Dialog - beides
  // gehört an den Anfang, solange dieser Bildschirm noch steht. Was
  // dabei auch herauskommt (auch "fehlt"): der Export der
  // Geräte-Daten geht weiter.
  final server = await _serverDatenFuerExport(context);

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
    // DIE SERVER-DATEN (20.12.2026): alle eigenen Zeilen aus den
    // nutzerbezogenen Tabellen - die Struktur der RPC-Antwort bleibt
    // unverändert (Schlüssel = Tabellenname, nicht flachgedrückt).
    // Fehlen sie, steht der Grund im Abschnitt selbst.
    'server': server.inDatei(),
    'note': server.grundKey == null
        ? _notizMitServer
        : _notizOhneServer(L10n.tWithoutContext(server.grundKey!)),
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
  return (
    json: const JsonEncoder.withIndent('  ').convert(exportData),
    fehlGrundKey: server.grundKey,
  );
}

/// Der Hinweis-Text in der Datei, wenn die Server-Daten dabei sind.
///
/// EHRHALTEN (NUTZERWUNSCH 20.12.2026): Der Text sagt, was WIRKLICH in
/// der Datei steht - Geräte-Daten UND Server-Daten - und was bewusst
/// fehlt (fremde Angaben und Geheimnisse).
const String _notizMitServer =
    'Diese Datei enthält deine Geräte-Daten (Profil, Einstellungen, '
    'Such-Präferenzen, Stimmung sowie - nur wenn der verschlüsselte '
    'lokale Verlauf eingeschaltet ist - die lokal gespeicherten '
    'Chat-Verläufe im Feld "chats") UND im Feld "server" alle deine '
    'Daten vom Server: je Tabelle deine eigenen Einträge, '
    'unverändert aus der Auskunft des Servers. Bewusst nicht dabei '
    'sind dort die Angaben von Meldenden, Admin-Kennungen und die '
    'Berechtigungsmittel der Eltern (Token, PIN) - fremde Daten und '
    'Geheimnisse. Chat-Verläufe sind Ende-zu-Ende verschlüsselt: die '
    'Klartext-Verläufe verbleiben auf deinen Geräten (Feld "chats"), '
    'im Feld "server" stehen Nachrichten unterwegs nur als Chiffrat.';

/// Der Hinweis-Text in der Datei, wenn die Server-Daten FEHLEN.
///
/// EHRHALTEN: Auch hier sagt der Text, was drin ist - und was nicht.
String _notizOhneServer(String grund) =>
    'Diese Datei enthält NUR deine Geräte-Daten (Profil, '
    'Einstellungen, Such-Präferenzen, Stimmung sowie - nur wenn der '
    'verschlüsselte lokale Verlauf eingeschaltet ist - die lokal '
    'gespeicherten Chat-Verläufe im Feld "chats"). Die Server-Daten '
    'konnten nicht mitgeholt werden ($grund) - der Abschnitt "server" '
    'trägt deshalb das Feld "fehlt" mit dem Grund. Chat-Verläufe sind '
    'Ende-zu-Ende verschlüsselt und verbleiben auf deinen Geräten.';

/// Der Bestandsweg: die Export-Datei erzeugen und über das
/// Teilen-Menü des Geräts weitergeben.
///
/// Die Server-Daten fehlen? Dann sagt es die Meldung - die Datei mit
/// den Geräte-Daten geht trotzdem raus (M4: kein Stillstand).
Future<void> _datenExportStarten(BuildContext context, WidgetRef ref) async {
  final export = await _exportJson(context, ref);
  if (!context.mounted) return;

  // SCHUTZFRAGE (Sicherheits-Check): mit Passwort verschlüsselt oder -
  // ausdrücklich gewählt - als Klartext. Abbrechen bricht den Export ab.
  final schutz = await _exportSchutzFragen(context);
  if (!schutz.weiter || !context.mounted) return;
  final gepackt = await _exportDatenPacken(export.json, schutz);
  if (!context.mounted) return;

  if (kIsWeb) {
    // Web kann keine Datei-Share-API nutzen: Inhalt im Dialog anzeigen.
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(L10n.t(context, 'privacy.yourData')),
        content: SingleChildScrollView(
          child: SelectableText(
            gepackt.inhalt,
            style: const TextStyle(fontSize: 11),
          ),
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
    final file = File('${dir.path}/${gepackt.dateiname}');
    await file.writeAsString(gepackt.inhalt);
    try {
      await SharePlus.instance.share(
        ShareParams(
          files: [XFile(file.path, mimeType: gepackt.mimeType)],
          subject: 'Thestia Datenexport',
          text: 'Dein Thestia-Datenexport.',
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
    if (kDebugMode) appLog('[Privacy] Export fehlgeschlagen: $e');
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(L10n.t(context, 'privacy.exportFailed'))),
      );
    }
    return;
  }

  // OHNE SERVER-DATEN: klar sagen, was in der Datei ist - der Nutzer
  // soll nicht denken, der Export sei unvollständig, weil etwas
  // schiefging (M4).
  final grundKey = export.fehlGrundKey;
  if (grundKey != null && context.mounted) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          L10n.tf(context, 'privacy.exportPartial', {
            'grund': L10n.t(context, grundKey),
          }),
        ),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }
}

/// Der direkte Weg (NUTZERWUNSCH 19.12.2026): dieselbe Export-Datei
/// ohne Teilen-Menü direkt in den Dateien des Nutzers ablegen.
///
/// ABBRECHEN IST KEIN FEHLER: Schließt der Nutzer den
/// Speicherdialog des Geräts, passiert nichts - weder eine Fehler-
/// noch eine Erfolgsmeldung.
///
/// OHNE SERVER-DATEN: gespeichert wird trotzdem - die Meldung sagt
/// dann, dass die Datei die Geräte-Daten enthält (M4).
Future<void> _datenInDateienSichern(BuildContext context, WidgetRef ref) async {
  final export = await _exportJson(context, ref);
  if (!context.mounted) return;

  // SCHUTZFRAGE (Sicherheits-Check): siehe _datenExportStarten.
  final schutz = await _exportSchutzFragen(context);
  if (!schutz.weiter || !context.mounted) return;
  final gepackt = await _exportDatenPacken(export.json, schutz);
  if (!context.mounted) return;

  final ergebnis = await ref
      .read(dateiSpeicherProvider)
      .sichern(
        dateiname: gepackt.dateiname,
        inhalt: gepackt.inhalt,
        dialogName: L10n.t(context, 'privacy.exportFilter'),
        mimeType: gepackt.mimeType,
      );
  if (!context.mounted) return;

  switch (ergebnis.art) {
    case DateiSpeicherArt.gespeichert:
      final name = ergebnis.name ?? 'thestia_data_export.json';
      final grundKey = export.fehlGrundKey;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            grundKey == null
                ? L10n.tf(context, 'privacy.exportSaved', {'name': name})
                // EHRHALTEN: der Dateiname bleibt in der Meldung, und
                // der Grund sagt, warum nur die Geräte-Daten drin sind.
                : L10n.tf(context, 'privacy.exportSavedPartial', {
                    'name': name,
                    'grund': L10n.t(context, grundKey),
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
  if (roh == null && _istExportBehaelter(ctrl.text)) {
    // VERSCHLÜSSELTE EXPORT-DATEI (Sicherheits-Check). Dann nach dem
    // Passwort fragen.
    roh = await _verschluesselteDateiLesen(context, ctrl.text);
    // Abbruch oder Fehler: die Meldung kam bereits aus dem Helfer.
    if (roh == null) return;
    if (!context.mounted) return;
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
    if (kDebugMode) appLog('[Privacy] Import fehlgeschlagen: $e');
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
    if (kDebugMode) appLog('[Privacy] Import fehlgeschlagen: $e');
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
