// Die übrigen Wege des QR-Codes (Drosselung, Limit, Auflösung, Wege).
//
// ANLASS (01.12.2026): Die Coverage-Messung zeigte für
// lib/screens/qr/qr_scan_screen.dart offene Zeilen - die Drosselung
// des Hinweises auf ungültige Codes, der Limit-Dialog mit dem Löschen
// ALLER Kontakte, die gescheiterte Auflösung eines Codes und die
// Wege zu Profil, Kontakt-Karte und zurück.
//
// DER GRUND: Ein QR-Code kommt von einem FREMDEN Gerät - die App
// bekommt also alles Mögliche geliefert. Ein ungültiger Code darf
// nicht als Fehlerlawine enden (der Hinweis wird gedrosselt), und der
// Limit-Dialog ist der einzige Weg, wieder Platz zu schaffen - ohne
// ihn wäre der Nutzer für immer blockiert.
//
// DER WEG: Der Scanner wird ersetzt (eigener Barcode-Strom) und der
// Test schiebt die Codes hinein, so wie es die Kamera täte. Supabase
// wird bewusst NICHT initialisiert - genau das ist der Offline-Weg,
// über den der Limit-Dialog erreichbar ist. Die gescheiterte
// Auflösung entsteht dabei genauso wie am echten Gerät: der
// Aufruf an den Server geht fehl und wird gemeldet.
//
// WAS HIER GEPRÜFT WIRD:
//   * ein zweiter ungültiger Code meldet nicht noch einmal,
//   * ein Code ohne gültige ID wird abgewiesen,
//   * im Limit-Dialog lassen sich ALLE Kontakte löschen (der
//     Leerzustand steht dann da) und der Dialog schließt,
//   * eine gescheiterte Auflösung wird gemeldet (auch aus der
//     Tastatur heraus),
//   * die Wege zum eigenen Code und zur Kontakt-Karte führen,
//   * Kamera und Eingabefeld lassen sich verlassen.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:thestia/l10n/app_strings.dart';
import 'package:thestia/models/profile/user_profile.dart';
import 'package:thestia/providers/chat/chat_provider.dart';
import 'package:thestia/providers/profile/profile_provider.dart';
import 'package:thestia/screens/qr/qr_scan_screen.dart';
import 'package:thestia/routing/app_router.dart';
import 'package:thestia/services/storage/local_storage.dart';
import 'package:thestia/services/storage/secure_storage.dart';

import '../support/plugin_mocks.dart';

/// Die eigene ID des Nutzers (eine UUID - der QR-Code muss eine sein).
const eigeneId = '11111111-2222-3333-4444-555555555555';

/// Der Scanner-Ersatz: liefert einen Barcode-Strom, in den der Test
/// schieben kann.
class FakeScanner extends MobileScannerPlatform {
  final StreamController<BarcodeCapture?> _barcodes =
      StreamController<BarcodeCapture?>.broadcast();

  @override
  Stream<BarcodeCapture?> get barcodesStream => _barcodes.stream;

  @override
  Stream<TorchState> get torchStateStream => const Stream<TorchState>.empty();

  @override
  Stream<double> get zoomScaleStateStream => const Stream<double>.empty();

  @override
  Widget buildCameraView() => const SizedBox.shrink();

  @override
  Future<MobileScannerViewAttributes> start(StartOptions options) async {
    return const MobileScannerViewAttributes(
      cameraDirection: CameraFacing.back,
      currentTorchMode: TorchState.off,
      size: Size(640, 480),
    );
  }

  @override
  Future<void> stop() async {}

  @override
  Future<void> dispose() async {}

  /// Schiebt einen erkannten Barcode hinein (wie die Kamera).
  void erkenne(String wert) {
    _barcodes.add(BarcodeCapture(barcodes: <Barcode>[Barcode(rawValue: wert)]));
  }

  Future<void> schliessen() => _barcodes.close();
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

/// Der Keystore ohne Plugin.
class _Keystore extends SecureProfileStore {
  @override
  Future<String?> read() async => null;

  @override
  Future<void> write(String value) async {}

