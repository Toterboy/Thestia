// Die offenen Wege der Profil-Detail-Seite (fremdes Profil).
//
// ANLASS: Die Coverage-Messung zeigte für
// lib/screens/profile/profile_detail_screen.dart offene Zeilen - die
// Zurück-Wege in allen drei Zuständen (Laden, kein Profil, Profil),
// die Abzeichen am Namen und der Abschluss des Blockierens.
//
// DER WEG: Die Seite wird mit einem eigenen Router aufgebaut, der
// a) die Seite als ERSTE Route (kein Stapel) oder b) als ZIEL eines
// Sprungs (mit Stapel) zeigt. Der Daten-Dienst ist eine Attrappe: er
// kann hängen bleiben (Lade-Zustand) oder nichts liefern (kein
// Profil) - nur so sind die drei Zustände gezielt erreichbar.
//
// WAS HIER GEPRÜFT WIRD:
//   * der Zurück-Knopf funktioniert IMMER - beim Laden, ohne Profil
//     und mit Profil (je nach Stapel: poppen oder zum Start),
//   * Verifiziert-Abzeichen, "wird geprüft"-Hinweis und
//     Konto-Abzeichen erscheinen bei den passenden Profilen,
//   * die Vorstellung zeigt den Abspiel-Knopf, wenn eine Aufnahme
//     vorliegt,
//   * Blockieren schließt das Profil (nach Bestätigung) und meldet
//     den Erfolg.
import 'dart:async';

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
import 'package:thestia/routing/app_router.dart';
import 'package:thestia/screens/profile/profile_detail_screen.dart';
import 'package:thestia/services/chat/chat_service.dart';
import 'package:thestia/services/server/supabase_database_service.dart';
import 'package:thestia/services/storage/local_storage.dart';
import 'package:thestia/services/storage/secure_storage.dart';
import 'package:thestia/widgets/profile/intro_audio_player.dart';
import 'package:thestia/widgets/profile/new_account_badge.dart';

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

/// Der Daten-Dienst, der HÄNGEN bleibt (der Lade-Zustand bleibt).
class _HaengenderDienst extends SupabaseDatabaseService {
  _HaengenderDienst(super.client);

  @override
  Future<Map<String, dynamic>?> fetchPublicProfile(String userId) async {
    await Completer<void>().future;
    return null;
  }

  @override
  Future<double?> fetchDistanceKm(String userId) async => null;
}

/// Der Daten-Dienst, der KEIN Profil liefert.
class _LeererDienst extends SupabaseDatabaseService {
  _LeererDienst(super.client);

  @override
  Future<Map<String, dynamic>?> fetchPublicProfile(String userId) async => null;

  @override
  Future<double?> fetchDistanceKm(String userId) async => null;
}

