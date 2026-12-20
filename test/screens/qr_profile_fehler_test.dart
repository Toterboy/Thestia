// Der eigene QR-Code: der Fehlerweg (BEFUND 20.12.2026).
//
// DER FEHLER: Schlug der Abruf des Kurzcodes fehl, drehte der
// Lade-Kreis FÜR IMMER - `valueOrNull ?? ''` verwischte den Fehler,
// und die Bedingung "kein Code -> Spinner" hatte keinen Ausweg. Genau
// der Ausweg fehlte auch im Test.
//
// WAS HIER GEPRÜFT WIRD:
//   * ein Serverfehler zeigt einen Hinweis mit "Erneut versuchen"
//     statt des Endlos-Kreises,
//   * "Erneut versuchen" lädt den Code wirklich neu,
//   * eine leere Server-Antwort lässt ebenfalls keinen Kreis drehen
//     und deaktiviert das Kopieren (es gibt nichts zu kopieren),
//   * der Erfolgsfall bleibt unverändert (Code + QR sichtbar).
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as supabase;

import 'package:thestia/l10n/app_strings.dart';
import 'package:thestia/models/profile/user_profile.dart';
import 'package:thestia/providers/profile/profile_provider.dart';
import 'package:thestia/screens/qr/qr_profile_screen.dart';
import 'package:thestia/services/storage/local_storage.dart';
import 'package:thestia/services/storage/secure_storage.dart';
import 'package:thestia/widgets/common/qr_profile.dart';

import '../support/fake_supabase_server.dart';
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
  late FakeSupabaseServer server;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await SharedPreferences.getInstance();
    await mockPfadProvider();
    mockKeystore();
    mockZeitzone();

    server = FakeSupabaseServer(userId: 'ich');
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
    server.rpcAntworten.clear();
    server.rpcFehler.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (anruf) async {
          return null;
        });
  });

  /// Baut den Screen.
  Future<void> zeigeScreen(WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(430, 932));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(
      ProviderScope(
        overrides: <Override>[
          localStorageProvider.overrideWithValue(_Speicher()),
          secureProfileStoreProvider.overrideWithValue(_Keystore()),
          profileProvider.overrideWith((ref) {
            final notifier = ProfileNotifier(_Speicher(), _Keystore());
            notifier.setProfile(
              const UserProfile(id: 'ich', name: 'Lena', bio: ''),
            );
            return notifier;
          }),
        ],
        child: MaterialApp(
          theme: ThemeData(useMaterial3: true),
          home: const QrProfileScreen(),
        ),
      ),
    );
    await tester.pump();
  }

  /// Wartet, bis die Server-Antwort verarbeitet ist.
  Future<void> warteAufServer(WidgetTester tester) async {
    for (var i = 0; i < 10; i++) {
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      });
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  group('Der Fehlerweg', () {
    testWidgets('ein Serverfehler zeigt einen Hinweis statt des Kreises', (
      tester,
    ) async {
      server.rpcFehler.add('my_qr_share_code');
      await zeigeScreen(tester);
      await warteAufServer(tester);

      expect(tester.takeException(), isNull);
      expect(
        find.byType(CircularProgressIndicator),
        findsNothing,
        reason:
            'BEFUND 20.12.2026: bei einem Serverfehler drehte der '
            'Lade-Kreis fuer immer - der Fehler muss sichtbar werden.',
      );
      expect(
        find.text(L10n.tWithoutContext('qr.codeLoadFailed')),
        findsOneWidget,
        reason: 'Der Nutzer muss erfahren, dass der Code fehlt.',
      );
      expect(
        find.text(L10n.tWithoutContext('common.retry')),
        findsOneWidget,
        reason: 'Ohne Ausweg bliebe der Screen eine Sackgasse.',
      );
    });

    testWidgets('Erneut versuchen laedt den Code nach', (tester) async {
      server.rpcFehler.add('my_qr_share_code');
      await zeigeScreen(tester);
      await warteAufServer(tester);

      // Der Fehler ist vorbei - der Knopf muss neu laden.
      server.rpcFehler.clear();
      server.rpcAntworten['my_qr_share_code'] = 'abc123def456';
      await tester.tap(find.text(L10n.tWithoutContext('common.retry')));
      await warteAufServer(tester);

      expect(tester.takeException(), isNull);
      expect(
        find.text('abc123def456'),
        findsOneWidget,
        reason: 'Nach dem Neuladen steht der Code da.',
      );
      expect(find.byType(QrProfileWidget), findsOneWidget);
      expect(
        find.text(L10n.tWithoutContext('qr.codeLoadFailed')),
        findsNothing,
        reason: 'Der Fehlerhinweis muss weg sein.',
      );
    });

    testWidgets('eine leere Antwort laesst keinen Kreis drehen', (
      tester,
    ) async {
      server.rpcAntworten['my_qr_share_code'] = '';
      await zeigeScreen(tester);
      await warteAufServer(tester);

      expect(tester.takeException(), isNull);
      expect(
        find.byType(CircularProgressIndicator),
        findsNothing,
        reason:
            'Auch eine leere Antwort darf nicht in den Endlos-Kreis '
            'fuehren - der Server hat einfach keinen Code geliefert.',
      );
      expect(find.byType(QrProfileWidget), findsNothing);
      // Es gibt nichts zu kopieren - der Knopf darf nicht "erfolgreich"
      // eine leere Zwischenablage melden.
      final kopierKnopf = tester.widget<IconButton>(
        find.widgetWithIcon(IconButton, Icons.copy),
      );
      expect(
        kopierKnopf.onPressed,
        isNull,
        reason: 'Ohne Code ist das Kopieren sinnlos.',
      );
    });

    testWidgets('der Erfolgsfall bleibt unveraendert', (tester) async {
      server.rpcAntworten['my_qr_share_code'] = 'abc123def456';
      await zeigeScreen(tester);
      await warteAufServer(tester);

      expect(tester.takeException(), isNull);
      expect(find.text('abc123def456'), findsOneWidget);
      expect(find.byType(QrProfileWidget), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsNothing);
    });
  });
}
