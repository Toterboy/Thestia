// Die Knöpfe und Fehlerpfade des Bild-Melde-Dialogs.
//
// ANLASS (01.12.2026): Die Coverage-Messung zeigte für
// lib/services/profile/image_report_service.dart die ABSCHLÜSSE des
// Dialogs offen: kein Test hatte je auf "OK", "Fertig" oder
// "Weiterleiten" getippt (Zeilen 545, 579, 615, 650), der Fall eines
// abgelehnten Report-Eintrags war nicht abgefangen (Zeilen 485, 487),
// die Eskalation bei fehlendem Bild war offen (Zeilen 151-153) und der
// Fehlerpfad der weitergeleiteten Meldung ebenso (Zeilen 658-662).
//
// DER GRUND: Ein Dialog, den man nicht schließen kann, sperrt den
// Chat-Screen; ein Eskalationsfehlgeschlag, das still bleibt, lässt den
// Nutzer glauben, sein Bild sei weitergeleitet worden. Und wenn die
// Meldung beim Support nicht ankommt, muss die App das sagen (Security-
// Audit 22.10.2026) - nicht nur stumm protokollieren.
//
// DER WEG: Widget-Test mit Ersatz-Diensten (Muster aus
// test/profile/image_report_test.dart): der Bild-Melde-Dienst liefert
// das KI-Ergebnis selbst vor und kann gezielt scheitern, der
// Report-Dienst meldet, ob der Server angenommen hat. Die lokale
// Bildprüfung wird über [ImageSafetyService.classifyOverride] abgekürzt,
// damit das Modell nicht läuft.
//
// WAS HIER GEPRÜFT WIRD:
//   * ein Data-URL ohne Bild-Bytes sagt dem Nutzer, dass nichts da ist,
//   * "OK" schließt den Bestätigungs- und den Fehlerdialog,
//   * "Fertig" bricht die Eskalation ab - es geht NUR eine Meldung raus,
//   * "OK" schließt die Weiterleitungs-Bestätigung,
//   * eine fehlgeschlagene Eskalation zeigt den Hinweis,
//   * ein vom Server abgelehnter Report-Eintrag wird protokolliert.
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as supabase;

import 'package:thestia/l10n/app_strings.dart';
import 'package:thestia/models/chat/message.dart';
import 'package:thestia/models/verification/report_models.dart';
import 'package:thestia/providers/profile/profile_provider.dart';
import 'package:thestia/services/profile/image_report_service.dart';
import 'package:thestia/services/profile/image_safety_service.dart';
import 'package:thestia/services/profile/report_service.dart';
import 'package:thestia/services/storage/local_storage.dart';

import 'support/fake_supabase_server.dart';
import 'support/plugin_mocks.dart';
import 'support/router_harness.dart';

/// Das gemeldete Bild als Data-URL - hier BEWUSST ohne Bytes, weil der
/// String nach dem Komma leer bleibt (der Fall "die URL trägt nichts").
const String _leereDataUrl = 'data:image/png;base64,';

/// Das gemeldete Bild (ein winziges PNG als Data-URL).
const String _bildDataUrl =
    'data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==';

/// Der Bild-Melde-Dienst im Test: das KI-Ergebnis kommt aus der
/// Vorgabe des Tests, nicht vom Server.
class _BildMeldeDienst extends ImageReportService {
  /// Das Ergebnis, das der Dienst liefert.
  ImageReportOutcome ergebnis = const ImageReportOutcome(
    aiAvailable: true,
    aiAgrees: true,
    score: 0.9,
    operatorNotified: true,
  );

  /// Wirft der Dienst jeden Aufruf?
  bool wirftFehler = false;

  /// Wirft der Dienst NUR die Eskalation (der zweite Aufruf)?
  bool eskalationSchlaegtFehl = false;

  /// Die Aufrufe (damit der Test sieht, was rausgegangen wäre).
  final List<Map<String, dynamic>> aufrufe = <Map<String, dynamic>>[];

  @override
  Future<ImageReportOutcome> reportChatImage({
    required String imageBase64,
    required String reportedUserId,
    required String reason,
    String details = '',
    bool escalate = false,
    List<String> contextMessages = const [],
    double? localScore,
  }) async {
    if (wirftFehler) {
      throw StateError('Meldung fehlgeschlagen (Status 500).');
    }
    if (escalate && eskalationSchlaegtFehl) {
      throw StateError('Weiterleitung fehlgeschlagen (Status 500).');
    }
    aufrufe.add(<String, dynamic>{
      'imageBase64': imageBase64,
      'reason': reason,
      'escalate': escalate,
    });
    return ergebnis;
  }
}

/// Der Report-Dienst im Test: er meldet, ob der Server angenommen hat.
class _MeldeDienst extends ReportService {
  /// Was das Ergebnis melden soll.
  bool angenommen = true;

