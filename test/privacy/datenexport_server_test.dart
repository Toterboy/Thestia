// Der serverseitige Teil des Datenexports (NUTZERWUNSCH 20.12.2026:
// "machs einfach direkt").
//
// DER BESTAND: Der Export brachte nur die GERÄTE-Daten (Profil,
// Einstellungen, Präferenzen, Stimmung, lokale Chats). Die Daten, die
// ausschließlich auf dem Server liegen, holte die App nicht mit - die
// Datenschutzerklärung versprach sogar "auf Anfrage bei uns nach".
//
// DER NEUE WEG: Die SECURITY DEFINER-RPC export_my_data (Migration
// 265) liefert JEDE eigene Zeile der nutzerbezogenen Tabellen, und der
// Export holt sie selbst - als eigenen Abschnitt "server" in derselben
// Datei, in der Struktur der RPC-Antwort (Schlüssel = Tabellenname,
// nicht flachgedrückt).
//
// WAS HIER GEPRÜFT WIRD:
//   * der Export enthält die lokalen UND die Server-Daten - der
//     Server-Block ist feldgleich mit der RPC-Antwort (Map-Vergleich),
//   * die Fehlerwege (M4): 429 (Bremse), 503, Netz weg, keine Sitzung:
//     der lokale Export bleibt IMMER möglich, die Meldung nennt den
//     Grund und die Datei trägt `server: {"fehlt": <Grund>}`,
//   * der Re-Auth-Weg bei abgelaufener Sitzung: Passwort-Dialog (das
//     Muster der Konto-Löschung), frische Anmeldung, zweiter Versuch -
//     danach sind die Server-Daten dabei,
//   * Abbrechen im Re-Auth-Dialog ist kein Stillstand: die Datei
//     entsteht trotzdem (mit Grund),
//   * die Texte stehen auf Deutsch UND Englisch und nennen ehrlich,
//     dass ALLE Daten (Gerät + Server) dabei sind,
//   * PRIVATSPHÄRE: die App fordert keine fremden Angaben an - der
//     RPC-Aufruf geht ohne p_user raus (nur das eigene Konto), und die
//     Report-Spalten, die die RPC entfernt (Meldende, Admin-Kennungen,
//     Eltern-Token/PIN), holt die App nicht nach.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as supabase;

import 'package:thestia/l10n/app_strings.dart';
import 'package:thestia/models/profile/user_mood.dart';
import 'package:thestia/models/profile/user_profile.dart';
import 'package:thestia/providers/chat/chat_provider.dart';
import 'package:thestia/providers/profile/mood_provider.dart';
import 'package:thestia/providers/profile/profile_provider.dart';
import 'package:thestia/screens/privacy/privacy_screen.dart';
import 'package:thestia/services/server/mood_service.dart';
import 'package:thestia/services/storage/datei_speicher.dart';
import 'package:thestia/services/storage/local_storage.dart';
import 'package:thestia/services/storage/secure_storage.dart';

import '../support/fake_supabase_server.dart';
import '../support/l10n_quellen.dart';
import '../support/plugin_mocks.dart';

/// Der Kanal des Teilens (das Plugin gibt es auf dem Testrechner nicht).
const MethodChannel shareKanal = MethodChannel(
  'dev.fluttercommunity.plus/share',
);

/// Ein Fake-Server, der die RPC als "Sitzung abgelaufen" meldet - bis
/// sich der Nutzer neu anmeldet. Genau so stellt man den Fall "Token
/// abgelaufen" dar (M4): die Geräte-Daten bleiben möglich, die
/// Server-Daten brauchen eine frische Anmeldung.
class _FakeMitAblaufSitzung extends FakeSupabaseServer {
  _FakeMitAblaufSitzung({super.userId});

  /// Die Sitzung gilt als abgelaufen (die RPC antwortet 401).
  bool sitzungAbgelaufen = false;

