// Die Transparenz-Seite "Schutzmaßnahmen und Fristen" (DSGVO-
// Nachrüstung 20.12.2026).
//
// DER AUFTRAG: "eine Seite (im Datenschutz-Bereich, passend zum
// App-Design), die die VORHANDENEN Schutzmaßnahmen und Fristen
// sichtbar macht - belegbar statt nur vorhanden" und "Transparenz-
// Seite erreichbar + alle Abschnitte vorhanden".
//
// WAS HIER GEPRÜFT WIRD:
//   * die Seite ist über den Datenschutz-Bereich ERREICHBAR
//     (eigener Abschnitt "Transparenz & Schutz"),
//   * alle Abschnitte sind da: Verschlüsselung (inkl. Post-Quantum),
//     Nahbereich, Aufbewahrungsfristen, Einspruch und Entsperrung,
//     Gefährdungsmodell, Deine Rechte,
//   * die Stichworte der belegten Aussagen stehen dabei (Zahlen wie
//     45 Minuten, 180 Tage; ML-KEM-768; Signal-Protokoll).
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as supabase;

import 'package:thestia/l10n/app_strings.dart';
import 'package:thestia/routing/app_router.dart';
import 'package:thestia/screens/privacy/privacy_screen.dart';
import 'package:thestia/screens/privacy/transparenz_screen.dart';
import 'package:thestia/services/storage/local_storage.dart';
import 'package:thestia/services/storage/secure_storage.dart';

import '../support/plugin_mocks.dart';