void main() {
  late FakeSupabaseServer server;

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
    server.pfade.clear();
    server.antwortetMitFehler = false;
  });

  /// Baut die Profil-Seite.
  ///
  /// [mitStapel] zeigt sie als Ziel eines Sprungs (Startseite dahinter)
  /// oder als einzige Route (kein Zurück möglich).
  Future<void> zeigeProfil(
    WidgetTester tester, {
    required Map<String, dynamic> daten,
    bool mitStapel = false,
    SupabaseDatabaseService? dienst,
  }) async {
    await tester.binding.setSurfaceSize(const Size(390, 1400));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    server.rpcAntworten['get_public_profile'] = <String, dynamic>{
      'id': '11111111-1111-4111-8111-111111111111',
      'name': 'Mira',
      'bio': '',
      'interests': <String>[],
      ...daten,
    };

    final router = GoRouter(
      initialLocation: mitStapel
          ? AppRoutes.home
          : '/profil/11111111-1111-4111-8111-111111111111',
      routes: [
        GoRoute(
          path: AppRoutes.home,
          builder: (context, state) => Scaffold(
            body: Center(
              child: FilledButton(
                onPressed: () => context.push(
                  '/profil/11111111-1111-4111-8111-111111111111',
                ),
                child: const Text('Zum Profil'),
              ),
            ),
          ),
        ),
        GoRoute(
          path: '/profil/:id',
          builder: (context, state) => const ProfileDetailScreen(
            userId: '11111111-1111-4111-8111-111111111111',
          ),
        ),
        GoRoute(
          path: AppRoutes.interessen,
          builder: (context, state) =>
              const Scaffold(body: Center(child: Text('Ziel: Interessen'))),
        ),
      ],
    );
    addTearDown(router.dispose);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          localStorageProvider.overrideWithValue(_Speicher()),
          secureProfileStoreProvider.overrideWithValue(_Keystore()),
          chatProvider.overrideWith((ref) => ChatNotifier(ChatService())),
          if (dienst != null)
            supabaseDatabaseServiceProvider.overrideWithValue(dienst),
          profileProvider.overrideWith((ref) {
            final notifier = ProfileNotifier(_Speicher(), _Keystore());
            notifier.setProfile(
              const UserProfile(id: 'ich', name: 'Lena', bio: ''),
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

    if (mitStapel) {
      await tester.tap(find.text('Zum Profil'));
    }
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 150));
    }
  }

  /// Tippt den Zurück-Knopf der Kopfzeile.
  Future<void> zurueckTippen(WidgetTester tester) async {
    final knopf = find.byIcon(Icons.arrow_back);
    await tester.ensureVisible(knopf);
    await tester.pump();
    await tester.tap(knopf);
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 150));
    }
  }

  group('Der Zurück-Knopf', () {
    testWidgets('beim Laden ohne Stapel geht es zum Start', (tester) async {
      await zeigeProfil(
        tester,
        daten: <String, dynamic>{},
        dienst: _HaengenderDienst(supabase.Supabase.instance.client),
      );

      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      await zurueckTippen(tester);

      expect(
        find.text('Zum Profil'),
        findsOneWidget,
        reason:
            'Ohne Stapel führt der Zurück-Knopf zum Start - '
            'sonst bleibt der Nutzer im Lade-Bildschirm hängen.',
      );
    });

    testWidgets('beim Laden mit Stapel poppt es zurück', (tester) async {
      await zeigeProfil(
        tester,
        daten: <String, dynamic>{},
        mitStapel: true,
        dienst: _HaengenderDienst(supabase.Supabase.instance.client),
      );

      await zurueckTippen(tester);

      expect(
        find.text('Zum Profil'),
        findsOneWidget,
        reason: 'Mit Stapel geht es einen Schritt zurück.',
      );
    });

    testWidgets('ohne Profil ohne Stapel geht es zum Start', (tester) async {
      await zeigeProfil(
        tester,
        daten: <String, dynamic>{},
        dienst: _LeererDienst(supabase.Supabase.instance.client),
      );

      expect(
        find.text(L10n.tWithoutContext('profile.detail.unavailable')),
        findsOneWidget,
        reason: 'Ohne Profil sagt es der Seite dem Nutzer.',
      );
      await zurueckTippen(tester);

      expect(find.text('Zum Profil'), findsOneWidget);
    });

    testWidgets('ohne Profil mit Stapel poppt es zurück', (tester) async {
      await zeigeProfil(
        tester,
        daten: <String, dynamic>{},
        mitStapel: true,
        dienst: _LeererDienst(supabase.Supabase.instance.client),
      );

      expect(
        find.text(L10n.tWithoutContext('profile.detail.unavailable')),
        findsOneWidget,
      );
      await zurueckTippen(tester);

      expect(find.text('Zum Profil'), findsOneWidget);
    });

    testWidgets('im Profil ohne Stapel geht es zu den Interessen', (
      tester,
    ) async {
      await zeigeProfil(tester, daten: <String, dynamic>{'age': 30});

      await zurueckTippen(tester);

      expect(
        find.text('Ziel: Interessen'),
        findsOneWidget,
        reason:
            'Die Seite kommt aus den Interessen (Vorschläge) - '
            'ohne Stapel führt der Zurück-Knopf dorthin zurück.',
      );
    });

    testWidgets('im Profil mit Stapel poppt es zurück', (tester) async {
      await zeigeProfil(
        tester,
        daten: <String, dynamic>{'age': 30},
        mitStapel: true,
      );

      await zurueckTippen(tester);

      expect(find.text('Zum Profil'), findsOneWidget);
    });
  });

  group('Die Abzeichen am Namen', () {
    testWidgets('verifizierte Personen tragen das Abzeichen', (tester) async {
      await zeigeProfil(
        tester,
        daten: <String, dynamic>{'age': 30, 'is_verified': true},
      );

      expect(
        find.byIcon(Icons.verified),
        findsAtLeastNWidgets(1),
        reason:
            'Das Verifiziert-Abzeichen ist das Zeichen dafür, dass '
            'eine Person geprüft ist - es darf nicht fehlen. Die '
            'zweite Kopie gehört zur Mittig-Platzierung des Namens.',
      );
    });

    testWidgets('eine laufende Prüfung zeigt das Stundenglas', (tester) async {
      await zeigeProfil(
        tester,
        daten: <String, dynamic>{
          'age': 30,
          'is_verified': false,
          'verification_state': 'under_review',
        },
      );

      expect(
        find.byIcon(Icons.hourglass_top),
        findsAtLeastNWidgets(1),
        reason:
            'Wer geprüft wird, ist nicht "nicht verifiziert" - '
            'der Unterschied steht als eigenes Zeichen da.',
      );
      expect(find.byIcon(Icons.verified), findsNothing);
    });

    testWidgets('ein neues Konto trägt den Hinweis', (tester) async {
      await zeigeProfil(
        tester,
        daten: <String, dynamic>{
          'age': 30,
          'created_at': DateTime.now().toUtc().toIso8601String(),
        },
      );

      expect(
        find.byType(NewAccountBadge),
        findsAtLeastNWidgets(1),
        reason:
            'Bei einem frischen Konto ist eine ungefragte '
            'Nachricht mit hoher Wahrscheinlichkeit Missbrauch - der '
            'Hinweis gehört an den Namen.',
      );
    });

    testWidgets('die Vorstellung zeigt den Abspiel-Knopf', (tester) async {
      await zeigeProfil(
        tester,
        daten: <String, dynamic>{
          'age': 30,
          'intro_text': 'Hallo!',
          'intro_audio_path': '1111/intro.m4a',
        },
      );

      expect(
        find.byType(IntroAudioPlayer),
        findsOneWidget,
        reason:
            'Ohne Knopf ist die Audio-Vorstellung nicht '
            'abhörbar - genau das war der gemeldete Fehler.',
      );
    });
  });

  group('Das Blockieren', () {
    /// Öffnet das Menü und wählt "Blockieren".
    Future<void> blockiere(WidgetTester tester) async {
      final knopf = find.byTooltip(
        L10n.tWithoutContext('profile.detail.reportUser'),
      );
      await tester.ensureVisible(knopf);
      await tester.pump();
      await tester.tap(knopf);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(
        find.text(L10n.tWithoutContext('profile.detail.blockUser')).last,
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
    }

    testWidgets('nach der Bestätigung schließt das Profil', (tester) async {
      await zeigeProfil(
        tester,
        daten: <String, dynamic>{'age': 30},
        mitStapel: true,
      );

      await blockiere(tester);
      await tester.tap(
        find.widgetWithText(
          FilledButton,
          L10n.tWithoutContext('chat.blockAction'),
        ),
      );
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 150));
      }

      expect(
        server.pfade.where((p) => p.contains('block_user')),
        isNotEmpty,
        reason: 'Die Blockierung muss beim Server landen.',
      );
      expect(
        find.text('Zum Profil'),
        findsOneWidget,
        reason:
            'Nach dem Blockieren will niemand mehr auf dem '
            'Profil bleiben - die Seite schließt sich.',
      );
    });
  });
}
