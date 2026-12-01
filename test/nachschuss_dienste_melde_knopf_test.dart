// Der Melde-Knopf, sein Dialog und die beiden Listen des Meldewesens.
//
// ANLASS (01.12.2026): Die Coverage-Messung zeigte für
// lib/services/profile/report_service.dart noch offene Zeilen: der
// Knopf [ReportUserButton] war nie eingebaut worden (Zeilen 489-507),
// im Dialog lief der Zweig "das Profil hat keinen Namen" (Zeile 450)
// und der Zweig "der Nutzer hat eine Beschreibung getippt" (Zeile 461)
// nicht, und die beiden RPC-Listen kamen ohne Zeilen aus dem Server
// (Zeilen 112, 124).
//
// DER GRUND: Das Melden ist der EINZIGE Weg, mit dem Inhalte den
// verschlüsselten Chat erreichen - und der Server braucht einen Namen
// fürs Protokoll. Tipppt der Nutzer nichts ein, soll die Meldung
// trotzdem mit der internen ID versehen ankommen (kein leerer Name);
// tipppt er etwas, soll genau dieser Text mitgehen.
//
// DER WEG: Der Dialog läuft als Widget-Test mit drei Ersatzwerten
// (Speicher, Profil ohne Namen, Melde-Dienst mit Aufzeichnung) - so
// lässt sich nachweisen, WAS der Dienst bekommen hat. Die Listen
// antwortet der [FakeSupabaseServer] über `rpcAntworten`.
//
// WAS HIER GEPRÜFT WIRD:
//   * der Knopf zeigt das Fahnen-Symbol und öffnet den Dialog,
//   * nach der Auswahl steht die Bestätigung - und der Dienst bekommt
//     die interne ID als Meldernamen sowie die getippte Beschreibung,
//   * eine leere Beschreibung wird als null weitergereicht,
//   * `list_my_reports` und `list_blocked_users` liefern gelesene
//     Einträge (und die RPCs gehen raus).
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as supabase;

import 'package:thestia/l10n/app_strings.dart';
import 'package:thestia/models/chat/message.dart';
import 'package:thestia/models/verification/report_models.dart';
import 'package:thestia/providers/profile/profile_provider.dart';
import 'package:thestia/services/profile/report_service.dart';
import 'package:thestia/services/storage/local_storage.dart';
import 'package:thestia/utils/common/constants.dart';

import 'support/fake_supabase_server.dart';
import 'support/plugin_mocks.dart';
import 'support/router_harness.dart';

/// Der Melde-Dienst im Test: er nimmt die Anfrage auf, statt sie an den
/// Server zu schicken - der Dialog ist hier der Prüfstein, nicht die
/// Übermittlung.
class _MeldeDienst extends ReportService {
  /// Die aufgenommenen Anfragen (damit der Test sieht, was ankam).
  final List<Map<String, dynamic>> aufrufe = <Map<String, dynamic>>[];

  /// Was das Ergebnis melden soll.
  bool angenommen = true;

  @override
  Future<ReportSubmission> createReport({
    required String reporterId,
    required String reporterUserName,
    required String reportedUserId,
    required String reportedUserName,
    required ReportType type,
    String? description,
    List<Message>? messages,
  }) async {
    aufrufe.add(<String, dynamic>{
      'reporterId': reporterId,
      'reporterUserName': reporterUserName,
      'reportedUserId': reportedUserId,
      'reportedUserName': reportedUserName,
      'type': type,
      'description': description,
      'nachrichten': messages?.length ?? 0,
    });
    return ReportSubmission(
      report: UserReport(
        id: 'meldung-1',
        reporterId: reporterId,
        reportedUserId: reportedUserId,
        type: type,
        description: description,
        createdAt: DateTime.now(),
      ),
      serverAccepted: angenommen,
    );
  }
}

