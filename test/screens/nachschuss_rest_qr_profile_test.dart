// Der eigene QR-Code (Profil teilen) - die übrigen Wege.
//
// ANLASS (01.12.2026): Die Coverage-Messung zeigte für
// lib/screens/qr/qr_profile_screen.dart 12 offene Zeilen - der Weg des
// Profilbildes (Ladeweg + Anzeige), der Anfangsbuchstabe ohne Bild und
// das Kopieren des teilbaren Codes waren ungetestet.
//
// DER WEG: Das Bild kommt über den Speicher-Dienst aus dem
// Ersatz-Server (test/support/fake_supabase_server.dart liefert ein
// echtes PNG). Die Zwischenablage des Geräts gibt es im Test nicht -
// ohne Ersatz bliebe der Aufruf hängen.
//
// WAS HIER GEPRÜFT WIRD:
//   * ohne Bild steht der Anfangsbuchstabe des Namens da,
//   * mit Bild lädt der Speicher-Dienst die Bytes und das Bild ersetzt
//     den Buchstaben,
//   * der Code lässt sich kopieren - und der Nutzer sieht die
//     Bestätigung.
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
  /// Der Text, der zuletzt in die Zwischenablage gelegt wurde.
  String? kopierterText;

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
    // AUDIT 4 (L1): Der angezeigte Code kommt vom Server (rotierend,
    // my_qr_share_code) - nicht mehr aus der User-ID.
    server.rpcAntworten['my_qr_share_code'] = 'abc123def456';
  });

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

  /// Baut den Screen mit dem angegebenen eigenen Profil.
  Future<void> zeigeScreen(
    WidgetTester tester, {
    List<String> fotos = const [],
  }) async {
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
              UserProfile(id: 'ich', name: 'Lena', bio: '', photos: fotos),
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
    await tester.pump(const Duration(milliseconds: 200));
  }

  /// Wartet, bis der Speicher-Dienst geantwortet hat.
  Future<void> warteAufBild(WidgetTester tester) async {
    for (var i = 0; i < 10; i++) {
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      });
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  group('Der eigene QR-Code', () {
    testWidgets('ohne Bild steht der Anfangsbuchstabe da', (tester) async {
      await zeigeScreen(tester);

      expect(tester.takeException(), isNull);
      expect(
        find.text('L'),
        findsOneWidget,
        reason:
            'Ohne Bild braucht der Kreis einen Inhalt - der Anfangsbuchstabe '
            'des Namens ist die Zusage.',
      );
      // Der teilbare Code steht da (vom Server, rotierend).
      expect(find.text('abc123def456'), findsOneWidget);
      expect(find.byType(QrProfileWidget), findsOneWidget);
    });

    testWidgets('ein Profilbild ersetzt den Buchstaben', (tester) async {
      await zeigeScreen(tester, fotos: <String>['avatars/ich/avatar.jpg']);
      await warteAufBild(tester);

      expect(tester.takeException(), isNull);
      final kreis = tester.widget<CircleAvatar>(find.byType(CircleAvatar));
      expect(
        kreis.backgroundImage,
        isA<MemoryImage>(),
        reason:
            'Wer ein Bild hinterlegt hat, soll es beim Teilen sehen - '
            'nicht nur den Buchstaben.',
      );
      expect(find.text('L'), findsNothing);
    });

    testWidgets('der Code lässt sich kopieren', (tester) async {
      await zeigeScreen(tester);

      await tester.tap(find.byIcon(Icons.copy));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      expect(tester.takeException(), isNull);
      expect(
        kopierterText,
        'abc123def456',
        reason:
            'Der Code muss in der Zwischenablage landen - sonst kann ihn '
            'niemand weitergeben.',
      );
      expect(
        find.text(L10n.tWithoutContext('qr.copied')),
        findsOneWidget,
        reason: 'Der Nutzer braucht eine Bestätigung für das Kopieren.',
      );
    });
  });
}
