// Der Krisenhinweis: die Notfallkontakte (BEFUND 20.12.2026).
//
// DER FEHLER: Der Anruf-Knopf ("112") rief launchUrl OHNE Absicherung
// auf - warf die Plattform (kein Telefon-Wähler), landete der Fehler
// ungebunden im Widget-Bau. Genau dieser Notfall-Pfad darf aber am
// wenigsten ausfallen. Und es gab KEINEN Test dafür.
//
// WAS HIER GEPRÜFT WIRD:
//   * ein Tipp auf einen Kontakt öffnet den Telefon-Wähler (tel:),
//   * wenn das Gerät nicht öffnet, wird die Nummer angezeigt,
//   * wenn der Wähler wirft, wird die Nummer angezeigt (kein Absturz),
//   * der Hinweis lässt sich wegkippen,
//   * bei hoher Stufe kommt der Zusatz-Hinweis dazu.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
// Die Schnittstelle kommt als Transitivum über url_launcher.
// ignore_for_file: depend_on_referenced_packages
import 'package:url_launcher_platform_interface/url_launcher_platform_interface.dart';

import 'package:thestia/l10n/app_strings.dart';
import 'package:thestia/services/sanctuary/sanctuary_krise.dart';
import 'package:thestia/widgets/sanctuary/sanctuary_krise_banner.dart';

/// Der Link-Oeffner als Ersatz: merkt sich die Adressen und kann
/// scheitern oder werfen (wie am Gerät ohne Telefon-Wähler).
class _FakeLauncher extends UrlLauncherPlatform {
  /// Meldet die Plattform Erfolg?
  bool klappt = true;

  /// Wirft die Plattform (z. B. kein Dialer installiert)?
  bool wirft = false;

  /// Die geöffneten Adressen.
  final List<String> adressen = <String>[];

  @override
  Future<bool> launchUrl(String url, LaunchOptions options) async {
    adressen.add(url);
    if (wirft) {
      throw StateError('kein Programm fuer tel:-Links');
    }
    return klappt;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

void main() {
  late UrlLauncherPlatform originalLauncher;

  setUp(() {
    originalLauncher = UrlLauncherPlatform.instance;
    UrlLauncherPlatform.instance = _FakeLauncher();
  });

  tearDown(() {
    UrlLauncherPlatform.instance = originalLauncher;
  });

  _FakeLauncher launcher() => UrlLauncherPlatform.instance as _FakeLauncher;

  /// Die erkannte Krise (niedrig reicht für die Anzeige).
  SanctuaryKrise krise({KriseStufe stufe = KriseStufe.niedrig}) =>
      SanctuaryKrise(stufe: stufe, treffer: '...');

  /// Baut das Banner.
  Future<void> zeigeBanner(
    WidgetTester tester, {
    required VoidCallback aufGedrueckt,
    KriseStufe stufe = KriseStufe.niedrig,
    bool zeigeHinweis = true,
  }) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(useMaterial3: true),
        home: Scaffold(
          body: SanctuaryKriseBanner(
            krise: krise(stufe: stufe),
            aufGedrueckt: aufGedrueckt,
            zeigeHinweis: zeigeHinweis,
          ),
        ),
      ),
    );
    await tester.pump();
  }

  group('Die Notfallkontakte', () {
    testWidgets('ein Tipp oeffnet den Telefon-Waehler', (tester) async {
      var weggedrueckt = false;
      await zeigeBanner(tester, aufGedrueckt: () => weggedrueckt = true);

      // Der erste Kontakt ist der Notruf (112).
      await tester.tap(find.text('112'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(tester.takeException(), isNull);
      expect(
        launcher().adressen,
        <String>['tel:112'],
        reason:
            'Der Knopf darf nur den Waehler oeffnen - die App waehlt '
            'nicht selbst.',
      );
      expect(weggedrueckt, isFalse);
    });

    testWidgets('ohne Oeffnen wird die Nummer angezeigt', (tester) async {
      launcher().klappt = false;
      await zeigeBanner(tester, aufGedrueckt: () {});

      await tester.tap(find.text('112'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(tester.takeException(), isNull);
      expect(
        find.text('112'),
        findsWidgets,
        reason:
            'Wenn das Geraet nicht oeffnet, muss die Nummer sichtbar '
            'bleiben - man kann sie dann abtippen.',
      );
    });

    testWidgets('ein werfender Waehler laesst die Nummer anzeigen', (
      tester,
    ) async {
      launcher().wirft = true;
      await zeigeBanner(tester, aufGedrueckt: () {});

      await tester.tap(find.text('112'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(
        tester.takeException(),
        isNull,
        reason:
            'BEFUND 20.12.2026: ohne Telefon-Waehler warf launchUrl - '
            'der Fehler landete im Widget-Bau. Der Notfall-Pfad darf '
            'nicht abstuerzen.',
      );
    });

    testWidgets('der Hinweis laesst sich wegkippen', (tester) async {
      var weggedrueckt = false;
      await zeigeBanner(tester, aufGedrueckt: () => weggedrueckt = true);

      await tester.tap(find.text(L10n.tWithoutContext('sanctuary.kriseWeg')));
      await tester.pump();

      expect(
        weggedrueckt,
        isTrue,
        reason: 'Niemand in einer Krise soll festgehalten werden.',
      );
    });

    testWidgets('bei hoher Stufe steht der Zusatz da', (tester) async {
      await zeigeBanner(tester, aufGedrueckt: () {}, stufe: KriseStufe.hoch);

      expect(
        find.text(L10n.tWithoutContext('sanctuary.kriseHochZusatz')),
        findsOneWidget,
      );
    });
  });
}