  int anzahl = 0;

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
    anzahl++;
    return ReportSubmission(
      report: UserReport(
        id: 'meldung-$anzahl',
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

/// Der Knopf, der den Melde-Dialog öffnet (derselbe Aufbau wie in
/// test/profile/image_report_test.dart - der Dialog braucht einen
/// [WidgetRef] und der kommt nur aus einem Consumer-Widget).
class _MeldeKnopf extends ConsumerWidget {
  const _MeldeKnopf({required this.nachricht});

  final Message nachricht;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Scaffold(
      body: Builder(
        builder: (ctx) => TextButton(
          onPressed: () => showImageReportDialog(
            context: ctx,
            ref: ref,
            message: nachricht,
            reportedUserId: 'die-andere',
            reportedUserName: 'Jemand',
          ),
          child: const Text('MELDEN'),
        ),
      ),
    );
  }
}

void main() {
  final _BildMeldeDienst bildDienst = _BildMeldeDienst();
  final _MeldeDienst meldeDienst = _MeldeDienst();

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await SharedPreferences.getInstance();
    await mockPfadProvider();
    mockKeystore();
    mockZeitzone();
    final server = FakeSupabaseServer(userId: 'ich');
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
    await alsNutzerAnmelden(supabase.Supabase.instance.client, 'ich');
  });

  setUp(() {
    bildDienst.aufrufe.clear();
    bildDienst.wirftFehler = false;
    bildDienst.eskalationSchlaegtFehl = false;
    bildDienst.ergebnis = const ImageReportOutcome(
      aiAvailable: true,
      aiAgrees: true,
      score: 0.9,
      operatorNotified: true,
    );
    meldeDienst.anzahl = 0;
    meldeDienst.angenommen = true;
    // DIE LOKALE PRÜFUNG: Ohne das läuft das echte Modell (das dauert
    // Sekunden). Der Test gibt den Befund selbst vor.
    ImageSafetyService.classifyOverride = (bytes) =>
        const ImageSafetyResult(nsfl: 0.0, nsfw: 0.0, sfw: 1.0);
  });

  tearDown(() {
    ImageSafetyService.classifyOverride = null;
  });

