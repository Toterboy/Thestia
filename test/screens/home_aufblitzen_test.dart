// Kein Aufblitzen beim Start (NUTZERBEFUND 19.12.2026).
//
// DER BEFUND: "Das mit dem Vortschritt oder das andere bei Aktuelles
// mit ersten Chat oder so, ploppt immer noch kurz auf und verschwindet
// dann." Auf "Aktuelles" stehen drei bedingte Hinweise:
//
//   * die Profil-Fortschritts-Karte (fehlt etwas im Profil),
//   * der Verifizierungs-Hinweis (noch nicht freigegeben),
//   * die Entdecken-Karte (noch niemanden angeschrieben).
//
// Alle drei hängen an Daten, die beim Start NICHT sofort da sind
// (Profil aus dem Secure-Store, Funken vom Server). Rechnet man mit
// dem Platzhalter-Stand, zeigen sie im ersten Frame falschen Inhalt
// und verschwinden, sobald die echten Daten kommen - genau dieses
// Aufblitzen.
//
// WAS HIER GEPRÜFT WIRD:
//   * im ersten Frame (während noch geladen wird) steht von den
//     dreien NICHTS da - weder fertige Karten noch Platzhalter,
//   * nach dem Laden erscheinen die Hinweise, die GELTEN, einmal und
//     bleiben dann stehen,
//   * für ein verifiziertes Profil mit Gesprächen erscheint nichts
//     und verschwindet auch nichts.
import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:thestia/l10n/app_strings.dart';
import 'package:thestia/models/chat/find_match_models.dart';
import 'package:thestia/models/chat/message.dart';
import 'package:thestia/models/profile/habitude_level.dart';
import 'package:thestia/models/profile/user_profile.dart';
import 'package:thestia/providers/chat/chat_provider.dart';
import 'package:thestia/providers/dating_hour/find_your_match_provider.dart';
import 'package:thestia/routing/app_router.dart';
import 'package:thestia/screens/home/home_screen.dart';
import 'package:thestia/services/chat/chat_service.dart';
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

/// Ein Profil-Speicher, der das Laden ZURÜCKHÄLT.
///
/// DER WEG: wie in test/widgets/layout_stabilitaet_test.dart - ohne
/// diese Bremse wäre das Profil im ersten Frame schon da, und der
/// Befund (Aufblitzen WÄHREND des Ladens) wäre nicht sichtbar.
class _TraegeSecureStore extends SecureProfileStore {
  /// Die Bremse: bis sie gelöst ist, gibt [read] nichts zurück.
  final Completer<void> frei = Completer<void>();

  /// Der Inhalt, den es nach dem Lösen zu lesen gibt.
  String? inhalt;

