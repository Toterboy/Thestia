// Der Bild-Teil der Profil-Detail-Seite (fremdes Profil).
//
// ANLASS: Die Coverage-Messung zeigte für
// lib/screens/profile/parts/publicprofileavatarstate.dart offene
// Zeilen. Dort entscheidet sich, was der Nutzer beim fremden Profil
// WIRKLICH sieht: das Hauptbild, die Miniaturen der weiteren Bilder -
// oder den Grund, warum gerade nichts zu sehen ist.
//
// DER WEG: Der Bild-Dienst ist eine Attrappe, die ECHTE Bild-Bytes
// liefert und mitzeichnet, welche Bilder angefragt werden (Fremd-
// Bilder laufen über match-media - der eigene Weg würde 403 liefern).
// Die Fotos sind sichtbar oder gesperrt je nach Alter der beiden
// Personen - genau so, wie es die Altersregeln vorgeben.
//
// WAS HIER GEPRÜFT WIRD:
//   * Hauptbild und die Miniaturen der weiteren Bilder werden geladen
//     und angezeigt,
//   * bei gesperrten Fotos steht der Grund da (und nichts ist
//     sichtbar),
//   * ein aktualisiertes Profil lädt das neue Bild neu,
//   * ein fehlgeschlagener Lade-Vorschlag bietet das erneute Laden
//     an (ein Tipp holt es wirklich nach).
import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as supabase;

import 'package:thestia/l10n/app_strings.dart';
import 'package:thestia/models/profile/user_profile.dart';
import 'package:thestia/providers/chat/chat_provider.dart';
import 'package:thestia/providers/profile/profile_provider.dart';
import 'package:thestia/screens/profile/profile_detail_screen.dart';
import 'package:thestia/services/chat/chat_service.dart';
import 'package:thestia/services/server/supabase_database_service.dart';
import 'package:thestia/services/server/supabase_storage_service.dart';
import 'package:thestia/services/storage/local_storage.dart';
import 'package:thestia/services/storage/secure_storage.dart';

import '../support/fake_supabase_server.dart';
import '../support/plugin_mocks.dart';

/// Ein echtes 1x1-Pixel-Bild (PNG) - ein Bild-Decoder kann es lesen.
final List<int> _kleinesPng = <int>[
  0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, //
  0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52,
  0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
  0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4,
  0x89, 0x00, 0x00, 0x00, 0x0D, 0x49, 0x44, 0x41,
  0x54, 0x78, 0x9C, 0x63, 0xF8, 0xCF, 0xC0, 0xF0,
  0x1F, 0x00, 0x05, 0x00, 0x01, 0xFF, 0x89, 0x99,
  0x3D, 0x1D, 0x00, 0x00, 0x00, 0x00, 0x49, 0x45,
  0x4E, 0x44, 0xAE, 0x42, 0x60, 0x82,
];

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

/// Der Daten-Dienst, der die Profile nacheinander liefert.
///
/// DER GRUND: Der Bildschirm lädt beim Start und - nach einem Tipp
/// auf "erneut laden" - ein zweites Mal. Erst wenn das ERSTE Profil
/// sichtbar ist, darf das zweite kommen: nur so ist der Wechsel des
/// Bildes beobachtbar.
class _DrittelDienst extends SupabaseDatabaseService {
  _DrittelDienst(super.client);

  /// Die Zusage für die noch offenen Lade-Läufe (Nr. -> Zusage).
  final Map<int, Completer<Map<String, dynamic>?>> wartet =
      <int, Completer<Map<String, dynamic>?>>{};

  int _zaehler = 0;

  @override
  Future<Map<String, dynamic>?> fetchPublicProfile(String userId) async {
    final nummer = _zaehler++;
    if (nummer == 0) return null;
    final zusage = Completer<Map<String, dynamic>?>();
    wartet[nummer] = zusage;
    return zusage.future;
  }

  @override
  Future<double?> fetchDistanceKm(String userId) async => null;
}