  /// Baut die Seite mit dem Melde-Knopf.
  Future<void> zeigeMeldeKnopf(
    WidgetTester tester, {
    required Message nachricht,
  }) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(
      ProviderScope(
        overrides: <Override>[
          localStorageProvider.overrideWithValue(TestSpeicher()),
          profileProvider.overrideWith((ref) => TestProfil()),
          reportServiceProvider.overrideWithValue(meldeDienst),
          imageReportServiceProvider.overrideWithValue(bildDienst),
        ],
        child: MaterialApp(
          theme: ThemeData(useMaterial3: true),
          home: _MeldeKnopf(nachricht: nachricht),
        ),
      ),
    );
    await tester.pump();
  }

  /// Die Nachricht mit dem Bild (Standard: echte Data-URL).
  Message bildNachricht({String? mediaUrl}) => Message(
    id: 'm1',
    senderId: 'die-andere',
    receiverId: 'ich',
    type: MessageType.image,
    mediaUrl: mediaUrl ?? _bildDataUrl,
    timestamp: DateTime.now(),
  );

  /// Öffnet den Dialog und wählt den Grund "Unangemessene Inhalte".
  Future<void> oeffneUndSende(WidgetTester tester) async {
    await tester.tap(find.text('MELDEN'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    final grund = find.text(
      L10n.tWithoutContext('report.type.inappropriateContent'),
    );
    await tester.ensureVisible(grund);
    await tester.pump();
    await tester.tap(grund);
    await tester.pump();
    await tester.tap(
      find.widgetWithText(
        FilledButton,
        L10n.tWithoutContext('report.sendReport'),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
  }

  group('Die Abschlüsse des Dialogs', () {
    testWidgets('eine Data-URL ohne Bild-Bytes sagt, dass nichts da ist', (
      tester,
    ) async {
      await zeigeMeldeKnopf(
        tester,
        nachricht: bildNachricht(mediaUrl: _leereDataUrl),
      );

      await tester.tap(find.text('MELDEN'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(tester.takeException(), isNull);
      expect(
        find.text(L10n.tWithoutContext('report.imageUnavailable')),
        findsOneWidget,
        reason:
            'Die URL trägt keine Bytes - der Nutzer muss das erfahren, '
            'sonst denkt er, er habe gemeldet.',
      );
      expect(
        find.byType(AlertDialog),
        findsNothing,
        reason: 'Ohne Bild gibt es nichts zu melden - kein Dialog.',
      );
    });

    testWidgets('das OK schließt die Bestätigung der KI', (tester) async {
      await zeigeMeldeKnopf(tester, nachricht: bildNachricht());
      await oeffneUndSende(tester);

      expect(
        find.text(L10n.tWithoutContext('report.confirmed')),
        findsOneWidget,
      );

      await tester.tap(
        find.widgetWithText(FilledButton, L10n.tWithoutContext('common.ok')),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(
        find.byType(AlertDialog),
        findsNothing,
        reason:
            'Nach der Bestätigung kehrt der Nutzer in den Chat zurück - '
            'ein Dialog, der kleben bleibt, sperrt die Unterhaltung.',
      );
    });

    testWidgets('das OK schließt den Fehlerdialog', (tester) async {
      bildDienst.wirftFehler = true;
      await zeigeMeldeKnopf(tester, nachricht: bildNachricht());
      await oeffneUndSende(tester);

      expect(
        find.text(L10n.tWithoutContext('report.failedTitle')),
        findsOneWidget,
      );

      await tester.tap(
        find.widgetWithText(TextButton, L10n.tWithoutContext('common.ok')),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(
        find.byType(AlertDialog),
        findsNothing,
        reason:
            'Auch nach einem Fehlschlag muss der Weg frei werden - der '
            'Nutzer hat die Meldung gesehen.',
      );
    });

    testWidgets('Fertig bricht die Eskalation ab', (tester) async {
      // DIE KI SIEHT ES ANDERS: Der Nutzer entscheidet sich gegen die
      // Weiterleitung - es darf NUR eine Meldung raus.
      bildDienst.ergebnis = const ImageReportOutcome(
        aiAvailable: true,
        aiAgrees: false,
        score: 0.05,
        operatorNotified: false,
      );
      await zeigeMeldeKnopf(tester, nachricht: bildNachricht());
      await oeffneUndSende(tester);

      expect(
        find.text(L10n.tWithoutContext('report.aiResult')),
        findsOneWidget,
      );

      await tester.tap(
        find.widgetWithText(TextButton, L10n.tWithoutContext('common.done')),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(
        find.byType(AlertDialog),
        findsNothing,
        reason: 'Der Nutzer ist fertig - der Dialog schließt.',
      );
      expect(
        bildDienst.aufrufe,
        hasLength(1),
        reason:
            'Ohne Weiterleitung geht NUR die erste Meldung raus - eine '
            'zweite hätte die KI-Bewertung doppelt an das Team gegeben.',
      );
      expect(
        find.text(L10n.tWithoutContext('report.forwardedTitle')),
        findsNothing,
        reason: 'Es wurde nichts weitergeleitet, also darf nichts so aussehen.',
      );
    });

    testWidgets('das OK schließt die Weiterleitungs-Bestätigung', (
      tester,
    ) async {
      bildDienst.ergebnis = const ImageReportOutcome(
        aiAvailable: true,
        aiAgrees: false,
        score: 0.05,
        operatorNotified: false,
      );
      await zeigeMeldeKnopf(tester, nachricht: bildNachricht());
      await oeffneUndSende(tester);

      await tester.tap(
        find.widgetWithText(
          FilledButton,
          L10n.tWithoutContext('report.forwardBtn'),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(
        find.text(L10n.tWithoutContext('report.forwardedTitle')),
        findsOneWidget,
        reason: 'Die Weiterleitung wird bestätigt.',
      );
      expect(bildDienst.aufrufe, hasLength(2));
      expect(bildDienst.aufrufe.last['escalate'], isTrue);

      await tester.tap(
        find.widgetWithText(FilledButton, L10n.tWithoutContext('common.ok')),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(
        find.byType(AlertDialog),
        findsNothing,
        reason: 'Auch diese Bestätigung muss wegklickbar sein.',
      );
    });
  });

  group('Die Fehlerpfade', () {
    testWidgets('eine fehlgeschlagene Eskalation zeigt den Hinweis', (
      tester,
    ) async {
      bildDienst.ergebnis = const ImageReportOutcome(
        aiAvailable: true,
        aiAgrees: false,
        score: 0.05,
        operatorNotified: false,
      );
      bildDienst.eskalationSchlaegtFehl = true;
      await zeigeMeldeKnopf(tester, nachricht: bildNachricht());
      await oeffneUndSende(tester);

      await tester.tap(
        find.widgetWithText(
          FilledButton,
          L10n.tWithoutContext('report.forwardBtn'),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump(const Duration(milliseconds: 300));

      expect(tester.takeException(), isNull);
      expect(
        find.text(L10n.tWithoutContext('report.forwardFailed')),
        findsOneWidget,
        reason:
            'Die Weiterleitung ist fehlgeschlagen - der Nutzer muss das '
            'sehen, sonst glaubt er, sein Widerspruch sei beim Team.',
      );
      expect(
        find.text(L10n.tWithoutContext('report.forwardedTitle')),
        findsNothing,
        reason: 'Ohne Erfolg gibt es auch keine Erfolgs-Bestätigung.',
      );
    });

    testWidgets('ein abgelehnter Report-Eintrag wird protokolliert', (
      tester,
    ) async {
      meldeDienst.angenommen = false;
      final zeilen = <String>[];
      final vorher = debugPrint;
      debugPrint = (nachricht, {wrapWidth}) {
        if (nachricht != null) zeilen.add(nachricht);
      };
      try {
        await zeigeMeldeKnopf(tester, nachricht: bildNachricht());
        await oeffneUndSende(tester);
      } finally {
        debugPrint = vorher;
      }

      expect(
        meldeDienst.anzahl,
        1,
        reason: 'Der klassische Report-Eintrag wurde erzeugt.',
      );
      expect(
        zeilen.join('\n'),
        contains('Meldung nicht beim Support angekommen'),
        reason:
            'Der abgelehnte Eintrag darf nicht stillschweigend verbucht '
            'werden - das Protokoll ist die Spur dafür.',
      );
    });
  });
}