  @override
  Future<String?> read() async {
    await frei.future;
    return inhalt;
  }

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
    await mockHive();
  });

  /// Baut den Startbildschirm mit gebremstem Profil UND gebremsten
  /// Funken - beide entscheiden über die Hinweise.
  ///
  /// [funken] sind die Server-Funken, die nach dem Lösen ankommen.
  Future<ProviderContainer> baueStart({
    required WidgetTester tester,
    required _TraegeSecureStore profilSpeicher,
    required Completer<void> funkenFrei,
    Message? eigeneNachricht,
  }) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final router = GoRouter(
      initialLocation: AppRoutes.home,
      routes: [
        GoRoute(
          path: AppRoutes.home,
          builder: (context, state) => const HomeScreen(),
        ),
        GoRoute(
          path: AppRoutes.swipeModeSelection,
          builder: (context, state) =>
              const Scaffold(body: Center(child: Text('Modi'))),
        ),
      ],
    );
    addTearDown(router.dispose);

    final service = ChatService();
    if (eigeneNachricht != null) {
      final match = service.createMatch(
        const UserProfile(id: 'partner-1', name: 'Mira', bio: ''),
      );
      service.addMessage(
        match.id,
        Message(
          id: 'm1',
          senderId: eigeneNachricht.senderId,
          receiverId: 'ich',
          text: eigeneNachricht.text,
          timestamp: DateTime(2026, 12, 19),
        ),
      );
    }

    final container = ProviderContainer(
      overrides: <Override>[
        localStorageProvider.overrideWithValue(_Speicher()),
        secureProfileStoreProvider.overrideWithValue(profilSpeicher),
        chatProvider.overrideWith((ref) => ChatNotifier(service)),
        // DIE FUNKEN: dieselbe Bremse wie beim Profil - ohne sie wäre
        // die Frage "hat der Nutzer schon geschrieben?" im ersten
        // Frame schon "entschieden" (nämlich falsch).
        serverMatchesProvider.overrideWith((ref) async {
          await funkenFrei.future;
          return const <MatchWithState>[];
        }),
      ],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp.router(
          theme: ThemeData(useMaterial3: true),
          routerConfig: router,
        ),
      ),
    );
    // NUR EIN FRAME: beides ist noch unterwegs.
    await tester.pump();
    return container;
  }

  testWidgets('beim Start blitzt keiner der drei Hinweise auf', (tester) async {
    final profilSpeicher = _TraegeSecureStore();
    final funkenFrei = Completer<void>();
    await baueStart(
      tester: tester,
      profilSpeicher: profilSpeicher,
      funkenFrei: funkenFrei,
    );

    // IM ERSTEN FRAME: nichts von dem, was gleich wieder verschwinden
    // könnte - keine fertige Karte und kein Platzhalter.
    expect(find.textContaining('Dein Profil'), findsNothing);
    expect(
      find.text(L10n.tWithoutContext('home.verifyHintUnverifiedTitle')),
      findsNothing,
      reason:
          'Der Verifizierungs-Hinweis rechnete im ersten Frame mit '
          '"nicht verifiziert" und verschwand für verifizierte '
          'Nutzer wieder - genau das Aufblitzen.',
    );
    expect(
      find.text(L10n.tWithoutContext('home.discover')),
      findsNothing,
      reason:
          'Die Entdecken-Karte stand im ersten Frame da (die Funken '
          'sind ja noch nicht da) und verschwand beim ersten '
          'Ergebnis - "das andere bei Aktuelles mit ersten Chat oder '
          'so".',
    );

    // NACH DEM LADEN: die Hinweise, die GELTEN, erscheinen einmal ...
    profilSpeicher.inhalt = jsonEncode(
      const UserProfile(id: 'ich', name: 'Lena', bio: '').toJson(),
    );
    profilSpeicher.frei.complete();
    funkenFrei.complete();
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 120));
    }

    expect(
      find.text(L10n.tWithoutContext('home.verifyHintUnverifiedTitle')),
      findsOneWidget,
      reason: 'Für ein unverifiziertes Profil gilt der Hinweis.',
    );
    expect(
      find.text(L10n.tWithoutContext('home.discover')),
      findsOneWidget,
      reason: 'Ohne Funken und ohne eigene Nachricht gilt der Einstieg.',
    );

    // ... und BLEIBEN dann stehen (nochmal pumpen: keine zweite
    // Bewegung, kein Verschwinden).
    await tester.pump(const Duration(milliseconds: 400));
    expect(
      find.text(L10n.tWithoutContext('home.verifyHintUnverifiedTitle')),
      findsOneWidget,
    );
    expect(find.text(L10n.tWithoutContext('home.discover')), findsOneWidget);
  });

  testWidgets('verifiziert, geschrieben, vollständig: nichts erscheint je', (
    tester,
  ) async {
    // DAS IST DER FALL AUS DEM BEFUND: die drei Hinweise gelten alle
    // NICHT - und genau dann poppten sie früher auf und verschwanden
    // wieder. Jetzt darf zu keinem Zeitpunkt etwas von ihnen da sein.
    final profilSpeicher = _TraegeSecureStore();
    final funkenFrei = Completer<void>();
    await baueStart(
      tester: tester,
      profilSpeicher: profilSpeicher,
      funkenFrei: funkenFrei,
      eigeneNachricht: Message(
        id: 'm1',
        senderId: 'ich',
        receiverId: 'partner-1',
        text: 'Hallo!',
        timestamp: DateTime(2026, 12, 19),
      ),
    );

    expect(find.textContaining('Dein Profil'), findsNothing);

    // ALLES AUSGEFÜLLT, freigegeben - und selbst geschrieben.
    final voll = const UserProfile(
      id: 'ich',
      name: 'Lena',
      bio: 'Hallo',
      photos: <String>['bild.jpg'],
      interests: <String>['musik'],
      introText: 'Hallo zusammen',
      musicLiked: <String>['Jazz'],
      smoking: HabitudeLevel.never,
      verificationState: VerificationState.verified,
    );
    profilSpeicher.inhalt = jsonEncode(voll.toJson());
    profilSpeicher.frei.complete();
    funkenFrei.complete();
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 150));
    }

    expect(
      find.textContaining('Dein Profil'),
      findsNothing,
      reason: 'Die Fortschritts-Karte gilt nicht - sie darf nie da sein.',
    );
    expect(
      find.text(L10n.tWithoutContext('home.verifyHintUnverifiedTitle')),
      findsNothing,
      reason: 'Der Verifizierungs-Hinweis gilt nicht.',
    );
    expect(
      find.text(L10n.tWithoutContext('home.discover')),
      findsNothing,
      reason:
          'Der Nutzer hat selbst geschrieben - der Einstieg gilt '
          'nicht mehr und darf nicht aufblitzen.',
    );
  });
}
