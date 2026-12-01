// Die Eisbrecher-Fragen: die übrigen Wege (Zurück, Senden, Löschen).
//
// ANLASS (01.12.2026): Die Coverage-Messung zeigte für
// lib/screens/spice/spice_questions_screen.dart 12 offene Zeilen - der
// Zurück-Weg (mit und ohne Rückstapel), das Senden über den Dialog, das
// Zurücksetzen der Suche und der Kopf-Knopf je Frage waren ungetestet.
//
// DER WEG: Der Screen arbeitet mit `context.pop/go` - deshalb liegt er
// im Router. ZWEI Aufbauten: einmal gestapelt (`push`, es gibt einen
// Rückweg) und einmal ohne Stapel (`go`, wie nach einem Deep-Link) -
// die App muss an beiden Orten richtig landen.
//
// WAS HIER GEPRÜFT WIRD:
//   * der Zurück-Knopf geht eine Ebene weiter, wenn es eine gibt,
//   * ohne Rückstapel landet der Nutzer im Chat der Partie,
//   * "Senden" gibt die Frage als Ergebnis an den Chat zurück (bzw.
//     geht ohne Rückstapel in den Chat),
//   * die Suche lässt sich zurücksetzen,
//   * der Kopf-Knopf je Frage legt die Frage in die Zwischenablage.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

import 'package:thestia/data/icebreaker_catalog.dart';
import 'package:thestia/l10n/app_strings.dart';
import 'package:thestia/routing/app_router.dart';
import 'package:thestia/screens/spice/spice_questions_screen.dart';