void main() {
  late FakeSupabaseServer server;
  final _MeldeDienst meldeDienst = _MeldeDienst();

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await SharedPreferences.getInstance();
    await mockPfadProvider();
    mockKeystore();
    mockZeitzone();
    server = FakeSupabaseServer(userId: 'ich');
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

  setUp(() {
    meldeDienst.aufrufe.clear();
    meldeDienst.angenommen = true;
    server.rpcAntworten.clear();
    server.rpcAufrufe.clear();
    server.rpcFehler.clear();
    server.antwortetMitFehler = false;
  });

  group('Die Listen des Meldewesens', () {
    late ReportService dienst;

    setUp(() => dienst = ReportService());

    test('die eigenen Meldungen kommen als gelesene Einträge', () async {
      server.rpcAntworten['list_my_reports'] = <Map<String, dynamic>>[
        <String, dynamic>{
          'id': 'meldung-1',
          'reportType': 'spam',
          'status': 'pending',
          'createdAt': '2026-11-01T10:00:00Z',
        },
      ];

      final liste = await dienst.listMyReports();

      expect(
        liste.single.id,
        'meldung-1',
        reason:
            'Die Liste trägt die Meldung, die der Nutzer gemacht hat - '
            'ohne sie wüsste er nicht, ob sein Bericht ankommt.',
      );
      expect(liste.single.reportType, 'spam');
      expect(liste.single.statusLabel, 'Wird geprüft');
      expect(
        server.rpcAufrufe.map((a) => a['funktion']),
        contains('list_my_reports'),
        reason: 'Die Abfrage geht als RPC raus - nicht als eigene Tabelle.',
      );
    });

    test('eine leere Serverantwort ergibt eine leere Liste', () async {
      server.rpcAntworten['list_my_reports'] = <Map<String, dynamic>>[];

      expect(await dienst.listMyReports(), isEmpty);
    });

    test('eine Antwort ohne Zeilen wird zur leeren Liste', () async {
      // OHNE EINTRAG: Der Server kennt die Funktion nicht und liefert
      // null - das darf keine Zeile werfen.
      expect(await dienst.listMyReports(), isEmpty);
    });

    test('die blockierten Nutzer kommen vom Server', () async {
      server.rpcAntworten['list_blocked_users'] = <Map<String, dynamic>>[
        <String, dynamic>{'blockedUserId': 'nutzer-1', 'name': 'Mara'},
      ];

      final liste = await dienst.listBlockedUsers();

      expect(liste.single.blockedUserId, 'nutzer-1');
      expect(
        liste.single.name,
        'Mara',
        reason:
            'Die Blockierliste soll den Namen zeigen, unter dem die Person '
            'bekannt ist - sonst erkennt niemand, wen er blockiert hat.',
      );
      expect(
        server.rpcAufrufe.map((a) => a['funktion']),
        contains('list_blocked_users'),
      );
    });

    test('eine leere Blockierliste ist ebenfalls leer', () async {
      server.rpcAntworten['list_blocked_users'] = <Map<String, dynamic>>[];

      expect(await dienst.listBlockedUsers(), isEmpty);
    });

    test('eine Antwort ohne Zeilen wird zur leeren Liste', () async {
      // OHNE EINTRAG: Der Server kennt die Funktion nicht und liefert
      // null - das darf keine Zeile werfen (sonst bliebe die Liste
      // leer, aber der Bildschirm würde abstürzen).
      expect(await dienst.listBlockedUsers(), isEmpty);
    });
  });

  group('Der Melde-Knopf', () {
    /// Baut die Seite mit dem Knopf und öffnet den Dialog.
    Future<void> oeffneDialog(WidgetTester tester) async {
      await tester.binding.setSurfaceSize(const Size(390, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      // DIE WERTE ALS LAUFZEIT-VARIABLEN: Ein const-Aufruf würde der
      // Konstruktion einen Compile-Zeitpunkt geben - der Test will den
      // echten Weg abdecken, den die App geht (Konstruktor und Aufbau
      // des Knopfs zur Laufzeit).
      final meldeZielId = 'die-andere';
      final meldeZielName = 'Mara';

      await tester.pumpWidget(
        ProviderScope(
          overrides: <Override>[
            localStorageProvider.overrideWithValue(TestSpeicher()),
            profileProvider.overrideWith((ref) => TestProfil()),
            reportServiceProvider.overrideWithValue(meldeDienst),
          ],
          child: MaterialApp(
            theme: ThemeData(useMaterial3: true),
            home: Scaffold(
              body: ReportUserButton(
                reportedUserId: meldeZielId,
                reportedUserName: meldeZielName,
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      await tester.tap(find.byIcon(Icons.flag_outlined));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
    }

    /// Wählt den ersten Grund, trägt [beschreibung] ein und sendet.
    Future<void> sende(
      WidgetTester tester, {
      required String beschreibung,
    }) async {
      final grund = find.byType(RadioListTile<ReportType>).first;
      await tester.ensureVisible(grund);
      await tester.pump();
      await tester.tap(grund);
      await tester.pump();

      final feld = find.byType(TextField);
      await tester.ensureVisible(feld);
      await tester.pump();
      await tester.enterText(feld, beschreibung);
      await tester.pump();

      final senden = find.widgetWithText(
        FilledButton,
        L10n.tWithoutContext('bug.send'),
      );
      await tester.ensureVisible(senden);
      await tester.pump();
      await tester.tap(senden);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
    }

    testWidgets('der Knopf öffnet den Dialog', (tester) async {
      await oeffneDialog(tester);

      expect(tester.takeException(), isNull);
      expect(
        find.byType(AlertDialog),
        findsOneWidget,
        reason:
            'Der Knopf muss den Dialog öffnen - ohne ihn gibt es für den '
            'Nutzer keinen Weg, jemanden zu melden.',
      );
      expect(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.textContaining('Mara'),
        ),
        findsWidgets,
        reason: 'Der Dialog nennt, WEN man meldet.',
      );
    });

    testWidgets('die Beschreibung und der Meldename kommen beim Dienst an', (
      tester,
    ) async {
      await oeffneDialog(tester);
      await sende(tester, beschreibung: 'Beleidigung im Chat');

      expect(
        meldeDienst.aufrufe,
        hasLength(1),
        reason: 'Der Dialog schickt genau EINE Meldung ab.',
      );
      final aufruf = meldeDienst.aufrufe.single;
      expect(
        aufruf['description'],
        'Beleidigung im Chat',
        reason:
            'Was der Nutzer tippt, geht mit - leer wäre die Meldung für '
            'das Team ohne Kontext.',
      );
      expect(
        aufruf['reporterUserName'],
        AppConstants.currentUserId,
        reason:
            'Das Profil im Test hat keinen Namen - dann muss die interne '
            'ID herhalten, damit die Meldung einen Absender hat.',
      );
      expect(
        aufruf['reportedUserName'],
        'Mara',
        reason: 'Der Gemeldete bleibt beim Namen, den der Dialog zeigt.',
      );
      expect(
        find.text(L10n.tWithoutContext('report.sendDone')),
        findsOneWidget,
        reason: 'Nach dem Senden sieht der Nutzer die Bestätigung.',
      );
    });

    testWidgets('eine leere Beschreibung wird als keine weitergereicht', (
      tester,
    ) async {
      await oeffneDialog(tester);
      await sende(tester, beschreibung: '   ');

      expect(
        meldeDienst.aufrufe.single['description'],
        isNull,
        reason:
            'Nichts getippt heißt auch nichts mitschicken - der Server '
            'soll keinen Leerzeichen-Eintrag anlegen.',
      );
    });

    testWidgets('ohne Grund bleibt der Knopf inaktiv', (tester) async {
      await oeffneDialog(tester);

      final senden = tester.widget<FilledButton>(
        find.widgetWithText(FilledButton, L10n.tWithoutContext('bug.send')),
      );

      expect(
        senden.onPressed,
        isNull,
        reason:
            'Ohne Grund kann die Meldung nicht bewertet werden - der '
            'Knopf darf dann nicht senden.',
      );
      expect(meldeDienst.aufrufe, isEmpty);
    });

    testWidgets('die Meldung wird auch abgelehnt, wenn der Server schweigt', (
      tester,
    ) async {
      meldeDienst.angenommen = false;
      await oeffneDialog(tester);
      await sende(tester, beschreibung: 'Etwas Unangemessenes');

      expect(
        find.text(L10n.tWithoutContext('report.sendNotDelivered')),
        findsOneWidget,
        reason:
            'Kommt die Meldung nicht an, darf die App nicht "gesendet" '
            'zeigen - eine Meldung, die nicht ankommt, ist keine Meldung.',
      );
    });
  });
}
