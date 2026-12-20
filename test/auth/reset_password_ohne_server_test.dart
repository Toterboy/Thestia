// Der Passwort-Reset OHNE Server (BEFUND 20.12.2026).
//
// DER FEHLER: `_submit` griff direkt auf `SupabaseService.client` zu.
// Ohne Supabase (Demo-/Limit-Modus) wirft `Supabase.instance` - der
// Rohfehler landete in der Snackbar. Dieselbe Lücke war am 17.11.2026
// schon im E-Mail-Bestätigungs-Screen aufgetaucht und dort behoben
// worden - hier fehlte der Schutz.
//
// WAS HIER GEPRÜFT WIRD:
//   * ohne Supabase zeigt der Speichern-Knopf eine klare Meldung,
//   * kein Rohfehler und kein Absturz,
//   * der Bildschirm bleibt nutzbar (das Formular bleibt da).
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:thestia/l10n/app_strings.dart';
import 'package:thestia/providers/auth/auth_provider.dart';
import 'package:thestia/screens/auth/reset_password_screen.dart';
import 'package:thestia/services/storage/local_storage.dart';
import 'package:thestia/services/storage/secure_storage.dart';

import '../support/plugin_mocks.dart';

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
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await SharedPreferences.getInstance();
    await mockPfadProvider();
    mockKeystore();
    // WICHTIG: Supabase wird in DIESEM Test bewusst NICHT initialisiert -
    // genau der Fall ohne Server ist hier das Thema.
  });

  /// Baut den Bildschirm (ohne Supabase).
  Future<ProviderContainer> zeigeScreen(WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final container = ProviderContainer(
      overrides: <Override>[
        localStorageProvider.overrideWithValue(_Speicher()),
        secureProfileStoreProvider.overrideWithValue(_Keystore()),
      ],
    );
    addTearDown(container.dispose);
    container.read(passwordRecoveryPendingProvider.notifier).state = true;

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: ResetPasswordScreen()),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    return container;
  }

  /// Füllt beide Passwortfelder gültig aus.
  Future<void> fuellePasswort(WidgetTester tester) async {
    final felder = find.byType(TextFormField);
    expect(felder, findsWidgets);
    await tester.enterText(felder.at(0), 'SicheresPasswort7');
    await tester.enterText(felder.at(1), 'SicheresPasswort7');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
  }

  group('Der Reset ohne Server', () {
    testWidgets('der Speichern-Knopf meldet klar statt eines Rohfehlers', (
      tester,
    ) async {
      await zeigeScreen(tester);
      await fuellePasswort(tester);

      await tester.tap(find.text(L10n.tWithoutContext('reset.save')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(tester.takeException(), isNull);
      expect(
        find.text(L10n.tWithoutContext('reset.noSession')),
        findsOneWidget,
        reason:
            'BEFUND 20.12.2026: ohne Server wirft Supabase.instance - '
            'der Rohfehler landete in der Snackbar. Der Nutzer braucht '
            'eine klare Meldung.',
      );
      expect(
        find.textContaining('Fehler:'),
        findsNothing,
        reason: 'Rohfehler gehoeren nicht auf den Bildschirm (L-22).',
      );
    });

    testWidgets('der Bildschirm bleibt nutzbar', (tester) async {
      await zeigeScreen(tester);
      await fuellePasswort(tester);

      await tester.tap(find.text(L10n.tWithoutContext('reset.save')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      // Das Formular ist noch da - ein erneuter Versuch ist möglich.
      expect(find.text(L10n.tWithoutContext('reset.heading')), findsOneWidget);
      expect(find.byType(TextFormField), findsWidgets);
    });
  });
}
