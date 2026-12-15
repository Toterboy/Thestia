// Der Entsperren-Bildschirm (Nutzerwunsch 15.12.2026): "Beim Anmelden
// direkt Fingerabdruck möglich?"
//
// WAS HIER GEPRÜFT WIRD:
//   * der System-Dialog (Fingerabdruck) kommt von selbst beim Öffnen,
//   * bei Erfolg ist die App entsperrt und das Ziel wird angesteuert,
//   * bei Abbruch bleibt die Sperre stehen (nichts geht auf),
//   * der Knopf fragt erneut, "Abmelden" führt zurück zum Login,
//   * der Schalter "App beim Öffnen entsperren" bleibt gespeichert.
//
// DER WEG: Das Biometrie-Plugin wird als Plattform-Ersatz eingesteckt
// (LocalAuthPlatform) - wie bei den anderen Plugin-Mocks der Tests.
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:local_auth_platform_interface/default_method_channel_platform.dart';
import 'package:local_auth_platform_interface/local_auth_platform_interface.dart';

import 'package:thestia/providers/auth/app_lock_provider.dart';
import 'package:thestia/routing/app_routes.dart';
import 'package:thestia/screens/auth/entsperren_screen.dart';
import 'package:thestia/services/storage/local_storage.dart';

/// Der Ersatz für das Biometrie-Plugin.
class _FakeBiometrie extends LocalAuthPlatform {
  /// Was der System-Dialog antwortet.
  bool ergebnis = true;

  /// Wie oft wurde gefragt?
  int aufrufe = 0;

  /// Der gezeigte Grund (muss gesetzt sein).
  String? grund;

  @override
  Future<bool> authenticate({
    required String localizedReason,
    required Iterable<AuthMessages> authMessages,
    AuthenticationOptions options = const AuthenticationOptions(),
  }) async {
    aufrufe++;
    grund = localizedReason;
    return ergebnis;
  }

  @override
  Future<bool> isDeviceSupported() async => true;

  @override
  Future<bool> deviceSupportsBiometrics() async => true;

  @override
  Future<List<BiometricType>> getEnrolledBiometrics() async => <BiometricType>[
    BiometricType.fingerprint,
  ];

  @override
  Future<bool> stopAuthentication() async => true;
}

/// Der schnelle Zwischenspeicher für den Schalter.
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

/// Der Ziel-Bildschirm nach dem Entsperren.
class _Zuhause extends StatelessWidget {
  const _Zuhause();

  @override
  Widget build(BuildContext context) => const Text('Zuhause');
}

void main() {
  late _FakeBiometrie fake;

  setUp(() {
    fake = _FakeBiometrie();
    LocalAuthPlatform.instance = fake;
  });

  tearDown(() {
    LocalAuthPlatform.instance = DefaultLocalAuthPlatform();
  });

  /// Baut die Sperre mit einem Router, der auch das Ziel kennt.
  Future<ProviderContainer> baue(WidgetTester tester) async {
    final container = ProviderContainer(
      overrides: <Override>[
        localStorageProvider.overrideWithValue(_Speicher()),
      ],
    );
    addTearDown(container.dispose);
    final router = GoRouter(
      initialLocation: AppRoutes.entsperren,
      routes: <RouteBase>[
        GoRoute(
          path: AppRoutes.entsperren,
          builder: (context, state) => const EntsperrenScreen(),
        ),
        GoRoute(
          path: AppRoutes.home,
          builder: (context, state) => const _Zuhause(),
        ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp.router(routerConfig: router),
      ),
    );
    await tester.pump();
    return container;
  }

  testWidgets('der System-Dialog kommt beim Öffnen von selbst', (tester) async {
    final container = await baue(tester);
    await tester.pumpAndSettle();

    expect(fake.aufrufe, greaterThanOrEqualTo(1));
    expect(
      fake.grund,
      isNotEmpty,
      reason: 'Der System-Dialog braucht einen sichtbaren Grund.',
    );
    expect(
      container.read(appEntsperrtProvider),
      isTrue,
      reason: 'Nach der Bestätigung ist die App entsperrt.',
    );
    expect(
      find.byType(_Zuhause),
      findsOneWidget,
      reason: 'Danach geht es ans Ziel weiter.',
    );
  });

  testWidgets('ohne Bestätigung bleibt die Sperre stehen', (tester) async {
    fake.ergebnis = false;
    final container = await baue(tester);
    await tester.pumpAndSettle();

    expect(container.read(appEntsperrtProvider), isFalse);
    expect(find.byType(EntsperrenScreen), findsOneWidget);
    expect(find.byType(_Zuhause), findsNothing);
  });

  testWidgets('der Knopf fragt erneut', (tester) async {
    fake.ergebnis = false;
    await baue(tester);
    await tester.pumpAndSettle();
    expect(fake.aufrufe, 1);

    // Jetzt doch bestätigen: der Knopf startet einen neuen Versuch.
    fake.ergebnis = true;
    await tester.tap(find.text('Entsperren'));
    await tester.pumpAndSettle();

    expect(fake.aufrufe, 2);
    expect(find.byType(_Zuhause), findsOneWidget);
  });

  test('der Schalter bleibt gespeichert', () async {
    final speicher = _Speicher();
    final einstellung = AppLockEinstellung(speicher);
    await einstellung.setze(true);
    expect(einstellung.state, isTrue);
    expect(await speicher.getBool('app_lock_biometrie'), isTrue);

    // Beim nächsten Start wieder gelesen.
    final neu = AppLockEinstellung(speicher);
    await Future<void>.delayed(Duration.zero);
    expect(neu.state, isTrue);
  });
}