/// Der Bild-Dienst, der mitzeichnet und liefern kann.
///
/// DER GRUND: Fremd-Bilder laufen über match-media (Schlüssel kommen
/// vom Server). Ohne Attrappe würde der Test das Netz anfassen - und
/// "welche Bilder geladen wurden" wäre nicht prüfbar.
class _BildDienst extends SupabaseStorageService {
  _BildDienst() : super(supabase.Supabase.instance.client);

  /// Die angefragten Pfade in der Reihenfolge.
  final List<String> angefragt = <String>[];

  /// Soll nichts geladen werden (Lade-Fehler)?
  bool liefertNichts = false;

  @override
  Future<Uint8List?> loadPartnerAvatarBytes({
    required String targetUserId,
    String? path,
  }) async {
    angefragt.add(path ?? '');
    if (liefertNichts) return null;
    return Uint8List.fromList(_kleinesPng);
  }

  @override
  void invalidatePartnerAvatar({required String targetUserId, String? path}) {
    // Der Cache-Eintrag wird verworfen - hier gibt es keinen Cache.
  }
}

void main() {
  late FakeSupabaseServer server;
  late _BildDienst bilder;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await SharedPreferences.getInstance();
    await mockPfadProvider();
    mockKeystore();
    await mockHive();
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
    server.zeilen.clear();
    server.rpcAntworten.clear();
    bilder = _BildDienst();
  });

  /// Baut die Profil-Seite mit dem öffentlichen Profil [daten].
  ///
  /// [dienst] ersetzt den Daten-Dienst (für die Lade-Läufe).
  Future<void> zeigeProfil(
    WidgetTester tester, {
    required Map<String, dynamic> daten,
    SupabaseDatabaseService? dienst,
  }) async {
    await tester.binding.setSurfaceSize(const Size(390, 1400));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    const zielId = '11111111-1111-4111-8111-111111111111';
    server.rpcAntworten['get_public_profile'] = <String, dynamic>{
      'id': zielId,
      'name': 'Mira',
      'bio': '',
      'interests': <String>[],
      ...daten,
    };

    final router = GoRouter(
      initialLocation: '/profil/$zielId',
      routes: [
        GoRoute(
          path: '/profil/:id',
          builder: (context, state) =>
              const ProfileDetailScreen(userId: zielId),
        ),
      ],
    );
    addTearDown(router.dispose);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          localStorageProvider.overrideWithValue(_Speicher()),
          secureProfileStoreProvider.overrideWithValue(_Keystore()),
          supabaseStorageServiceProvider.overrideWithValue(bilder),
          if (dienst != null)
            supabaseDatabaseServiceProvider.overrideWithValue(dienst),
          chatProvider.overrideWith((ref) => ChatNotifier(ChatService())),
          profileProvider.overrideWith((ref) {
            final notifier = ProfileNotifier(_Speicher(), _Keystore());
            notifier.setProfile(
              UserProfile(
                id: 'ich',
                name: 'Lena',
                bio: '',
                birthDate: DateTime.now().subtract(
                  const Duration(days: 30 * 365),
                ),
              ),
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
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 150));
    }
  }

  group('Die Bilder im fremden Profil', () {
    testWidgets('Hauptbild und Miniaturen werden geladen', (tester) async {
      await zeigeProfil(
        tester,
        daten: <String, dynamic>{
          'age': 30,
          'photos': <String>['erstes.jpg', 'zweites.jpg', 'drittes.jpg'],
        },
      );

      expect(
        bilder.angefragt,
        containsAll(<String>['erstes.jpg', 'zweites.jpg', 'drittes.jpg']),
        reason:
            'Fremd-Bilder laufen über match-media - jedes Bild '
            'muss einzeln geholt werden, sonst bleiben die Kacheln '
            'leer.',
      );
      expect(
        find.byType(Image),
        findsNWidgets(3),
        reason:
            'Das Hauptbild und die zwei Miniaturen werden '
            'angezeigt (max. drei Bilder pro Profil).',
      );
    });

    testWidgets('bei gesperrten Fotos steht der Grund da', (tester) async {
      await zeigeProfil(
        tester,
        daten: <String, dynamic>{
          // Minderjährig - für eine erwachsene Betrachterin sind die
          // Fotos gesperrt.
          'age': 17,
          'photos': <String>['erstes.jpg', 'zweites.jpg'],
        },
      );

      expect(
        find.byIcon(Icons.visibility_off),
        findsOneWidget,
        reason: 'Statt des Bildes steht der Platzhalter da.',
      );
      expect(
        find.text(L10n.tWithoutContext('profile.detail.photosLockedHint')),
        findsOneWidget,
        reason:
            'Der Nutzer muss den GRUND kennen - ein stummer '
            'Platzhalter lässt ihn am Bildschirm verzweifeln.',
      );
      expect(
        find.byType(Image),
        findsNothing,
        reason:
            'Gesperrte Fotos sind nicht sichtbar - auch nicht als '
            'Miniatur.',
      );
    });

    testWidgets('ein geändertes Profil lädt das neue Bild neu', (tester) async {
      // DER WEG: Zwei Lade-Läufe des Bildschirms - der erste bringt
      // Bild A, der zweite Bild B. Erst wenn A angezeigt ist, darf B
      // nachkommen: genau dann muss das Bild NEU geladen werden.
      final dienst = _DrittelDienst(supabase.Supabase.instance.client);
      await zeigeProfil(tester, daten: <String, dynamic>{}, dienst: dienst);

      // Die "Seite lädt nicht"-Ansicht bietet das erneute Laden an -
      // zwei schnelle Tippe starten zwei Lade-Läufe.
      expect(
        find.text(L10n.tWithoutContext('profile.detail.retry')),
        findsOneWidget,
      );
      await tester.tap(find.text(L10n.tWithoutContext('profile.detail.retry')));
      await tester.tap(find.text(L10n.tWithoutContext('profile.detail.retry')));
      await tester.pump();

      dienst.wartet[1]!.complete(<String, dynamic>{
        'id': '11111111-1111-4111-8111-111111111111',
        'name': 'Mira',
        'bio': '',
        'interests': <String>[],
        'age': 30,
        'photos': <String>['a.jpg'],
      });
      for (var i = 0; i < 8; i++) {
        await tester.pump(const Duration(milliseconds: 150));
      }
      expect(
        bilder.angefragt,
        contains('a.jpg'),
        reason: 'Das erste Profilbild wird geladen und angezeigt.',
      );

      dienst.wartet[2]!.complete(<String, dynamic>{
        'id': '11111111-1111-4111-8111-111111111111',
        'name': 'Mira',
        'bio': '',
        'interests': <String>[],
        'age': 30,
        'photos': <String>['b.jpg'],
      });
      for (var i = 0; i < 8; i++) {
        await tester.pump(const Duration(milliseconds: 150));
      }

      expect(
        bilder.angefragt,
        contains('b.jpg'),
        reason:
            'Zeigt das Profil ein NEUES Bild, muss es geladen '
            'werden - sonst bleibt das alte hängen.',
      );
    });

    testWidgets('der Nachlade-Knopf holt das Bild wirklich nach', (
      tester,
    ) async {
      bilder.liefertNichts = true;
      await zeigeProfil(
        tester,
        daten: <String, dynamic>{
          'age': 30,
          'photos': <String>['erstes.jpg'],
        },
      );

      final nachladen = find.byIcon(Icons.refresh);
      expect(
        nachladen,
        findsOneWidget,
        reason:
            'Ist das Bild nicht da, gibt es einen Griff zum '
            'Nachladen.',
      );

      bilder.liefertNichts = false;
      await tester.ensureVisible(nachladen);
      await tester.pump();
      await tester.tap(nachladen);
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 150));
      }

      expect(
        bilder.angefragt.length,
        greaterThanOrEqualTo(2),
        reason:
            'Der Tipp muss das Bild WIRKLICH erneut anfragen - '
            'sonst ist der Knopf nur Dekoration.',
      );
    });
  });
}