  @override
  Future<void> delete() async {}
}

void main() {
  late MobileScannerPlatform original;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await SharedPreferences.getInstance();
    await mockPfadProvider();
    mockKeystore();
    await mockHive();
    // KEIN Supabase: Genau das ist der Offline-Weg (siehe Kopf).
  });

  setUp(() {
    original = MobileScannerPlatform.instance;
  });

  tearDown(() {
    MobileScannerPlatform.instance = original;
  });

  /// Baut den Screen (mit Router für die Wege nach außen).
  Future<FakeScanner> zeigeScreen(WidgetTester tester) async {
    final scanner = FakeScanner();
    MobileScannerPlatform.instance = scanner;
    addTearDown(() => scanner.schliessen());

    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final router = GoRouter(
      initialLocation: '/qr',
      routes: [
        GoRoute(path: '/qr', builder: (context, state) => const QrScanScreen()),
        GoRoute(
          path: AppRoutes.qrProfile,
          builder: (context, state) =>
              const Scaffold(body: Center(child: Text('PROFIL'))),
        ),
        GoRoute(
          path: AppRoutes.qrContacts,
          builder: (context, state) =>
              const Scaffold(body: Center(child: Text('KONTAKTE'))),
        ),
      ],
    );
    addTearDown(router.dispose);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          localStorageProvider.overrideWithValue(_Speicher()),
          secureProfileStoreProvider.overrideWithValue(_Keystore()),
          profileProvider.overrideWith((ref) {
            final notifier = ProfileNotifier(
              ref.watch(localStorageProvider),
              ref.watch(secureProfileStoreProvider),
            );
            notifier.setProfile(
              const UserProfile(id: eigeneId, name: 'Lena', bio: ''),
            );
            return notifier;
          }),
        ],
        child: MaterialApp.router(
          theme: ThemeData(useMaterial3: true),
          routerConfig: router,
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    return scanner;
  }

  /// Wechselt in die Kamera-Ansicht.
  Future<FakeScanner> kameraOeffnen(WidgetTester tester) async {
    final scanner = await zeigeScreen(tester);
    await tester.tap(find.text(L10n.tWithoutContext('qr.scanTitle')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    return scanner;
  }

  /// Wechselt in die Code-Eingabe.
  Future<void> eingabeOeffnen(WidgetTester tester) async {
    await tester.tap(find.text(L10n.tWithoutContext('qr.enterCode')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
  }

  /// Lässt den Scanner einen Code liefern und wartet auf die Antwort.
  Future<void> scanne(
    WidgetTester tester,
    FakeScanner scanner,
    String wert,
  ) async {
    scanner.erkenne(wert);
    await tester.pump();
    for (var i = 0; i < 8; i++) {
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      });
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  /// Lässt die Meldung (SnackBar) verschwinden.
  Future<void> meldungWeg(WidgetTester tester) async {
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 500));
    }
    await tester.pump();
  }

  group('Die ungültigen Codes', () {
    testWidgets('ein zweiter meldet nicht noch einmal', (tester) async {
      final scanner = await kameraOeffnen(tester);

      await scanne(tester, scanner, 'https://example.com/kein-thestia-code');
      await scanne(tester, scanner, 'https://example.com/noch-so-einer');

      expect(tester.takeException(), isNull);
      expect(
        find.text(L10n.tWithoutContext('qr.invalidCode')),
        findsOneWidget,
        reason:
            'Der Hinweis kommt nur einmal - eine Fehlerlawine hilft '
            'niemandem. Der zweite Code ist innerhalb von zwei Sekunden '
            'angekommen.',
      );
      await meldungWeg(tester);
    });

    testWidgets('eine ID ohne UUID wird abgewiesen', (tester) async {
      final scanner = await kameraOeffnen(tester);

      await scanne(tester, scanner, 'thestia://user/KEINE-UUID');

      expect(tester.takeException(), isNull);
      expect(
        find.text(L10n.tWithoutContext('qr.invalidCode')),
        findsOneWidget,
        reason:
            'Die ID aus einem fremden QR-Code muss eine UUID sein - '
            'sonst landet alles Mögliche in den Suchen des Servers.',
      );
      await meldungWeg(tester);
    });
  });

  group('Das Limit von fünf Kontakten', () {
    testWidgets('alle Kontakte lassen sich löschen', (tester) async {
      final scanner = await kameraOeffnen(tester);

      // FÜNF KONTAKTE MERKEN (das Maximum).
      final container = ProviderScope.containerOf(
        tester.element(find.byType(QrScanScreen)),
      );
      final notifier = container.read(chatProvider.notifier);
      for (var i = 1; i <= 5; i++) {
        expect(
          notifier.findOrCreateMatch('00000000-0000-4000-8000-00000000000$i'),
          isNotNull,
          reason: 'Kontakt $i muss gespeichert werden.',
        );
      }

      // DER SECHSTE: das Limit ist erreicht - der Dialog entscheidet.
      await scanne(
        tester,
        scanner,
        'thestia://user/00000000-0000-4000-8000-000000000099',
      );
      expect(find.text(L10n.tWithoutContext('qr.limitTitle')), findsOneWidget);

      // ALLE LÖSCHEN: Der Platz wird frei - und der Dialog sagt das auch.
      for (var i = 0; i < 5; i++) {
        final loeschen = find.byTooltip(
          L10n.tWithoutContext('qr.savedDeleteTooltip'),
        );
        expect(loeschen, findsWidgets, reason: 'Kontakt ${i + 1} zum Löschen.');
        await tester.tap(loeschen.first);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));
      }

      expect(tester.takeException(), isNull);
      expect(
        find.text(L10n.tWithoutContext('qr.limitEmpty')),
        findsOneWidget,
        reason:
            'Ohne Kontakte muss der Dialog seinen Leerzustand zeigen - '
            'eine leere Liste sähe wie ein Fehler aus.',
      );

      // UND ZU: Der Dialog schließt über seinen Knopf.
      await tester.tap(find.text(L10n.tWithoutContext('common.close')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byType(AlertDialog), findsNothing);
    });
  });

  group('Die Code-Eingabe', () {
    testWidgets('eine gescheiterte Auflösung wird gemeldet', (tester) async {
      await zeigeScreen(tester);
      await eingabeOeffnen(tester);

      await tester.enterText(find.byType(TextField), 'ABCD1234');
      await tester.pump();
      // DIE TASTATUR: Die Eingabe geht auch ohne Tipp auf den Knopf raus.
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pump();
      for (var i = 0; i < 8; i++) {
        await tester.runAsync(() async {
          await Future<void>.delayed(const Duration(milliseconds: 50));
        });
        await tester.pump(const Duration(milliseconds: 100));
      }

      expect(tester.takeException(), isNull);
      expect(
        find.text(L10n.tWithoutContext('qr.resolveFailed')),
        findsOneWidget,
        reason:
            'Scheitert die Auflösung, muss das gemeldet werden - '
            'sonst wartet der Nutzer auf ein Ergebnis, das nie kommt.',
      );
      await meldungWeg(tester);
    });

    testWidgets('die Eingabe lässt sich verlassen', (tester) async {
      await zeigeScreen(tester);
      await eingabeOeffnen(tester);

      await tester.tap(find.byIcon(Icons.arrow_back));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(tester.takeException(), isNull);
      expect(
        find.text(L10n.tWithoutContext('qr.choiceTitle')),
        findsOneWidget,
        reason: 'Zurück heißt zurück zum Menü.',
      );
    });

    testWidgets('der eigene Code ist von hier erreichbar', (tester) async {
      await zeigeScreen(tester);
      await eingabeOeffnen(tester);

      await tester.tap(find.text(L10n.tWithoutContext('qr.showMineBtn')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text('PROFIL'), findsOneWidget);
    });
  });

  group('Das Menü', () {
    testWidgets('der eigene Code ist erreichbar', (tester) async {
      await zeigeScreen(tester);

      await tester.tap(find.text(L10n.tWithoutContext('qr.showMine')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text('PROFIL'), findsOneWidget);
    });

    testWidgets('die Kontakt-Karte ist erreichbar', (tester) async {
      await zeigeScreen(tester);

      await tester.tap(
        find.text(L10n.tWithoutContext('contactShare.qrCardTitle')),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text('KONTAKTE'), findsOneWidget);
    });

    testWidgets('die vier Felder sind gerahmte Kästen mit farbigen '
        'Symbolen', (tester) async {
      // DESIGN-GLEICHZUG (NUTZERWUNSCH 21.12.2026, Punkte K.5 und
      // K.7): "wirkt ohne Rahmen halbfertig -> Berandung/abgerundete
      // Kästen wie überall" und "Symbole BEIDE FARBIG (App-weit ist
      // farbig der Stil)".
      await zeigeScreen(tester);

      // RAHMEN: jedes der vier Felder sitzt in einer Karte mit
      // sichtbarer Berandung und runden Ecken.
      final karten = find.descendant(
        of: find.byType(QrScanScreen),
        matching: find.byType(Card),
      );
      expect(karten, findsNWidgets(4), reason: 'Genau die vier Felder.');
      for (final karte in tester.widgetList<Card>(karten)) {
        final rahmen = karte.shape! as RoundedRectangleBorder;
        expect(
          rahmen.side.width,
          greaterThan(0),
          reason: 'Jedes Feld trägt eine sichtbare Berandung.',
        );
        expect(rahmen.borderRadius, isNotNull);
      }

      // FARBE: keines der vier Symbole bleibt im schlichten Grau -
      // jedes steckt in seinem Farbkästchen.
      for (final icon in <IconData>[
        Icons.qr_code_2,
        Icons.contact_phone_outlined,
        Icons.qr_code_scanner,
        Icons.keyboard,
      ]) {
        final symbol = tester.widget<Icon>(find.byIcon(icon));
        expect(symbol.color, isNotNull, reason: '$icon muss farbig sein.');
      }
    });

    testWidgets('die Kamera lässt sich verlassen', (tester) async {
      await kameraOeffnen(tester);

      await tester.tap(find.byIcon(Icons.arrow_back));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(tester.takeException(), isNull);
      expect(
        find.text(L10n.tWithoutContext('qr.choiceTitle')),
        findsOneWidget,
        reason:
            'Zurück heißt zurück zum Menü - der Scanner bleibt nicht '
            'offen und filmt weiter.',
      );
    });
  });
}