  /// Der Nutzer hat sich mit Passwort neu angemeldet.
  bool neuAngemeldet = false;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final pfad = request.url.path;
    if (sitzungAbgelaufen && !neuAngemeldet && pfad.contains('/rest/v1/rpc/')) {
      return http.StreamedResponse(
        Stream<List<int>>.value(
          utf8.encode('{"code":"PGRST301","message":"JWT expired"}'),
        ),
        401,
        headers: <String, String>{
          'content-type': 'application/json; charset=utf-8',
        },
        request: request,
      );
    }
    if (pfad.contains('/auth/v1/token')) {
      // NUR die echte Anmeldung zählt (Passwort-Grant) - eine stille
      // Token-Aktualisierung wäre der alte Zustand.
      final koerper = request is http.Request ? request.body : '';
      if (koerper.contains('password')) neuAngemeldet = true;
    }
    return super.send(request);
  }
}

/// Der Speicher im RAM.
class _Speicher implements LocalStorage {
  final Map<String, String> _daten = <String, String>{};

  @override
  Future<void> saveString(String key, String value) async =>
      _daten[key] = value;

  @override
  Future<String?> getString(String key) async => _daten[key];

  @override
  Future<void> saveBool(String key, bool value) async =>
      _daten[key] = value.toString();

  @override
  Future<bool?> getBool(String key) async =>
      _daten[key] == null ? null : _daten[key] == 'true';

  @override
  Future<void> remove(String key) async => _daten.remove(key);

  @override
  Future<void> saveInt(String key, int value) async =>
      _daten[key] = value.toString();

  @override
  Future<int?> getInt(String key) async =>
      _daten[key] == null ? null : int.tryParse(_daten[key]!);
}

/// Der sichere Profilspeicher im RAM.
class _Keystore extends SecureProfileStore {
  String? _inhalt;

  @override
  Future<String?> read() async => _inhalt;

  @override
  Future<void> write(String value) async {
    _inhalt = value;
  }

  @override
  Future<void> delete() async {
    _inhalt = null;
  }
}

/// Der Speicherweg als Attrappe: fängt die Export-Datei ab.
class _FakeDateiSpeicher extends DateiSpeicher {
  final List<String> dateien = <String>[];

  @override
  Future<DateiSpeicherErgebnis> sichern({
    required String dateiname,
    required String inhalt,
    required String dialogName,
    String mimeType = 'application/json',
  }) async {
    dateien.add(inhalt);
    return DateiSpeicherErgebnis.gespeichert(name: dateiname);
  }
}

/// Der Stimmungs-Dienst als Attrappe (der echte hängt am Server).
class _FakeMoodService extends MoodService {
  @override
  Future<Mood?> getTodayMood() async => Mood.happy;

  @override
  Future<void> setMood(Mood mood) async {}
}

/// Der Katalog der RPC `export_my_data` (Migration 265): die Struktur
/// der Antwort - Schlüssel = Tabellenname, darunter die eigenen
/// Zeilen, plus der Kopf "meta".
///
/// PRIVATSPHÄRE-PRÜFUNG: Die Zeilen sind hier schon SO, wie die RPC
/// sie liefert: OHNE die Report-Spalten (wer gemeldet hat),
/// OHNE Admin-Kennungen und OHNE die Berechtigungsmittel der Eltern
/// (token_hash, pin_hash). Die App darf diese Angaben auch nicht
/// nachfordern - sie bekommt genau diesen Katalog und übernimmt ihn
/// unverändert.
final Map<String, dynamic> _katalog = <String, dynamic>{
  'profiles': <Map<String, dynamic>>[
    <String, dynamic>{'user_id': 'ich', 'name': 'Lena', 'bio': 'Berge'},
  ],
  'likes': <Map<String, dynamic>>[
    <String, dynamic>{
      'id': 'l-1',
      'user_id': 'ich',
      'liked_user_id': 'p-2',
      'created_at': '2026-12-01T10:00:00Z',
    },
  ],
  'matches': <Map<String, dynamic>>[
    <String, dynamic>{'id': 'm-1', 'user_one_id': 'ich', 'user_two_id': 'p-2'},
  ],
  'user_reports_als_gemeldeter': <Map<String, dynamic>>[
    // OHNE Meldenden und OHNE Freitext - so schickt es die RPC.
    <String, dynamic>{
      'id': 'r-1',
      'report_type': 'spam',
      'status': 'offen',
      'created_at': '2026-12-02T09:00:00Z',
      'rolle': 'gemeldet',
    },
  ],
  'guardian_consents': <Map<String, dynamic>>[
    // OHNE token_hash und pin_hash - die Berechtigungsmittel der
    // Eltern sind keine Daten des Nutzers.
    <String, dynamic>{'id': 'g-1', 'child_user_id': 'ich', 'status': 'erteilt'},
  ],
  'meta': <String, dynamic>{
    'exportiert_am': '2026-12-20T10:00:00Z',
    'kontokennung': 'ich',
    'hinweis':
        'Auskunft nach Art. 15 und Datenübertragbarkeit nach Art. 20 '
        'DSGVO.',
  },
};

