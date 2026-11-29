// Der Offline-Weg des QR-Scanners und das Limit von fünf Kontakten.
//
// ANLASS (29.11.2026): Die Coverage-Messung zeigte für
// lib/screens/qr/qr_scan_screen.dart 58 offene Zeilen - darunter der
// ganze Limit-Weg (der Dialog mit den gespeicherten Kontakten und dem
// Löschen). Der bisherige Test (qr_scan_screen_zustaende_test.dart)
// sagt selbst: "der Limit-Weg - fünf gespeicherte Kontakte - braucht den
// Offline-Weg; der ist ohne einen zweiten Supabase-Client nicht
// erreichbar und bleibt offen".
//
// DER WEG: Der Offline-Weg wird über die KAMERA erreicht (der Scanner
// liefert die Peer-ID direkt - der Server ist nicht beteiligt) und
// greift, wenn kein Supabase-Client da ist. Deshalb initialisiert
// dieser Test Supabase NICHT.
//
// WAS HIER GEPRÜFT WIRD:
//   * ohne Netz wird der Kontakt lokal gespeichert (der Nutzer sieht
//     das, und es geht weiter),
//   * der eigene QR-Code wird abgewiesen (kein Chat mit sich selbst),
//   * beim sechsten Kontakt kommt der Limit-Dialog - mit der Liste der
//     gespeicherten Kontakte,
//   * im Dialog kann ein Kontakt gelöscht werden (der Platz wird frei).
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
import 'package:thestia/services/auth/supabase_service.dart';
import 'package:thestia/services/storage/local_storage.dart';
import 'package:thestia/services/storage/secure_storage.dart';

import '../support/plugin_mocks.dart';

/// Die eigene ID des Nutzers (eine UUID - der QR-Code muss eine sein).
const eigeneId = '11111111-2222-3333-4444-555555555555';

/// Der Scanner-Ersatz: liefert einen Barcode-Stream, in den der Test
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
    // KEIN Supabase: Genau das ist der Offline-Weg (die App versucht
    // es ohne Server).
  });

  setUp(() {
    original = MobileScannerPlatform.instance;
  });

  tearDown(() {
    MobileScannerPlatform.instance = original;
  });

  /// Baut den Screen und schaltet auf die Kamera um.
  Future<FakeScanner> zeigeKamera(WidgetTester tester) async {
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
          path: '/interessen',
          builder: (context, state) =>
              const Scaffold(body: Center(child: Text('Funken'))),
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

    await tester.tap(find.text(L10n.tWithoutContext('qr.scanTitle')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    return scanner;
  }

  /// Lässt den Scanner einen Code liefern und wartet auf die Antwort.
  Future<void> scanne(
    WidgetTester tester,
    FakeScanner scanner,
    String peerId,
  ) async {
    scanner.erkenne('thestia://user/$peerId');
    await tester.pump();
    for (var i = 0; i < 8; i++) {
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      });
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  group('Der Getter, der crashing war', () {
    test('ohne Supabase gibt es null (kein Absturz)', () {
      // DER WEG: `SupabaseService.currentUser` warf ohne Client - und
      // 29 Aufrufstellen erwarten "null = nicht eingeloggt". Der
      // QR-Scanner stürzte daran ab, bevor er den Offline-Weg gehen
      // konnte.
      expect(SupabaseService.currentUser, isNull);
      expect(SupabaseService.isInitialized, isFalse);
    });
  });

  group('Der Offline-Weg', () {
    testWidgets('der Kontakt wird lokal gespeichert', (tester) async {
      final scanner = await zeigeKamera(tester);

      await scanne(tester, scanner, '3f2b1c4d-5e6f-4a7b-8c9d-0e1f2a3b4c5d');

      expect(tester.takeException(), isNull);
      expect(
        find.textContaining(
          L10n.tWithoutContext('qr.savedOffline').split('{').first,
        ),
        findsWidgets,
        reason:
            'Der Nutzer muss sehen, dass der Kontakt gemerkt wurde - sonst '
            'denkt er, der Code sei verloren.',
      );
      expect(
        find.text('Funken'),
        findsOneWidget,
        reason: 'Danach geht es weiter (zur Übersicht der Funken).',
      );
    });

    testWidgets('der eigene Code wird abgewiesen', (tester) async {
      final scanner = await zeigeKamera(tester);

      await scanne(tester, scanner, eigeneId);

      expect(tester.takeException(), isNull);
      expect(
        find.textContaining(
          L10n.tWithoutContext('qr.ownCode').split('{').first,
        ),
        findsWidgets,
        reason: 'Ein Chat mit sich selbst ist nicht sinnvoll.',
      );
      expect(
        find.text('Funken'),
        findsNothing,
        reason: 'Es geht nicht weiter - es wurde nichts gespeichert.',
      );
    });
  });

  group('Das Limit von fünf Kontakten', () {
    testWidgets('beim sechsten kommt der Limit-Dialog', (tester) async {
      final scanner = await zeigeKamera(tester);

      // Fünf Kontakte merken (das Maximum).
      final notifier = ProviderScope.containerOf(
        tester.element(find.byType(QrScanScreen)),
      ).read(chatProvider.notifier);
      for (var i = 1; i <= 5; i++) {
        expect(
          notifier.findOrCreateMatch('00000000-0000-4000-8000-00000000000$i'),
          isNotNull,
          reason: 'Kontakt $i muss gespeichert werden.',
        );
      }

      // Der sechste: das Limit ist erreicht.
      await scanne(tester, scanner, '00000000-0000-4000-8000-000000000099');

      expect(tester.takeException(), isNull);
      expect(
        find.text(L10n.tWithoutContext('qr.limitTitle')),
        findsOneWidget,
        reason:
            'Der Nutzer muss erfahren, dass das Limit erreicht ist - und '
            'entscheiden dürfen, wen er löscht.',
      );
      expect(find.text(L10n.tWithoutContext('qr.limitBody')), findsOneWidget);
    });

    testWidgets('im Dialog lässt sich ein Kontakt löschen', (tester) async {
      final scanner = await zeigeKamera(tester);

      final notifier = ProviderScope.containerOf(
        tester.element(find.byType(QrScanScreen)),
      ).read(chatProvider.notifier);
      for (var i = 1; i <= 5; i++) {
        notifier.findOrCreateMatch('00000000-0000-4000-8000-00000000000$i');
      }

      await scanne(tester, scanner, '00000000-0000-4000-8000-000000000099');

      expect(find.text(L10n.tWithoutContext('qr.limitTitle')), findsOneWidget);
      // Der Dialog listet die gespeicherten Kontakte - mit einem Knopf
      // zum Löschen.
      expect(
        find.byTooltip(L10n.tWithoutContext('qr.savedDeleteTooltip')),
        findsWidgets,
        reason:
            'Der Nutzer muss den alten Kontakt im Dialog löschen können - '
            'sonst bleibt er für immer blockiert.',
      );

      await tester.tap(
        find.byTooltip(L10n.tWithoutContext('qr.savedDeleteTooltip')).first,
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(
        notifier.state.where((m) => m.isQrContact).length,
        4,
        reason: 'Nach dem Löschen ist wieder ein Platz frei.',
      );
    });
  });
}
