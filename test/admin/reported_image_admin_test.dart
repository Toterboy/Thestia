// Das gemeldete Bild in der Foto-Moderation (Nutzerwunsch 17.12.2026).
//
// DER WEG: Die NSFW-Prüfung gemeldeter Bilder erfolgt LOKAL beim
// Betreiber - der Cloud-Scan (HuggingFace) ist entfallen. Dafür muss
// der Admin das Bild SEHEN können und die On-Device-KI seines Geräts
// darauf anstoßen können. Beides läuft über diese Zeile:
//
//   * das Bild kommt über die Edge Function `admin-reported-image`
//     (JWT + is_admin-Check, service_role) - der Bucket ist ohne
//     Client-Policy gesperrt, es gibt also KEINEN Storage-Zugriff,
//   * der "KI-Prüf"-Knopf stößt ImageSafetyService.classifyImage an
//     (On-Device-Modell) und zeigt "unangemessen: ja/nein (Score)".
//
// DER SERVER: wie in admin_screen_test.dart der Ersatz-Server aus
// test/support/fake_supabase_server.dart. Die lokale KI wird über
// ihren Test-Haken (ImageSafetyService.classifyOverride) gesteuert.
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as supabase;

import 'package:thestia/l10n/app_strings.dart';
import 'package:thestia/routing/app_router.dart';
import 'package:thestia/screens/admin/admin_screen.dart';
import 'package:thestia/services/profile/image_safety_service.dart';
import 'package:thestia/services/profile/photo_moderation_service.dart';
import 'package:thestia/widgets/chat/pill_tab_bar.dart';
import 'package:thestia/widgets/profile/ai_badge.dart';

import '../support/fake_supabase_server.dart';
import '../support/plugin_mocks.dart';

/// Ein echtes 1x1-PNG - der Bild-Decoder kann es lesen.
final List<int> _kleinesPng = <int>[
  0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a, //
  0x00, 0x00, 0x00, 0x0d, 0x49, 0x48, 0x44, 0x52,
  0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
  0x08, 0x06, 0x00, 0x00, 0x00, 0x1f, 0x15, 0xc4,
  0x89, 0x00, 0x00, 0x00, 0x0d, 0x49, 0x44, 0x41,
  0x54, 0x78, 0x9c, 0x63, 0xf8, 0xcf, 0xc0, 0xf0,
  0x1f, 0x00, 0x05, 0x00, 0x01, 0xff, 0x89, 0x99,
  0x3d, 0x1d, 0x00, 0x00, 0x00, 0x00, 0x49, 0x45,
  0x4e, 0x44, 0xae, 0x42, 0x60, 0x82,
];

