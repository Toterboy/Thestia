// Die Nachricht überdenken (NUTZERWUNSCH 26.11.2026) - der Bildschirm.
//
// WAS HIER GEPRÜFT WIRD:
//   * ohne Einstellung geht die Nachricht sofort raus (kein Dialog),
//   * bei "immer" fragt die App nach der Deutung - und die Nachricht
//     geht NICHT raus, solange der Nutzer nicht bestätigt hat,
//   * nach der Deutung geht sie raus - und mit "Zurück zum Text"
//     bleibt sie beim Text (frageNachrichtNach liefert false),
//   * bei "ab Zeichen" fragt die App erst ab der Schwelle,
//   * die Ausnahme für den Kontakt schlägt den globalen Wert,
//   * das Drei-Punkte-Menü führt zu den Einstellungen,
//   * der Extra-Knopf im Eingabefeld ist weg (Betreiber 08.12.2026:
//     "Platz fürs Schreibfeld") - die Prüfung vor dem Senden bleibt.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:shared_preferences/shared_preferences.dart';
// Präfix, weil supabase_flutter ein eigenes LocalStorage mitbringt.
import 'package:supabase_flutter/supabase_flutter.dart' as supabase;
import 'package:thestia/models/verification/report_models.dart';
import 'package:thestia/screens/chat/chat_detail_screen.dart';
import 'package:thestia/widgets/chat/nachricht_ueberdenken.dart';
import 'package:thestia/widgets/chat/secure_composer.dart';

import '../support/eigene_tastatur_tippen.dart';
import '../support/fake_supabase_server.dart';
import '../support/plugin_mocks.dart';

import 'hilfen.dart';

/// Tippt einen Text in das Eingabefeld (über die eigene Tastatur).
Future<void> tippeText(WidgetTester tester, String text) async {
  await tester.tap(find.byType(TextField));
  await tester.pumpAndSettle();
  for (final zeichen in text.split('')) {
    await tester.tap(find.text(zeichen).first);
    await tester.pump();
  }
}

/// Tippt die Deutung in den Dialog (über die EIGENE Tastatur des
/// Dialogs - die Systemtastatur darf hier nichts sehen, Audit 4, #6).
///
/// Großbuchstaben laufen über die Umschalt-Taste; gemieden werden
/// Zeichen ohne eigene Taste (Leerzeichen, ß).
Future<void> tippeDialog(WidgetTester tester, String text) =>
    tippeMitEigenerTastatur(tester, find.byType(NachrichtPruefDialog), text);