/// Die L10n-Schlüssel, die es für den vollständigen Export braucht.
const List<String> _neueKeys = <String>[
  'privacy.exportPartial',
  'privacy.exportSavedPartial',
  'privacy.exportServerBremse',
  'privacy.exportServerWeg',
  'privacy.exportServerNetz',
  'privacy.exportServerSitzung',
  'privacy.exportServerFehler',
  'privacy.exportReauthTitle',
  'privacy.exportReauthBody',
  'privacy.exportReauthOk',
];

void main() {
  late _FakeMitAblaufSitzung server;

  /// Die Datei, die der Teilen-Weg angeboten hat (Pfad + Inhalt).
  final List<String> geteilteInhalte = <String>[];

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await SharedPreferences.getInstance();
    await mockPfadProvider();
    mockKeystore();
    mockZeitzone();

    // DER CLIENT: genau EINMAL initialisiert (ein zweiter Aufruf würde
    // ignoriert). Der Fake-Server fängt jede Anfrage ab - kein Netz.
    server = _FakeMitAblaufSitzung(userId: 'ich');
    await supabase.Supabase.initialize(
      url: 'https://example.supabase.co',
      publishableKey: 'test-key',
      httpClient: server,
      authOptions: const supabase.FlutterAuthClientOptions(
        autoRefreshToken: false,
        persistSession: false,
        detectSessionInUri: false,
      ),
    );
  });

  setUp(() async {
    mockKeystore();
    mockZeitzone();
    server.antwortetMitFehler = false;
    server.wirftNetzfehler = false;
    server.fehlerAntworten.clear();
    server.rpcAufrufe.clear();
    server.pfade.clear();
    server.sitzungAbgelaufen = false;
    server.neuAngemeldet = false;
    server.rpcAntworten['export_my_data'] = _katalog;
    geteilteInhalte.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(shareKanal, null);
    // Jeder Test startet angemeldet - die Ausnahme stellt sich
    // selbst ab.
    await alsNutzerAnmelden(supabase.Supabase.instance.client, 'ich');
  });

  /// Baut den Datenschutz-Screen mit Ersatz-Diensten und liefert den
  /// Speicherweg, der die Export-Datei auffängt.
  ///
  /// Das Profil ist belegt ("Lena") - so sieht man in der Datei, dass
  /// die GERÄTE-Daten wirklich mitkommen.
  Future<_FakeDateiSpeicher> zeigeScreen(WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(390, 3000));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final sicher = _Keystore();
    await sicher.write(
      jsonEncode(
        const UserProfile(id: 'ich', name: 'Lena', bio: 'Berge').toJson(),
      ),
    );
    final dateien = _FakeDateiSpeicher();
    final container = ProviderContainer(
      overrides: <Override>[
        localStorageProvider.overrideWithValue(_Speicher()),
        secureProfileStoreProvider.overrideWithValue(sicher),
        dateiSpeicherProvider.overrideWithValue(dateien),
        moodServiceProvider.overrideWithValue(_FakeMoodService()),
        chatHistoryLocalEnabledProvider.overrideWith((ref) async => false),
      ],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: PrivacyScreen()),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await container.read(profileProvider.notifier).ladeFertig;
    return dateien;
  }

  /// Scrollt bis zum Ziel (die Liste baut nur, was im Bild ist).
  Future<void> scrolleZu(WidgetTester tester, Finder ziel) async {
    for (var i = 0; i < 60 && ziel.evaluate().isEmpty; i++) {
      await tester.timedDrag(
        find.byType(Scrollable).first,
        const Offset(0, -300),
        const Duration(milliseconds: 300),
      );
      await tester.pump(const Duration(milliseconds: 120));
    }
  }

  /// Wartet, bis [bedingung] erfüllt ist - Server-Aufrufe und Dialoge
  /// brauchen im Test echte Zeitpunkte.
  Future<void> warteBis(
    WidgetTester tester,
    bool Function() bedingung, {
    int versuche = 40,
  }) async {
    for (var i = 0; i < versuche && !bedingung(); i++) {
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 60));
      });
      await tester.pump(const Duration(milliseconds: 120));
    }
  }

  /// Räumt eine sichtbare Meldung weg (sonst bleibt ein Timer übrig).
  Future<void> meldungWeg(WidgetTester tester) async {
    await tester.pump(const Duration(seconds: 5));
    await tester.pump();
  }

  /// Tippt "Daten in Dateien speichern" und liefert die Export-Datei.
  Future<Map<String, dynamic>> exportDatei(
    WidgetTester tester,
    _FakeDateiSpeicher dateien,
  ) async {
    final knopf = find.text(L10n.tWithoutContext('privacy.exportSave'));
    await scrolleZu(tester, knopf);
    await tester.ensureVisible(knopf);
    await tester.pump();
    await tester.tap(knopf);
    // SCHUTZFRAGE: "Ohne Passwort" - diese Fälle prüfen die Daten,
    // nicht den Behälter (die Verschlüsselung hat eigene Fälle).
    await warteBis(
      tester,
      () => find
          .text(L10n.tWithoutContext('privacy.exportPlainBtn'))
          .evaluate()
          .isNotEmpty,
    );
    await tester.tap(find.text(L10n.tWithoutContext('privacy.exportPlainBtn')));
    await tester.pump();
    await warteBis(tester, () => dateien.dateien.isNotEmpty);
    // Noch ein paar Bilder: die Erfolgsmeldung baut sich erst im
    // nächsten Frame nach dem Speichern.
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 120));
    }
    expect(dateien.dateien, hasLength(1), reason: 'Der Export muss anfallen.');
    return jsonDecode(dateien.dateien.single) as Map<String, dynamic>;
  }

  /// Beantwortet die Schutzfrage mit "Ohne Passwort" (Klartext-Weg).
  Future<void> schutzOhnePasswort(WidgetTester tester) async {
    await warteBis(
      tester,
      () => find
          .text(L10n.tWithoutContext('privacy.exportPlainBtn'))
          .evaluate()
          .isNotEmpty,
    );
    await tester.tap(find.text(L10n.tWithoutContext('privacy.exportPlainBtn')));
    await tester.pump();
  }

  /// Schiebt den Ersatz für das Teilen darüber und merkt sich den
  /// INHALT der angebotenen Datei (sie wird nach dem Teilen gelöscht).
  void teilenMocken() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(shareKanal, (anfrage) async {
          if (anfrage.method == 'share') {
            final args = (anfrage.arguments as Map?) ?? const {};
            final pfade = (args['paths'] as List?) ?? const [];
            if (pfade.isNotEmpty) {
              geteilteInhalte.add(File('${pfade.first}').readAsStringSync());
            }
            return 'geteilt';
          }
          return null;
        });
  }

  group('Der Export holt die Server-Daten', () {
    testWidgets('enthält die lokalen UND die Server-Daten', (tester) async {
      final dateien = await zeigeScreen(tester);

      final roh = await exportDatei(tester, dateien);

      // DIE GERÄTE-DATEN (unverändert wie bisher): die eigenen
      // Blöcke sind da und gefüllt.
      expect(roh['app'], 'Thestia');
      final profil = roh['profile'] as Map<String, dynamic>;
      expect(profil['name'], 'Lena', reason: 'Die Geräte-Daten kommen mit.');
      expect(roh['settings'], isA<Map<String, dynamic>>());
      expect(roh['preferences'], isA<Map<String, dynamic>>());

      // ... UND DIE SERVER-DATEN: feldgleich mit der RPC-Antwort.
      // Der Map-Vergleich schlägt bei JEDEM abweichenden Feld fehl -
      // "kein Fehler" würde auch bei Unterschieden grün bleiben.
      expect(
        roh['server'],
        _katalog,
        reason:
            'Der Abschnitt "server" muss die RPC-Antwort unverändert '
            'enthalten - Struktur der Antwort (Schlüssel = Tabellenname), '
            'nicht flachgedrückt.',
      );

      // Der Hinweis in der Datei sagt ehrlich, was drin ist.
      final notiz = roh['note'] as String;
      expect(notiz, contains('"server"'));
      expect(notiz, contains('Geräte-Daten'));
      expect(notiz, contains('Meldenden'));
    });

    testWidgets('fordert keine fremden Angaben an (Privatsphäre)', (
      tester,
    ) async {
      final dateien = await zeigeScreen(tester);
      await exportDatei(tester, dateien);

      final aufrufe = server.rpcAufrufe
          .where((a) => a['funktion'] == 'export_my_data')
          .toList();
      expect(aufrufe, hasLength(1), reason: 'Genau EIN Export-Aufruf.');
      expect(
        aufrufe.single.keys,
        <String>{'funktion'},
        reason:
            'Der Aufruf geht OHNE p_user raus: die App holt ausschließlich '
            'das eigene Konto - nie das eines anderen (Migration 265, '
            '"p_user ist nur für service_role").',
      );
      // Und die App fragt nicht nach den Spalten, die die RPC bewusst
      // entfernt (Meldende, Admin-Kennungen, Eltern-Token/PIN).
      final datei = dateien.dateien.single;
      expect(
        datei.contains('reporter_id') || datei.contains('token_hash'),
        isFalse,
        reason:
            'Die Report-Spalten und die Berechtigungsmittel der Eltern '
            'sind fremde Angaben bzw. Geheimnisse - die App darf sie '
            'nicht nachfordern.',
      );
    });

    testWidgets('der Katalog bleibt in seiner Struktur', (tester) async {
      final dateien = await zeigeScreen(tester);
      final roh = await exportDatei(tester, dateien);

      // Listen bleiben Listen, Zeilen bleiben Objekte - kein
      // Flachdrücken.
      final serverBlock = roh['server'] as Map<String, dynamic>;
      expect(serverBlock['profiles'], isA<List<dynamic>>());
      expect(
        (serverBlock['profiles'] as List<dynamic>).single,
        isA<Map<String, dynamic>>(),
      );
      expect(serverBlock.containsKey('meta'), isTrue);
    });
  });

  group('Fehlerwege: der lokale Export bleibt', () {
    testWidgets('429 (Bremse): gemeldet und als Grund in der Datei', (
      tester,
    ) async {
      server.fehlerAntworten['/rest/v1/rpc/export_my_data'] = (
        status: 429,
        body: '{"code":"P0001","message":"rate_limited"}',
      );
      final dateien = await zeigeScreen(tester);
      final roh = await exportDatei(tester, dateien);

      // Der lokale Export bleibt ...
      expect(roh['profile'], isA<Map<String, dynamic>>());
      expect((roh['settings']), isA<Map<String, dynamic>>());
      // ... die Datei trägt den Grund ...
      final serverBlock = roh['server'] as Map<String, dynamic>;
      expect(serverBlock['fehlt'], isNotNull);
      expect(
        serverBlock['fehlt'],
        contains('pro Stunde 5 Exporte'),
        reason:
            'Bei 429 nennt die Datei das Limit als Grund '
            '(5 Exporte pro Stunde).',
      );
      // ... und die Meldung sagt es klar (inkl. Bremse).
      expect(
        find.textContaining(L10n.tWithoutContext('privacy.exportServerBremse')),
        findsOneWidget,
        reason:
            'Die Meldung muss den Grund nennen - hier die Bremse '
            '(5 Exporte pro Stunde und Konto).',
      );
      expect(
        find.textContaining('Datei gespeichert:'),
        findsOneWidget,
        reason: 'Gespeichert wurde die Datei trotzdem.',
      );
      // Bei einer Bremse gibt es keinen Re-Auth-Dialog.
      expect(find.byType(AlertDialog), findsNothing);
      await meldungWeg(tester);
    });

    testWidgets('503 (Server nicht erreichbar): Grund steht in der Datei', (
      tester,
    ) async {
      server.fehlerAntworten['/rest/v1/rpc/export_my_data'] = (
        status: 503,
        body: '{"message":"service unavailable"}',
      );
      final dateien = await zeigeScreen(tester);
      final roh = await exportDatei(tester, dateien);

      final serverBlock = roh['server'] as Map<String, dynamic>;
      expect(
        serverBlock['fehlt'],
        contains('nicht erreichbar'),
        reason: 'Der Grund "Server nicht erreichbar" muss in die Datei.',
      );
      expect(roh['profile'], isA<Map<String, dynamic>>());
      expect(
        find.textContaining(L10n.tWithoutContext('privacy.exportServerWeg')),
        findsOneWidget,
      );
      await meldungWeg(tester);
    });

    testWidgets('Netz weg: der Export geht trotzdem raus', (tester) async {
      final dateien = await zeigeScreen(tester);
      // ERST NACH dem Laden: sonst scheitern auch die Lade-Abrufe
      // (und ihre Wiederholungen im Client) - geprüft werden soll nur
      // der Export-Weg.
      server.wirftNetzfehler = true;
      final roh = await exportDatei(tester, dateien);

      final serverBlock = roh['server'] as Map<String, dynamic>;
      expect(
        serverBlock['fehlt'],
        contains('Verbindung'),
        reason: 'Ohne Netz ist der Grund "keine Verbindung".',
      );
      expect(roh['profile'], isA<Map<String, dynamic>>());
      expect(
        find.textContaining(L10n.tWithoutContext('privacy.exportServerNetz')),
        findsOneWidget,
      );
      await meldungWeg(tester);

      // DIE RESTE: Auch die Lade-Abrufe der Provider haben das Netz
      // vermisst - der Client versucht sie später erneut
      // (Wiederholungs-Timer). Die Testuhr zieht diese Versuche nach,
      // damit am Ende kein Timer mehr offen ist (der Test läuft sonst
      // in den "Timer ist noch offen"-Fehler).
      await tester.pump(const Duration(seconds: 60));
    });

    testWidgets('ohne Sitzung: Grund genannt, KEIN Re-Auth-Dialog', (
      tester,
    ) async {
      // Das Abmelden läuft über echte asynchrone Wege - im Test braucht
      // das einen echten Ereignis-Durchlauf (runAsync).
      await tester.runAsync(
        () => supabase.Supabase.instance.client.auth.signOut(),
      );
      final dateien = await zeigeScreen(tester);
      final roh = await exportDatei(tester, dateien);

      final serverBlock = roh['server'] as Map<String, dynamic>;
      expect(
        serverBlock['fehlt'],
        contains('angemeldet'),
        reason: 'Ohne Sitzung sagt die Datei "nicht angemeldet".',
      );
      expect(roh['profile'], isA<Map<String, dynamic>>());
      expect(
        find.textContaining(
          L10n.tWithoutContext('privacy.exportServerSitzung'),
        ),
        findsOneWidget,
      );
      // Ohne bekannte Kontoadresse gibt es nichts neu anzumelden -
      // und die App fragt auch gar nicht erst den Server.
      expect(find.byType(AlertDialog), findsNothing);
      expect(
        server.rpcAufrufe.any((a) => a['funktion'] == 'export_my_data'),
        isFalse,
        reason: 'Ohne Sitzung geht kein Export-Aufruf raus.',
      );
      await meldungWeg(tester);
    });
  });

  group('Der Re-Auth-Weg bei abgelaufener Sitzung', () {
    testWidgets('Passwort, frische Anmeldung, dann sind die Daten dabei', (
      tester,
    ) async {
      server.sitzungAbgelaufen = true;
      final dateien = await zeigeScreen(tester);

      final knopf = find.text(L10n.tWithoutContext('privacy.exportSave'));
      await scrolleZu(tester, knopf);
      await tester.ensureVisible(knopf);
      await tester.pump();
      await tester.tap(knopf);

      // DER DIALOG: das Muster der Konto-Löschung - die frische
      // Anmeldung ist der serverseitige Beweis (Security-Audit M-6).
      await warteBis(
        tester,
        () => find
            .text(L10n.tWithoutContext('privacy.exportReauthTitle'))
            .evaluate()
            .isNotEmpty,
      );
      expect(
        find.text(L10n.tWithoutContext('privacy.exportReauthTitle')),
        findsOneWidget,
        reason: 'Der Re-Auth-Dialog muss erscheinen.',
      );
      expect(
        find.text(L10n.tWithoutContext('privacy.exportReauthBody')),
        findsOneWidget,
      );
      await tester.enterText(find.byType(TextField), 'sicheres-passwort');
      await tester.pump();
      await tester.tap(
        find.text(L10n.tWithoutContext('privacy.exportReauthOk')),
      );
      // SCHUTZFRAGE: "Ohne Passwort" - dann wird gespeichert.
      await schutzOhnePasswort(tester);
      await warteBis(tester, () => dateien.dateien.isNotEmpty);
      // Noch ein paar Bilder: die Meldung baut sich erst im nächsten
      // Frame nach dem Speichern.
      for (var i = 0; i < 4; i++) {
        await tester.pump(const Duration(milliseconds: 120));
      }

      // DER BEWEIS: angemeldet wurde wirklich (Passwort-Grant) ...
      expect(server.neuAngemeldet, isTrue);
      // ... und die Datei enthält JETZT die Server-Daten.
      final roh = jsonDecode(dateien.dateien.single) as Map<String, dynamic>;
      expect(
        roh['server'],
        _katalog,
        reason:
            'Nach der frischen Anmeldung muss der Export die '
            'Server-Daten mitbringen.',
      );
      // Die Meldung ist die normale Erfolgsmeldung (mit Dateiname).
      expect(
        find.textContaining('Datei gespeichert:'),
        findsOneWidget,
        reason: 'Der Erfolg wird gemeldet - die Daten sind vollständig.',
      );
      await meldungWeg(tester);
    });

    testWidgets('Abbrechen ist kein Stillstand: die Datei entsteht', (
      tester,
    ) async {
      server.sitzungAbgelaufen = true;
      final dateien = await zeigeScreen(tester);

      final knopf = find.text(L10n.tWithoutContext('privacy.exportSave'));
      await scrolleZu(tester, knopf);
      await tester.ensureVisible(knopf);
      await tester.pump();
      await tester.tap(knopf);
      await warteBis(
        tester,
        () => find
            .text(L10n.tWithoutContext('privacy.exportReauthTitle'))
            .evaluate()
            .isNotEmpty,
      );

      await tester.tap(find.text(L10n.tWithoutContext('common.cancel')));
      // SCHUTZFRAGE: "Ohne Passwort" - dann entsteht die Datei.
      await schutzOhnePasswort(tester);
      await warteBis(tester, () => dateien.dateien.isNotEmpty);
      // Noch ein paar Bilder: die Meldung baut sich erst im nächsten
      // Frame nach dem Speichern.
      for (var i = 0; i < 4; i++) {
        await tester.pump(const Duration(milliseconds: 120));
      }

      final roh = jsonDecode(dateien.dateien.single) as Map<String, dynamic>;
      expect(roh['profile'], isA<Map<String, dynamic>>());
      final serverBlock = roh['server'] as Map<String, dynamic>;
      expect(
        serverBlock['fehlt'],
        contains('Sitzung'),
        reason:
            'Die Datei sagt ehrlich, warum die Server-Daten fehlen - '
            'die Geräte-Daten sind vollständig.',
      );
      expect(server.neuAngemeldet, isFalse);
      expect(
        find.textContaining(
          L10n.tWithoutContext('privacy.exportServerSitzung'),
        ),
        findsOneWidget,
      );
      await meldungWeg(tester);
    });

    testWidgets('auch der Teilen-Weg meldet den Grund', (tester) async {
      teilenMocken();
      server.fehlerAntworten['/rest/v1/rpc/export_my_data'] = (
        status: 429,
        body: '{"code":"P0001","message":"rate_limited"}',
      );
      await zeigeScreen(tester);

      final knopf = find.text(L10n.tWithoutContext('privacy.export'));
      await scrolleZu(tester, knopf);
      await tester.ensureVisible(knopf);
      await tester.pump();
      await tester.tap(knopf);
      // SCHUTZFRAGE: "Ohne Passwort" weiter (gleicher Weg wie überall).
      await warteBis(
        tester,
        () => find
            .text(L10n.tWithoutContext('privacy.exportPlainBtn'))
            .evaluate()
            .isNotEmpty,
      );
      await tester.tap(
        find.text(L10n.tWithoutContext('privacy.exportPlainBtn')),
      );
      await tester.pump();
      // Die Meldung erscheint als LETZTES (nach dem Teilen) - auf sie
      // wird gewartet, damit auch die Datei feststeht.
      await warteBis(
        tester,
        () => find
            .textContaining(L10n.tWithoutContext('privacy.exportServerBremse'))
            .evaluate()
            .isNotEmpty,
      );

      // Die geteilte Datei enthält die Geräte-Daten und den Grund ...
      expect(geteilteInhalte, hasLength(1), reason: 'Es wurde geteilt.');
      final roh = jsonDecode(geteilteInhalte.single) as Map<String, dynamic>;
      expect(roh['profile'], isA<Map<String, dynamic>>());
      final serverBlock = roh['server'] as Map<String, dynamic>;
      expect(serverBlock['fehlt'], contains('pro Stunde 5 Exporte'));
      // ... und die Meldung nennt den Grund (M4).
      expect(
        find.textContaining(L10n.tWithoutContext('privacy.exportServerBremse')),
        findsOneWidget,
      );
      await meldungWeg(tester);
    });
  });

  group('Die Texte (Deutsch und Englisch)', () {
    test('alle neuen Schlüssel stehen in BEIDEN Sprachen', () {
      final quelle = File('lib/l10n/strings/datenschutz.dart')
          .readAsStringSync();
      final teile = quelle.split("'en':");
      expect(teile, hasLength(2), reason: 'Es gibt genau einen EN-Block.');
      for (final key in _neueKeys) {
        expect(
          teile.first.contains("'$key':"),
          isTrue,
          reason: 'Der Key $key fehlt auf Deutsch.',
        );
        expect(
          teile.last.contains("'$key':"),
          isTrue,
          reason: 'Der Key $key fehlt auf Englisch.',
        );
      }
    });

    test('die Beschreibungen nennen ehrlich Gerät UND Server', () {
      for (final key in const <String>[
        'privacy.exportSub',
        'privacy.exportSaveSub',
        'privacy.dataWaysInfo',
      ]) {
        final text = L10n.tWithoutContext(key);
        expect(text, contains('Gerät'), reason: '$key nennt die Geräte.');
        expect(
          text,
          contains('Server'),
          reason:
              '$key muss nennen, dass die Server-Daten dabei sind - der '
              'Export bringt jetzt ALLE Daten.',
        );
      }
      // Die Transparenz-Seite nennt beide Teile ebenfalls.
      expect(
        L10n.tWithoutContext('trans.rechteExport'),
        contains('Server-Daten'),
      );
    });

    test('die englische Fassung ist genauso ehrlich', () {
      final en = liesL10nQuellenEn();
      expect(en, contains('device data'));
      expect(en, contains('server data'));
      expect(
        en,
        contains('could not be fetched'),
        reason: 'Auch der Fehlerweg ist auf Englisch beschrieben.',
      );
    });
  });
}