void main() {
  late FakeSupabaseServer server;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await SharedPreferences.getInstance();
    await mockPfadProvider();
    mockKeystore();

    server = FakeSupabaseServer(userId: 'admin-1');
    server.rpcAntworten['is_current_user_admin'] = true;
    // Das gemeldete Bild: die Edge Function liefert die Bytes.
    server.funktionsAntworten['admin-reported-image'] = <String, dynamic>{
      'imageBase64': base64Encode(_kleinesPng),
      'contentType': 'image/png',
    };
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
    await alsNutzerAnmelden(supabase.Supabase.instance.client, 'admin-1');
  });

  setUp(() {
    TestWidgetsFlutterBinding.ensureInitialized();
    ImageSafetyService.classifyOverride = null;
  });

  tearDown(() {
    ImageSafetyService.classifyOverride = null;
  });

  GoRouter router() {
    return GoRouter(
      initialLocation: AppRoutes.admin,
      routes: [
        GoRoute(
          path: AppRoutes.admin,
          builder: (context, state) => const AdminScreen(),
        ),
      ],
    );
  }

  Future<void> pumpFrames(WidgetTester tester) async {
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 150));
    }
  }

  Future<void> scrolleZuReiter(WidgetTester tester, String etikett) async {
    final pille = find.byKey(ValueKey('pill_tab_$etikett'));
    if (pille.evaluate().isNotEmpty) return;
    final leiste = find.descendant(
      of: find.byType(PillTabBar),
      matching: find.byType(Scrollable),
    );
    for (var i = 0; i < 20 && pille.evaluate().isEmpty; i++) {
      await tester.drag(leiste.first, const Offset(-100, 0));
      await tester.pump(const Duration(milliseconds: 120));
    }
  }

  Future<void> zeigeScreen(WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final r = router();
    addTearDown(r.dispose);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [adminAccessProvider.overrideWithValue(true)],
        child: MaterialApp.router(
          theme: ThemeData(useMaterial3: true),
          routerConfig: r,
        ),
      ),
    );
    await pumpFrames(tester);
    // NUTZERWUNSCH 19.12.2026: der Admin-Bereich startet in einer
    // Übersicht (alle Bereiche als Karten). Diese Tests prüfen den
    // Moderations-Bereich - deshalb zuerst eintreten, wie es der Nutzer
    // über die Übersicht täte. Danach ist die Reiter-Leiste da.
    final eintrag = find.text(L10n.tWithoutContext('admin.tabReports'));
    expect(eintrag, findsOneWidget, reason: 'Die Übersicht muss da sein.');
    await tester.tap(eintrag);
    await pumpFrames(tester);
  }

  /// Die Queue: eine Meldung MIT hinterlegtem Bild (Migration 255).
  void queueVorbereiten({bool mitBild = true}) {
    server.zeilen['photo_moderation'] = <String, dynamic>{
      'id': 5,
      'user_id': 'user-9',
      'status': 'pending_review',
      'photo_hash': 'abcdef0123456789',
      'created_at': '2026-12-17T09:00:00Z',
      if (mitBild) 'reported_image_path': 'user-9/abcdef0123456789.png',
      'user': <String, dynamic>{'name': 'Jonas'},
    };
  }

  /// Öffnet den Reiter der Foto-Moderation.
  Future<void> oeffneReiter(WidgetTester tester) async {
    final etikett = L10n.tWithoutContext('admin.tabModeration');
    await scrolleZuReiter(tester, etikett);
    final pille = find.byKey(ValueKey('pill_tab_$etikett'));
    expect(pille, findsOneWidget);
    await tester.ensureVisible(pille);
    await tester.pump();
    await tester.tap(pille);
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 150));
    }
    // Der Abruf der Queue und des Bildes braucht echte Zeit.
    for (var i = 0; i < 5; i++) {
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 80));
      });
      await tester.pump(const Duration(milliseconds: 120));
    }
  }

  group('Das gemeldete Bild in der Foto-Moderation', () {
    testWidgets('steht als Bild in der Zeile - und der Knopf ist da', (
      tester,
    ) async {
      queueVorbereiten();
      await zeigeScreen(tester);
      await oeffneReiter(tester);

      expect(tester.takeException(), isNull);
      expect(
        find.byType(Image),
        findsOneWidget,
        reason: 'Der Betreiber soll das gemeldete Bild sehen können.',
      );
      expect(
        find.text(L10n.tWithoutContext('admin.aiCheck')),
        findsOneWidget,
        reason: 'Der KI-Knopf muss in der Zeile stehen.',
      );
      expect(
        server.funktionsAufrufe.any(
          (c) =>
              c['funktion'] == 'admin-reported-image' && c['moderationId'] == 5,
        ),
        isTrue,
        reason: 'Die Bytes kommen über die Admin-Edge-Function.',
      );
      expect(
        server.pfade.any((p) => p.contains('/storage/v1/')),
        isFalse,
        reason:
            'Der Bucket reported-images hat keine Client-Policy - es darf '
            'keinen Storage-Zugriff aus der App heraus geben.',
      );
    });

    testWidgets('das Bild lässt sich vergrößern', (tester) async {
      queueVorbereiten();
      await zeigeScreen(tester);
      await oeffneReiter(tester);

      await tester.tap(find.byType(Image));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(tester.takeException(), isNull);
      expect(
        find.byType(InteractiveViewer),
        findsOneWidget,
        reason: 'Der Betreiber soll das Bild genau ansehen können.',
      );
    });

    testWidgets('Eintrag ohne Kennung stürzt nicht ab und meldet es', (
      tester,
    ) async {
      // BEFUND 19.12.2026: 'data[id] as int' stürzte ab, wenn die
      // Server-Antwort keine Kennung (id) enthält. Jetzt bleibt die
      // Zeile sichtbar, Aktionen und Bild-Laden entfallen, der Hinweis
      // steht.
      server.zeilen['photo_moderation'] = <String, dynamic>{
        'user_id': 'user-9',
        'status': 'pending_review',
        'photo_hash': 'abcdef0123456789',
        'created_at': '2026-12-17T09:00:00Z',
        'reported_image_path': 'user-9/abcdef0123456789.png',
        'user': <String, dynamic>{'name': 'Jonas'},
      };
      // Reihenfolgeunabhängig messen: frühere Tests haben den Bild-Abruf
      // bereits ausgelöst - gezählt wird nur die Differenz.
      final abrufeVorher = server.funktionsAufrufe
          .where((c) => c['funktion'] == 'admin-reported-image')
          .length;
      await zeigeScreen(tester);
      await oeffneReiter(tester);

      expect(tester.takeException(), isNull);
      expect(
        find.text(L10n.tWithoutContext('admin.moderationOhneId')),
        findsOneWidget,
        reason: 'Ohne Kennung muss die Zeile das offen sagen.',
      );
      expect(
        find.byTooltip(L10n.tWithoutContext('admin.approveTooltip')),
        findsNothing,
        reason: 'Ohne id kann nichts genehmigt werden.',
      );
      expect(
        find.byTooltip(L10n.tWithoutContext('admin.rejectTooltip')),
        findsNothing,
      );
      expect(
        server.funktionsAufrufe
            .where((c) => c['funktion'] == 'admin-reported-image')
            .length,
        abrufeVorher,
        reason: 'Ohne id wird kein Bild angefordert (das bräche sonst).',
      );
    });

    testWidgets('ohne hinterlegtes Bild bleibt die Zeile nutzbar', (
      tester,
    ) async {
      queueVorbereiten(mitBild: false);
      await zeigeScreen(tester);
      await oeffneReiter(tester);

      expect(tester.takeException(), isNull);
      // Kein Bild, kein KI-Knopf - aber die Entscheidung bleibt möglich.
      expect(find.byType(Image), findsNothing);
      expect(find.text(L10n.tWithoutContext('admin.aiCheck')), findsNothing);
      expect(find.byIcon(Icons.check), findsWidgets);
      expect(find.byIcon(Icons.close), findsWidgets);
    });

    testWidgets('die KI-Prüfung läuft lokal und zeigt "unangemessen: ja"', (
      tester,
    ) async {
      // DIE LOKALE KI: der Test-Haken übernimmt den Befund - das Modell
      // selbst liegt im Test nicht als Datei vor.
      ImageSafetyService.classifyOverride = (bytes) =>
          const ImageSafetyResult(nsfl: 0.0, nsfw: 0.9, sfw: 0.1);
      queueVorbereiten();
      await zeigeScreen(tester);
      await oeffneReiter(tester);

      await tester.tap(
        find.widgetWithText(
          OutlinedButton,
          L10n.tWithoutContext('admin.aiCheck'),
        ),
      );
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 150));
      }
      for (var i = 0; i < 3; i++) {
        await tester.runAsync(() async {
          await Future<void>.delayed(const Duration(milliseconds: 80));
        });
        await tester.pump(const Duration(milliseconds: 120));
      }

      expect(tester.takeException(), isNull);
      expect(
        find.text(
          L10n.tWithoutContext('admin.aiCheckInappropriate')
              .replaceAll('{score}', '90'),
        ),
        findsOneWidget,
        reason: 'Der Befund muss als "unangemessen: ja (Score)" stehen.',
      );
      expect(
        find.byType(AiBadge),
        findsWidgets,
        reason:
            'Die KI-Transparenz bleibt: der Befund stammt aus der lokalen '
            'On-Device-KI.',
      );
    });

    testWidgets('eine harmlose Prüfung zeigt "unangemessen: nein"', (
      tester,
    ) async {
      ImageSafetyService.classifyOverride = (bytes) =>
          const ImageSafetyResult(nsfl: 0.02, nsfw: 0.05, sfw: 0.93);
      queueVorbereiten();
      await zeigeScreen(tester);
      await oeffneReiter(tester);

      await tester.tap(
        find.widgetWithText(
          OutlinedButton,
          L10n.tWithoutContext('admin.aiCheck'),
        ),
      );
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 150));
      }
      for (var i = 0; i < 3; i++) {
        await tester.runAsync(() async {
          await Future<void>.delayed(const Duration(milliseconds: 80));
        });
        await tester.pump(const Duration(milliseconds: 120));
      }

      expect(tester.takeException(), isNull);
      expect(
        find.text(
          L10n.tWithoutContext('admin.aiCheckAppropriate')
              .replaceAll('{score}', '5'),
        ),
        findsOneWidget,
      );
    });

    testWidgets('ohne lokales Modell sagt die Zeile das offen', (tester) async {
      // Kein Modell auf diesem Gerät: classifyImage liefert null.
      ImageSafetyService.classifyOverride = (bytes) => null;
      queueVorbereiten();
      await zeigeScreen(tester);
      await oeffneReiter(tester);

      await tester.tap(
        find.widgetWithText(
          OutlinedButton,
          L10n.tWithoutContext('admin.aiCheck'),
        ),
      );
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 150));
      }
      for (var i = 0; i < 3; i++) {
        await tester.runAsync(() async {
          await Future<void>.delayed(const Duration(milliseconds: 80));
        });
        await tester.pump(const Duration(milliseconds: 120));
      }

      expect(tester.takeException(), isNull);
      expect(
        find.text(L10n.tWithoutContext('admin.aiCheckUnavailable')),
        findsOneWidget,
        reason:
            'Ohne Modell bleibt nur der Augenschein - das muss offen '
            'gesagt werden, nicht stillschweigend.',
      );
    });
  });

  group('Der Dienst holt die Bildbytes', () {
    late PhotoModerationService dienst;

    setUp(() {
      dienst = PhotoModerationService(supabase.Supabase.instance.client);
      server.funktionsAufrufe.clear();
      server.funktionsAntworten['admin-reported-image'] = <String, dynamic>{
        'imageBase64': base64Encode(_kleinesPng),
        'contentType': 'image/png',
      };
    });

    test('liefert die Bytes der Edge Function', () async {
      final bytes = await dienst.fetchReportedImage(5);

      expect(bytes, isNotNull);
      expect(bytes, hasLength(_kleinesPng.length));
      expect(
        server.funktionsAufrufe.single['funktion'],
        'admin-reported-image',
        reason: 'Es darf nur die Admin-Edge-Function aufgerufen werden.',
      );
      expect(server.funktionsAufrufe.single['moderationId'], 5);
    });

    test(
      'cacht die Bytes - Bild und KI-Prüfung brauchen nur EINEN Abruf',
      () async {
        final bytes = await dienst.fetchReportedImage(5);
        final nochmal = await dienst.fetchReportedImage(5);

        expect(identical(bytes, nochmal), isTrue);
        expect(
          server.funktionsAufrufe,
          hasLength(1),
          reason:
              'Jeder Abruf zählt gegen das Rate-Limit der Edge Function - '
              'Bildansicht und KI-Prüfung teilen sich die Bytes.',
        );
      },
    );

    test(
      'ohne Bild liefert der Dienst null (und vergisst den Fehlschlag)',
      () async {
        server.funktionsAntworten['admin-reported-image'] = <String, dynamic>{};

        expect(await dienst.fetchReportedImage(7), isNull);
        // Der Fehlschlag wird nicht gecacht: der nächste Versuch fragt neu.
        expect(await dienst.fetchReportedImage(7), isNull);
        expect(server.funktionsAufrufe, hasLength(2));
      },
    );
  });
}