void main() {
  /// Der Text, der zuletzt in die Zwischenablage gelegt wurde.
  String? kopierterText;

  setUp(() {
    kopierterText = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (anruf) async {
          if (anruf.method == 'Clipboard.setData') {
            final argumente = (anruf.arguments as Map?)
                ?.cast<String, dynamic>();
            kopierterText = argumente?['text'] as String?;
            return null;
          }
          if (anruf.method == 'Clipboard.getData') {
            return <String, dynamic>{'text': kopierterText};
          }
          return null;
        });
  });

  /// Baut den Router mit Startseite, den Fragen und dem Chat.
  GoRouter bauRouter({String ort = '/spice'}) {
    final router = GoRouter(
      initialLocation: ort,
      routes: [
        GoRoute(
          path: '/',
          builder: (context, state) =>
              const Scaffold(body: Center(child: Text('Startseite'))),
        ),
        GoRoute(
          path: '/spice',
          builder: (context, state) => const SpiceQuestionsScreen(matchId: 42),
        ),
        GoRoute(
          path: AppRoutes.chatDetailPath('42'),
          builder: (context, state) =>
              const Scaffold(body: Center(child: Text('Chat der Partie'))),
        ),
      ],
    );
    return router;
  }

  /// Baut den Screen auf dem gewählten Ort und liefert den Router
  /// (der Test stapelt den Screen darüber, wo es einen Rückweg gibt).
  Future<GoRouter> zeigeScreen(
    WidgetTester tester, {
    String ort = '/spice',
  }) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final router = bauRouter(ort: ort);
    addTearDown(router.dispose);

    await tester.pumpWidget(
      MaterialApp.router(
        theme: ThemeData(useMaterial3: true),
        routerConfig: router,
      ),
    );
    await tester.pumpAndSettle();
    return router;
  }

  /// Klappt die erste Kategorie auf - die Fragen stecken dahinter.
  Future<void> klappeAuf(WidgetTester tester) async {
    await tester.tap(
      find.text(icebreakerCatalog.first.titleFor('de')),
      warnIfMissed: false,
    );
    await tester.pumpAndSettle();
  }

  /// Die erste Frage des Katalogs.
  IcebreakerQuestion ersteFrage() => icebreakerCatalog.first.questions.first;

  group('Die Eisbrecher-Fragen', () {
    testWidgets('der Zurück-Knopf geht eine Ebene weiter', (tester) async {
      // SO WIE IN DER APP: Der Screen wird über den Router gestapelt.
      final router = await zeigeScreen(tester, ort: '/');
      router.push('/spice');
      await tester.pumpAndSettle();

      await tester.tap(find.byIcon(Icons.arrow_back));
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(
        find.text('Startseite'),
        findsOneWidget,
        reason:
            'Mit Rückstapel muss der Zurück-Knopf eine Ebene weiter '
            'bringen - sonst landet der Nutzer auf der Startseite statt '
            'bei dem, was er vorher tat.',
      );
    });

    testWidgets('ohne Rückstapel geht der Zurück-Knopf in den Chat', (
      tester,
    ) async {
      // OHNE RÜCKSTAPEL: z. B. nach einem Deep-Link geöffnet.
      await zeigeScreen(tester);

      await tester.tap(find.byIcon(Icons.arrow_back));
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(
        find.text('Chat der Partie'),
        findsOneWidget,
        reason:
            'Ohne Rückstapel gibt es nichts zu poppen - dann muss die App '
            'in den Chat der Partie springen, zu dem die Frage gehört.',
      );
    });

    testWidgets('"Senden" gibt die Frage an den Chat zurück', (tester) async {
      final router = await zeigeScreen(tester, ort: '/');
      final ergebnis = router.push<String>('/spice');
      await tester.pumpAndSettle();

      await klappeAuf(tester);
      await tester.tap(find.text(ersteFrage().textFor('de')));
      await tester.pumpAndSettle();
      await tester.tap(find.text(L10n.tWithoutContext('spice.sendBtn')));
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(
        await ergebnis,
        ersteFrage().textFor('de'),
        reason:
            'Der Chat bekommt die Frage als Ergebnis zurück - nur so kann '
            'er sie als gemeinsame Bubble an beide Seiten senden.',
      );
    });

    testWidgets('ohne Rückstapel geht "Senden" in den Chat', (tester) async {
      await zeigeScreen(tester);

      await klappeAuf(tester);
      await tester.tap(find.text(ersteFrage().textFor('de')));
      await tester.pumpAndSettle();
      await tester.tap(find.text(L10n.tWithoutContext('spice.sendBtn')));
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(
        find.text('Chat der Partie'),
        findsOneWidget,
        reason:
            'Wer die Frage ohne Rückstapel sendet, landet trotzdem im Chat - '
            'die Frage darf nicht im Nichts verschwinden.',
      );
    });

    testWidgets('die Suche lässt sich zurücksetzen', (tester) async {
      await zeigeScreen(tester);

      final wort = icebreakerCatalog.last.questions.first.de
          .split(' ')
          .first
          .replaceAll(RegExp(r'[^A-Za-zÄÖÜäöüß]'), '');
      await tester.enterText(find.byType(TextField), wort);
      await tester.pumpAndSettle();

      expect(find.byIcon(Icons.clear), findsOneWidget);

      await tester.tap(find.byIcon(Icons.clear));
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(
        find.byIcon(Icons.clear),
        findsNothing,
        reason:
            'Nach dem Zurücksetzen ist das Suchwort weg - sonst sieht der '
            'Nutzer weiter nur die Treffer und meint, der Katalog sei '
            'kleiner.',
      );
      final feld = tester.widget<TextField>(find.byType(TextField));
      expect(
        feld.controller?.text,
        isEmpty,
        reason: 'Das Feld zeigt kein Suchwort mehr an.',
      );
      expect(
        find.text(icebreakerCatalog.first.titleFor('de')),
        findsOneWidget,
        reason: 'Der ganze Katalog steht wieder da.',
      );
    });

    testWidgets('der Kopf-Knopf je Frage legt sie in die Zwischenablage', (
      tester,
    ) async {
      await zeigeScreen(tester);
      await klappeAuf(tester);

      // Der erste Kopf-Knopf der aufgeklappten Kategorie.
      await tester.tap(find.byIcon(Icons.copy_outlined).first);
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(
        kopierterText,
        ersteFrage().textFor('de'),
        reason:
            'Der Knopf an der Frage muss die Frage kopieren - der schnelle '
            'Weg ohne Dialog.',
      );
      expect(find.text(L10n.tWithoutContext('spice.copied')), findsOneWidget);
    });
  });
}