void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await SharedPreferences.getInstance();
    await mockPfadProvider();
    mockKeystore();
    await mockHive();
    Hive.registerAdapter(UserReportAdapter());
    mockAufnahme();
    mockZeitzone();
    server = FakeSupabaseServer(userId: 'ich');
    await supabase.Supabase.initialize(
      authOptions: const supabase.FlutterAuthClientOptions(
        autoRefreshToken: false,
        persistSession: false,
        detectSessionInUri: false,
      ),
      url: 'https://example.supabase.co',
      publishableKey: 'test-key',
      httpClient: server,
    );
    await alsNutzerAnmelden(supabase.Supabase.instance.client, 'ich');
  });
  setUp(() {
    TestWidgetsFlutterBinding.ensureInitialized();
    moodClient = supabase.SupabaseClient(
      'https://example.supabase.co',
      'test-key',
    );
    mockAufnahme();
    mockAudioPlayer();
  });
  tearDown(() async {
    await moodClient.dispose();
  });

  group('Die Nachricht überdenken', () {
    testWidgets('ohne Einstellung geht die Nachricht sofort raus', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(390, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final chat = chatMitNachricht();
      await chatDetailScreenPump(
        tester,
        ChatDetailScreen(matchId: chat.match.id),
        chat.notifier,
      );

      await tippeText(tester, 'hi');
      await tester.tap(find.byIcon(Icons.send));
      await tester.pump();

      // Kein Dialog - die Nachricht ist raus.
      expect(find.byType(NachrichtPruefDialog), findsNothing);
      expect(
        chat.notifier.messagesFor(chat.match.id).any((m) => m.text == 'hi'),
        isTrue,
      );

      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('bei "immer" fragt die App und sendet noch nicht', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(390, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final chat = chatMitNachricht();
      await chatDetailScreenPump(
        tester,
        ChatDetailScreen(matchId: chat.match.id),
        chat.notifier,
        settings: <String, dynamic>{'nachrichtPruefModus': 'immer'},
      );

      await tippeText(tester, 'hi');
      await tester.tap(find.byIcon(Icons.send));
      await tester.pumpAndSettle();

      // Der Dialog steht da - und die Nachricht ist NOCH NICHT raus.
      expect(find.byType(NachrichtPruefDialog), findsOneWidget);
      // Die Nachricht steht im Dialog (im Eingabefeld steht sie auch).
      expect(
        find.descendant(
          of: find.byType(NachrichtPruefDialog),
          matching: find.text('hi'),
        ),
        findsOneWidget,
      );
      expect(
        chat.notifier.messagesFor(chat.match.id).any((m) => m.text == 'hi'),
        isFalse,
      );

      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('nach der Deutung geht die Nachricht raus', (tester) async {
      await tester.binding.setSurfaceSize(const Size(390, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final chat = chatMitNachricht();
      await chatDetailScreenPump(
        tester,
        ChatDetailScreen(matchId: chat.match.id),
        chat.notifier,
        settings: <String, dynamic>{'nachrichtPruefModus': 'immer'},
      );

      await tippeText(tester, 'hi');
      await tester.tap(find.byIcon(Icons.send));
      await tester.pumpAndSettle();

      // Ohne Deutung ist der Senden-Knopf im Dialog tot.
      final knopf = tester.widget<FilledButton>(
        find.widgetWithText(FilledButton, 'So senden'),
      );
      expect(knopf.onPressed, isNull);

      // Die Deutung eintippen - über die eigene Tastatur des Dialogs
      // (Audit 4, #6). Dann wird der Knopf aktiv.
      await tippeDialog(tester, 'freundlich');
      await tester.pump();

      await tester.tap(find.text('So senden'));
      await tester.pumpAndSettle();

      expect(find.byType(NachrichtPruefDialog), findsNothing);
      expect(
        chat.notifier.messagesFor(chat.match.id).any((m) => m.text == 'hi'),
        isTrue,
      );

      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('mit "Zurück zum Text" wird abgebrochen - nichts geht raus', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(390, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final chat = chatMitNachricht();
      await chatDetailScreenPump(
        tester,
        ChatDetailScreen(matchId: chat.match.id),
        chat.notifier,
        settings: <String, dynamic>{'nachrichtPruefModus': 'immer'},
      );

      await tippeText(tester, 'hi');
      await tester.tap(find.byIcon(Icons.send));
      await tester.pumpAndSettle();
      expect(find.byType(NachrichtPruefDialog), findsOneWidget);

      // AUCH MIT DEUTUNG bleibt der Ausweg: die Rückgabe von
      // frageNachrichtNach ist false, die Nachricht bleibt beim Text.
      await tippeDialog(tester, 'nochmal');
      await tester.pump();
      await tester.tap(find.text('Zurück zum Text'));
      await tester.pumpAndSettle();

      expect(find.byType(NachrichtPruefDialog), findsNothing);
      expect(
        chat.notifier.messagesFor(chat.match.id).any((m) => m.text == 'hi'),
        isFalse,
        reason:
            'Der Abbruch hält die Nachricht zurück - frageNachrichtNach '
            'liefert false zurück, nichts wird gesendet.',
      );

      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('die Deutung wird mit der EIGENEN Tastatur getippt', (
      tester,
    ) async {
      // AUDIT 4 (#6): Der Dialog sitzt mitten im Senden einer
      // Chat-Nachricht - dort verspricht die App: "Die Tastatur deines
      // Handys sieht keinen einzigen Buchstaben." Das Feld muss deshalb
      // readOnly sein (keine Eingabeverbindung zur Systemtastatur), und
      // die eigene Tastatur muss im Dialog da sein.
      await tester.binding.setSurfaceSize(const Size(390, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final chat = chatMitNachricht();
      await chatDetailScreenPump(
        tester,
        ChatDetailScreen(matchId: chat.match.id),
        chat.notifier,
        settings: <String, dynamic>{'nachrichtPruefModus': 'immer'},
      );

      await tippeText(tester, 'hi');
      await tester.tap(find.byIcon(Icons.send));
      await tester.pumpAndSettle();

      final feld = tester.widget<TextField>(
        find.descendant(
          of: find.byType(NachrichtPruefDialog),
          matching: find.byType(TextField),
        ),
      );
      expect(
        feld.readOnly,
        isTrue,
        reason:
            'Ohne readOnly entsteht eine Eingabeverbindung - die '
            'Systemtastatur sähe die ganze Deutung.',
      );
      expect(
        feld.keyboardType,
        TextInputType.none,
        reason: 'Die Systemtastatur darf gar nicht erst erscheinen.',
      );
      // UND die eigene Tastatur ist im Dialog da (die Löschtaste sitzt
      // in ihren Reihen).
      expect(
        find.descendant(
          of: find.byType(NachrichtPruefDialog),
          matching: find.byIcon(Icons.backspace_outlined),
        ),
        findsWidgets,
        reason: 'Der Dialog tippt mit der eigenen Tastatur.',
      );

      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('bei "ab Zeichen" fragt die App erst ab der Schwelle', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(390, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final chat = chatMitNachricht();
      await chatDetailScreenPump(
        tester,
        ChatDetailScreen(matchId: chat.match.id),
        chat.notifier,
        settings: <String, dynamic>{
          'nachrichtPruefModus': 'abZeichen',
          'nachrichtPruefSchwelle': 5,
        },
      );

      // "hi" ist kürzer als die Schwelle - die Nachricht geht raus.
      await tippeText(tester, 'hi');
      await tester.tap(find.byIcon(Icons.send));
      await tester.pumpAndSettle();
      expect(find.byType(NachrichtPruefDialog), findsNothing);

      // "hallo" hat fünf Zeichen - jetzt wird gefragt.
      await tippeText(tester, 'hallo');
      await tester.tap(find.byIcon(Icons.send));
      await tester.pumpAndSettle();
      expect(find.byType(NachrichtPruefDialog), findsOneWidget);

      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('die Ausnahme für den Kontakt schlägt den globalen Wert', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(390, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final chat = chatMitNachricht();
      await chatDetailScreenPump(
        tester,
        ChatDetailScreen(matchId: chat.match.id),
        chat.notifier,
        settings: <String, dynamic>{
          'nachrichtPruefModus': 'immer',
          'nachrichtPruefAusnahmen': <String, String>{'partner-1': 'aus'},
        },
      );

      await tippeText(tester, 'hi');
      await tester.tap(find.byIcon(Icons.send));
      await tester.pumpAndSettle();

      // Der Partner hat die Ausnahme "aus" - es wird nicht gefragt.
      expect(find.byType(NachrichtPruefDialog), findsNothing);
      expect(
        chat.notifier.messagesFor(chat.match.id).any((m) => m.text == 'hi'),
        isTrue,
      );

      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('das Drei-Punkte-Menü führt zu den Einstellungen', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(390, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final chat = chatMitNachricht();
      await chatDetailScreenPump(
        tester,
        ChatDetailScreen(matchId: chat.match.id),
        chat.notifier,
      );

      await tester.tap(find.byIcon(Icons.more_vert));
      await tester.pumpAndSettle();

      // Der Eintrag steht im Menü.
      expect(find.text('Nachricht überdenken'), findsWidgets);

      await tester.tap(find.text('Nachricht überdenken').last);
      await tester.pumpAndSettle();

      // Der Bogen ist offen: die Geltung und der Modus stehen da.
      expect(find.text('Für alle Kontakte'), findsOneWidget);
      expect(find.text('Nur für Mira'), findsOneWidget);
      expect(find.text('Bei jeder Nachricht'), findsOneWidget);

      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('der Extra-Knopf ist weg - Platz fürs Schreibfeld', (
      tester,
    ) async {
      // BEFUND (08.12.2026, Betreiber): "Nachricht überdenken Knopf weg -
      // Platz fürs Schreibfeld." Der Knopf im Eingabefeld ist komplett
      // raus - geblieben ist die Prüfung VOR dem Senden samt Dialog.
      await tester.binding.setSurfaceSize(const Size(390, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final chat = chatMitNachricht();
      await chatDetailScreenPump(
        tester,
        ChatDetailScreen(matchId: chat.match.id),
        chat.notifier,
      );

      expect(find.byIcon(Icons.psychology), findsNothing);
      expect(find.byIcon(Icons.psychology_alt_outlined), findsNothing);
      // Die Eingabeleiste ist trotzdem da.
      expect(find.byType(SecureComposer), findsOneWidget);

      await tester.pumpWidget(const SizedBox());
    });
  });
}