/// Der Speicher im RAM - wie in gefahrenzone_test.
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
class _Keystore implements SecureProfileStore {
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
    await supabase.Supabase.initialize(
      url: 'https://example.supabase.co',
      publishableKey: 'test-key',
      authOptions: const supabase.FlutterAuthClientOptions(
        autoRefreshToken: false,
        persistSession: false,
        detectSessionInUri: false,
      ),
    );
  });

  /// Zeigt die Transparenz-Seite direkt.
  Future<void> zeigeSeite(WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(390, 3000));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          localStorageProvider.overrideWithValue(_Speicher()),
          secureProfileStoreProvider.overrideWithValue(_Keystore()),
        ],
        child: const MaterialApp(home: Scaffold(body: TransparenzScreen())),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
  }

  /// Sucht über die ganze Seite (Listen bauen nur, was im Bild ist).
  Future<bool> irgendwo(WidgetTester tester, Finder ziel) async {
    if (ziel.evaluate().isNotEmpty) return true;
    for (var i = 0; i < 40; i++) {
      await tester.timedDrag(
        find.byType(Scrollable).first,
        const Offset(0, -400),
        const Duration(milliseconds: 250),
      );
      await tester.pump(const Duration(milliseconds: 120));
      if (ziel.evaluate().isNotEmpty) return true;
    }
    return false;
  }

  group('Die Transparenz-Seite', () {
    testWidgets('ist über den Datenschutz-Bereich erreichbar', (tester) async {
      await tester.binding.setSurfaceSize(const Size(390, 3000));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final router = GoRouter(
        initialLocation: AppRoutes.privacy,
        routes: [
          GoRoute(
            path: AppRoutes.privacy,
            builder: (context, state) => const PrivacyScreen(),
          ),
          GoRoute(
            path: AppRoutes.transparenz,
            builder: (context, state) => const TransparenzScreen(),
          ),
        ],
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            localStorageProvider.overrideWithValue(_Speicher()),
            secureProfileStoreProvider.overrideWithValue(_Keystore()),
          ],
          child: MaterialApp.router(
            theme: ThemeData(useMaterial3: true),
            routerConfig: router,
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      // Der Einstieg ist ein eigener Abschnitt mit Eintrag.
      expect(
        await irgendwo(
          tester,
          find.text(L10n.tWithoutContext('privacy.transparencySection')),
        ),
        isTrue,
        reason: 'Der Abschnitt "Transparenz & Schutz" muss da sein.',
      );
      await tester.ensureVisible(
        find.text(L10n.tWithoutContext('privacy.transparencyTitle')),
      );
      await tester.pump();
      await tester.tap(
        find.text(L10n.tWithoutContext('privacy.transparencyTitle')),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(
        find.text(L10n.tWithoutContext('trans.title')),
        findsOneWidget,
        reason: 'Der Weg muss zur Transparenz-Seite führen.',
      );
    });

    testWidgets('hat alle Abschnitte', (tester) async {
      await zeigeSeite(tester);

      expect(tester.takeException(), isNull);
      for (final abschnitt in [
        'trans.e2eSection',
        'trans.bleSection',
        'trans.fristenSection',
        'trans.einspruchSection',
        'trans.threatSection',
        'trans.rechteSection',
      ]) {
        expect(
          await irgendwo(tester, find.text(L10n.tWithoutContext(abschnitt))),
          isTrue,
          reason: 'Der Abschnitt "$abschnitt" muss auf der Seite stehen.',
        );
      }
    });

    testWidgets('nennt die belegten Schutzmaßnahmen und Zahlen', (
      tester,
    ) async {
      await zeigeSeite(tester);

      // Verschlüsselung: Signal-Protokoll und die Post-Quanten-Ebene.
      expect(
        await irgendwo(tester, find.textContaining('Signal')),
        isTrue,
        reason: 'Das Signal-Protokoll muss genannt sein.',
      );
      expect(
        await irgendwo(tester, find.textContaining('ML-KEM-768')),
        isTrue,
        reason: 'Die Post-Quanten-Ebene muss genannt sein (belegt).',
      );
      // Nahbereich: Tokens mit Rotation und die lokale Historie.
      expect(
        await irgendwo(tester, find.textContaining('6 bis 14 Minuten')),
        isTrue,
        reason: 'Die Token-Rotation mit ihrem Intervall.',
      );
      expect(
        await irgendwo(tester, find.textContaining('45 Minuten')),
        isTrue,
        reason: 'Die Begegnungs-Token und die Historie: 45 Minuten.',
      );
      // Fristen: echte Zahlen aus dem Code.
      expect(
        await irgendwo(tester, find.textContaining('180 Tage')),
        isTrue,
        reason: 'Die Meldungs-Frist von 180 Tagen.',
      );
      expect(
        await irgendwo(tester, find.textContaining('365 Tage')),
        isTrue,
        reason: 'Die harte Grenze für gemeldete Bilder.',
      );
      expect(
        await irgendwo(tester, find.textContaining('30 Tage')),
        isTrue,
        reason: 'Standort und Sicherheits-Ereignisse: 30 Tage.',
      );
      expect(
        await irgendwo(tester, find.textContaining('7 Tage')),
        isTrue,
        reason: 'Die Schutz-Zähler: 7 Tage.',
      );
    });

    testWidgets('nennt den Einspruchsweg und die DSGVO-Rechte', (tester) async {
      await zeigeSeite(tester);

      expect(
        await irgendwo(tester, find.textContaining('moderation@thestia.de')),
        isTrue,
        reason: 'Der Widerspruch braucht seinen Weg.',
      );
      expect(
        await irgendwo(tester, find.textContaining('Aufsichtsbehörde')),
        isTrue,
        reason: 'Das Beschwerderecht (Art. 77) muss genannt sein.',
      );
      expect(
        await irgendwo(tester, find.textContaining('exportieren')),
        isTrue,
        reason: 'Auskunft/Export = "Meine Daten exportieren".',
      );
      // Das Gefährdungsmodell wird verlinkt.
      expect(
        await irgendwo(
          tester,
          find.text(L10n.tWithoutContext('trans.threatLink')),
        ),
        isTrue,
        reason: 'Der Verweis auf das öffentliche Gefährdungsmodell.',
      );
    });
  });
}
